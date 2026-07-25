type look = Plain | Ascii | Fancy

external console_init : unit -> bool = "luacomp_console_init"
external console_restore : unit -> unit = "luacomp_console_restore"

let look = ref Plain
let enabled = ref false
let lock = Mutex.create ()
let running = ref false
let thread = ref None
let tick = ref 0

type stage = {
  name : string;
  mutable detail : string;
  mutable progress : (int * int) option;
  started : float;
}

let active : stage option ref = ref None
let now = Unix.gettimeofday

let paint code s = if !look = Plain then s else Printf.sprintf "\027[%sm%s\027[0m" code s
let dim = paint "2"
let cyan = paint "36"
let green = paint "32"
let red = paint "31;1"
let yellow = paint "33"
let bold = paint "1"

let glyph_ok () = if !look = Fancy then "✔" else "+"
let glyph_fail () = if !look = Fancy then "✘" else "x"
let glyph_arrow () = if !look = Fancy then "→" else "->"
let dot () = if !look = Fancy then "·" else "|"

let spinner_frames () =
  if !look = Fancy then [| "⠋"; "⠙"; "⠹"; "⠸"; "⠼"; "⠴"; "⠦"; "⠧"; "⠇"; "⠏" |] else [| "|"; "/"; "-"; "\\" |]

let fmt_time s = if s < 10.0 then Printf.sprintf "%.2fs" s else Printf.sprintf "%.1fs" s

let fmt_size n =
  if n >= 1_048_576 then Printf.sprintf "%.1f MB" (float n /. 1_048_576.0)
  else Printf.sprintf "%.0f KB" (float n /. 1024.0)

let bar done_ total =
  let width = 14 in
  let filled = if total = 0 then width else done_ * width / total in
  let on, off = if !look = Fancy then ("█", "░") else ("#", "-") in
  let b = Buffer.create 32 in
  for i = 0 to width - 1 do Buffer.add_string b (if i < filled then on else off) done;
  Printf.sprintf "[%s] %d/%d" (cyan (Buffer.contents b)) done_ total

let clear_line () = if !look <> Plain then print_string "\r\027[2K"

let active_line s =
  let frames = spinner_frames () in
  let spin = frames.(!tick mod Array.length frames) in
  let prog = match s.progress with Some (d, t) -> "  " ^ bar d t | None -> "" in
  Printf.sprintf " %s %-9s %s%s  %s" (cyan spin) (bold s.name) s.detail prog (dim (fmt_time (now () -. s.started)))

let spinner_loop () =
  while !running do
    Mutex.lock lock;
    (match !active with
     | Some s -> clear_line (); print_string (active_line s); flush stdout
     | None -> ());
    incr tick;
    Mutex.unlock lock;
    Thread.delay 0.08
  done

let init ~plain =
  let tty = Unix.isatty Unix.stdout && Sys.getenv_opt "NO_COLOR" = None && not plain in
  let vt = tty && console_init () in
  let fancy_term =
    (not Sys.win32) || Sys.getenv_opt "WT_SESSION" <> None || Sys.getenv_opt "TERM_PROGRAM" <> None
    || Sys.getenv_opt "LUACOMP_FANCY" <> None
  in
  look := if not vt then Plain else if fancy_term && Sys.getenv_opt "LUACOMP_ASCII" = None then Fancy else Ascii;
  enabled := true;
  if !look <> Plain then begin
    running := true;
    thread := Some (Thread.create spinner_loop ())
  end

let shutdown () =
  running := false;
  (match !thread with Some t -> Thread.join t | None -> ());
  thread := None;
  if !enabled then begin
    clear_line ();
    flush stdout;
    if !look <> Plain then console_restore ()
  end

let abort () =
  Mutex.lock lock;
  active := None;
  Mutex.unlock lock;
  shutdown ()

let begin_ name detail =
  if !enabled then begin
    Mutex.lock lock;
    active := Some { name; detail; progress = None; started = now () };
    Mutex.unlock lock
  end

let set_progress d t =
  Mutex.lock lock;
  (match !active with Some s -> s.progress <- Some (d, t) | None -> ());
  Mutex.unlock lock

let finish ?detail () =
  if !enabled then begin
    Mutex.lock lock;
    (match !active with
     | Some s ->
       let d = match detail with Some d -> d | None -> s.detail in
       clear_line ();
       let t = fmt_time (now () -. s.started) in
       if !look = Plain then Printf.printf "[luacomp] %s: %s (%s)\n%!" s.name d t
       else Printf.printf " %s %-9s %s  %s\n%!" (green (glyph_ok ())) (bold s.name) d (dim t);
       active := None
     | None -> ());
    Mutex.unlock lock
  end

let banner title info =
  if !enabled && !look <> Plain then begin
    Printf.printf "\n %s  %s\n %s\n\n%!" (bold (cyan "luacomp")) title (dim info)
  end

let summary ~out ~size ~seconds =
  if !enabled then begin
    if !look = Plain then Printf.printf "[luacomp] built %s (%s) in %s\n%!" out (fmt_size size) (fmt_time seconds)
    else
      Printf.printf "\n %s %s  %s  %s\n\n%!" (green (glyph_ok ())) (bold (green out)) (fmt_size size)
        (dim ("built in " ^ fmt_time seconds))
  end

let fail name text =
  abort ();
  Printf.eprintf " %s %s failed\n%s\n%!" (red (glyph_fail ())) (bold name) text

let warn text =
  if !enabled then begin
    Mutex.lock lock;
    clear_line ();
    Printf.printf " %s %s\n%!" (yellow "!") text;
    Mutex.unlock lock
  end
