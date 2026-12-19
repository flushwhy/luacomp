open Ast

exception Error of string * int

type st = {
  toks : Lexer.t array;
  mutable p : int;
  mutable next_id : int;
  mutable next_fid : int;
  mutable vararg : bool list;
}

let cur state = state.toks.(state.p)
let peek state = state.toks.(min (state.p + 1) (Array.length state.toks - 1)).Lexer.tok
let adv state = if state.p < Array.length state.toks - 1 then state.p <- state.p + 1
let line state = (cur state).Lexer.line
let tok state = (cur state).Lexer.tok

let show = function
  | Lexer.Int i -> Int64.to_string i
  | Lexer.Float f -> string_of_float f
  | Lexer.Str x -> x
  | Lexer.Name n -> n
  | Lexer.Kw k -> k
  | Lexer.Sym x -> x
  | Lexer.Eof -> "<eof>"

let fail state msg = raise (Error (msg, line state))
let near state msg = fail state (Printf.sprintf "%s near '%s'" msg (show (tok state)))

let is_sym state x = match tok state with Lexer.Sym y -> y = x | _ -> false
let is_kw state x = match tok state with Lexer.Kw y -> y = x | _ -> false
let accept_sym state x = if is_sym state x then (adv state; true) else false
let accept_kw state x = if is_kw state x then (adv state; true) else false
let expect_sym state x = if not (accept_sym state x) then near state (Printf.sprintf "'%s' expected" x)
let expect_kw state x = if not (accept_kw state x) then near state (Printf.sprintf "'%s' expected" x)
let expect_name state = match tok state with Lexer.Name n -> adv state; n | _ -> near state "name expected"

let new_decl state name =
  let id = state.next_id in
  state.next_id <- id + 1;
  { dname = name; did = id }

let is_multi = function Call _ | MethCall _ | Vararg -> true | _ -> false
let var_ref name line = Var { name; line; res = Unresolved }

let need_54 state what =
  if !Lexer.lua51 then fail state (what ^ " is not available in Lua 5.1")

let binop state = function
  | Lexer.Sym "+" -> Some (Add, 10, 10)
  | Lexer.Sym "-" -> Some (Sub, 10, 10)
  | Lexer.Sym "*" -> Some (Mul, 11, 11)
  | Lexer.Sym "/" -> Some (Div, 11, 11)
  | Lexer.Sym "%" -> Some (Mod, 11, 11)
  | Lexer.Sym "//" -> need_54 state "'//'"; Some (IDiv, 11, 11)
  | Lexer.Sym "^" -> Some (Pow, 14, 13)
  | Lexer.Sym ".." -> Some (Concat, 9, 8)
  | Lexer.Sym "==" -> Some (Eq, 3, 3)
  | Lexer.Sym "~=" -> Some (Ne, 3, 3)
  | Lexer.Sym "<" -> Some (Lt, 3, 3)
  | Lexer.Sym "<=" -> Some (Le, 3, 3)
  | Lexer.Sym ">" -> Some (Gt, 3, 3)
  | Lexer.Sym ">=" -> Some (Ge, 3, 3)
  | Lexer.Sym "|" -> need_54 state "bitwise operators"; Some (BOr, 4, 4)
  | Lexer.Sym "~" -> need_54 state "bitwise operators"; Some (BXor, 5, 5)
  | Lexer.Sym "&" -> need_54 state "bitwise operators"; Some (BAnd, 6, 6)
  | Lexer.Sym "<<" -> need_54 state "bitwise operators"; Some (Shl, 7, 7)
  | Lexer.Sym ">>" -> need_54 state "bitwise operators"; Some (Shr, 7, 7)
  | Lexer.Kw "and" -> Some (And, 2, 2)
  | Lexer.Kw "or" -> Some (Or, 1, 1)
  | _ -> None

let unary_prio = 12

let rec expr state = subexpr state 0

and subexpr state limit =
  let l = line state in
  let left =
    match tok state with
    | Lexer.Kw "not" -> adv state; Un (Not, subexpr state unary_prio, l)
    | Lexer.Sym "#" -> adv state; Un (Len, subexpr state unary_prio, l)
    | Lexer.Sym "~" -> need_54 state "bitwise operators"; adv state; Un (BNot, subexpr state unary_prio, l)
    | Lexer.Sym "-" ->
      adv state;
      (match subexpr state unary_prio with
       | Int n -> Int (Int64.neg n)
       | Float f -> Float (-.f)
       | e -> Un (Neg, e, l))
    | _ -> simple state
  in
  binloop state limit left

