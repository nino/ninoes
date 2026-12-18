import DaysSince.Calendar

/-!
Checks that run while the library compiles: `lake build` fails if any `#guard`
is false. They mirror `app/utils/days-since-ical.test.ts`, which this replaces.
-/

namespace DaysSince.Tests
open DaysSince

/-- A query lookup that, like `URLSearchParams.get`, returns the first value. -/
def query (pairs : List (String × String)) (key : String) : Option String :=
  (pairs.find? (·.1 == key)).map (·.2)

def errorOf (pairs : List (String × String)) : String :=
  match parseParams (query pairs) with
  | .error e => e
  | .ok _ => "ok"

def isOk (pairs : List (String × String)) : Bool :=
  (parseParams (query pairs)).toOption.isSome

def q (title startDate interval : String) : List (String × String) :=
  [("title", title), ("start_date", startDate), ("interval", interval)]

-- 2026-09-26T09:00:00Z
def now : Int := 1790413200

def lines (s : String) : List String := s.splitOn "\r\n"

-- accepts a valid query
#guard match parseParams (query (q "Moving in" "2024-02-01" "7")) with
  | .ok p => p.title == "Moving in" && p.startDate == ⟨2024, 2, 1⟩ && p.interval == 7
  | .error _ => false
#guard (match parseParams (query (q "  padded  " "2024-02-01" "7")) with
  | .ok p => p.title | .error e => e) == "padded"

-- reports every missing param
#guard errorOf [] == "title is required, start_date is required, interval is required"
#guard errorOf [("title", "x")] == "start_date is required, interval is required"

-- rejects bad values
#guard errorOf (q " " "2024-02-30" "0") ==
  "title can't be blank, start_date must be a date like 2024-01-31, interval must be at least 1"
#guard errorOf (q "x" "2024-02-01" "1.5") == "interval must be a whole number"
#guard errorOf (q "x" "2024-02-01" "-1.5") == "interval must be a whole number"
#guard errorOf (q "x" "2024-02-01" "abc") == "interval must be a number"
#guard errorOf (q "x" "2024-02-01" "Infinity") == "interval must be a number"
#guard errorOf (q "x" "2024-02-01" "") == "interval must be at least 1"
#guard errorOf (q "x" "2024-02-01" "-0") == "interval must be at least 1"
#guard errorOf (q "x" "2100-02-29" "1") == "start_date must be a date like 2024-01-31"
#guard errorOf (q "x" "0001-02-30" "-1.5") ==
  "start_date must be a date like 2024-01-31, start_date must be between 1000 and 2999, interval must be a whole number"
#guard errorOf (q "x" "2024-1-01" "7") == "start_date must be a date like 2024-01-31"

-- `Number()` accepts these, so the TypeScript version did too
#guard isOk (q "x" "2024-02-01" " 7 ")
#guard isOk (q "x" "2024-02-01" "7.0")
#guard isOk (q "x" "2024-02-01" "1e3")
#guard isOk (q "x" "2024-02-01" "0x10")
#guard isOk (q "x" "2000-02-29" "1")

-- rejects values that would produce dates outside four-digit years
#guard errorOf (q "x" "2024-02-01" "1e9") == "interval must be at most 3650"
#guard errorOf (q "x" "2024-02-01" "1e999") == "interval must be a number"
#guard errorOf (q "x" "0001-01-01" "1") == "start_date must be between 1000 and 2999"
#guard isOk (q "x" "2999-12-31" "3650")

-- date arithmetic
#guard (Date.mk 1970 1 1).toDays == 0
#guard (Date.mk 2024 2 1).addDays 28 == ⟨2024, 2, 29⟩
#guard (Date.mk 2024 12 31).addDays 1 == ⟨2025, 1, 1⟩
#guard (Date.mk 2999 12 31).addDays (100 * 3650) == ⟨3999, 5, 3⟩
#guard (List.range 1000).all fun i =>
  let d := Date.ofDays (i * 397 - 200000); Date.ofDays d.toDays == d
#guard formatTimestamp now == "20260926T090000Z"

def sample := buildCalendar ⟨"Moving in", ⟨2024, 2, 1⟩, 7⟩ now

-- builds 101 all-day events, one per interval
#guard (lines sample).head? == some "BEGIN:VCALENDAR"
#guard sample.endsWith "END:VCALENDAR\r\n"
#guard ((lines sample).filter (· == "BEGIN:VEVENT")).length == 101
#guard ((lines sample).filter (·.startsWith "SUMMARY:")).take 2 ==
  ["SUMMARY:0 days since Moving in", "SUMMARY:7 days since Moving in"]
#guard ((lines sample).filter (·.startsWith "SUMMARY:"))[100]? ==
  some "SUMMARY:700 days since Moving in"
-- 2024 is a leap year: 28 days after 1 Feb is 29 Feb.
#guard (lines sample).contains "DTSTART;VALUE=DATE:20240229"
#guard (lines sample).contains "DTEND;VALUE=DATE:20240301"

-- uses the singular for one day, and escapes the title
#guard let ics := buildCalendar ⟨"a, b; c", ⟨2024, 12, 31⟩, 1⟩ now
  (ics.splitOn "SUMMARY:1 day since a\\, b\\; c\r\n").length == 2 &&
  (ics.splitOn "DTSTART;VALUE=DATE:20250101\r\n").length == 2

-- UIDs are unique within a feed and stable across builds
def uids (ics : String) : List String := (lines ics).filter (·.startsWith "UID:")
#guard (uids sample).eraseDups.length == 101
#guard uids sample == uids (buildCalendar ⟨"Moving in", ⟨2024, 2, 1⟩, 7⟩ 0)
#guard (uids sample).head? != (uids (buildCalendar ⟨"Other", ⟨2024, 2, 1⟩, 7⟩ now)).head?
#guard fnv1a "" == "811c9dc5"
#guard fnv1a "a" == "e40c292c"

-- folds long lines at 75 bytes without splitting characters
#guard foldLine (String.ofList (List.replicate 80 'a')) ==
  String.ofList (List.replicate 75 'a') ++ "\r\n " ++ "aaaaa"
#guard ((foldLine (String.ofList (List.replicate 80 'é'))).splitOn "\r\n ").all
  (·.utf8ByteSize ≤ 75)

end DaysSince.Tests
