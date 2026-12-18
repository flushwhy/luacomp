open Ast

let requires (fn : func) : string list =
  let found = ref [] in
  let rec expr = function
    | Call (Var { name = "require"; _ }, [ Str s ], _) -> found := s :: !found
    | Call (fn, args, _) -> expr fn; List.iter expr args
    | MethCall (o, _, args, _) -> expr o; List.iter expr args
    | Index (o, k, _) -> expr o; expr k
    | Func fn -> block fn.body
    | Paren e -> expr e
    | Bin (_, a, b, _) -> expr a; expr b
    | Un (_, a, _) -> expr a
    | Table fields -> List.iter (function Pos e -> expr e | Named (k, v) -> expr k; expr v) fields
    | Nil | True | False | Int _ | Float _ | Str _ | Vararg | Var _ -> ()
  and stmt = function
    | Local (_, es, _) -> List.iter expr es
    | Assign (ts, es, _) -> List.iter expr ts; List.iter expr es
    | CallStmt e -> expr e
    | If (cl, els) -> List.iter (fun (c, b) -> expr c; block b) cl; Option.iter block els
    | While (c, b) -> expr c; block b
    | Repeat (b, c) -> block b; expr c
    | NumFor (_, a, b, c, body, _) -> expr a; expr b; Option.iter expr c; block body
    | GenFor (_, es, body, _) -> List.iter expr es; block body
    | Return (es, _) -> List.iter expr es
    | Break | Goto _ | Label _ -> ()
    | Do b -> block b
    | LocalFunc (_, fn) -> block fn.body
  and block b = List.iter stmt b in
  block fn.body;
  List.rev !found
