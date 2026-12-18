import Std.Http
import DaysSince

/-!
A small HTTP server for the “days since” feed, using Lean's own `Std.Http`.

It listens on 127.0.0.1 only: the React Router server is its one client, on the
same machine, and does the public-facing work (TLS, caching headers, the CSRF
origin check). Port from `DAYS_SINCE_PORT`, default 3001.

- `GET /calendar?title=…&start_date=YYYY-MM-DD&interval=N` → `text/calendar`,
  or 400 with `{"errors": "…"}`.
- `GET /health` → `ok`.
-/

open Std Async Http Server

/-- A JSON string literal. The messages are plain ASCII, but escape properly anyway. -/
def jsonString (s : String) : String :=
  let body := s.foldl (init := "") fun acc c =>
    match c with
    | '"' => acc ++ "\\\""
    | '\\' => acc ++ "\\\\"
    | '\n' => acc ++ "\\n"
    | c => if c.toNat < 0x20 then acc ++ s!"\\u{String.ofList ((Nat.toDigits 16 c.toNat).leftpad 4 '0')}" else acc.push c
  "\"" ++ body ++ "\""

def calendar (req : Request Body.Stream) : ContextAsync (Response Body.Any) := do
  let query := req.line.uri.query
  match DaysSince.parseParams query.get with
  | .error message =>
    Response.badRequest |>.json s!"\{\"errors\":{jsonString message}}"
  | .ok params =>
    let now ← Std.Time.Timestamp.now
    let ics := DaysSince.buildCalendar params now.toSecondsSinceUnixEpoch.val
    Response.ok
      |>.header! "Content-Type" "text/calendar; charset=utf-8"
      |>.text ics

structure App

instance : Handler App where
  onRequest _ req := do
    match req.line.uri.path.toDecodedSegments.toList with
    | ["calendar"] => calendar req
    | ["health"] => Response.ok |>.text "ok"
    | _ => Response.notFound |>.text "Not found"
  onFailure _ err := do
    IO.eprintln s!"days-since: {err}"

def main : IO Unit := do
  let port := ((← IO.getEnv "DAYS_SINCE_PORT").bind String.toNat?).getD 3001
  Async.block do
    let addr : Net.SocketAddress := .v4 ⟨.ofParts 127 0 0 1, port.toUInt16⟩
    let server ← Server.serve addr App.mk
    IO.println s!"days-since: listening on http://127.0.0.1:{port}"
    server.waitShutdown
