/-!
# “Days since” calendar feed

One all-day event every `interval` days after a start date, each titled
“N days since <title>”. A port of `app/utils/days-since-ical.ts`: the same
validation messages, the same UIDs and the same output, byte for byte.

Everything here is pure; `Main.lean` does the HTTP and reads the clock.
-/

namespace DaysSince

/-- How many intervals past the start date the feed covers. -/
def intervalCount : Nat := 100

def domain : String := "days-since.ninoes"

/--
Bounds that keep every event a four-digit year, because iCalendar dates are
exactly eight digits. 100 intervals of ten years from 2999 still ends before
10000.
-/
def maxInterval : Nat := 3650
def minYear : Nat := 1000
def maxYear : Nat := 2999

/-! ## Dates -/

/-- A calendar date in the proleptic Gregorian calendar. -/
structure Date where
  year : Int
  month : Nat
  day : Nat
  deriving Repr, BEq, DecidableEq

def isLeapYear (year : Int) : Bool :=
  (year % 4 == 0 && year % 100 != 0) || year % 400 == 0

def daysInMonth (year : Int) (month : Nat) : Nat :=
  match month with
  | 2 => if isLeapYear year then 29 else 28
  | 4 | 6 | 9 | 11 => 30
  | _ => 31

/--
Days since 1970-01-01. Howard Hinnant's `days_from_civil`, which works for any
year without a table.
-/
def Date.toDays (d : Date) : Int :=
  let y := if d.month ≤ 2 then d.year - 1 else d.year
  let era := (if y ≥ 0 then y else y - 399) / 400
  let yoe := y - era * 400
  let m : Int := d.month
  let mp := if m > 2 then m - 3 else m + 9
  let doy := (153 * mp + 2) / 5 + d.day - 1
  let doe := yoe * 365 + yoe / 4 - yoe / 100 + doy
  era * 146097 + doe - 719468

/-- The inverse of `Date.toDays`: Hinnant's `civil_from_days`. -/
def Date.ofDays (days : Int) : Date :=
  let z := days + 719468
  let era := (if z ≥ 0 then z else z - 146096) / 146097
  let doe := z - era * 146097
  let yoe := (doe - doe / 1460 + doe / 36524 - doe / 146096) / 365
  let doy := doe - (365 * yoe + yoe / 4 - yoe / 100)
  let mp := (5 * doy + 2) / 153
  let day := doy - (153 * mp + 2) / 5 + 1
  let month := if mp < 10 then mp + 3 else mp - 9
  let year := yoe + era * 400 + (if month ≤ 2 then 1 else 0)
  { year, month := month.toNat, day := day.toNat }

def Date.addDays (d : Date) (n : Int) : Date :=
  Date.ofDays (d.toDays + n)

private def pad (width : Nat) (n : Nat) : String :=
  let s := toString n
  String.ofList (List.replicate (width - s.length) '0') ++ s

/-- `YYYYMMDD`, the form iCalendar's `VALUE=DATE` wants. -/
def Date.compact (d : Date) : String :=
  pad 4 d.year.toNat ++ pad 2 d.month ++ pad 2 d.day

/-- `YYYY-MM-DD`. -/
def Date.iso (d : Date) : String :=
  s!"{pad 4 d.year.toNat}-{pad 2 d.month}-{pad 2 d.day}"

private def digitsValue? (s : String) : Option Nat :=
  if !s.isEmpty && s.all Char.isDigit then some s.toNat! else none

/-- Parses exactly `YYYY-MM-DD`, rejecting days the month doesn't have. -/
def Date.parse? (s : String) : Option Date := do
  let cs := s.toList
  guard (cs.length == 10 && cs[4]? == some '-' && cs[7]? == some '-')
  let year ← digitsValue? (String.ofList (cs.take 4))
  let month ← digitsValue? (String.ofList ((cs.drop 5).take 2))
  let day ← digitsValue? (String.ofList (cs.drop 8))
  guard (1 ≤ month && month ≤ 12 && 1 ≤ day && day ≤ daysInMonth year month)
  return { year, month, day }

/-- UTC timestamp in iCalendar's `YYYYMMDDTHHMMSSZ` form. -/
def formatTimestamp (unixSeconds : Int) : String :=
  let days := unixSeconds / 86400 -- `Int./` rounds down, so this works before 1970 too.
  let secs := (unixSeconds % 86400).toNat
  let date := Date.ofDays days
  s!"{date.compact}T{pad 2 (secs / 3600)}{pad 2 (secs / 60 % 60)}{pad 2 (secs % 60)}Z"

