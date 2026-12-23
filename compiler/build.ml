let ( // ) = Filename.concat

type cfg = {
  cc : string list;
  opt : string;
  target : string;
  zig : bool;
  zig_target : string option;  (* Some z: compile and link with "zig cc -target z" *)
  win : bool;
  mingw : bool;
  love : bool;
  lua51 : bool;
  gui : bool;
  verbose : bool;
  sanitize : string list;
  profile : bool;
  advisor : string;
  field_probe : string;
  plugins : string list;
}

let core_files = Core_runtime_src.files
let love_files = Love_runtime_src.files
let core = [ "gc.c"; "table.c"; "value.c"; "coroutine.c"; "lib_base.c" ]

(* lr_throw is the longjmp target boundary. Keep its object out of ThinLTO:
   cross-module inlining on this toolchain can leave longjmp with a stale stack
   frame, which shows up as STATUS_BAD_STACK after pcall catches an error. *)
let no_lto = [ "value.c" ]

(* Opt-in sanitizers. Normal builds leave LUACOMP_SANITIZE unset and pay nothing. *)
let truthy = function
  | Some value -> List.mem (String.lowercase_ascii (String.trim value)) [ "1"; "true"; "yes" ]
  | None -> false

let profile_requested () =
  match Sys.getenv_opt "LUACOMP_PROFILE" with
  | Some value when String.trim value <> "" -> Some value
  | _ -> None

let advisor_cache = ref None

let advisor_mode () =
  match !advisor_cache with
  | Some mode -> mode
  | None ->
    let normalize value =
      match String.lowercase_ascii (String.trim value) with
      | "0" | "off" | "none" | "false" -> "off"
      | "1" | "true" | "yes" | "auto" -> "auto"
      | "conservative" -> "conservative"
      | "rank" -> "rank"
      | "strict" -> "strict"
      | other ->
        prerr_endline ("luacomp: unknown LUACOMP_ADVISOR value: " ^ other ^ "; using default fast paths");
        "off"
    in
    let mode =
      match Sys.getenv_opt "LUACOMP_ADVISOR" with Some value -> normalize value | None -> "off"
    in
    advisor_cache := Some mode;
    mode

let field_probe_cache = ref None

let normalize_field_probe value =
  match String.lowercase_ascii (String.trim value) with
  | "profile" -> "profile"
  | "on" -> "on"
  | "off" -> "off"
  | other ->
    prerr_endline ("luacomp: unknown LUACOMP_FIELD_PROBE value: " ^ other ^ "; using profile");
    "profile"

let field_probe_mode () =
  match !field_probe_cache with
  | Some mode -> mode
  | None ->
    let mode =
      match Sys.getenv_opt "LUACOMP_FIELD_PROBE" with
      | Some value -> normalize_field_probe value
      | None -> "profile"
    in
    field_probe_cache := Some mode;
    mode

let set_field_probe_mode value =
  let mode = normalize_field_probe value in
  field_probe_cache := Some mode;
  mode

let training_profile () =
  profile_requested () <> None && advisor_mode () = "off"

let sanitizers () =
  let requested =
    match Sys.getenv_opt "LUACOMP_SANITIZE" with
    | Some value when String.trim value <> "" ->
      let parts =
        String.split_on_char ',' value
        |> List.map String.lowercase_ascii
        |> List.map String.trim
        |> List.filter (( <> ) "")
      in
      if parts = [ "1" ] || parts = [ "true" ] || parts = [ "yes" ] then [ "address" ]
      else if parts = [ "all" ] then [ "address"; "undefined" ]
      else if parts = [ "none" ] then []
      else parts
    | _ -> []
  in
  let requested =
    if truthy (Sys.getenv_opt "LUACOMP_ASAN") then "address" :: requested else requested
  in
  let requested =
    if truthy (Sys.getenv_opt "LUACOMP_UBSAN") then "undefined" :: requested else requested
  in
  let supported name = List.mem name [ "address"; "undefined" ] in
  let unknown = List.filter (fun name -> not (supported name)) requested in
  if unknown <> [] then
    Ui.warn ("ignoring unknown sanitizer(s): " ^ String.concat ", " unknown);
  List.sort_uniq String.compare (List.filter supported requested)

let sanitize_flags names =
  if names = [] then []
  else
    let flags =
      "-g" :: "-fno-omit-frame-pointer" :: List.map (fun name -> "-fsanitize=" ^ name) names
    in
    (* The conservative GC scans stack words between a probe and the stack
       base. ASan's fake stack would put the probe in a different mapping. *)
    if List.mem "address" names then
      flags @ [ "-fsanitize-address-use-after-return=never" ]
    else flags

(* ---------- small helpers ---------- *)

let read_text path = try In_channel.with_open_bin path In_channel.input_all with _ -> ""

let append_text path text =
  Out_channel.with_open_gen [ Open_append; Open_creat; Open_binary ] 0o644 path (fun oc -> output_string oc text)

(* Guard: stop at the filesystem root instead of recursing forever. *)
let rec mkdir_p directory =
  if directory <> "" && not (Sys.file_exists directory) then begin
    mkdir_p (Filename.dirname directory);
    try Sys.mkdir directory 0o755 with Sys_error _ -> ()
  end

let rec rm_rf path =
  if Sys.file_exists path then
    if Sys.is_directory path then begin
      Array.iter (fun entry -> rm_rf (path // entry)) (Sys.readdir path);
      try Sys.rmdir path with Sys_error _ -> ()
    end else try Sys.remove path with Sys_error _ -> ()

let rec dir_size path =
  if not (Sys.file_exists path) then 0
  else if Sys.is_directory path then
    Array.fold_left (fun size entry -> size + dir_size (path // entry)) 0 (Sys.readdir path)
  else try (Unix.stat path).Unix.st_size with _ -> 0

let cache_root () =
  let tmp = Filename.get_temp_dir_name () // "luacomp" in
  match Sys.getenv_opt "LUACOMP_CACHE" with
  | Some directory when directory <> "" -> directory
  | _ ->
    if Sys.win32 then
      (match Sys.getenv_opt "LOCALAPPDATA" with
       | Some directory -> directory // "luacomp"
       | None -> tmp)
    else
      match (Sys.getenv_opt "XDG_CACHE_HOME", Sys.getenv_opt "HOME") with
      | Some directory, _ when directory <> "" -> directory // "luacomp"
      | _, Some home -> home // ".cache" // "luacomp"
      | _ -> tmp

(* ---------- processes ---------- *)

let rec wait pid = try snd (Unix.waitpid [] pid) with Unix.Unix_error (Unix.EINTR, _, _) -> wait pid

let run ?(verbose = false) ~log cmd args =
  match cmd with
  | [] -> false
  | prog :: pre ->
    let argv = pre @ args in
    if verbose then prerr_endline (String.concat " " (prog :: argv));
    (try
       let log_fd = Unix.openfile log [ Unix.O_WRONLY; Unix.O_CREAT; Unix.O_APPEND ] 0o644 in
       let pid = Unix.create_process prog (Array.of_list (prog :: argv)) Unix.stdin log_fd log_fd in
       Unix.close log_fd;
       wait pid = Unix.WEXITED 0
     with Unix.Unix_error (error, _, _) ->
       append_text log (Printf.sprintf "cannot run '%s': %s\n" prog (Unix.error_message error));
       false)

let capture cmd args =
  let log = Filename.temp_file "luacomp" ".out" in
  let succeeded = run ~log cmd args in
  let text = String.trim (read_text log) in
  (try Sys.remove log with _ -> ());
  if succeeded then text else ""

let first_line text =
  match String.split_on_char '\n' text with line :: _ -> String.trim line | [] -> ""

let lld_version () =
  List.fold_left
    (fun found candidate -> if found <> "" then found else capture [ candidate ] [ "--version" ])
    "" [ "ld.lld"; "lld-link"; "lld" ]

let copy_file source destination =
  let temporary_file = destination ^ ".tmp" in
  mkdir_p (Filename.dirname destination);
  let text = In_channel.with_open_bin source In_channel.input_all in
  Out_channel.with_open_bin temporary_file (fun output_channel -> output_string output_channel text);
  (try Sys.remove destination with _ -> ());
  Sys.rename temporary_file destination

(* OCaml's text/binary copy creates a 0644 file. On Unix a cached executable
   must regain its execute bit when it is restored. *)
let make_executable path =
  if not Sys.win32 then (try Unix.chmod path 0o755 with _ -> ())

(* Guard: "0" means enabled so scripts can leave the variable set. *)
let cache_disabled () =
  match Sys.getenv_opt "LUACOMP_NO_CACHE" with
  | Some setting -> setting <> "" && setting <> "0"
  | None -> false

let exe_cache_path root key = root // "exe" // String.sub key 0 2 // key

let exe_cache_key cfg ~ir ~version ~runtime_digest =
  (* Plugin files must change the key, or a cached plugin-less executable is
     reused. Binary inputs (.o .a .lib .dll .so) hash by content: Digest.file
     streams instead of loading the whole file into memory. *)
  let plugin_key =
    String.concat ","
      (List.map
         (fun path ->
            let content = try Digest.to_hex (Digest.file path) with _ -> "missing" in
            Digest.to_hex (Digest.string (path ^ "\000" ^ content)))
         cfg.plugins)
  in
  let fields =
    [ "exe-v3";
      version;
      String.concat " " cfg.cc;
      String.concat "," cfg.sanitize;
      cfg.opt;
      cfg.target;
      string_of_bool cfg.win;
      string_of_bool cfg.mingw;
      string_of_bool cfg.love;
      string_of_bool cfg.lua51;
      string_of_bool cfg.gui;
      string_of_bool cfg.profile;
      cfg.advisor;
      cfg.field_probe;
      plugin_key;
      lld_version ();
      runtime_digest;
      Digest.to_hex (Digest.string ir) ]
  in
  Digest.to_hex (Digest.string (String.concat "\000" fields))

(* ---------- runtime objects ---------- *)

let runtime_files cfg = core_files @ (if cfg.love then love_files else [])

let sources cfg =
  runtime_files cfg
  |> List.filter_map (fun (name, _) -> if Filename.check_suffix name ".c" then Some name else None)

(* clang wants "--target=<triple>"; zig cc wants its own "-target <zig-triple>". *)
let target_flags cfg =
  match cfg.zig_target with
  | Some z -> [ "-target"; z ]
  | None -> if cfg.target = "" then [] else [ "--target=" ^ cfg.target ]

let flags_for cfg ~lto name =
  (cfg.opt :: "-w" :: target_flags cfg)
  @ (if cfg.lua51 then [ "-DLUA51=1" ] else [])
  @ (if name = "lib_base.c" && cfg.love then [ "-DLR_LOVE=1" ] else [])
  @ (if cfg.profile then [ "-DLR_PROFILE=1" ] else [])
  @ sanitize_flags cfg.sanitize
  @ if lto && List.mem name core && not (List.mem name no_lto) then [ "-flto=thin" ] else []

let digest_files files =
  Digest.to_hex (Digest.string (String.concat "\000" (List.map (fun (name, text) -> name ^ "\000" ^ text) files)))

let core_digest () = digest_files core_files
let love_digest () = digest_files love_files

let runtime_digest cfg =
  Digest.to_hex (Digest.string (core_digest () ^ (if cfg.love then love_digest () else "core-only")))

let source_digest name =
  if List.exists (fun (file, _) -> file = name) core_files then core_digest ()
  else Digest.to_hex (Digest.string (core_digest () ^ love_digest ()))

let ensure_sources root digest files =
  let dir = root // "src" // String.sub digest 0 12 in
  if not (Sys.file_exists (dir // ".done")) then begin
    mkdir_p dir;
    List.iter
      (fun (name, text) ->
         Out_channel.with_open_bin (dir // name) (fun output_channel -> output_string output_channel text))
      files;
    Out_channel.with_open_bin (dir // ".done") (fun output_channel -> output_string output_channel "ok")
  end;
  dir

let object_path root ~version cfg ~lto name =
  let key =
    String.concat "|"
      (source_digest name :: version :: name :: Targets.cc_cache_tag cfg.cc cfg.zig_target
       :: flags_for cfg ~lto name)
  in
  root // "obj" // (Filename.remove_extension name ^ "-" ^ String.sub (Digest.to_hex (Digest.string key)) 0 12 ^ ".o")

let compile_all cfg root ~version ~src_dir ~lto =
  let source_names = sources cfg in
  let total = List.length source_names in
  let objects =
    List.map (fun name -> (name, object_path root ~version cfg ~lto name)) source_names
  in
  let missing =
    List.filter (fun (_, object_file) -> not (Sys.file_exists object_file)) objects
  in
  let lock = Mutex.create () in
  let finished = ref (total - List.length missing) and failure = ref None in
  Ui.set_progress !finished total;
  (* Build into a temporary file; only replace the cached object after success. *)
  let job (name, object_file) () =
    let temporary_file = object_file ^ ".tmp" and log_file = object_file ^ ".log" in
    (try Sys.remove log_file with _ -> ());
    let succeeded =
      run ~verbose:cfg.verbose ~log:log_file cfg.cc
        ([ "-c"; src_dir // name; "-o"; temporary_file ] @ flags_for cfg ~lto name)
    in
    Mutex.lock lock;
    if succeeded then begin
      (try Sys.remove object_file with _ -> ());
      Sys.rename temporary_file object_file;
      incr finished;
      Ui.set_progress !finished total
    end else if !failure = None then failure := Some (name, read_text log_file);
    Mutex.unlock lock
  in
  List.iter Thread.join (List.map (fun spec -> Thread.create (job spec) ()) missing);
  (List.map snd objects, total - List.length missing, List.length missing, !failure)

(* ---------- link ---------- *)

let link cfg ~lto ~objects ~ir_file ~out ~log ~thin_cache ?(extra = []) =
  let target_flags = target_flags cfg in
  let libs =
    (if cfg.win then [] else [ "-lm" ])
    @ (if cfg.win && cfg.love && cfg.mingw then [ "-luser32"; "-lgdi32"; "-lwinmm" ] else [])
    @
    if cfg.win && cfg.gui then
      if cfg.mingw then [ "-mwindows" ] else [ "-Xlinker"; "/subsystem:windows"; "-Xlinker"; "/entry:mainCRTStartup" ]
    else []
  in
  let args =
    let cache_flags =
      if not lto then []
      else if cfg.win && not cfg.mingw then [ "-Xlinker"; "/lldltocache:" ^ thin_cache ]
      else [ "-Wl,--thinlto-cache-dir=" ^ thin_cache ]
    in
    (cfg.opt :: "-w" :: target_flags)
    @ (if lto then [ "-flto=thin"; "-fuse-ld=lld" ] else [])
    @ sanitize_flags cfg.sanitize
    @ cache_flags @ (ir_file :: objects) @ extra @ libs @ [ "-o"; out ]
  in
  run ~verbose:cfg.verbose ~log cfg.cc args

let first_lines line_count text =
  String.split_on_char '\n' text
  |> List.filteri (fun line_index _ -> line_index < line_count)
  |> String.concat "\n"

(* ---------- plugins ---------- *)

(* Plugin C files are compiled against the extracted runtime sources so that
   "lr.h" and "lr_plugin.h" resolve; other files (.o .a .lib .dll .so) are
   passed to the linker untouched. The cache key carries the compiler version
   and runtime digest, so cached plug-*.o objects rebuild when the runtime
   headers change. *)
let plugin_object cfg root ~version ~digest path =
  let key =
    String.concat "|"
      ([ path; read_text path; version; digest; String.concat " " cfg.cc; cfg.opt; cfg.target;
         string_of_bool cfg.lua51; string_of_bool cfg.love ] @ cfg.sanitize)
  in
  root // "obj" // "plug-" ^ String.sub (Digest.to_hex (Digest.string key)) 0 12 ^ ".o"

let compile_plugins cfg ~src_dir ~version ~digest =
  List.filter_map
    (fun path ->
       if not (Filename.check_suffix path ".c") then None
       else begin
         let object_file = plugin_object cfg (cache_root ()) ~version ~digest path in
         if Sys.file_exists object_file then Some object_file
         else begin
           Ui.begin_ "plugin" (Filename.basename path);
           let log_file = object_file ^ ".log" in
           (try Sys.remove log_file with _ -> ());
           let flags = flags_for cfg ~lto:false "plugin.c" @ [ "-I"; src_dir ] in
           let ok =
             run ~verbose:cfg.verbose ~log:log_file cfg.cc ([ "-c"; path; "-o"; object_file ] @ flags)
           in
           if ok then Ui.finish () else Ui.finish ~detail:"failed" ();
           if ok then Some object_file
           else begin
             Ui.abort ();
             prerr_endline ("luacomp: plugin " ^ Filename.basename path ^ " failed to compile");
             prerr_string (first_lines 25 (read_text log_file));
             exit 1
           end
         end
       end)
    cfg.plugins

let native_build cfg ~ir ~out ~keep =
  let root = cache_root () in
  mkdir_p (root // "obj");
  mkdir_p (root // "thin");
  let version = first_line (capture cfg.cc [ "--version" ]) in
  let digest = runtime_digest cfg in
  let selected_files = runtime_files cfg in
  let key = exe_cache_key cfg ~ir ~version ~runtime_digest:digest in
  let cached_exe = exe_cache_path root key in
  let write_keep () =
    if keep then
      Out_channel.with_open_bin (Filename.remove_extension out ^ ".ll")
        (fun output_channel -> output_string output_channel ir)
  in
  let build_fresh () =
    let project = String.sub (Digest.to_hex (Digest.string (Sys.getcwd () // out))) 0 10 in
    let work = root // "tmp" // project in
    mkdir_p work;
    let ir_file = work // "prog.ll" and log_file = work // "link.log" in
    Out_channel.with_open_bin ir_file (fun output_channel -> output_string output_channel ir);
    let src_dir = ensure_sources root digest selected_files in
    let attempt use_lto =
      Ui.begin_ "runtime" "preparing";
      let objects, obj_cached, built, failure =
        compile_all cfg root ~version ~src_dir ~lto:use_lto
      in
      match failure with
      | Some (name, text) -> Error (Printf.sprintf "runtime/%s\n%s" name (first_lines 25 text))
      | None ->
        Ui.finish
          ~detail:(Printf.sprintf "%d files (%d cached, %d compiled)" (obj_cached + built) obj_cached built)
          ();
        let plugin_objects = compile_plugins cfg ~src_dir ~version ~digest in
        let extra = List.filter (fun p -> not (Filename.check_suffix p ".c")) cfg.plugins in
        Ui.begin_ "link" (if use_lto then "ThinLTO + lld" else "standard linker");
        (try Sys.remove log_file with _ -> ());
        if link cfg ~lto:use_lto ~objects:(objects @ plugin_objects) ~ir_file ~out ~log:log_file
          ~thin_cache:(root // "thin") ~extra
        then (Ui.finish (); Ok ())
        else Error (first_lines 25 (read_text log_file))
    in
    let result =
      (* zig bundles its own lld; -flto=thin passthrough is untested and the
         failed first attempt costs a full link, so go straight to the
         standard linker for cross builds. *)
      if cfg.opt = "-O0" || cfg.zig then attempt false
      else
        match attempt true with
        | Ok () -> Ok ()
        | Error first ->
          Ui.warn "ThinLTO build failed (is lld installed?). Retrying without it: code will be slower.";
          if cfg.verbose then prerr_endline first;
          attempt false
    in
    (match result with
     | Ok () when not (cache_disabled ()) ->
       (try
          mkdir_p (Filename.dirname cached_exe);
          copy_file out cached_exe;
          make_executable cached_exe
        with _ -> ())
     | _ -> ());
    (try Sys.remove log_file with _ -> ());
    result
  in
  let cache_hit = not (cache_disabled ()) && Sys.file_exists cached_exe in
  if cache_hit then begin
    Ui.begin_ "cache" "reusing executable";
    let copied =
      try
        copy_file cached_exe out;
        make_executable out;
        true
      with _ -> false
    in
    Ui.finish ~detail:(if copied then "hit" else "copy failed") ();
    write_keep ();
    if copied then Ok () else build_fresh ()
  end else begin
    Ui.begin_ "cache" (if cache_disabled () then "disabled" else "miss");
    Ui.finish ();
    write_keep ();
    build_fresh ()
  end

(* ---------- doctor and cache ---------- *)

let executable path =
  Sys.file_exists path &&
  (Sys.win32 || try Unix.access path [ Unix.X_OK ]; true with _ -> false)

let find_on_path name =
  let path = Option.value (Sys.getenv_opt "PATH") ~default:"" in
  let separator = if Sys.win32 then ';' else ':' in
  let names = if Sys.win32 && Filename.check_suffix name ".exe" = false then [ name; name ^ ".exe" ] else [ name ] in
  let rec search = function
    | [] -> None
    | directory :: rest ->
      let rec check = function
        | [] -> search rest
        | candidate :: candidates ->
          let full = if directory = "" then candidate else Filename.concat directory candidate in
          if executable full then Some full else check candidates
      in
      check names
  in
  search (String.split_on_char separator path)

let bundled_zig_path () =
  let executable_name = if Sys.win32 then "zig.exe" else "zig" in
  Filename.concat (Filename.dirname Sys.executable_name)
    (Filename.concat "toolchain" (Filename.concat "zig" executable_name))

let doctor ~requested clang_words =
  let root = cache_root () in
  let say succeeded label detail =
    Printf.printf " %s %-14s %s\n"
      (if succeeded then Ui.green (Ui.glyph_ok ()) else Ui.red (Ui.glyph_fail ()))
      label detail
  in
  let path_of command =
    if Filename.is_relative command then find_on_path command
    else if executable command then Some command else None
  in
  let clang_command = match clang_words with command :: _ -> command | [] -> "clang" in
  let clang_path = path_of clang_command in
  let clang_version = first_line (capture clang_words [ "--version" ]) in
  let clang_ok = clang_version <> "" in
  say clang_ok "clang" (Printf.sprintf "%s | %s"
    (Option.value clang_path ~default:"not found")
    (if clang_ok then clang_version else "not available"));
  let lld_candidates = [ "ld.lld"; "lld-link"; "lld" ] in
  let lld = List.find_map (fun name ->
    match find_on_path name with
    | None -> None
    | Some path -> let version = first_line (capture [ path ] [ "--version" ]) in
      if version = "" then None else Some (path, version)) lld_candidates in
  (match lld with
   | Some (path, version) -> say true "lld" (path ^ " | " ^ version)
   | None -> say false "lld" "ld.lld/lld-link/lld not found (optional; ThinLTO may be unavailable)");
  let bundled_path = bundled_zig_path () in
  let bundled_version = if executable bundled_path then first_line (capture [ bundled_path ] [ "version" ]) else "" in
  let bundled_ok = bundled_version <> "" in
  say bundled_ok "bundled zig" (if bundled_ok then bundled_path ^ " | " ^ bundled_version else bundled_path ^ " | not available");
  let path_zig_path = find_on_path "zig" in
  let path_zig_version = match path_zig_path with Some path -> first_line (capture [ path ] [ "version" ]) | None -> "" in
  let path_zig_ok = path_zig_version <> "" in
  say path_zig_ok "PATH zig" (match path_zig_path with
    | Some path when path_zig_ok -> path ^ " | " ^ path_zig_version
    | Some path -> path ^ " | not executable"
    | None -> "not found");
  let selected =
    match Targets.select_cc ~requested ~clang_found:clang_ok ~zig_on_path:path_zig_ok
      ~bundled_zig:(if bundled_ok then Some bundled_path else None) ~clang_words with
    | Ok driver -> Some (if driver.Targets.zig then "zig" else "clang")
    | Error _ ->
      (match Targets.select_cc ~requested:"auto" ~clang_found:clang_ok ~zig_on_path:path_zig_ok
        ~bundled_zig:(if bundled_ok then Some bundled_path else None) ~clang_words with
       | Ok driver -> Some (if driver.Targets.zig then "zig" else "clang")
       | Error _ -> None)
  in
  (match selected with
   | Some backend -> say true "active backend" backend
   | None -> say false "active backend" "none (install clang or Zig)");
  let cache_exists = Sys.file_exists root && Sys.is_directory root in
  let cache_writable = cache_exists && (try Unix.access root [ Unix.W_OK ]; true with _ -> false) in
  say cache_writable "runtime cache" (if not cache_exists then root ^ " | missing; created on first build"
    else root ^ (if cache_writable then " | present, writable" else " | present, not writable"));
  let sanitize = sanitizers () in
  say (sanitize <> []) "sanitize" (if sanitize = [] then "off" else String.concat "," sanitize);
  say (training_profile ()) "profile" (if training_profile () then "on" else "off");
  say true "advisor" (advisor_mode ());
  say true "cache size" (Ui.fmt_size (dir_size root));
  Option.is_some selected

