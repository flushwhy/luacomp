(* Zero-dependency reader/scorer for portable offline advisor models. *)
type json =
  | Null | Bool of bool | Number of string | String of string
  | Array of json list | Object of (string * json) list

exception Invalid of string

let invalid message = raise (Invalid message)

let parse_json text =
  let length = String.length text and position = ref 0 in
  let peek () = if !position < length then text.[!position] else '\000' in
  let take () = let c = peek () in incr position; c in
  let rec whitespace () = if List.mem (peek ()) [ ' '; '\n'; '\r'; '\t' ] then (ignore (take ()); whitespace ()) in
  let expect c = if take () <> c then invalid (Printf.sprintf "expected %C" c) in
  let hex c = match c with '0'..'9' -> Char.code c - 48 | 'a'..'f' -> Char.code c - 87 | 'A'..'F' -> Char.code c - 55 | _ -> invalid "invalid unicode escape" in
  let add_utf8 buffer code =
    if code <= 0x7f then Buffer.add_char buffer (Char.chr code)
    else if code <= 0x7ff then begin Buffer.add_char buffer (Char.chr (0xc0 lor (code lsr 6))); Buffer.add_char buffer (Char.chr (0x80 lor (code land 0x3f))) end
    else if code <= 0xffff then begin Buffer.add_char buffer (Char.chr (0xe0 lor (code lsr 12))); Buffer.add_char buffer (Char.chr (0x80 lor ((code lsr 6) land 0x3f))); Buffer.add_char buffer (Char.chr (0x80 lor (code land 0x3f))) end
    else begin Buffer.add_char buffer (Char.chr (0xf0 lor (code lsr 18))); Buffer.add_char buffer (Char.chr (0x80 lor ((code lsr 12) land 0x3f))); Buffer.add_char buffer (Char.chr (0x80 lor ((code lsr 6) land 0x3f))); Buffer.add_char buffer (Char.chr (0x80 lor (code land 0x3f))) end
  in
  let string () =
    expect '"'; let buffer = Buffer.create 32 in
    let rec loop () = match take () with
      | '"' -> Buffer.contents buffer
      | '\\' -> (match take () with
        | '"' -> Buffer.add_char buffer '"' | '\\' -> Buffer.add_char buffer '\\' | '/' -> Buffer.add_char buffer '/'
        | 'b' -> Buffer.add_char buffer '\b' | 'f' -> Buffer.add_char buffer '\012' | 'n' -> Buffer.add_char buffer '\n'
        | 'r' -> Buffer.add_char buffer '\r' | 't' -> Buffer.add_char buffer '\t'
        | 'u' -> let code = ref 0 in for _ = 1 to 4 do code := (!code lsl 4) lor hex (take ()) done; add_utf8 buffer !code
        | _ -> invalid "invalid string escape"); loop ()
      | '\000' -> invalid "unterminated string"
      | c -> Buffer.add_char buffer c; loop ()
    in loop ()
  in
  let number () =
    let start = !position in
    let digits () =
      let first = !position in
      while peek () >= '0' && peek () <= '9' do incr position done;
      !position > first
    in
    if peek () = '-' then incr position;
    (match peek () with
     | '0' -> incr position; if peek () >= '0' && peek () <= '9' then invalid "leading zero in number"
     | '1'..'9' -> ignore (digits ())
     | _ -> invalid "invalid number");
    if peek () = '.' then (incr position; if not (digits ()) then invalid "invalid fraction");
    if peek () = 'e' || peek () = 'E' then begin
      incr position; if peek () = '+' || peek () = '-' then incr position;
      if not (digits ()) then invalid "invalid exponent"
    end;
    let value = String.sub text start (!position - start) in
    (try ignore (float_of_string value) with _ -> invalid "invalid number"); Number value
  in
  let rec value () =
    whitespace ();
    match peek () with
    | '"' -> String (string ())
    | '{' -> ignore (take ()); whitespace ();
      let rec fields acc = whitespace (); if peek () = '}' then (ignore (take ()); Object (List.rev acc)) else begin
        let key = string () in
        if List.mem_assoc key acc then invalid ("duplicate object key " ^ key);
        whitespace (); expect ':'; let v = value () in whitespace ();
        match take () with ',' -> fields ((key,v)::acc) | '}' -> Object (List.rev ((key,v)::acc)) | _ -> invalid "expected ',' or '}'"
      end in fields []
    | '[' -> ignore (take ()); whitespace ();
      let rec items acc = whitespace (); if peek () = ']' then (ignore (take ()); Array (List.rev acc)) else begin
        let v = value () in whitespace (); match take () with ',' -> items (v::acc) | ']' -> Array (List.rev (v::acc)) | _ -> invalid "expected ',' or ']'"
      end in items []
    | 't' when !position + 4 <= length && String.sub text !position 4 = "true" -> position := !position + 4; Bool true
    | 'f' when !position + 5 <= length && String.sub text !position 5 = "false" -> position := !position + 5; Bool false
    | 'n' when !position + 4 <= length && String.sub text !position 4 = "null" -> position := !position + 4; Null
    | '-' | '0'..'9' -> number ()
    | _ -> invalid "invalid JSON value"
  in
  let result = value () in whitespace (); if !position <> length then invalid "trailing JSON data"; result

