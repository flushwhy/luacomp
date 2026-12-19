open Frontend
open Ast

(* A deliberately small function shape: one relational return whose operands
   are parameters or literal-key fields of parameters. Calls that do not match
   keep the normal Lua closure path, so this is only a guarded fast entry. *)

type field_key =
  | StringKey of string
  | IntegerKey of int64

type operand =
  | Parameter of int
  | Field of int * field_key

type t = {
  relation : binop;
  left : operand;
  right : operand;
  line : int;
}

let strip_parens expression =
  let rec go current =
    match current with
    | Paren nested -> go nested
    | _ -> current
  in
  go expression

let parameter_index params did =
  let rec go index remaining =
    match remaining with
    | [] -> None
    | decl :: rest -> if decl.did = did then Some index else go (index + 1) rest
  in
  go 0 params

let parameter_operand params expression =
  match strip_parens expression with
  | Var { res = RLocal did; _ } -> parameter_index params did |> Option.map (fun index -> Parameter index)
  | _ -> None

let field_key expression =
  match strip_parens expression with
  | Str key -> Some (StringKey key)
  | Int value -> Some (IntegerKey value)
  | _ -> None

let operand params expression =
  match strip_parens expression with
  | Index (object_expression, key_expression, _) ->
    (match parameter_operand params object_expression, field_key key_expression with
     | Some (Parameter index), Some key -> Some (Field (index, key))
     | _ -> None)
  | other -> parameter_operand params other

let relation comparison = comparison.relation
let left_operand comparison = comparison.left
let right_operand comparison = comparison.right

let all_functions root =
  let seen = Hashtbl.create 16 in
  let found = ref [] in
  let add func =
    if not (Hashtbl.mem seen func.fid) then begin
      Hashtbl.add seen func.fid ();
      found := func :: !found
    end
  in
  let rec expression current =
    match current with
    | Index (object_expression, key_expression, _) ->
      expression object_expression;
      expression key_expression
    | Call (callee, arguments, _) ->
      expression callee;
      List.iter expression arguments
    | MethCall (object_expression, _, arguments, _) ->
      expression object_expression;
      List.iter expression arguments
    | Func func ->
      add func;
      block func.body
    | Paren nested -> expression nested
    | Bin (_, left_expression, right_expression, _) ->
      expression left_expression;
      expression right_expression
    | Un (_, operand_expression, _) -> expression operand_expression
    | Table fields ->
      List.iter
        (function Pos value -> expression value | Named (key, value) -> expression key; expression value)
        fields
    | Nil | True | False | Int _ | Float _ | Str _ | Vararg | Var _ -> ()
  and statement = function
    | Local (_, values, _) | Assign (_, values, _) | Return (values, _) -> List.iter expression values
    | CallStmt call -> expression call
    | If (branches, otherwise) ->
      List.iter (fun (condition, body) -> expression condition; block body) branches;
      Option.iter block otherwise
    | While (condition, body) -> expression condition; block body
    | Repeat (body, condition) -> block body; expression condition
    | NumFor (_, first, last, step, body, _) ->
      expression first;
      expression last;
      Option.iter expression step;
      block body
    | GenFor (_, values, body, _) -> List.iter expression values; block body
    | Do body -> block body
    | LocalFunc (_, func) -> add func; block func.body
    | Break | Goto _ | Label _ -> ()
  and block statements = List.iter statement statements
  in
  add root;
  block root.body;
  List.rev !found

let plan func =
  if func.vararg || Array.length func.upvals <> 0 || List.length func.params <> 2 then None
  else
    match func.body with
    | [ Return ([ expression ], line) ] ->
      (match strip_parens expression with
       | Bin ((Lt | Le | Gt | Ge) as relation, left_expression, right_expression, comparison_line) ->
         (match operand func.params left_expression, operand func.params right_expression with
          | Some left, Some right -> Some { relation; left; right; line = comparison_line }
          | _ -> None)
       | _ -> None)
    | _ -> None
