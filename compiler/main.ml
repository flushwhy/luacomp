open Frontend

let version = "0.9"
let no_infer = ref false
let total_lines = ref 0

let usage =
  "luacomp - Lua to native compiler (OCaml + LLVM)\n\n\
   usage:\n\
  \  luacomp build <main.lua> [-o out] [-O0|-O1|-O2|-O3] [--lua 5.1|5.4] [--love|--no-love] [--runtime auto|core|love]\n\
  \                           [--gui] [--target triple] [--cc auto|clang|zig]\n\
  \                           [--field-probe profile|on|off] [--keep-ir] [--no-infer]\n\
  \                           [--plugin file]... [--plain] [--verbose]\n\
  \  luacomp emit-ir <main.lua> [--lua 5.1|5.4] [--field-probe profile|on|off]\n\
  \  luacomp plugin-stubs [--plugin file.c]... [-o dir]\n\
  \                        write LuaLS stub files for C plugins\n\
  \  luacomp doctor        check the toolchain and show the cache\n\
  \  luacomp clean-cache   delete cached runtime objects\n\n\
  \  Native plugins: --plugin accepts a .c file (compiled with lr.h available,\n\
  \  register a module with LR_PLUGIN) or a .o/.a/.lib/.dll/.so library to link.\n\n\
  \  Environment: CC=clang  LUACOMP_CC=auto|clang|zig\n\
  \               LUACOMP_SANITIZE=address,undefined\n\
  \               LUACOMP_ASAN=1 / LUACOMP_UBSAN=1 are short forms\n\
  \               LUACOMP_PROFILE=path / LUACOMP_ADVISOR=auto|conservative|rank|strict\n\
  \               LUACOMP_ADVISOR_MODEL=path (rank/strict JSON artifact)\n\
  \               LUACOMP_FIELD_PROBE=profile|on|off\n"

let read_file path = In_channel.with_open_bin path In_channel.input_all

let source_line path line =
  try
    let ic = open_in_bin path in
    Fun.protect ~finally:(fun () -> close_in_noerr ic) (fun () ->
        let rec go n =
          match input_line ic with
          | s -> if n = line then Some s else go (n + 1)
          | exception End_of_file -> None
        in
        go 1)
  with _ -> None

(* Guard: mask the line to the low 20 bits before passing it to LLVM diagnostics. *)
let die_at path line message =
  Ui.abort ();
  let line = line land 0xFFFFF in
  Printf.eprintf "luacomp: %s:%d: %s\n" path line message;
  (match source_line path line with
   | Some s -> Printf.eprintf "  %s\n" (String.trim (String.map (fun c -> if c = '\r' then ' ' else c) s))
   | None -> ());
  exit 1

let die msg = Ui.abort (); prerr_endline ("luacomp: " ^ msg); exit 1

(* ---------- loading and compiling Lua ---------- *)

let starts_with prefix value =
  String.length value >= String.length prefix
  && String.sub value 0 (String.length prefix) = prefix

let module_candidates dir name =
  let rel = String.concat Filename.dir_sep (String.split_on_char '.' name) in
  [ Filename.concat dir (rel ^ ".lua"); Filename.concat (Filename.concat dir rel) "init.lua" ]

(* A lexical hint lets auto mode select Lua 5.1 before parsing LÖVE modules.
   The final pack decision is still made from resolved AST globals below. *)