let quote text =
  let b = Buffer.create (String.length text + 2) in Buffer.add_char b '"';
  String.iter (function
    | '"' -> Buffer.add_string b "\\\"" | '\\' -> Buffer.add_string b "\\\\"
    | '\b' -> Buffer.add_string b "\\b" | '\012' -> Buffer.add_string b "\\f"
    | '\n' -> Buffer.add_string b "\\n" | '\r' -> Buffer.add_string b "\\r" | '\t' -> Buffer.add_string b "\\t"
    | c when Char.code c < 0x20 -> Buffer.add_string b (Printf.sprintf "\\u%04x" (Char.code c))
    | c -> Buffer.add_char b c) text;
  Buffer.add_char b '"'; Buffer.contents b

let rec canonical = function
  | Null -> "null" | Bool b -> if b then "true" else "false"
  | Number n -> n | String s -> quote s
  | Array xs -> "[" ^ String.concat "," (List.map canonical xs) ^ "]"
  | Object fields ->
    let fields = List.sort (fun (a,_) (b,_) -> String.compare a b) fields in
    "{" ^ String.concat "," (List.map (fun (k,v) -> quote k ^ ":" ^ canonical v) fields) ^ "}"

(* FIPS 180-4 SHA-256; kept local to avoid a runtime crypto dependency. *)
let sha256 input =
  let open Int32 in
  let k = Array.map of_string [|
    "0x428a2f98";"0x71374491";"0xb5c0fbcf";"0xe9b5dba5";"0x3956c25b";"0x59f111f1";"0x923f82a4";"0xab1c5ed5";
    "0xd807aa98";"0x12835b01";"0x243185be";"0x550c7dc3";"0x72be5d74";"0x80deb1fe";"0x9bdc06a7";"0xc19bf174";
    "0xe49b69c1";"0xefbe4786";"0x0fc19dc6";"0x240ca1cc";"0x2de92c6f";"0x4a7484aa";"0x5cb0a9dc";"0x76f988da";
    "0x983e5152";"0xa831c66d";"0xb00327c8";"0xbf597fc7";"0xc6e00bf3";"0xd5a79147";"0x06ca6351";"0x14292967";
    "0x27b70a85";"0x2e1b2138";"0x4d2c6dfc";"0x53380d13";"0x650a7354";"0x766a0abb";"0x81c2c92e";"0x92722c85";
    "0xa2bfe8a1";"0xa81a664b";"0xc24b8b70";"0xc76c51a3";"0xd192e819";"0xd6990624";"0xf40e3585";"0x106aa070";
    "0x19a4c116";"0x1e376c08";"0x2748774c";"0x34b0bcb5";"0x391c0cb3";"0x4ed8aa4a";"0x5b9cca4f";"0x682e6ff3";
    "0x748f82ee";"0x78a5636f";"0x84c87814";"0x8cc70208";"0x90befffa";"0xa4506ceb";"0xbef9a3f7";"0xc67178f2"|] in
  let h = Array.map of_string [|"0x6a09e667";"0xbb67ae85";"0x3c6ef372";"0xa54ff53a";"0x510e527f";"0x9b05688c";"0x1f83d9ab";"0x5be0cd19"|] in
  let n = String.length input in
  let padded = ((n + 9 + 63) / 64) * 64 in
  let bytes = Bytes.make padded '\000' in Bytes.blit_string input 0 bytes 0 n; Bytes.set bytes n '\x80';
  let bits = Int64.mul (Int64.of_int n) 8L in
  for i = 0 to 7 do Bytes.set bytes (padded - 1 - i) (Char.chr (Int64.to_int (Int64.logand (Int64.shift_right_logical bits (8*i)) 255L))) done;
  let rotr x amount = logor (shift_right_logical x amount) (shift_left x (32-amount)) in
  let get32 offset =
    let x i = of_int (Char.code (Bytes.get bytes (offset+i))) in
    logor (shift_left (x 0) 24) (logor (shift_left (x 1) 16) (logor (shift_left (x 2) 8) (x 3)))
  in
  for block = 0 to padded / 64 - 1 do
    let w = Array.make 64 0l in
    for i = 0 to 15 do w.(i) <- get32 (block*64 + i*4) done;
    for i = 16 to 63 do
      let a = w.(i-15) and b = w.(i-2) in
      let s0 = logxor (logxor (rotr a 7) (rotr a 18)) (shift_right_logical a 3) in
      let s1 = logxor (logxor (rotr b 17) (rotr b 19)) (shift_right_logical b 10) in
      w.(i) <- add (add (add w.(i-16) s0) w.(i-7)) s1
    done;
    let a = ref h.(0) and b = ref h.(1) and c = ref h.(2) and d = ref h.(3)
    and e = ref h.(4) and f = ref h.(5) and g = ref h.(6) and hh = ref h.(7) in
    for i = 0 to 63 do
      let s1 = logxor (logxor (rotr !e 6) (rotr !e 11)) (rotr !e 25) in
      let ch = logxor (logand !e !f) (logand (lognot !e) !g) in
      let t1 = add (add (add (add !hh s1) ch) k.(i)) w.(i) in
      let s0 = logxor (logxor (rotr !a 2) (rotr !a 13)) (rotr !a 22) in
      let maj = logxor (logxor (logand !a !b) (logand !a !c)) (logand !b !c) in
      let t2 = add s0 maj in
      hh := !g; g := !f; f := !e; e := add !d t1; d := !c; c := !b; b := !a; a := add t1 t2
    done;
    Array.iteri (fun i v -> h.(i) <- add h.(i) v) [|!a;!b;!c;!d;!e;!f;!g;!hh|]
  done;
  String.concat "" (Array.to_list (Array.map (Printf.sprintf "%08lx") h))

