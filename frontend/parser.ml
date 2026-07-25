open Ast

exception Error of string * int

type st = {
  toks : Lexer.t array;
  mutable p : int;
  mutable next_id : int;
  mutable next_fid : int;
  mutable vararg : bool list;
}

let cur s = s.toks.(s.p)
let peek s = s.toks.(min (s.p + 1) (Array.length s.toks - 1)).Lexer.tok
let adv s = if s.p < Array.length s.toks - 1 then s.p <- s.p + 1
let line s = (cur s).Lexer.line
let tok s = (cur s).Lexer.tok

let show = function
  | Lexer.Int i -> Int64.to_string i
  | Lexer.Float f -> string_of_float f
  | Lexer.Str x -> x
  | Lexer.Name n -> n
  | Lexer.Kw k -> k
  | Lexer.Sym x -> x
  | Lexer.Eof -> "<eof>"

let fail s msg = raise (Error (msg, line s))
let near s msg = fail s (Printf.sprintf "%s near '%s'" msg (show (tok s)))

let is_sym s x = match tok s with Lexer.Sym y -> y = x | _ -> false
let is_kw s x = match tok s with Lexer.Kw y -> y = x | _ -> false
let accept_sym s x = if is_sym s x then (adv s; true) else false
let accept_kw s x = if is_kw s x then (adv s; true) else false
let expect_sym s x = if not (accept_sym s x) then near s (Printf.sprintf "'%s' expected" x)
let expect_kw s x = if not (accept_kw s x) then near s (Printf.sprintf "'%s' expected" x)
let expect_name s = match tok s with Lexer.Name n -> adv s; n | _ -> near s "name expected"

let new_decl s name =
  let id = s.next_id in
  s.next_id <- id + 1;
  { dname = name; did = id }

let is_multi = function Call _ | MethCall _ | Vararg -> true | _ -> false
let var_ref name line = Var { name; line; res = Unresolved }

let need_54 s what =
  if !Lexer.lua51 then fail s (what ^ " is not available in Lua 5.1")

let binop s = function
  | Lexer.Sym "+" -> Some (Add, 10, 10)
  | Lexer.Sym "-" -> Some (Sub, 10, 10)
  | Lexer.Sym "*" -> Some (Mul, 11, 11)
  | Lexer.Sym "/" -> Some (Div, 11, 11)
  | Lexer.Sym "%" -> Some (Mod, 11, 11)
  | Lexer.Sym "//" -> need_54 s "'//'"; Some (IDiv, 11, 11)
  | Lexer.Sym "^" -> Some (Pow, 14, 13)
  | Lexer.Sym ".." -> Some (Concat, 9, 8)
  | Lexer.Sym "==" -> Some (Eq, 3, 3)
  | Lexer.Sym "~=" -> Some (Ne, 3, 3)
  | Lexer.Sym "<" -> Some (Lt, 3, 3)
  | Lexer.Sym "<=" -> Some (Le, 3, 3)
  | Lexer.Sym ">" -> Some (Gt, 3, 3)
  | Lexer.Sym ">=" -> Some (Ge, 3, 3)
  | Lexer.Sym "|" -> need_54 s "bitwise operators"; Some (BOr, 4, 4)
  | Lexer.Sym "~" -> need_54 s "bitwise operators"; Some (BXor, 5, 5)
  | Lexer.Sym "&" -> need_54 s "bitwise operators"; Some (BAnd, 6, 6)
  | Lexer.Sym "<<" -> need_54 s "bitwise operators"; Some (Shl, 7, 7)
  | Lexer.Sym ">>" -> need_54 s "bitwise operators"; Some (Shr, 7, 7)
  | Lexer.Kw "and" -> Some (And, 2, 2)
  | Lexer.Kw "or" -> Some (Or, 1, 1)
  | _ -> None

let unary_prio = 12

let rec expr s = subexpr s 0

and subexpr s limit =
  let l = line s in
  let left =
    match tok s with
    | Lexer.Kw "not" -> adv s; Un (Not, subexpr s unary_prio, l)
    | Lexer.Sym "#" -> adv s; Un (Len, subexpr s unary_prio, l)
    | Lexer.Sym "~" -> need_54 s "bitwise operators"; adv s; Un (BNot, subexpr s unary_prio, l)
    | Lexer.Sym "-" ->
      adv s;
      (match subexpr s unary_prio with
       | Int n -> Int (Int64.neg n)
       | Float f -> Float (-.f)
       | e -> Un (Neg, e, l))
    | _ -> simple s
  in
  binloop s limit left

