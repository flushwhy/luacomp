type token =
  | Int of int64
  | Float of float
  | Str of string
  | Name of string
  | Kw of string
  | Sym of string
  | Eof

type t = { tok : token; line : int }

exception Error of string * int

let lua51 = ref false

let keywords =
  [ "and"; "break"; "do"; "else"; "elseif"; "end"; "false"; "for"; "function"
  ; "goto"; "if"; "in"; "local"; "nil"; "not"; "or"; "repeat"; "return"
  ; "then"; "true"; "until"; "while" ]

let is_digit c = c >= '0' && c <= '9'
let is_hex c = is_digit c || (c >= 'a' && c <= 'f') || (c >= 'A' && c <= 'F')
let is_alpha c = (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || c = '_'

let as_number = function
  | Int i when !lua51 ->
    Float (if Int64.compare i 0L < 0 then Int64.to_float i +. 18446744073709551616.0 else Int64.to_float i)
  | t -> t

let tokenize ?(file_id = 0) (src : string) : t array =
  let source_length = String.length src in
  let line = ref 1 in
  let out = ref [] in
  let push tok token_line = out := { tok; line = token_line lor (file_id lsl 20) } :: !out in
  let fail msg = raise (Error (msg, !line)) in
  let peek i = if i < source_length then src.[i] else '\000' in
  (* "[==[" at i -> Some level *)
  let long_level i =
    if peek i <> '[' then None
    else begin
      let j = ref (i + 1) in
      while peek !j = '=' do incr j done;
      if peek !j = '[' then Some (!j - i - 1) else None
    end
  in
  let read_long i level =
    let close = "]" ^ String.make level '=' ^ "]" in
    let cl = String.length close in
    let start = i + level + 2 in
    let start = if peek start = '\r' && peek (start + 1) = '\n' then start + 2
      else if peek start = '\n' then start + 1 else start in
    let rec find j =
      if j + cl > source_length then fail "unfinished long string"
      else if String.sub src j cl = close then j
      else find (j + 1)
    in
    let e = find start in
    for k = i to e do if src.[k] = '\n' then incr line done;
    (String.sub src start (e - start), e + cl)
  in
  let read_string i quote =
    let b = Buffer.create 16 in
    let j = ref (i + 1) in
    let fin = ref false in
    while not !fin do
      if !j >= source_length then fail "unfinished string";
      let c = src.[!j] in
      if c = quote then (incr j; fin := true)
      else if c = '\n' then fail "unfinished string"
      else if c = '\\' then begin
        let e = peek (!j + 1) in
        j := !j + 2;
        match e with
        | 'n' -> Buffer.add_char b '\n'
        | 't' -> Buffer.add_char b '\t'
        | 'r' -> Buffer.add_char b '\r'
        | 'a' -> Buffer.add_char b '\007'
        | 'b' -> Buffer.add_char b '\b'
        | 'f' -> Buffer.add_char b '\012'
        | 'v' -> Buffer.add_char b '\011'
        | '\\' | '"' | '\'' -> Buffer.add_char b e
        | '\n' -> incr line; Buffer.add_char b '\n'
        | 'x' ->
          if not (is_hex (peek !j) && is_hex (peek (!j + 1))) then
            fail "hexadecimal digit expected";
          Buffer.add_char b (Char.chr (int_of_string ("0x" ^ String.sub src !j 2)));
          j := !j + 2
        | 'z' ->
          while !j < source_length && (match src.[!j] with ' ' | '\t' | '\n' | '\r' -> true | _ -> false) do
            if src.[!j] = '\n' then incr line;
            incr j
          done
        | c when is_digit c ->
          let start = !j - 1 in
          let k = ref start in
          while !k < start + 3 && is_digit (peek !k) do incr k done;
          let v = int_of_string (String.sub src start (!k - start)) in
          if v > 255 then fail "decimal escape too large";
          Buffer.add_char b (Char.chr v);
          j := !k
        | _ -> fail "invalid escape sequence"
      end
      else (Buffer.add_char b c; incr j)
    done;
    (Buffer.contents b, !j)
  in
  let read_number i =
    if src.[i] = '0' && (peek (i + 1) = 'x' || peek (i + 1) = 'X') then begin
      let j = ref (i + 2) in
      while is_hex (peek !j) do incr j done;
      if !j = i + 2 then fail "malformed number";
      (Int (Int64.of_string (String.sub src i (!j - i))), !j)
    end else begin
      let j = ref i in
      let isf = ref false in
      while is_digit (peek !j) do incr j done;
      if peek !j = '.' then begin
        isf := true; incr j;
        while is_digit (peek !j) do incr j done
      end;
      if peek !j = 'e' || peek !j = 'E' then begin
        isf := true; incr j;
        if peek !j = '+' || peek !j = '-' then incr j;
        if not (is_digit (peek !j)) then fail "malformed number";
        while is_digit (peek !j) do incr j done
      end;
      if is_alpha (peek !j) then fail "malformed number";
      let s = String.sub src i (!j - i) in
      let tok =
        if !isf then Float (float_of_string s)
        else match Int64.of_string_opt s with
          | Some v -> Int v
          | None -> Float (float_of_string s)
      in
      (tok, !j)
    end
  in
  let rec go i =
    if i >= source_length then ()
    else
      let c = src.[i] in
      match c with
      | '\n' -> incr line; go (i + 1)
      | ' ' | '\t' | '\r' -> go (i + 1)
      | '-' when peek (i + 1) = '-' ->
        (match long_level (i + 2) with
         | Some lv -> let (_, j) = read_long (i + 2) lv in go j
         | None ->
           let j = ref (i + 2) in
           while !j < source_length && src.[!j] <> '\n' do incr j done;
           go !j)
      | c when is_alpha c ->
        let j = ref i in
        while is_alpha (peek !j) || is_digit (peek !j) do incr j done;
        let word = String.sub src i (!j - i) in
        push (if List.mem word keywords then Kw word else Name word) !line;
        go !j
      | c when is_digit c || (c = '.' && is_digit (peek (i + 1))) ->
        let token_line = !line in
        let (tok, j) = read_number i in
        push (as_number tok) token_line; go j
      | '"' | '\'' ->
        let token_line = !line in
        let (s, j) = read_string i c in
        push (Str s) token_line; go j
      | '[' when long_level i <> None ->
        let token_line = !line in
        let lv = match long_level i with Some v -> v | None -> 0 in
        let (s, j) = read_long i lv in
        push (Str s) token_line; go j
      | _ ->
        let three = if i + 2 < source_length then String.sub src i 3 else "" in
        let two = if i + 1 < source_length then String.sub src i 2 else "" in
        if three = "..." then (push (Sym "...") !line; go (i + 3))
        else if List.mem two [ ".."; "//"; "=="; "~="; "<="; ">="; "<<"; ">>"; "::" ]
        then (push (Sym two) !line; go (i + 2))
        else if String.contains "+-*/%^#&~|<>=(){}[];:,." c
        then (push (Sym (String.make 1 c)) !line; go (i + 1))
        else fail (Printf.sprintf "unexpected symbol '%c'" c)
  in
  go 0;
  push Eof !line;
  Array.of_list (List.rev !out)
