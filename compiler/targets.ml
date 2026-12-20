(* Target triple helpers and the zig cc cross-compilation mapping. Pure
   string logic, unit-tested by targets_test.ml (dune runtest). *)

let split triple = String.split_on_char '-' triple |> List.filter (( <> ) "")

let starts prefix field =
  String.length field >= String.length prefix && String.sub field 0 (String.length prefix) = prefix

let arch_of triple = match split triple with arch :: _ -> arch | [] -> ""

let os_of triple =
  let fields = split triple in
  let has field = List.mem field fields in
  if has "windows" || has "mingw32" || has "mingw64" then "windows"
  else if has "linux" then "linux"
  else if has "darwin" || List.exists (starts "darwin") fields || List.exists (starts "macos") fields then "macos"
  else "?"

let is_cross ~host ~target =
  host <> "" && target <> "" && (os_of host <> os_of target || arch_of host <> arch_of target)

(* ".exe" for any Windows target, native or cross. *)
let exe_suffix target = if os_of target = "windows" then ".exe" else ""

(* LLVM-style or zig-style triple -> zig target triple. None = not mapped.
   shortcut: every Windows target maps to *-windows-gnu because zig bundles
   the mingw headers and libs; the msvc target would need the MSVC SDK.
   Upgrade path: pass "-windows-msvc" through when env=msvc and an SDK is
   detectable. *)
let zig_target triple =
  let fields = split triple in
  let has field = List.mem field fields in
  let libc =
    if List.exists (starts "musl") fields then "musl" else "gnu"
  in
  let arch = arch_of triple in
  if arch = "" then None
  else if has "windows" || has "mingw32" || has "mingw64" then Some (arch ^ "-windows-gnu")
  else if has "linux" then Some (arch ^ "-linux-" ^ libc)
  else if has "darwin" || List.exists (starts "darwin") fields || List.exists (starts "macos") fields
  then Some (arch ^ "-macos")
  else None

(* Cache-key tag for the compiler driver and target, so cross objects never
   collide with native cache entries. *)
let cc_cache_tag cc zig_target =
  String.concat " " cc
  ^ (match zig_target with Some z -> " zig:" ^ z | None -> "")

type cc = { words : string list; zig : bool; note : string option }

(* CLI --cc overrides LUACOMP_CC; "auto" is the default. *)
let resolve_requested ~cli ~env =
  let normalize = function
    | Some value when String.trim value <> "" -> String.lowercase_ascii (String.trim value)
    | _ -> "auto"
  in
  match cli with Some choice -> normalize (Some choice) | None -> normalize env

(* auto keeps clang and only falls back to zig - the bundled toolchain/zig
   directory next to the luacomp binary first, then zig on PATH - when clang
   is missing. "clang" and "zig" are explicit requests and error when the
   driver is unusable. *)
let select_cc ~requested ~clang_found ~zig_on_path ~bundled_zig ~clang_words =
  match requested with
  | "clang" ->
    if clang_found then Ok { words = clang_words; zig = false; note = None }
    else Error "--cc clang was requested but clang is not working. Install LLVM (see README)."
  | "zig" ->
    if zig_on_path then Ok { words = [ "zig"; "cc" ]; zig = true; note = None }
    else Error "--cc zig was requested but zig is not on PATH (or set --cc auto). See README."
  | "auto" ->
    if clang_found then Ok { words = clang_words; zig = false; note = None }
    else
      (match bundled_zig with
       | Some path ->
         Ok { words = [ path; "cc" ]; zig = true; note = Some "clang not found; using the bundled zig toolchain" }
       | None when zig_on_path ->
         Ok { words = [ "zig"; "cc" ]; zig = true; note = Some "clang not found; using zig from PATH" }
       | None -> Error "no working C compiler. Install LLVM (clang) or zig, or set --cc explicitly.")
  | other -> Error ("unknown --cc value: " ^ other ^ " (expected auto, clang, or zig)")
