/-
SPDX-FileCopyrightText: Copyright (C) 2026 David Stainton
SPDX-License-Identifier: AGPL-3.0-only
-/

import CrosstermFfi

open CrosstermFfi

/-- In the order of `samples` in `rust/src/lib.rs`. -/
def expected : List Event :=
  [.key (.char 'a'), .key (.char 'Z') { shift := true }, .key (.char 'c') { ctrl := true },
   .key (.char 'x') { shift := true, ctrl := true, alt := true }, .key (.char 'é'),
   .key (.char '🦀')] ++
  RawEvent.specialKeys.toList.map (.key ·) ++
  [.key (.f 1), .key (.f 12), .resize 80 24, .paste "hello\nworld",
   .mouse { kind := .down .left, column := 3, row := 4 },
   .mouse { kind := .up .right, column := 0, row := 0, modifiers := { ctrl := true } },
   .mouse { kind := .drag .middle, column := 79, row := 23 },
   .mouse { kind := .moved, column := 1, row := 2 },
   .mouse { kind := .scrollDown, column := 5, row := 6 },
   .mouse { kind := .scrollUp, column := 5, row := 6, modifiers := { shift := true } },
   .mouse { kind := .scrollLeft, column := 0, row := 1 },
   .mouse { kind := .scrollRight, column := 1, row := 0 },
   .focus true, .focus false]

def check (name : String) (ok : Bool) : StateT Nat IO Unit := do
  IO.println s!"{if ok then "ok  " else "FAIL"} {name}"
  unless ok do modify (· + 1)

/-- The bytes a string of hex digits spells. -/
def hexBytes (s : String) : List UInt8 :=
  let digit (c : Char) : Nat := if c.isDigit then c.toNat - 48 else c.toNat - 87
  let rec go : List Char → List UInt8
    | a :: b :: rest => (digit a * 16 + digit b).toUInt8 :: go rest
    | _ => []
  go s.toList

def raw (kind code : UInt32) : RawEvent :=
  { kind, code, modifiers := 0, width := 0, height := 0, text := "" }

def tests : StateT Nat IO Unit := do
  let raws ← sampleEvents
  check "as many samples as expected" (raws.size == expected.length)
  for (r, e) in raws.toList.zip expected do
    check s!"decode {repr e}" (r.decode == some e)
  check "unknown kind" (raw 9 0).decode.isNone
  check "surrogate code" (raw 0 0xD800).decode.isNone
  check "past the special keys" (raw 0 (RawEvent.special + 15)).decode.isNone
  check "unknown mouse kind" (raw 3 8).decode.isNone
  check "unknown mouse button" (raw 3 ((3 : UInt32) <<< 8)).decode.isNone
  -- FIPS 180-2 appendix B.1.
  check "sha256 abc" ((sha256 "abc".toUTF8).toList == hexBytes
    "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
  check "sha256 empty" ((sha256 ByteArray.empty).toList == hexBytes
    "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855")
  let name := "CROSSTERM_LEAN_FFI_TAKE_ENV_TEST"
  check "takeEnv absent" ((← takeEnv name).isNone)
  -- Lean cannot set a variable in its own environment: a child gets one, and reports.
  let child ← IO.Process.output
    { cmd := (← IO.appPath).toString, args := #["take-env", name], env := #[(name, some "v")] }
  check "takeEnv takes and removes" (child.stdout == "some v\nnone\n")
  -- Without a terminal there is no size to check, only that the call returns.
  match ← size.toBaseIO with
  | .ok (w, h) => check s!"size {w}x{h}" true
  | .error e => IO.println s!"skip size: {e}"

/-- Print the input events that arrive in raw mode until `q`, or until none came for 3 s. -/
def echoEvents : IO Unit := do
  enableRawMode
  try
    repeat
      match ← poll 3000 with
      | none => break
      | some e =>
        IO.print s!"{repr e}\r\n"
        if e == .key (.char 'q') then break
  finally
    disableRawMode

def main (args : List String) : IO UInt32 := do
  if args == ["echo"] then echoEvents; return 0
  if let ["take-env", name] := args then
    IO.println (match ← takeEnv name with | some v => s!"some {v}" | none => "none")
    IO.println (match ← takeEnv name with | some v => s!"some {v}" | none => "none")
    return 0
  let (_, failed) ← tests.run 0
  IO.println s!"{failed} failed"
  return if failed == 0 then 0 else 1