and binloop state limit left =
  match binop state (tok state) with
  | Some (op, lp, rp) when lp > limit ->
    let l = line state in
    adv state;
    let right = subexpr state rp in
    binloop state limit (Bin (op, left, right, l))
  | _ -> left

and simple state =
  let l = line state in
  match tok state with
  | Lexer.Int i -> adv state; Int i
  | Lexer.Float f -> adv state; Float f
  | Lexer.Str x -> adv state; Str x
  | Lexer.Kw "nil" -> adv state; Nil
  | Lexer.Kw "true" -> adv state; True
  | Lexer.Kw "false" -> adv state; False
  | Lexer.Sym "..." ->
    if not (List.hd state.vararg) then fail state "cannot use '...' outside a vararg function";
    adv state; Vararg
  | Lexer.Sym "{" -> table state
  | Lexer.Kw "function" -> adv state; Func (funcbody state l false)
  | _ -> suffixed state

and primary state =
  let l = line state in
  match tok state with
  | Lexer.Name n -> adv state; var_ref n l
  | Lexer.Sym "(" ->
    adv state;
    let e = expr state in
    expect_sym state ")";
    if is_multi e then Paren e else e
  | _ -> near state "unexpected symbol"

and suffixed state =
  let rec go e =
    let l = line state in
    match tok state with
    | Lexer.Sym "." -> adv state; let n = expect_name state in go (Index (e, Str n, l))
    | Lexer.Sym "[" -> adv state; let k = expr state in expect_sym state "]"; go (Index (e, k, l))
    | Lexer.Sym ":" ->
      adv state;
      let n = expect_name state in
      go (MethCall (e, n, callargs state, l))
    | Lexer.Sym ("(" | "{") | Lexer.Str _ -> go (Call (e, callargs state, l))
    | _ -> e
  in
  go (primary state)

and callargs state =
  match tok state with
  | Lexer.Str x -> adv state; [ Str x ]
  | Lexer.Sym "{" -> [ table state ]
  | _ ->
    expect_sym state "(";
    let args = if is_sym state ")" then [] else exprlist state in
    expect_sym state ")";
    args

and table state =
  expect_sym state "{";
  let rec fields acc =
    if is_sym state "}" then List.rev acc
    else begin
      let f = field state in
      if accept_sym state "," || accept_sym state ";" then fields (f :: acc)
      else List.rev (f :: acc)
    end
  in
  let fs = fields [] in
  expect_sym state "}";
  Table fs

and field state =
  match tok state, peek state with
  | Lexer.Sym "[", _ ->
    adv state;
    let k = expr state in
    expect_sym state "]";
    expect_sym state "=";
    Named (k, expr state)
  | Lexer.Name n, Lexer.Sym "=" -> adv state; adv state; Named (Str n, expr state)
  | _ -> Pos (expr state)

and exprlist state =
  let first = expr state in
  if accept_sym state "," then first :: exprlist state else [ first ]

and funcbody state l has_self =
  expect_sym state "(";
  let params = ref (if has_self then [ new_decl state "self" ] else []) in
  let is_va = ref false in
  if not (is_sym state ")") then begin
    let rec go () =
      (match tok state with
       | Lexer.Name n -> adv state; params := new_decl state n :: !params
       | Lexer.Sym "..." -> adv state; is_va := true
       | _ -> near state "parameter name expected");
      if (not !is_va) && accept_sym state "," then go ()
    in
    go ()
  end;
  expect_sym state ")";
  state.next_fid <- state.next_fid + 1;
  let fid = state.next_fid in
  state.vararg <- !is_va :: state.vararg;
  let body = block state in
  expect_kw state "end";
  state.vararg <- List.tl state.vararg;
  { fid; params = List.rev !params; vararg = !is_va; body; fline = l; upvals = [||] }

and block_end state =
  match tok state with
  | Lexer.Eof | Lexer.Kw ("end" | "else" | "elseif" | "until") -> true
  | _ -> false

and block state =
  let rec go acc =
    if block_end state then List.rev acc
    else if is_kw state "return" then List.rev (retstat state :: acc)
    else match stat state with Some st -> go (st :: acc) | None -> go acc
  in
  go []

and retstat state =
  let l = line state in
  adv state;
  let es = if block_end state || is_sym state ";" then [] else exprlist state in
  ignore (accept_sym state ";");
  Return (es, l)

