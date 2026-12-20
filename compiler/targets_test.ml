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

  (* --cc / LUACOMP_CC precedence: CLI wins over env; default auto. *)
  check "requested cli overrides env" (Targets.resolve_requested ~cli:(Some "zig") ~env:(Some "clang")) "zig";
  check "requested env used without cli" (Targets.resolve_requested ~cli:None ~env:(Some "Zig ")) "zig";
  check "requested default auto" (Targets.resolve_requested ~cli:None ~env:None) "auto";
  check "requested empty env is auto" (Targets.resolve_requested ~cli:None ~env:(Some "  ")) "auto";

  let sel ~requested ~clang_found ~zig_on_path ~bundled =
    match Targets.select_cc ~requested ~clang_found ~zig_on_path ~bundled_zig:bundled ~clang_words:[ "clang" ] with
    | Ok { words; zig; _ } -> "ok " ^ String.concat " " words ^ " " ^ string_of_bool zig
    | Error message -> "error " ^ message
  in
  check "auto keeps clang" (sel ~requested:"auto" ~clang_found:true ~zig_on_path:true ~bundled:None) "ok clang false";
  check "auto prefers clang over bundled zig"
    (sel ~requested:"auto" ~clang_found:true ~zig_on_path:true ~bundled:(Some "b/zig"))
    "ok clang false";
  check "auto falls back to bundled zig"
    (sel ~requested:"auto" ~clang_found:false ~zig_on_path:false ~bundled:(Some "tool/zig/zig"))
    "ok tool/zig/zig cc true";
  check "auto falls back to zig on PATH"
    (sel ~requested:"auto" ~clang_found:false ~zig_on_path:true ~bundled:None)
    "ok zig cc true";
  check "auto errors with no compiler"
    (sel ~requested:"auto" ~clang_found:false ~zig_on_path:false ~bundled:None)
    "error no working C compiler. Install LLVM (clang) or zig, or set --cc explicitly.";
  check "explicit clang found" (sel ~requested:"clang" ~clang_found:true ~zig_on_path:false ~bundled:None) "ok clang false";
  check "explicit clang missing errors"
    (sel ~requested:"clang" ~clang_found:false ~zig_on_path:true ~bundled:None)
    "error --cc clang was requested but clang is not working. Install LLVM (see README).";
  check "explicit zig found" (sel ~requested:"zig" ~clang_found:false ~zig_on_path:true ~bundled:None) "ok zig cc true";
  check "explicit zig missing errors"
    (sel ~requested:"zig" ~clang_found:true ~zig_on_path:false ~bundled:None)
    "error --cc zig was requested but zig is not on PATH (or set --cc auto). See README.";
  check "invalid --cc value errors"
    (sel ~requested:"tcc" ~clang_found:true ~zig_on_path:true ~bundled:None)
    "error unknown --cc value: tcc (expected auto, clang, or zig)";
  check "bundled zig wins over PATH zig"
    (sel ~requested:"auto" ~clang_found:false ~zig_on_path:true ~bundled:(Some "b/zig"))
    "ok b/zig cc true";

  if !failures > 0 then exit 1;
  print_endline "targets ok"

[executed on device: mac.local (effa804b-2506-43be-be11-e66a5653a621)]