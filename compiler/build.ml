let ( // ) = Filename.concat

type cfg = {
  cc : string list;
  opt : string;
  target : string;
  win : bool;
  mingw : bool;
  love : bool;
  lua51 : bool;
  gui : bool;
  verbose : bool;
}

let core = [ "gc.c"; "table.c"; "value.c"; "coroutine.c"; "lib_base.c" ]

(* ---------- small helpers ---------- *)

let read_text path = try In_channel.with_open_bin path In_channel.input_all with _ -> ""

let append_text path text =
  Out_channel.with_open_gen [ Open_append; Open_creat; Open_binary ] 0o644 path (fun oc -> output_string oc text)

let rec mkdir_p d =
  if d <> "" && not (Sys.file_exists d) then begin
    mkdir_p (Filename.dirname d);
    try Sys.mkdir d 0o755 with Sys_error _ -> ()
  end

let rec rm_rf path =
  if Sys.file_exists path then
    if Sys.is_directory path then begin
      Array.iter (fun f -> rm_rf (path // f)) (Sys.readdir path);
      try Sys.rmdir path with Sys_error _ -> ()
    end else try Sys.remove path with Sys_error _ -> ()

let rec dir_size path =
  if not (Sys.file_exists path) then 0
  else if Sys.is_directory path then Array.fold_left (fun n f -> n + dir_size (path // f)) 0 (Sys.readdir path)
  else try (Unix.stat path).Unix.st_size with _ -> 0

let cache_root () =
  let tmp = Filename.get_temp_dir_name () // "luacomp" in
  match Sys.getenv_opt "LUACOMP_CACHE" with
  | Some d when d <> "" -> d
  | _ ->
    if Sys.win32 then (match Sys.getenv_opt "LOCALAPPDATA" with Some d -> d // "luacomp" | None -> tmp)
    else
      match (Sys.getenv_opt "XDG_CACHE_HOME", Sys.getenv_opt "HOME") with
      | Some d, _ when d <> "" -> d // "luacomp"
      | _, Some h -> h // ".cache" // "luacomp"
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
       let fd = Unix.openfile log [ Unix.O_WRONLY; Unix.O_CREAT; Unix.O_APPEND ] 0o644 in
       let pid = Unix.create_process prog (Array.of_list (prog :: argv)) Unix.stdin fd fd in
       Unix.close fd;
       wait pid = Unix.WEXITED 0
     with Unix.Unix_error (e, _, _) ->
       append_text log (Printf.sprintf "cannot run '%s': %s\n" prog (Unix.error_message e));
       false)

let capture cmd args =
  let log = Filename.temp_file "luacomp" ".out" in
  let ok = run ~log cmd args in
  let text = String.trim (read_text log) in
  (try Sys.remove log with _ -> ());
  if ok then text else ""

let first_line s = match String.split_on_char '\n' s with l :: _ -> String.trim l | [] -> ""

let copy_file src dst =
  let tmp = dst ^ ".tmp" in
  mkdir_p (Filename.dirname dst);
  let text = In_channel.with_open_bin src In_channel.input_all in
  Out_channel.with_open_bin tmp (fun oc -> output_string oc text);
  (try Sys.remove dst with _ -> ());
  Sys.rename tmp dst

let cache_disabled () =
  match Sys.getenv_opt "LUACOMP_NO_CACHE" with
  | Some v -> v <> "" && v <> "0"
  | None -> false

let lld_version () =
  List.fold_left
    (fun found n -> if found <> "" then found else capture [ n ] [ "--version" ])
    "" [ "ld.lld"; "lld-link"; "lld" ]

let exe_cache_path root key = root // "exe" // String.sub key 0 2 // key

let exe_cache_key cfg ~ir ~version ~runtime_digest =
  let fields =
    [ "exe-v1";
      version;
      String.concat " " cfg.cc;
      cfg.opt;
      cfg.target;
      string_of_bool cfg.win;
      string_of_bool cfg.mingw;
      string_of_bool cfg.love;
      string_of_bool cfg.lua51;
      string_of_bool cfg.gui;
      lld_version ();
      runtime_digest;
      Digest.to_hex (Digest.string ir) ]
  in
  Digest.to_hex (Digest.string (String.concat "\000" fields))

(* ---------- runtime objects ---------- *)

let is_love_src n = String.length n >= 4 && String.sub n 0 4 = "love"

let sources cfg =
  List.filter_map
    (fun (n, _) -> if Filename.check_suffix n ".c" && (cfg.love || not (is_love_src n)) then Some n else None)
    Runtime_src.files

let flags_for cfg ~lto name =
  (cfg.opt :: "-w" :: (if cfg.target = "" then [] else [ "--target=" ^ cfg.target ]))
  @ (if cfg.lua51 then [ "-DLUA51=1" ] else [])
  @ (if name = "lib_base.c" && cfg.love then [ "-DLR_LOVE=1" ] else [])
  @ if lto && List.mem name core then [ "-flto=thin" ] else []

let runtime_digest () =
  Digest.to_hex (Digest.string (String.concat "\000" (List.map snd Runtime_src.files)))

let ensure_sources root digest =
  let dir = root // "src" // String.sub digest 0 12 in
  if not (Sys.file_exists (dir // ".done")) then begin
    mkdir_p dir;
    List.iter
      (fun (n, text) -> Out_channel.with_open_bin (dir // n) (fun oc -> output_string oc text))
      Runtime_src.files;
    Out_channel.with_open_bin (dir // ".done") (fun oc -> output_string oc "ok")
  end;
  dir

let object_path root ~version ~digest cfg ~lto name =
  let key = String.concat "|" (digest :: version :: name :: flags_for cfg ~lto name) in
  root // "obj" // (Filename.remove_extension name ^ "-" ^ String.sub (Digest.to_hex (Digest.string key)) 0 12 ^ ".o")

let compile_all cfg root ~version ~digest ~src_dir ~lto =
  let names = sources cfg in
  let total = List.length names in
  let objs = List.map (fun n -> (n, object_path root ~version ~digest cfg ~lto n)) names in
  let missing = List.filter (fun (_, o) -> not (Sys.file_exists o)) objs in
  let lock = Mutex.create () in
  let finished = ref (total - List.length missing) and failure = ref None in
  Ui.set_progress !finished total;
  let job (n, obj) () =
    let tmp = obj ^ ".tmp" and log = obj ^ ".log" in
    (try Sys.remove log with _ -> ());
    let ok = run ~verbose:cfg.verbose ~log cfg.cc ([ "-c"; src_dir // n; "-o"; tmp ] @ flags_for cfg ~lto n) in
    Mutex.lock lock;
    if ok then begin
      (try Sys.remove obj with _ -> ());
      Sys.rename tmp obj;
      incr finished;
      Ui.set_progress !finished total
    end else if !failure = None then failure := Some (n, read_text log);
    Mutex.unlock lock
  in
  List.iter Thread.join (List.map (fun m -> Thread.create (job m) ()) missing);
  (List.map snd objs, total - List.length missing, List.length missing, !failure)

(* ---------- link ---------- *)

let link cfg ~lto ~objs ~ll ~out ~log ~thin_cache =
  let tgt = if cfg.target = "" then [] else [ "--target=" ^ cfg.target ] in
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
    (cfg.opt :: "-w" :: tgt) @ (if lto then [ "-flto=thin"; "-fuse-ld=lld" ] else []) @ cache_flags @ (ll :: objs) @ libs @ [ "-o"; out ]
  in
  run ~verbose:cfg.verbose ~log cfg.cc args

let first_lines n text = String.split_on_char '\n' text |> List.filteri (fun i _ -> i < n) |> String.concat "\n"

let native_build cfg ~ir ~out ~keep =
  let root = cache_root () in
  mkdir_p (root // "obj");
  mkdir_p (root // "thin");
  let version = first_line (capture cfg.cc [ "--version" ]) in
  let digest = runtime_digest () in
  let key = exe_cache_key cfg ~ir ~version ~runtime_digest:digest in
  let cached_exe = exe_cache_path root key in
  let write_keep () =
    if keep then Out_channel.with_open_bin (Filename.remove_extension out ^ ".ll") (fun oc -> output_string oc ir)
  in
  let build_fresh () =
    let project = String.sub (Digest.to_hex (Digest.string (Sys.getcwd () // out))) 0 10 in
    let work = root // "tmp" // project in
    mkdir_p work;
    let ll = work // "prog.ll" and log = work // "link.log" in
    Out_channel.with_open_bin ll (fun oc -> output_string oc ir);
    let src_dir = ensure_sources root digest in
    let attempt lto =
      Ui.begin_ "runtime" "preparing";
      let objs, obj_cached, built, failure = compile_all cfg root ~version ~digest ~src_dir ~lto in
      match failure with
      | Some (name, text) -> Error (Printf.sprintf "runtime/%s\n%s" name (first_lines 25 text))
      | None ->
        Ui.finish ~detail:(Printf.sprintf "%d files (%d cached, %d compiled)" (obj_cached + built) obj_cached built) ();
        Ui.begin_ "link" (if lto then "ThinLTO + lld" else "standard linker");
        (try Sys.remove log with _ -> ());
        if link cfg ~lto ~objs ~ll ~out ~log ~thin_cache:(root // "thin") then (Ui.finish (); Ok ()) else Error (first_lines 25 (read_text log))
    in
    let result =
      if cfg.opt = "-O0" then attempt false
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
       (try mkdir_p (Filename.dirname cached_exe); copy_file out cached_exe with _ -> ())
     | _ -> ());
    (try Sys.remove log with _ -> ());
    result
  in
  let cache_hit = not (cache_disabled ()) && Sys.file_exists cached_exe in
  if cache_hit then begin
    Ui.begin_ "cache" "reusing executable";
    let copied =
      try copy_file cached_exe out; true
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

let doctor cc =
  let root = cache_root () in
  let say ok label text =
    Printf.printf " %s %-10s %s\n" (if ok then Ui.green (Ui.glyph_ok ()) else Ui.red (Ui.glyph_fail ())) label text
  in
  let version = first_line (capture cc [ "--version" ]) in
  say (version <> "") "clang" (if version = "" then "not found on PATH. Install LLVM." else version);
  let triple = capture cc [ "-dumpmachine" ] in
  if triple <> "" then say true "target" triple;
  let lld = lld_version () in
  say (lld <> "") "lld" (if lld <> "" then "found (needed for ThinLTO)" else "not found: builds fall back to slower code");
  say true "cache" (Printf.sprintf "%s  (%s)" root (Ui.fmt_size (dir_size root)))