let love_syntax_hint path =
  let seen = Hashtbl.create 8 in
  let rec visit file =
    let canonical = try Unix.realpath file with _ -> file in
    if Hashtbl.mem seen canonical then false
    else begin
      Hashtbl.add seen canonical ();
      let source = try read_file file with _ -> "" in
      let tokens =
        try Lexer.tokenize source |> Array.to_list |> List.map (fun token -> token.Lexer.tok)
        with Lexer.Error _ -> []
      in
      let rec has_love_reference = function
        | Lexer.Kw "local" :: Lexer.Kw "function" :: Lexer.Name _ :: rest ->
          has_love_reference rest
        | Lexer.Kw "local" :: rest ->
          let rec skip_declaration = function
            | Lexer.Sym "=" :: rest -> has_love_reference rest
            | [] -> false
            | _ :: rest -> skip_declaration rest
          in
          skip_declaration rest
        | Lexer.Sym ("." | ":") :: Lexer.Name "love" :: rest -> has_love_reference rest
        | Lexer.Name "love" :: rest -> true
        | _ :: rest -> has_love_reference rest
        | [] -> false
      in
      let uses_love = has_love_reference tokens in
      let requires =
        let rec collect = function
          | Lexer.Name "require" :: Lexer.Sym "(" :: Lexer.Str name :: rest -> name :: collect rest
          | Lexer.Name "require" :: Lexer.Str name :: rest -> name :: collect rest
          | _ :: rest -> collect rest
          | [] -> []
        in
        collect tokens
      in
      let dir = Filename.dirname path in
      uses_love
      || List.exists
           (fun name ->
              name = "love" || starts_with "love." name
              || match List.find_opt Sys.file_exists (module_candidates dir name) with
                 | Some module_file -> visit module_file
                 | None -> false)
           requires
    end
  in
  visit path

let load_program ?(detect_love = true) ~love path =
  let ids = ref 0 and fids = ref 0 in
  let names = ref [] and source_texts = ref [] in
  let parse_src ?display fid file src =
    let name = match display with Some d -> d | None -> file in
    let file_id = List.length !names in
    names := !names @ [ name ];
    source_texts := src :: !source_texts;
    total_lines := !total_lines + List.length (String.split_on_char '\n' src);
    try
      let chunk, next_id, next_fid =
        Parser.parse ~fid ~next_id:!ids ~next_fid:!fids (Lexer.tokenize ~file_id src)
      in
      ids := next_id;
      fids := next_fid;
      chunk
    with Lexer.Error (message, line) | Parser.Error (message, line) -> die_at file line message
  in
  let dir = Filename.dirname path in
  let relative file =
    let prefix_length = String.length dir + 1 in
    let relative_path =
      if dir <> "." && String.length file > prefix_length
         && String.sub file 0 prefix_length = dir ^ Filename.dir_sep
      then String.sub file prefix_length (String.length file - prefix_length)
      else file
    in
    let relative_path =
      if String.length relative_path > 2 && String.sub relative_path 0 2 = "./"
      then String.sub relative_path 2 (String.length relative_path - 2)
      else relative_path
    in
    String.concat "/" (String.split_on_char '\\' relative_path)
  in
  let parse_file fid file =
    let src = try read_file file with Sys_error e -> die e in
    let display = if fid = 0 then Filename.basename file else relative file in
    parse_src ~display fid file src
  in
  let main = parse_file 0 path in
  let seen = Hashtbl.create 8 and mods = ref [] in
  let rec visit chunk =
    List.iter
      (fun name ->
         if not (Hashtbl.mem seen name) then begin
           Hashtbl.add seen name ();
           match List.find_opt Sys.file_exists (module_candidates dir name) with
           | None -> ()
           | Some file ->
             incr fids;
             let module_chunk = parse_file !fids file in
             mods := (name, module_chunk) :: !mods;
             visit module_chunk
         end)
      (Walk.requires chunk)
  in
  visit main;
  if love then begin
    incr fids;
    mods := ("__love_prelude", parse_src !fids "love_prelude.lua" Love_runtime_src.prelude) :: !mods;
    let conf = Filename.concat dir "conf.lua" in
    if Sys.file_exists conf && not (Hashtbl.mem seen "conf") then begin
      incr fids;
      mods := ("conf", parse_file !fids conf) :: !mods
    end
  end;
  let sources = List.rev !source_texts in
  let chunks = main :: List.map snd !mods in
  let starts_with prefix value =
    String.length value >= String.length prefix
    && String.sub value 0 (String.length prefix) = prefix
  in
  let uses_love =
    if not detect_love then false
    else begin
      (try ignore (Resolve.run chunks) with Resolve.Error _ -> ());
      List.exists
        (fun chunk ->
           List.mem "love" (Walk.globals chunk)
           || List.exists (fun name -> name = "love" || starts_with "love." name) (Walk.requires chunk))
        chunks
    end
  in
  let source_digest =
    Digest.to_hex
      (Digest.string
         (String.concat "\000"
            (version :: string_of_bool !Lexer.lua51 :: string_of_bool love :: sources)))
  in
  (main, List.rev !mods, Array.of_list !names, source_digest, uses_love)