type t = { task : string; feature_names : string list; weights : float array; bias : float; labels : string list option; min_confidence : float }
type candidate = { label : string; features : float array }
type scored = { label : string; score : float; confidence : float }

let field name = function Object fields -> (try List.assoc name fields with Not_found -> invalid ("missing field " ^ name)) | _ -> invalid "artifact must be a JSON object"
let string = function String s -> s | _ -> invalid "expected string"
let number = function Number n -> (try float_of_string n with _ -> invalid "expected number") | _ -> invalid "expected number"
let strings = function Array xs -> List.map string xs | _ -> invalid "expected string array"
let is_digest s = String.length s = 64 && String.for_all (function '0'..'9' | 'a'..'f' -> true | _ -> false) s

let rec has_source_digest = function
  | Object fields -> List.exists (fun (key, value) -> key = "source_digest" || has_source_digest value) fields
  | Array values -> List.exists has_source_digest values
  | _ -> false

let load_string ~task ~feature_names text =
  try
    let json = parse_json text in
    let schema = string (field "schema" json) in
    if schema <> "luacomp.advisor_model/v1" then invalid ("unsupported schema " ^ schema);
    if has_source_digest json then invalid "source_digest is forbidden in shared advisor artifacts";
    let actual_task = string (field "task" json) in
    if actual_task <> task then invalid ("task mismatch: expected " ^ task);
    if not (List.mem actual_task [ "layout_packing"; "guard_outcome" ]) then invalid "unsupported advisor task";
    if string (field "model_type" json) <> "linear" then invalid "unsupported model_type";
    let actual_features = strings (field "feature_names" json) in
    if actual_features = [] || actual_features <> feature_names then invalid "feature_names order mismatch";
    if List.length (List.sort_uniq String.compare actual_features) <> List.length actual_features then invalid "feature_names must be unique";
    let weights = match field "weights" json with Array xs -> Array.of_list (List.map number xs) | _ -> invalid "weights must be an array" in
    if Array.length weights <> List.length feature_names then invalid "weights length does not match feature_names";
    if not (Array.for_all Float.is_finite weights) then invalid "weights must be finite";
    let bias = number (field "bias" json) in
    if not (Float.is_finite bias) then invalid "bias must be finite";
    let labels = match json with Object fields -> (match List.assoc_opt "labels" fields with None | Some Null -> None | Some value -> Some (strings value)) | _ -> None in
    (match labels with Some values when List.length (List.sort_uniq String.compare values) <> List.length values -> invalid "labels must be unique" | _ -> ());
    let min_confidence = number (field "min_confidence" json) in
    if not (Float.is_finite min_confidence) || min_confidence < 0. || min_confidence > 1. then invalid "min_confidence must be finite and between 0 and 1";
    let stored = string (field "sha256" json) in
    if not (is_digest stored) then invalid "sha256 must be 64 lowercase hexadecimal characters";
    let payload = match json with Object fields -> Object (List.filter (fun (key,_) -> key <> "sha256") fields) | _ -> json in
    if sha256 (canonical payload) <> stored then invalid "SHA-256 digest mismatch";
    Ok { task = actual_task; feature_names = actual_features; weights; bias; labels; min_confidence }
  with Invalid message -> Error message | _ -> Error "malformed advisor artifact"