and binloop s limit left =
  match binop s (tok s) with
  | Some (op, lp, rp) when lp > limit ->
    let l = line s in
    adv s;
    let right = subexpr s rp in
    binloop s limit (Bin (op, left, right, l))
  | _ -> left

and simple s =
  let l = line s in
  match tok s with
  | Lexer.Int i -> adv s; Int i
  | Lexer.Float f -> adv s; Float f
  | Lexer.Str x -> adv s; Str x
  | Lexer.Kw "nil" -> adv s; Nil
  | Lexer.Kw "true" -> adv s; True
  | Lexer.Kw "false" -> adv s; False
  | Lexer.Sym "..." ->
    if not (List.hd s.vararg) then fail s "cannot use '...' outside a vararg function";
    adv s; Vararg
  | Lexer.Sym "{" -> table s
  | Lexer.Kw "function" -> adv s; Func (funcbody s l false)
  | _ -> suffixed s

and primary s =
  let l = line s in
  match tok s with
  | Lexer.Name n -> adv s; var_ref n l
  | Lexer.Sym "(" ->
    adv s;
    let e = expr s in
    expect_sym s ")";
    if is_multi e then Paren e else e
  | _ -> near s "unexpected symbol"

and suffixed s =
  let rec go e =
    let l = line s in
    match tok s with
    | Lexer.Sym "." -> adv s; let n = expect_name s in go (Index (e, Str n, l))
    | Lexer.Sym "[" -> adv s; let k = expr s in expect_sym s "]"; go (Index (e, k, l))
    | Lexer.Sym ":" ->
      adv s;
      let n = expect_name s in
      go (MethCall (e, n, callargs s, l))
    | Lexer.Sym ("(" | "{") | Lexer.Str _ -> go (Call (e, callargs s, l))
    | _ -> e
  in
  go (primary s)

and callargs s =
  match tok s with
  | Lexer.Str x -> adv s; [ Str x ]
  | Lexer.Sym "{" -> [ table s ]
  | _ ->
    expect_sym s "(";
    let args = if is_sym s ")" then [] else exprlist s in
    expect_sym s ")";
    args

and table s =
  expect_sym s "{";
  let rec fields acc =
    if is_sym s "}" then List.rev acc
    else begin
      let f = field s in
      if accept_sym s "," || accept_sym s ";" then fields (f :: acc)
      else List.rev (f :: acc)
    end
  in
  let fs = fields [] in
  expect_sym s "}";
  Table fs

and field s =
  match tok s, peek s with
  | Lexer.Sym "[", _ ->
    adv s;
    let k = expr s in
    expect_sym s "]";
    expect_sym s "=";
    Named (k, expr s)
  | Lexer.Name n, Lexer.Sym "=" -> adv s; adv s; Named (Str n, expr s)
  | _ -> Pos (expr s)

and exprlist s =
  let first = expr s in
  if accept_sym s "," then first :: exprlist s else [ first ]

and funcbody s l has_self =
  expect_sym s "(";
  let params = ref (if has_self then [ new_decl s "self" ] else []) in
  let is_va = ref false in
  if not (is_sym s ")") then begin
    let rec go () =
      (match tok s with
       | Lexer.Name n -> adv s; params := new_decl s n :: !params
       | Lexer.Sym "..." -> adv s; is_va := true
       | _ -> near s "parameter name expected");
      if (not !is_va) && accept_sym s "," then go ()
    in
    go ()
  end;
  expect_sym s ")";
  s.next_fid <- s.next_fid + 1;
  let fid = s.next_fid in
  s.vararg <- !is_va :: s.vararg;
  let body = block s in
  expect_kw s "end";
  s.vararg <- List.tl s.vararg;
  { fid; params = List.rev !params; vararg = !is_va; body; fline = l; upvals = [||] }

and block_end s =
  match tok s with
  | Lexer.Eof | Lexer.Kw ("end" | "else" | "elseif" | "until") -> true
  | _ -> false

and block s =
  let rec go acc =
    if block_end s then List.rev acc
    else if is_kw s "return" then List.rev (retstat s :: acc)
    else match stat s with Some st -> go (st :: acc) | None -> go acc
  in
  go []

and retstat s =
  let l = line s in
  adv s;
  let es = if block_end s || is_sym s ";" then [] else exprlist s in
  ignore (accept_sym s ";");
  Return (es, l)