let analysis_summary (info : Infer.info) =
  let typed =
    Hashtbl.fold (fun _ ty count -> if Infer.is_num_ty ty then count + 1 else count)
      info.Infer.tys 0
  in
  let fns =
    Hashtbl.fold
      (fun fid _ count -> if Infer.sig_of_fid info fid <> None then count + 1 else count)
      info.Infer.by_fid 0
  in
  Printf.sprintf "%d numeric locals, %d numeric functions" typed fns

let compile_to_ir ~love ~field_probe path =
  Ui.begin_ "parse" path;
  total_lines := 0;
  let main, mods, files, source_digest, _uses_love = load_program ~love path in
  Ui.finish ~detail:(Printf.sprintf "%d files, %d lines" (Array.length files) !total_lines) ();
  let advisor = Build.advisor_mode () in
  let requested_profile = Build.profile_requested () in
  let profile_path =
    if advisor = "off" then Option.value requested_profile ~default:"" else ""
  in
  let conservative = advisor = "conservative" in
  let skip_probe_lines = Hashtbl.create 16 in
  let profile_mode = List.mem advisor [ "auto"; "rank"; "strict" ] in
  if profile_mode then
    (match requested_profile with
     | None ->
       if advisor = "auto" then prerr_endline "luacomp: advisor profile not set; using current fast paths"
       else prerr_endline "luacomp: advisor profile not set; using deterministic heuristic"
     | Some profile_file ->
       (match Backend.Profile.read profile_file with
        | Error message ->
          prerr_endline ("luacomp: ignoring profile: " ^ message)
        | Ok profile when profile.Backend.Profile.digest <> source_digest ->
          prerr_endline "luacomp: ignoring stale profile: source digest changed"
        | Ok profile ->
          let deterministic = Backend.Profile.skip_lines profile in
          let selected =
            if advisor = "auto" then deterministic
            else
              let features = [ "hits"; "falls"; "candidate_keep"; "candidate_skip" ] in
              let model_path = Sys.getenv_opt "LUACOMP_ADVISOR_MODEL" in
              let model =
                match model_path with
                | None ->
                  prerr_endline "luacomp: advisor artifact not configured; using deterministic heuristic";
                  None
                | Some path -> Advisor_artifact.load_for_compilation ~task:"guard_outcome" ~feature_names:features path
              in
              match model with
              | None -> deterministic
              | Some model ->
                let chosen = Hashtbl.create 32 in
                let warned_confidence = ref false in
                List.iter (fun (id, entry) ->
                  let base = [| float_of_int entry.Backend.Profile.hits; float_of_int entry.falls |] in
                  let keep = { Advisor_artifact.label = "keep"; features = Array.append base [| 1.; 0. |] } in
                  let legal =
                    if Backend.Profile.should_skip_entry entry then
                      [ keep; { Advisor_artifact.label = "skip"; features = Array.append base [| 0.; 1. |] } ]
                    else [ keep ]
                  in
                  let fallback = Hashtbl.mem deterministic id in
                  match Advisor_artifact.score_candidates model legal with
                  | result :: _ when result.Advisor_artifact.confidence >= model.Advisor_artifact.min_confidence ->
                    if result.Advisor_artifact.label = "skip" then Hashtbl.replace chosen id ()
                  | _ ->
                    if not !warned_confidence then begin
                      prerr_endline "luacomp: advisor confidence below min_confidence; using deterministic heuristic";
                      warned_confidence := true
                    end;
                    if fallback then Hashtbl.replace chosen id ())
                  (Backend.Profile.all_entries profile);
                chosen
          in
          Hashtbl.iter (fun id () -> Hashtbl.replace skip_probe_lines id ()) selected));
  try
    Ui.begin_ "analyze" "resolving names, inferring types";
    let chunks = main :: List.map snd mods in
    let info = Resolve.run chunks in
    let infer = Infer.run chunks info ~lua51:!Lexer.lua51 ~enabled:(not !no_infer) ~ignore_escape:false in
    let typed_infer =
      if !no_infer then infer
      else Infer.run chunks info ~lua51:!Lexer.lua51 ~enabled:true ~ignore_escape:true
    in
    Ui.finish ~detail:(analysis_summary infer) ();
    Ui.begin_ "emit IR" "writing LLVM IR";
    let ir =
      Backend.Codegen.compile main mods info infer typed_infer ~love ~files
        ~profile_path ~source_digest ~advisor_conservative:conservative
        ~field_probe ~skip_probe_lines
    in
    let advice =
      if conservative then "conservative advisor"
      else if Hashtbl.length skip_probe_lines > 0
      then Printf.sprintf "%d advisor decisions" (Hashtbl.length skip_probe_lines)
      else "default fast paths"
    in
    Ui.finish ~detail:(Printf.sprintf "%s of LLVM IR, field_probe=%s, %s" (Ui.fmt_size (String.length ir)) field_probe advice) ();
    ir
  with
  | Resolve.Error (message, line) -> die_at path line message
  | Failure m -> die (path ^ ": " ^ m)