let load_file ~task ~feature_names path =
  try let ic = open_in_bin path in let text = Fun.protect ~finally:(fun () -> close_in_noerr ic) (fun () -> really_input_string ic (in_channel_length ic)) in load_string ~task ~feature_names text
  with Sys_error message -> Error message

let sigmoid score =
  if score >= 0. then 1. /. (1. +. exp (-. score))
  else let exponential = exp score in exponential /. (1. +. exponential)

let score_candidates model candidates =
  let legal = List.filter (fun candidate ->
    Array.length candidate.features = Array.length model.weights
    && Array.for_all Float.is_finite candidate.features
    && (match model.labels with None -> true | Some labels -> List.mem candidate.label labels)) candidates in
  List.filter_map (fun candidate ->
    let score = ref model.bias in
    Array.iteri (fun i value -> score := !score +. model.weights.(i) *. value) candidate.features;
    if not (Float.is_finite !score) then None
    else Some { label = candidate.label; score = !score; confidence = sigmoid !score }) legal
  |> List.sort (fun a b -> let order = Float.compare b.score a.score in if order <> 0 then order else String.compare a.label b.label)

let score_with_fallback model candidates ~fallback =
  match score_candidates model candidates with
  | best :: _ when best.confidence >= model.min_confidence -> Some best
  | _ -> fallback ()

let load_for_compilation ~task ~feature_names path =
  match load_file ~task ~feature_names path with
  | Ok model -> Some model
  | Error message -> prerr_endline ("luacomp: advisor artifact ignored (" ^ message ^ "); using deterministic heuristic"); None