/-! ## Parsing `interval` the way JavaScript's `Number()` does -/

/-- What `Number(s)` gives, as far as validation cares. -/
inductive JsNumber where
  /-- `NaN` or ±`Infinity`. -/
  | notFinite
  /-- A whole number. -/
  | int (value : Int)
  /-- A finite number with a fractional part. -/
  | fraction
  deriving Repr, BEq

private def isJsWhitespace (c : Char) : Bool :=
  c.isWhitespace || c == '\u00A0' || c == '\uFEFF' || c == '\u2028' || c == '\u2029'

private def parseRadix (radix : Nat) (s : String) : Option Nat :=
  if s.isEmpty then none
  else s.foldl (fun acc c => do
    let n ← acc
    let d ←
      if c.isDigit then some (c.toNat - '0'.toNat)
      else if 'a' ≤ c.toLower && c.toLower ≤ 'f' then some (c.toLower.toNat - 'a'.toNat + 10)
      else none
    if d < radix then some (n * radix + d) else none) (some 0)

/--
Decimal literals (`7`, `-7.0`, `.5`, `1e3`), hex/octal/binary (`0x10`), blank
(which is 0) and `Infinity`. Values are kept exact, so `1e3` is the whole number
1000 and `1.5` is a fraction; exponents past ±400 behave as JavaScript's
doubles do, overflowing to `Infinity` or underflowing to 0.
-/
def parseJsNumber (raw : String) : JsNumber := Id.run do
  let s := (raw.toList.dropWhile isJsWhitespace).reverse.dropWhile isJsWhitespace |>.reverse
  if s.isEmpty then return .int 0
  let str := String.ofList s
  -- Prefixed integers take no sign.
  for (pre, radix) in [("0x", 16), ("0X", 16), ("0o", 8), ("0O", 8), ("0b", 2), ("0B", 2)] do
    if str.startsWith pre then
      return match parseRadix radix (String.ofList (s.drop 2)) with
        | some n => .int n
        | none => .notFinite
  let (negative, rest) := match s with
    | '-' :: r => (true, r)
    | '+' :: r => (false, r)
    | r => (false, r)
  if String.ofList rest == "Infinity" then return .notFinite
  -- mantissa digits, optional fraction, optional exponent
  let intDigits := rest.takeWhile Char.isDigit
  let rest := rest.drop intDigits.length
  let (fracDigits, rest) := match rest with
    | '.' :: r => let f := r.takeWhile Char.isDigit; (f, r.drop f.length)
    | r => ([], r)
  if intDigits.isEmpty && fracDigits.isEmpty then return .notFinite
  let (exponent, rest) : Option Int × List Char := match rest with
    | e :: r =>
      if e == 'e' || e == 'E' then
        let (expNeg, r) := match r with
          | '-' :: r' => (true, r')
          | '+' :: r' => (false, r')
          | r' => (false, r')
        let ds := r.takeWhile Char.isDigit
        if ds.isEmpty then (none, r)
        else
          let v : Int := (String.ofList (ds.take 6)).toNat! -- longer is out of range anyway
          let v := if ds.length > 6 then 1000000 else v
          (some (if expNeg then -v else v), r.drop ds.length)
      else (some 0, e :: r)
    | [] => (some 0, [])
  let some exponent := exponent | return .notFinite
  if !rest.isEmpty then return .notFinite
  -- value = mantissa × 10^(exponent - fracDigits.length)
  let mantissa := (String.ofList (intDigits ++ fracDigits)).toNat!
  let exp := exponent - fracDigits.length
  if mantissa == 0 then return .int 0
  if exp > 400 then return .notFinite
  if exp < -400 then return .int 0
  let signed : Int := if negative then -(mantissa : Int) else mantissa
  if exp ≥ 0 then return .int (signed * 10 ^ exp.toNat)
  let divisor := 10 ^ (-exp).toNat
  if mantissa % divisor == 0 then return .int (signed / divisor) else return .fraction

/-! ## Query validation -/

structure Params where
  title : String
  startDate : Date
  interval : Nat
  deriving Repr

private def fieldNames : List String := ["title", "start_date", "interval"]