and stat s =
  let l = line s in
  match tok s with
  | Lexer.Sym ";" -> adv s; None
  | Lexer.Kw "if" -> Some (ifstat s)
  | Lexer.Kw "while" ->
    adv s;
    let c = expr s in
    expect_kw s "do";
    let b = block s in
    expect_kw s "end";
    Some (While (c, b))
  | Lexer.Kw "do" ->
    adv s;
    let b = block s in
    expect_kw s "end";
    Some (Do b)
  | Lexer.Kw "for" -> Some (forstat s l)
  | Lexer.Kw "repeat" ->
    adv s;
    let b = block s in
    expect_kw s "until";
    Some (Repeat (b, expr s))
  | Lexer.Kw "function" -> adv s; Some (funcstat s l)
  | Lexer.Kw "local" ->
    adv s;
    if accept_kw s "function" then begin
      let d = new_decl s (expect_name s) in
      Some (LocalFunc (d, funcbody s l false))
    end else Some (localstat s l)
  | Lexer.Kw "break" -> adv s; Some Break
  | Lexer.Kw "goto" -> fail s "goto is not supported yet"
  | Lexer.Sym "::" -> fail s "labels are not supported yet"
  | _ -> Some (exprstat s l)

and funcstat s l =
  let n = expect_name s in
  let target = ref (var_ref n l) in
  let has_self = ref false in
  while is_sym s "." do
    adv s;
    target := Index (!target, Str (expect_name s), l)
  done;
  if accept_sym s ":" then begin
    target := Index (!target, Str (expect_name s), l);
    has_self := true
  end;
  Assign ([ !target ], [ Func (funcbody s l !has_self) ], l)

and localstat s l =
  let rec names () =
    let d = new_decl s (expect_name s) in
    if accept_sym s "<" then begin
      if expect_name s <> "const" then fail s "only <const> attributes are supported";
      expect_sym s ">"
    end;
    if accept_sym s "," then d :: names () else [ d ]
  in
  let ds = names () in
  let es = if accept_sym s "=" then exprlist s else [] in
  Local (ds, es, l)

and exprstat s l =
  let e = suffixed s in
  if is_sym s "=" || is_sym s "," then begin
    let target e = match e with Var _ | Index _ -> e | _ -> near s "cannot assign to this expression" in
    let rec more acc =
      if accept_sym s "," then more (target (suffixed s) :: acc) else List.rev acc
    in
    let ts = more [ target e ] in
    expect_sym s "=";
    Assign (ts, exprlist s, l)
  end else
    match e with
    | Call _ | MethCall _ -> CallStmt e
    | _ -> near s "syntax error"

and ifstat s =
  adv s;
  let c = expr s in
  expect_kw s "then";
  let b = block s in
  let rec rest clauses =
    if accept_kw s "elseif" then begin
      let c = expr s in
      expect_kw s "then";
      let b = block s in
      rest ((c, b) :: clauses)
    end else if accept_kw s "else" then begin
      let e = block s in
      expect_kw s "end";
      (List.rev clauses, Some e)
    end else begin
      expect_kw s "end";
      (List.rev clauses, None)
    end
  in
  let cl, e = rest [ (c, b) ] in
  If (cl, e)

and forstat s l =
  adv s;
  let n1 = expect_name s in
  if accept_sym s "=" then begin
    let start = expr s in
    expect_sym s ",";
    let stop = expr s in
    let step = if accept_sym s "," then Some (expr s) else None in
    expect_kw s "do";
    let d = new_decl s n1 in
    let b = block s in
    expect_kw s "end";
    NumFor (d, start, stop, step, b, l)
  end else begin
    let rec names acc = if accept_sym s "," then names (new_decl s (expect_name s) :: acc) else List.rev acc in
    let ds = names [ new_decl s n1 ] in
    expect_kw s "in";
    let es = exprlist s in
    expect_kw s "do";
    let b = block s in
    expect_kw s "end";
    GenFor (ds, es, b, l)
  end

let parse ?(fid = 0) ?(next_id = 0) ?(next_fid = 0) (toks : Lexer.t array) : func * int * int =
  let s = { toks; p = 0; next_id; next_fid; vararg = [ true ] } in
  let body = block s in
  if tok s <> Lexer.Eof then near s "'<eof>' expected";
  ({ fid; params = []; vararg = true; body; fline = 1; upvals = [||] }, s.next_id, s.next_fid)
