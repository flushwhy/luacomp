(* Unit tests for the target/cc helpers. Runs under "dune runtest". *)

let failures = ref 0

let check label actual expected =
  if actual <> expected then begin
    incr failures;
    Printf.eprintf "FAIL %s: %s <> %s\n" label actual expected
  end

let opt = function Some x -> "Some " ^ x | None -> "None"
let bool = string_of_bool

let () =
  check "zig msvc triple" (opt (Targets.zig_target "x86_64-pc-windows-msvc")) (opt (Some "x86_64-windows-gnu"));
  check "zig linux gnu" (opt (Targets.zig_target "x86_64-unknown-linux-gnu")) (opt (Some "x86_64-linux-gnu"));
  check "zig linux musl" (opt (Targets.zig_target "x86_64-unknown-linux-musl")) (opt (Some "x86_64-linux-musl"));
  check "zig aarch64 gnu" (opt (Targets.zig_target "aarch64-unknown-linux-gnu")) (opt (Some "aarch64-linux-gnu"));
  check "zig aarch64 musl" (opt (Targets.zig_target "aarch64-unknown-linux-musl")) (opt (Some "aarch64-linux-musl"));
  check "zig triple passthrough" (opt (Targets.zig_target "x86_64-windows-gnu")) (opt (Some "x86_64-windows-gnu"));
  check "zig darwin host" (opt (Targets.zig_target "x86_64-apple-darwin23.4.0")) (opt (Some "x86_64-macos"));
  check "zig unmappable" (opt (Targets.zig_target "x86_64-unknown-freebsd")) (opt None);
  check "zig empty" (opt (Targets.zig_target "")) (opt None);
  check "cross mac to windows" (bool (Targets.is_cross ~host:"aarch64-apple-darwin23.4.0" ~target:"x86_64-windows-gnu")) "true";
  check "cross mac to linux" (bool (Targets.is_cross ~host:"x86_64-apple-darwin23.4.0" ~target:"x86_64-unknown-linux-gnu")) "true";
  check "same triple native" (bool (Targets.is_cross ~host:"x86_64-pc-windows-msvc" ~target:"x86_64-pc-windows-msvc")) "false";
  check "arch-only cross" (bool (Targets.is_cross ~host:"x86_64-unknown-linux-gnu" ~target:"aarch64-unknown-linux-gnu")) "true";
  check "empty host not cross" (bool (Targets.is_cross ~host:"" ~target:"x86_64-windows-gnu")) "false";
  check "exe suffix linux" (Targets.exe_suffix "x86_64-unknown-linux-gnu") "";
  check "exe suffix windows" (Targets.exe_suffix "x86_64-windows-gnu") ".exe";
  check "exe suffix mingw triple" (Targets.exe_suffix "x86_64-w64-mingw32") ".exe";
  check "exe suffix empty" (Targets.exe_suffix "") "";
  check "cache tag native" (Targets.cc_cache_tag [ "clang" ] None) "clang";
  check "cache tag isolation"
    (if Targets.cc_cache_tag [ "clang" ] None = Targets.cc_cache_tag [ "zig"; "cc" ] (Some "x86_64-windows-gnu")
     then "equal" else "different")
    "different";
  if !failures > 0 then exit 1;
  print_endline "targets ok"