/--
Validates the query, given a lookup that returns a parameter's first value.
Returns the params, or one message that lists every problem.
-/
def parseParams (get : String → Option String) : Except String Params := do
  let missing := fieldNames.filter (fun f => (get f).isNone)
  unless missing.isEmpty do
    throw (", ".intercalate (missing.map (· ++ " is required")))
  let rawTitle := (get "title").getD ""
  let rawDate := (get "start_date").getD ""
  let rawInterval := (get "interval").getD ""

  let title := rawTitle.trimAscii.toString
  let titleErrors := if title.isEmpty then ["title can't be blank"] else []

  let date? := Date.parse? rawDate
  let yearInRange := match digitsValue? (String.ofList (rawDate.toList.take 4)) with
    | some y => minYear ≤ y && y ≤ maxYear
    | none => false
  let dateErrors :=
    (if date?.isNone then ["start_date must be a date like 2024-01-31"] else []) ++
    (if yearInRange then [] else [s!"start_date must be between {minYear} and {maxYear}"])

  let (interval?, intervalErrors) : Option Nat × List String :=
    match parseJsNumber rawInterval with
    | .notFinite => (none, ["interval must be a number"])
    | .fraction => (none, ["interval must be a whole number"])
    | .int n =>
      if n < 1 then (none, ["interval must be at least 1"])
      else if n > maxInterval then (none, [s!"interval must be at most {maxInterval}"])
      else (some n.toNat, [])

  match date?, interval?, titleErrors ++ dateErrors ++ intervalErrors with
  | some startDate, some interval, [] => return { title, startDate, interval }
  | _, _, errors => throw (", ".intercalate errors)

/-! ## iCalendar output -/

/-- Escapes a TEXT value (RFC 5545 §3.3.11). -/
def escapeText (value : String) : String :=
  let rec go : List Char → List Char
    | [] => []
    | '\\' :: r => '\\' :: '\\' :: go r
    | ';' :: r => '\\' :: ';' :: go r
    | ',' :: r => '\\' :: ',' :: go r
    | '\r' :: '\n' :: r => '\\' :: 'n' :: go r
    | '\n' :: r => '\\' :: 'n' :: go r
    | c :: r => c :: go r
  String.ofList (go value.toList)

/--
Folds a content line to 75 octets (RFC 5545 §3.1), continuing with a leading
space. Measured in UTF-8 bytes, never splitting a character.
-/
def foldLine (line : String) : String := Id.run do
  if line.utf8ByteSize ≤ 75 then return line
  let mut parts : Array String := #[]
  let mut current := ""
  let mut used := 0
  let mut budget := 75
  for c in line.toList do
    let size := c.utf8Size
    if used + size > budget then
      parts := parts.push current
      current := c.toString
      used := size
      budget := 74 -- The continuation's leading space takes one octet.
    else
      current := current.push c
      used := used + size
  parts := parts.push current
  return "\r\n ".intercalate parts.toList

/-- FNV-1a, so UIDs stay stable per title without putting the title itself in them. -/
def fnv1a (value : String) : String :=
  let h := value.toUTF8.foldl (fun (h : UInt32) b => (h ^^^ b.toUInt32) * 0x01000193) 0x811c9dc5
  let hex := String.ofList (Nat.toDigits 16 h.toNat)
  String.ofList (List.replicate (8 - hex.length) '0') ++ hex

def buildCalendar (p : Params) (nowUnixSeconds : Int) : String :=
  let dtstamp := formatTimestamp nowUnixSeconds
  let uidPrefix := s!"{p.startDate.iso}-{fnv1a p.title}"
  let event (factor : Nat) : List String :=
    let days := factor * p.interval
    let date := p.startDate.addDays days
    [ "BEGIN:VEVENT",
      s!"UID:{uidPrefix}-{days}@{domain}",
      s!"DTSTAMP:{dtstamp}",
      -- An all-day event: DTEND is exclusive, so it is the following day.
      s!"DTSTART;VALUE=DATE:{date.compact}",
      s!"DTEND;VALUE=DATE:{(date.addDays 1).compact}",
      s!"SUMMARY:{escapeText s!"{days} {if days == 1 then "day" else "days"} since {p.title}"}",
      "TRANSP:TRANSPARENT",
      "END:VEVENT" ]
  let lines :=
    [ "BEGIN:VCALENDAR", "VERSION:2.0", s!"PRODID:-//{domain}//Days since//EN",
      "CALSCALE:GREGORIAN", "METHOD:PUBLISH" ] ++
    ((List.range (intervalCount + 1)).flatMap event) ++
    [ "END:VCALENDAR" ]
  "\r\n".intercalate (lines.map foldLine) ++ "\r\n"

end DaysSince