and stat state =
  let l = line state in
  match tok state with
  | Lexer.Sym ";" -> adv state; None
  | Lexer.Kw "if" -> Some (ifstat state)
  | Lexer.Kw "while" ->
    adv state;
    let c = expr state in
    expect_kw state "do";
    let b = block state in
    expect_kw state "end";
    Some (While (c, b))
  | Lexer.Kw "do" ->
    adv state;
    let b = block state in
    expect_kw state "end";
    Some (Do b)
  | Lexer.Kw "for" -> Some (forstat state l)
  | Lexer.Kw "repeat" ->
    adv state;
    let b = block state in
    expect_kw state "until";
    Some (Repeat (b, expr state))
  | Lexer.Kw "function" -> adv state; Some (funcstat state l)
  | Lexer.Kw "local" ->
    adv state;
    if accept_kw state "function" then begin
      let d = new_decl state (expect_name state) in
      Some (LocalFunc (d, funcbody state l false))
    end else Some (localstat state l)
  | Lexer.Kw "break" -> adv state; Some Break
  | Lexer.Kw "goto" -> adv state; Some (Goto (expect_name state, l))
  | Lexer.Sym "::" ->
    adv state;
    let name = expect_name state in
    expect_sym state "::";
    Some (Label (name, l))
  | _ -> Some (exprstat state l)

and funcstat state l =
  let n = expect_name state in
  let target = ref (var_ref n l) in
  let has_self = ref false in
  while is_sym state "." do
    adv state;
    target := Index (!target, Str (expect_name state), l)
  done;
  if accept_sym state ":" then begin
    target := Index (!target, Str (expect_name state), l);
    has_self := true
  end;
  Assign ([ !target ], [ Func (funcbody state l !has_self) ], l)

and localstat state l =
  let rec names () =
    let d = new_decl state (expect_name state) in
    if accept_sym state "<" then begin
      if expect_name state <> "const" then fail state "only <const> attributes are supported";
      expect_sym state ">"
    end;
    if accept_sym state "," then d :: names () else [ d ]
  in
  let ds = names () in
  let es = if accept_sym state "=" then exprlist state else [] in
  Local (ds, es, l)

and exprstat state l =
  let e = suffixed state in
  if is_sym state "=" || is_sym state "," then begin
    let target e = match e with Var _ | Index _ -> e | _ -> near state "cannot assign to this expression" in
    let rec more acc =
      if accept_sym state "," then more (target (suffixed state) :: acc) else List.rev acc
    in
    let ts = more [ target e ] in
    expect_sym state "=";
    Assign (ts, exprlist state, l)
  end else
    match e with
    | Call _ | MethCall _ -> CallStmt e
    | _ -> near state "syntax error"

and ifstat state =
  adv state;
  let c = expr state in
  expect_kw state "then";
  let b = block state in
  let rec rest clauses =
    if accept_kw state "elseif" then begin
      let c = expr state in
      expect_kw state "then";
      let b = block state in
      rest ((c, b) :: clauses)
    end else if accept_kw state "else" then begin
      let e = block state in
      expect_kw state "end";
      (List.rev clauses, Some e)
    end else begin
      expect_kw state "end";
      (List.rev clauses, None)
    end
  in
  let cl, e = rest [ (c, b) ] in
  If (cl, e)

and forstat state l =
  adv state;
  let n1 = expect_name state in
  if accept_sym state "=" then begin
    let start = expr state in
    expect_sym state ",";
    let stop = expr state in
    let step = if accept_sym state "," then Some (expr state) else None in
    expect_kw state "do";
    let d = new_decl state n1 in
    let b = block state in
    expect_kw state "end";
    NumFor (d, start, stop, step, b, l)
  end else begin
    let rec names acc = if accept_sym state "," then names (new_decl state (expect_name state) :: acc) else List.rev acc in
    let ds = names [ new_decl state n1 ] in
    expect_kw state "in";
    let es = exprlist state in
    expect_kw state "do";
    let b = block state in
    expect_kw state "end";
    GenFor (ds, es, b, l)
  end

let parse ?(fid = 0) ?(next_id = 0) ?(next_fid = 0) (toks : Lexer.t array) : func * int * int =
  let state = { toks; p = 0; next_id; next_fid; vararg = [ true ] } in
  let body = block state in
  if tok state <> Lexer.Eof then near state "'<eof>' expected";
  ({ fid; params = []; vararg = true; body; fline = 1; upvals = [||] }, state.next_id, state.next_fid)
