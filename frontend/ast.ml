type res =
  | Unresolved
  | RLocal of int
  (* Closure slot index plus the original local id, so analysis can follow
     assignments made through captured variables. *)
  | RUpval of int * int
  | RStatic of int
  | RGlobal

type var_ref = { name : string; line : int; mutable res : res }
type decl = { dname : string; did : int }

type binop =
  | Add | Sub | Mul | Div | IDiv | Mod | Pow | Concat
  | Eq | Ne | Lt | Le | Gt | Ge | And | Or
  | BAnd | BOr | BXor | Shl | Shr

type unop = Neg | Not | Len | BNot

type expr =
  | Nil
  | True
  | False
  | Int of int64
  | Float of float
  | Str of string
  | Vararg
  | Var of var_ref
  | Index of expr * expr * int
  | Call of expr * expr list * int
  | MethCall of expr * string * expr list * int
  | Func of func
  | Paren of expr
  | Bin of binop * expr * expr * int
  | Un of unop * expr * int
  | Table of field list

and field = Pos of expr | Named of expr * expr

and stmt =
  | Local of decl list * expr list * int
  | Assign of expr list * expr list * int
  | CallStmt of expr
  | If of (expr * block) list * block option
  | While of expr * block
  | Repeat of block * expr
  | NumFor of decl * expr * expr * expr option * block * int
  | GenFor of decl list * expr list * block * int
  | Return of expr list * int
  | Break
  | Goto of string * int
  | Label of string * int
  | Do of block
  | LocalFunc of decl * func

and block = stmt list

and func = {
  fid : int;
  params : decl list;
  vararg : bool;
  body : block;
  fline : int;
  mutable upvals : int array;
}