(* ---------- commands ---------- *)

let contains text needle =
  let text_length = String.length text and needle_length = String.length needle in
  let rec matches_at offset =
    offset + needle_length <= text_length
    && (String.sub text offset needle_length = needle || matches_at (offset + 1))
  in
  matches_at 0

let is_32bit triple =
  match String.index_opt triple '-' with
  | Some separator_index ->
    List.mem (String.sub triple 0 separator_index) [ "i686"; "i586"; "i386"; "x86" ]
  | None -> false

let to_64bit triple =
  let separator_index = String.index triple '-' in
  "x86_64"
  ^ String.sub triple separator_index (String.length triple - separator_index)

let cc_words () =
  match Sys.getenv_opt "CC" with
  | Some c when String.trim c <> "" -> List.filter (( <> ) "") (String.split_on_char ' ' c)
  | _ -> [ "clang" ]

let resolve_target cc requested =
  match requested with
  | Some t -> t
  | None when Sys.win32 ->
    let host = Build.capture cc [ "-dumpmachine" ] in
    if host = "" || not (String.contains host '-') then
      die "clang not found. Install LLVM (see README), then open a new terminal.";
    if is_32bit host then to_64bit host else host
  | None -> ""

let build args =
  let file = ref None and out = ref None and opt = ref "-O2" and keep = ref false
  and target = ref None and love_flag = ref None and runtime_flag = ref None
  and lua_set = ref false and gui = ref false
  and plain = ref false and verbose = ref false and plugins = ref [] and cc_choice = ref None
  and field_probe = ref (Build.field_probe_mode ()) in
  let rec parse = function
    | "-o" :: output_path :: rest -> out := Some output_path; parse rest
    | "--target" :: target_value :: rest -> target := Some target_value; parse rest
    | "--cc" :: choice :: rest -> cc_choice := Some choice; parse rest
    | "--field-probe" :: mode :: rest -> field_probe := Build.normalize_field_probe mode; parse rest
    | "--lua" :: dialect :: rest -> Lexer.lua51 := (dialect = "5.1"); lua_set := true; parse rest
    | "--love" :: rest -> love_flag := Some true; parse rest
    | "--no-love" :: rest -> love_flag := Some false; parse rest
    | "--runtime" :: pack :: rest when List.mem pack [ "auto"; "core"; "love" ] -> runtime_flag := Some pack; parse rest
    | "--runtime" :: _ -> prerr_endline "luacomp: --runtime expects auto, core, or love"; exit 2
    | "--gui" :: rest -> gui := true; parse rest
    | "--no-infer" :: rest -> no_infer := true; parse rest
    | "--plugin" :: plugin_path :: rest -> plugins := !plugins @ [ plugin_path ]; parse rest
    | "--plain" :: rest -> plain := true; parse rest
    | "--verbose" :: rest -> verbose := true; parse rest
    | ("-O0" | "-O1" | "-O2" | "-O3" as level) :: rest -> opt := level; parse rest
    | "--keep-ir" :: rest -> keep := true; parse rest
    | argument :: rest when !file = None -> file := Some argument; parse rest
    | [] -> ()
    | _ -> prerr_string usage; exit 2
  in
  (* Parse arguments before touching files or emitting progress. *)
  parse args;
  let file =
    match !file with Some source_path -> source_path | None -> prerr_string usage; exit 2
  in
  Ui.init ~plain:!plain;
  let started_at = Ui.now () in
  let explicit_runtime = match !runtime_flag with Some ("core" | "love") -> true | _ -> false in
  (match !runtime_flag, !love_flag with
   | Some "core", Some true | Some "love", Some false ->
     prerr_endline "luacomp: conflicting --runtime and --love/--no-love flags";
     exit 2
   | _ -> ());
  let dialect_before_detection = !Lexer.lua51 in
  let needs_detection = not explicit_runtime && !love_flag = None in
  let syntax_hint = if needs_detection then love_syntax_hint file else false in
  if syntax_hint && not !lua_set then Lexer.lua51 := true;
  let detected_love =
    if not needs_detection then false
    else let _, _, _, _, detected = load_program ~detect_love:true ~love:false file in detected
  in
  let love =
    match !runtime_flag, !love_flag with
    | Some "core", _ -> false
    | Some "love", _ -> true
    | Some "auto", Some enabled -> enabled
    | Some "auto", None -> detected_love
    | None, Some enabled -> enabled
    | None, None -> detected_love
  in
  prerr_endline ("[luacomp] runtime: " ^ if love then "core + love" else "core");
  if not !lua_set then Lexer.lua51 := (love || dialect_before_detection);
  let cc = cc_words () in
  (* Pick the compiler driver. auto keeps clang and only falls back to zig -
     the bundled toolchain/zig next to the luacomp binary first, then zig on
     PATH - when clang is missing. --cc clang / --cc zig force one. *)
  let clang_found = String.trim (Build.capture cc [ "--version" ]) <> "" in
  let zig_on_path = Build.capture [ "zig" ] [ "version" ] <> "" in
  let bundled_zig () =
    let path = Build.bundled_zig_path () in
    if Build.executable path then Some path else None
  in
  let requested =
    Targets.resolve_requested ~cli:!cc_choice ~env:(Sys.getenv_opt "LUACOMP_CC")
  in
  let driver =
    match
      Targets.select_cc ~requested ~clang_found ~zig_on_path
        ~bundled_zig:(bundled_zig ()) ~clang_words:cc
    with
    | Error message -> die message
    | Ok driver -> driver
  in
  (match driver.Targets.note with Some note -> prerr_endline ("luacomp: " ^ note) | None -> ());
  let cc = driver.Targets.words in
  let using_zig = driver.Targets.zig in
  let target = resolve_target cc !target in
  (* Guard: reject 32-bit targets here, before IR generation or any linking. *)
  if target <> "" && is_32bit target then die "32-bit targets are not supported. Use an x86_64 target.";
  let musl_gate z =
    (* zig's bundled musl lacks ucontext, which the runtime's coroutines
       need. shortcut: reject musl outright; upgrade when zig ships it or a
       coroutine fallback lands. *)
    if Targets.os_of z = "linux" && contains z "musl" then
      die "musl targets are not supported: zig's bundled musl lacks ucontext (coroutines need it). Use a -gnu target."
  in
  let zig =
    if not using_zig then None
    else
      match Targets.zig_target target with
      | Some z -> musl_gate z; Some z
      | None ->
        if target = "" then None
        else die ("cannot map target '" ^ target ^ "' to a zig triple")
  in
  if
    (match zig with Some z -> Targets.os_of z = "macos" | None -> false)
    && (love || !gui)
  then
    die "--gui/--love cross-compilation is only supported for Windows and Linux targets (the macOS target lacks the GUI/audio libraries).";
  let win = target <> "" && (contains target "windows" || contains target "mingw") in
  let out =
    match !out with Some output_name -> output_name | None -> Filename.remove_extension (Filename.basename file)
  in
  let out = if Targets.exe_suffix target = ".exe" && not (Filename.check_suffix out ".exe") then out ^ ".exe" else out in
  Ui.banner
    (Printf.sprintf "%s %s %s" (Filename.basename file) (Ui.glyph_arrow ()) out)
    (String.concat (" " ^ Ui.dot () ^ " ")
       ([ (if !Lexer.lua51 then "Lua 5.1" else "Lua 5.4") ]
        @ (if zig <> None then [ "zig cc" ] else [])
        @ (if love then [ "LÖVE runtime" ] else [])
        @ [ (if target = "" then "native" else target); !opt ]));
  (* Generate IR first, then hand it to the native build and cache. *)
  let field_probe = !field_probe in
  let ir = compile_to_ir ~love ~field_probe file in
  let cfg =
    { Build.cc; opt = !opt; target; zig = using_zig; zig_target = zig; win;
      mingw = win && (contains target "mingw" || (match zig with Some z -> contains z "windows" | None -> false));
      love;
      lua51 = !Lexer.lua51; gui = !gui; verbose = !verbose;
      sanitize = Build.sanitizers (); profile = Build.training_profile ();
      advisor = Build.advisor_mode (); field_probe; plugins = !plugins }
  in
  (match Build.native_build cfg ~ir ~out ~keep:!keep with
   | Ok () ->
     let size = try (Unix.stat out).Unix.st_size with _ -> 0 in
     Ui.summary ~out ~size ~seconds:(Ui.now () -. started_at);
     Ui.shutdown ()
   | Error text ->
     Ui.fail "build" text;
     exit 1)

(* ---------- plugin stubs ---------- *)

let plugin_stubs args =
  let plugins = ref [] and out_dir = ref (Filename.concat ".luacomp" "stubs") in
  let rec parse = function
    | "--plugin" :: path :: rest -> plugins := !plugins @ [ path ]; parse rest
    | "-o" :: directory :: rest -> out_dir := directory; parse rest
    | [] -> ()
    | _ -> prerr_string usage; exit 2
  in
  parse args;
  if !plugins = [] then (prerr_string usage; exit 2);
  Build.mkdir_p !out_dir;
  List.iter
    (fun path ->
       let src = try read_file path with Sys_error e -> die e in
       let stub = Stubs.generate ~source:src ~label:(Filename.basename path) in
       let out = Filename.concat !out_dir (Filename.remove_extension (Filename.basename path) ^ ".lua") in
       Out_channel.with_open_bin out (fun output_channel -> output_string output_channel stub);
       Printf.printf "wrote %s\n" out)
    !plugins

let () =
  match List.tl (Array.to_list Sys.argv) with
  | "emit-ir" :: file :: rest ->
    let field_probe = ref (Build.field_probe_mode ()) in
    let rec p = function
      | "--lua" :: d :: r -> Lexer.lua51 := (d = "5.1"); p r
      | "--field-probe" :: m :: r -> field_probe := Build.normalize_field_probe m; p r
      | [] -> ()
      | _ -> prerr_string usage; exit 2
    in
    p rest;
    print_string (compile_to_ir ~love:false ~field_probe:!field_probe file)
  | "build" :: rest -> build rest
  | "plugin-stubs" :: rest -> plugin_stubs rest
  | [ "doctor" ] ->
    Ui.init ~plain:false;
    Printf.printf "\n %s doctor\n\n" (Ui.bold (Ui.cyan "luacomp"));
    let requested = Targets.resolve_requested ~cli:None ~env:(Sys.getenv_opt "LUACOMP_CC") in
    let healthy = Build.doctor ~requested (cc_words ()) in
    print_newline ();
    Ui.shutdown ();
    if not healthy then exit 1
  | [ "clean-cache" ] ->
    let root = Build.cache_root () in
    let size = Build.dir_size root in
    Build.rm_rf root;
    Printf.printf "removed %s (%s)\n" root (Ui.fmt_size size)
  | [ "--help" ] | [ "-h" ] | [ "help" ] -> print_string usage
  | _ -> prerr_string usage; exit 2

