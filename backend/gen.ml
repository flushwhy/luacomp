open Frontend
open Ast
open Printf
open Emit

type multi = { count : string; extra : string }
type lvalue =
  | LVar of var_ref
  | LIndex of string * string * int * string option
  | LField of string * string * int * string option
  | LNum of string * string * Infer.ty * int * string option

(* A numeric operand for guarded arithmetic. Cached globals carry a hit flag:
   on a hit the cached tag and raw payload are known good, on a miss the boxed
   slot holds the real value and the generic checks/payloads are used instead. *)
type arith_opd = {
  slot : string;
  is_int : string;
  is_flt : string;
  payload_i : unit -> string;
  payload_d : unit -> string;
  known : (string * Infer.ty * string) option;
}

let is_multi = function Call _ | MethCall _ | Vararg -> true | _ -> false

let arithmetic_op = function
  | Add | Sub | Mul | Div | IDiv | Mod | Pow -> true
  | _ -> false

let split_multi exprs =
  match List.rev exprs with
  | last :: init when is_multi last -> (List.rev init, Some last)
  | _ -> (exprs, None)

let rec strip_parens = function
  | Paren inner -> strip_parens inner
  | other -> other

let field_call_shape = function
  | Call (callee, args, call_line) ->
    (match strip_parens callee with
     | Index (obj, Str key, field_line) -> Some (obj, key, field_line, args, call_line)
     | _ -> None)
  | _ -> None

let binop_fn = function
  | Add -> "lr_add" | Sub -> "lr_sub" | Mul -> "lr_mul" | Div -> "lr_div"
  | IDiv -> "lr_idiv" | Mod -> "lr_mod" | Pow -> "lr_pow" | Concat -> "lr_concat"
  | Eq -> "lr_eq" | Ne -> "lr_ne" | Lt | Gt -> "lr_lt" | Le | Ge -> "lr_le"
  | BAnd -> "lr_band" | BOr -> "lr_bor" | BXor -> "lr_bxor" | Shl -> "lr_shl" | Shr -> "lr_shr"
  | And | Or -> assert false

let static_fid fn_state = function
  | Var { res = RStatic id; _ } -> Some (Hashtbl.find fn_state.module_state.info.Resolve.statics id)
  | _ -> None

let ty_of fn_state e = Infer.type_of fn_state.module_state.infer e
let rec contains_global e =
  match e with
  | Var { res = RGlobal; _ } -> true
  | Bin (_, a, b, _) -> contains_global a || contains_global b
  | Un (_, a, _) -> contains_global a
  | Paren a -> contains_global a
  | Call (f, args, _) -> contains_global f || List.exists contains_global args
  | _ -> false

(* Globals stay on the boxed/guarded path: the typed cache is consulted inside
   guarded_arith, where a tag miss can still fall back to generic Lua semantics. *)
let numeric fn_state e =
  not (contains_global e) && match ty_of fn_state e with Infer.TInt | Infer.TFlt -> true | _ -> false
let same_typed a b = (a = Infer.TInt && b = Infer.TInt) || (a = Infer.TFlt && b = Infer.TFlt)

(* A typed signature guarantees exactly one scalar result. The arity check also
   protects TypedSide entries, whose inference pass keeps signatures for escaped
   functions without widening parameters at every call site. *)
let typed_call_plan fn_state e =
  match e with
  | Call (f, args, l) ->
    (match static_fid fn_state f with
     | Some fid ->
       (match static_call_sig fn_state.module_state fid with
        | Some (param_types, return_type, _)
          when List.length param_types = List.length args && List.for_all (numeric fn_state) args ->
          Some (f, args, l, return_type)
        | _ -> None)
     | None -> None)
  | _ -> None

let new_i64_slot fn_state =
  let n = sprintf "%%q%d" (fresh fn_state) in
  bprintf fn_state.allocas "  %s = alloca i64, align 8\n" n;
  ins fn_state "store i64 0, ptr %s" n;
  n

let typed_global_ty fn_state name =
  match Hashtbl.find_opt fn_state.module_state.infer.gtys name with
  | Some (Infer.TInt | Infer.TFlt) as t -> t
  | _ -> None

let describe = function
  | Var { res = RGlobal; name; _ } -> Some (sprintf "global '%s'" name)
  | Var { res = RLocal _; name; _ } -> Some (sprintf "local '%s'" name)
  | Var { name; _ } -> Some (sprintf "upvalue '%s'" name)
  | Index (_, Str k, _) -> Some (sprintf "field '%s'" k)
  | _ -> None

let rec expr fn_state (e : expr) : string =
  match e with
  | ( Bin ((Add | Sub | Mul | Div | Pow | IDiv | Mod), _, _, _)
    | Un (Neg, _, _)
    | Call (Var { res = RStatic _; _ }, _, _) )
    when numeric fn_state e ->
    box_typed fn_state (ty_of fn_state e) (num fn_state e)
  | Nil -> let p = new_slot fn_state in set_nil fn_state p; p
  | True -> let p = new_slot fn_state in set_tagged fn_state p 1 "i64" "1"; p
  | False -> let p = new_slot fn_state in set_tagged fn_state p 1 "i64" "0"; p
  | Int n -> let p = new_slot fn_state in set_tagged fn_state p 2 "i64" (Int64.to_string n); p
  | Float f ->
    let p = new_slot fn_state in
    set_tagged fn_state p 3 "double" (sprintf "0x%016Lx" (Int64.bits_of_float f));
    p
  | Str s -> key_const fn_state.module_state s
  | Var r -> var_get fn_state r
  | Paren e -> expr fn_state e
  | Index (o, (Str _ as k), l) ->
    let obj = expr fn_state o in
    let key = expr fn_state k in
    string_index_slot fn_state obj key l (describe o)
  | Index (o, k, l) when numeric fn_state k ->
    let obj = expr fn_state o in
    let kv = num fn_state k in
    let r = new_slot fn_state in
    set_site fn_state l (describe o) None;
    (match ty_of fn_state k with
     | Infer.TInt -> table_get_i fn_state obj kv r
     | _ -> ins fn_state "call void @lr_getd(ptr %s, ptr %s, double %s)" r obj kv);
    r
  | Index (o, k, l) ->
    let obj = expr fn_state o in
    let key = expr fn_state k in
    let r = new_slot fn_state in
    set_site fn_state l (describe o) None;
    guarded_runtime_string_access fn_state obj key l
      (fun node ->
        let v = reg fn_state in
        ins fn_state "%s = load %%V, ptr %s" v (offset_ptr fn_state node 16);
        ins fn_state "store %%V %s, ptr %s" v r)
      (fun () -> ins fn_state "call void @lr_index(ptr %s, ptr %s, ptr %s)" r obj key);
    r
  | Call _ | MethCall _ ->
    let n = call_raw fn_state e in
    let r = new_slot fn_state in
    ins fn_state "call void @lr_first(ptr %s, i32 %s)" r n;
    r
  | Vararg ->
    let r = new_slot fn_state in
    ins fn_state "call void @lr_va_get(ptr %s, ptr %%va, i32 %%nva, i32 0)" r;
    r
  | Func f -> func_value fn_state f
  | Table fields ->
    (match Bake.table fields with
     | Some blob when String.length blob >= 40 ->
       let sym = bake_const fn_state.module_state blob in
       let t = reg fn_state in
       ins fn_state "%s = call ptr @lr_table_from_data(ptr %s)" t sym;
       let v = new_slot fn_state in
       set_tagged fn_state v 5 "ptr" t;
       v
     | _ -> table_ctor fn_state fields)
  | Un (Len, a, l) ->
    let obj = expr fn_state a in
    let r = new_slot fn_state in
    set_site fn_state l (describe a) None;
    let n = fresh fn_state in
    let tab = sprintf "LenTab%d" n in
    let fast = sprintf "LenFast%d" n in
    let slow = sprintf "LenSlow%d" n in
    let join = sprintf "LenJoin%d" n in
    ignore (plain_table_check fn_state obj tab fast slow);
    label fn_state fast;
    let len = reg fn_state in
    ins fn_state "%s = call i64 @lr_len_i(ptr %s)" len obj;
    set_tagged fn_state r 2 "i64" len;
    term fn_state "br label %%%s" join;
    label fn_state slow;
    ins fn_state "call void @lr_len(ptr %s, ptr %s)" r obj;
    term fn_state "br label %%%s" join;
    label fn_state join;
    r
  | Un (op, a, l) ->
    let x = expr fn_state a in
    let r = new_slot fn_state in
    set_site fn_state l (describe a) None;
    let f = match op with Neg -> "lr_neg" | Not -> "lr_not" | BNot -> "lr_bnot" in
    ins fn_state "call void @%s(ptr %s, ptr %s)" f r x;
    r
  | Bin ((And | Or) as op, a, b, _) -> short_circuit fn_state op a b
  | Bin ((Lt | Le | Gt | Ge) as op, a, b, line)
    when table_access_expr a <> None || table_access_expr b <> None ->
    (* Returned comparisons need a boxed boolean; conditions use the same
       helper but keep its unboxed i1 result. *)
    let evaluated_left = expr fn_state a in
    let evaluated_right = expr fn_state b in
    let swapped = op = Gt || op = Ge in
    let compare_left = if swapped then evaluated_right else evaluated_left in
    let compare_right = if swapped then evaluated_left else evaluated_right in
    let normalized_op = match op with Gt -> Lt | Ge -> Le | other -> other in
    relational_compare_value fn_state normalized_op compare_left compare_right line (describe a) (describe b)
  | Bin (op, a, b, l) when arithmetic_op op ->
    let left = make_operand fn_state a in
    let right = make_operand fn_state b in
    guarded_arith fn_state op left right l (describe a) (describe b)
  | Bin (op, a, b, l) ->
    let x = expr fn_state a in
    let y = expr fn_state b in
    let r = new_slot fn_state in
    let p, q = match op with Gt | Ge -> (y, x) | _ -> (x, y) in
    set_site fn_state l (describe a) (describe b);
    ins fn_state "call void @%s(ptr %s, ptr %s, ptr %s)" (binop_fn op) r p q;
    r

and short_circuit fn_state op a b =
  let r = new_slot fn_state in
  let n = fresh fn_state in
  let rhs = sprintf "Lrhs%d" n and fin = sprintf "Lend%d" n in
  copy fn_state r (expr fn_state a);
  let c = truthy fn_state r in
  if op = And then term fn_state "br i1 %s, label %%%s, label %%%s" c rhs fin
  else term fn_state "br i1 %s, label %%%s, label %%%s" c fin rhs;
  label fn_state rhs;
  copy fn_state r (expr fn_state b);
  label fn_state fin;
  r

and var_get fn_state (r : var_ref) =
  match r.res with
  | RLocal id when typed_local fn_state id -> box_typed fn_state (local_ty fn_state id) (load_typed fn_state id)
  | RLocal id -> local_ptr fn_state id
  | RUpval (index, _) -> upval_ptr fn_state index
  | RStatic id -> func_const fn_state.module_state (Hashtbl.find fn_state.module_state.info.Resolve.statics id)
  | RGlobal ->
    let t = new_slot fn_state in
    let key = key_const fn_state.module_state r.name in
    ins fn_state "call void @lr_getglobal_c(ptr %s, ptr %s, ptr %s)" t key (global_cache fn_state.module_state key);
    t
  | Unresolved -> failwith "internal error: unresolved variable"

(* ---- unboxed numbers and conditions ---- *)

and num fn_state e : string =
  match e with
  | Int n -> Int64.to_string n
  | Float f -> sprintf "0x%016Lx" (Int64.bits_of_float f)
  | Paren e -> num fn_state e
  | Var { res = RLocal id; _ } when typed_local fn_state id -> load_typed fn_state id
  | Var { res = RLocal id; _ } when guarded_local fn_state id ->
    payload_load fn_state (local_ty fn_state id) (local_ptr fn_state id)
  | Var { res = RUpval (index, id); _ } when guarded_local fn_state id ->
    payload_load fn_state (local_ty fn_state id) (upval_ptr fn_state index)
  | Un (Neg, a, _) ->
    let x = num fn_state a in
    let r = reg fn_state in
    if ty_of fn_state a = Infer.TInt then ins fn_state "%s = sub i64 0, %s" r x
    else ins fn_state "%s = fneg double %s" r x;
    r
  | Un (BNot, a, _) ->
    let x = num fn_state a in
    let ta = box_typed fn_state (ty_of fn_state a) x in
    let dst = new_slot fn_state in
    ins fn_state "call void @lr_bnot(ptr %s, ptr %s)" dst ta;
    payload_load fn_state Infer.TInt dst
  | Bin (op, a, b, l) -> num_bin fn_state op a b l
  | Call (f, args, l) -> fst (typed_call fn_state f args l)
  | _ -> failwith "internal error: not a numeric expression"

and typed_call fn_state f args l =
  let fid = match static_fid fn_state f with Some fid -> fid | None -> failwith "internal error: untyped call" in
  match static_call_sig fn_state.module_state fid with
  | None -> failwith "internal error: no typed signature"
  | Some (param_types, return_type, symbol) ->
    let regs = List.rev (List.fold_left (fun acc a -> num fn_state a :: acc) [] args) in
    let argl = String.concat ", " (List.map2 (fun t r -> sprintf "%s %s" (llty t) r) param_types regs) in
    let r = reg fn_state in
    set_site fn_state l None None;
    ins fn_state "%s = call %s %s(%s)" r (llty return_type) symbol argl;
    (r, return_type)

and num_bin fn_state op a b line =
  match op with
  | And ->
    (* a is numeric, hence always truthy: the result is b. *)
    ignore (num fn_state a);
    num fn_state b
  | Or ->
    (* a is numeric, hence always truthy: short-circuit to a. *)
    num fn_state a
  | BAnd | BOr | BXor | Shl | Shr ->
    (* The runtime helpers own shift-count and coercion semantics; box the
       operands, call the helper, and read back the integer payload. *)
    let x = num fn_state a in
    let y = num fn_state b in
    let ta = box_typed fn_state (ty_of fn_state a) x in
    let tb = box_typed fn_state (ty_of fn_state b) y in
    let dst = new_slot fn_state in
    set_site fn_state line None None;
    let name = match op with BAnd -> "band" | BOr -> "bor" | BXor -> "bxor" | Shl -> "shl" | Shr -> "shr" | _ -> assert false in
    ins fn_state "call void @lr_%s(ptr %s, ptr %s, ptr %s)" name dst ta tb;
    payload_load fn_state Infer.TInt dst
  | _ ->
  let ta = ty_of fn_state a and tb = ty_of fn_state b in
  let x = num fn_state a in
  let y = num fn_state b in
  let r = reg fn_state in
  (match Infer.arith op ta tb with
   | Infer.TInt ->
     (match op with
      | Add -> ins fn_state "%s = add i64 %s, %s" r x y
      | Sub -> ins fn_state "%s = sub i64 %s, %s" r x y
      | Mul -> ins fn_state "%s = mul i64 %s, %s" r x y
      | IDiv -> set_site fn_state line None None; ins fn_state "%s = call i64 @lr_idiv_i(i64 %s, i64 %s)" r x y
      | _ -> set_site fn_state line None None; ins fn_state "%s = call i64 @lr_mod_i(i64 %s, i64 %s)" r x y)
   | _ ->
     let xd = to_double fn_state ta x in
     let yd = to_double fn_state tb y in
     (match op with
      | Add -> ins fn_state "%s = fadd double %s, %s" r xd yd
      | Sub -> ins fn_state "%s = fsub double %s, %s" r xd yd
      | Mul -> ins fn_state "%s = fmul double %s, %s" r xd yd
      | Div -> ins fn_state "%s = fdiv double %s, %s" r xd yd
      | Pow -> ins fn_state "%s = call double @llvm.pow.f64(double %s, double %s)" r xd yd
      | IDiv ->
        let q = reg fn_state in
        ins fn_state "%s = fdiv double %s, %s" q xd yd;
        ins fn_state "%s = call double @llvm.floor.f64(double %s)" r q
      | _ -> ins fn_state "%s = call double @lr_mod_f(double %s, double %s)" r xd yd));
  r

and relational_compare_slots fn_state op left_slot right_slot line left_desc right_desc =
  let unique_id = fresh fn_state in
  let integer_path = sprintf "Lcmpint%d" unique_id in
  let float_check = sprintf "Lcmpfloatcheck%d" unique_id in
  let float_path = sprintf "Lcmpfloat%d" unique_id in
  let slow_path = sprintf "Lcmpslow%d" unique_id in
  let join_path = sprintf "Lcmpjoin%d" unique_id in
  let result_slot = alloca_raw fn_state "i1" in

  (* The operands are already evaluated once. Only the comparison itself can
     fall back, so the error site is set here rather than in each branch. *)
  set_site fn_state line left_desc right_desc;

  let left_tag = tag_of fn_state left_slot in
  let right_tag = tag_of fn_state right_slot in
  let left_is_integer = reg fn_state in
  let right_is_integer = reg fn_state in
  let both_integer = reg fn_state in
  ins fn_state "%s = icmp eq i64 %s, 2" left_is_integer left_tag;
  ins fn_state "%s = icmp eq i64 %s, 2" right_is_integer right_tag;
  ins fn_state "%s = and i1 %s, %s" both_integer left_is_integer right_is_integer;
  term fn_state "br i1 %s, label %%%s, label %%%s" both_integer integer_path float_check;

  label fn_state integer_path;
  let left_integer = i64_payload fn_state left_slot in
  let right_integer = i64_payload fn_state right_slot in
  let integer_result = reg fn_state in
  let integer_predicate = if op = Lt then "slt" else "sle" in
  ins fn_state "%s = icmp %s i64 %s, %s" integer_result integer_predicate left_integer right_integer;
  ins fn_state "store i1 %s, ptr %s" integer_result result_slot;
  term fn_state "br label %%%s" join_path;

  label fn_state float_check;
  let left_is_float = reg fn_state in
  let right_is_float = reg fn_state in
  let both_float = reg fn_state in
  ins fn_state "%s = icmp eq i64 %s, 3" left_is_float left_tag;
  ins fn_state "%s = icmp eq i64 %s, 3" right_is_float right_tag;
  ins fn_state "%s = and i1 %s, %s" both_float left_is_float right_is_float;
  term fn_state "br i1 %s, label %%%s, label %%%s" both_float float_path slow_path;

  label fn_state float_path;
  let left_float = dbl_payload fn_state left_slot in
  let right_float = dbl_payload fn_state right_slot in
  let float_result = reg fn_state in
  let float_predicate = if op = Lt then "olt" else "ole" in
  ins fn_state "%s = fcmp %s double %s, %s" float_result float_predicate left_float right_float;
  ins fn_state "store i1 %s, ptr %s" float_result result_slot;
  term fn_state "br label %%%s" join_path;

  label fn_state slow_path;
  let slow_value = new_slot fn_state in
  ins fn_state "call void @%s(ptr %s, ptr %s, ptr %s)" (binop_fn op) slow_value left_slot right_slot;
  let slow_result = truthy fn_state slow_value in
  ins fn_state "store i1 %s, ptr %s" slow_result result_slot;
  term fn_state "br label %%%s" join_path;

  label fn_state join_path;
  let final_result = reg fn_state in
  ins fn_state "%s = load i1, ptr %s" final_result result_slot;
  final_result

and relational_compare_value fn_state op left_slot right_slot line left_desc right_desc =
  let condition = relational_compare_slots fn_state op left_slot right_slot line left_desc right_desc in
  let boolean_slot = new_slot fn_state in
  let boolean_bits = reg fn_state in
  ins fn_state "%s = zext i1 %s to i64" boolean_bits condition;
  set_tagged fn_state boolean_slot 1 "i64" boolean_bits;
  boolean_slot

and numeric_payload_as_double fn_state value_slot tag =
  let is_integer = reg fn_state in
  let integer_bits = i64_payload fn_state value_slot in
  let integer_double = reg fn_state in
  let float_bits = dbl_payload fn_state value_slot in
  let result = reg fn_state in
  ins fn_state "%s = icmp eq i64 %s, 2" is_integer tag;
  ins fn_state "%s = sitofp i64 %s to double" integer_double integer_bits;
  ins fn_state "%s = select i1 %s, double %s, double %s" result is_integer integer_double float_bits;
  result

and plain_operand fn_state slot =
  let tag = tag_of fn_state slot in
  let is_int = reg fn_state in
  let is_flt = reg fn_state in
  ins fn_state "%s = icmp eq i64 %s, 2" is_int tag;
  ins fn_state "%s = icmp eq i64 %s, 3" is_flt tag;
  { slot; is_int; is_flt;
    payload_i = (fun () -> i64_payload fn_state slot);
    payload_d = (fun () -> numeric_payload_as_double fn_state slot tag);
    known = None }

and typed_global_operand fn_state name ty =
  let slot = new_slot fn_state in
  set_nil fn_state slot;
  let out = new_i64_slot fn_state in
  let key = key_const fn_state.module_state name in
  let cache = global_cache fn_state.module_state key in
  let expected = if ty = Infer.TInt then "2" else "3" in
  let hit32 = reg fn_state in
  ins fn_state "%s = call i32 @lr_getglobal_typed(ptr %s, ptr %s, ptr %s, i64 %s, ptr %s)"
    hit32 slot key cache expected out;
  let hit = reg fn_state in
  ins fn_state "%s = icmp eq i32 %s, 1" hit hit32;
  let cached_bits = reg fn_state in
  ins fn_state "%s = load i64, ptr %s" cached_bits out;
  let real_tag = tag_of fn_state slot in
  let real_int = reg fn_state in
  let real_flt = reg fn_state in
  ins fn_state "%s = icmp eq i64 %s, 2" real_int real_tag;
  ins fn_state "%s = icmp eq i64 %s, 3" real_flt real_tag;
  let const_int = if ty = Infer.TInt then "true" else "false" in
  let const_flt = if ty = Infer.TFlt then "true" else "false" in
  let is_int = reg fn_state in
  let is_flt = reg fn_state in
  ins fn_state "%s = select i1 %s, i1 %s, i1 %s" is_int hit const_int real_int;
  ins fn_state "%s = select i1 %s, i1 %s, i1 %s" is_flt hit const_flt real_flt;
  let payload_i () =
    let real = i64_payload fn_state slot in
    let r = reg fn_state in
    ins fn_state "%s = select i1 %s, i64 %s, i64 %s" r hit cached_bits real;
    r
  in
  let payload_d () =
    let cached = reg fn_state in
    if ty = Infer.TInt then ins fn_state "%s = sitofp i64 %s to double" cached cached_bits
    else ins fn_state "%s = bitcast i64 %s to double" cached cached_bits;
    let real = numeric_payload_as_double fn_state slot real_tag in
    let r = reg fn_state in
    ins fn_state "%s = select i1 %s, double %s, double %s" r hit cached real;
    r
  in
  { slot; is_int; is_flt; payload_i; payload_d; known = Some (hit, ty, cached_bits) }

and scalar_operand fn_state ty bits =
  let slot = box_typed fn_state ty bits in
  let is_int = if ty = Infer.TInt then "true" else "false" in
  let is_flt = if ty = Infer.TFlt then "true" else "false" in
  let int_bits = if ty = Infer.TInt then bits else "0" in
  { slot; is_int; is_flt;
    payload_i = (fun () -> int_bits);
    payload_d = (fun () -> to_double fn_state ty bits);
    known = Some ("true", ty, int_bits) }

and make_operand fn_state e =
  match e with
  | Var { res = RGlobal; name; _ } ->
    (match typed_global_ty fn_state name with
     | Some ty -> typed_global_operand fn_state name ty
     | None -> plain_operand fn_state (expr fn_state e))
  | Var { res = RLocal id; _ } when typed_local fn_state id ->
    scalar_operand fn_state (local_ty fn_state id) (load_typed fn_state id)
  | _ -> plain_operand fn_state (expr fn_state e)

and guarded_arith fn_state op left right line left_desc right_desc =
  let unique_id = fresh fn_state in
  let integer_path = sprintf "Lazyint%d" unique_id in
  let float_check = sprintf "Lazyfltchk%d" unique_id in
  let fast_path = sprintf "Lazyfast%d" unique_id in
  let generic_path = sprintf "Lazygeneric%d" unique_id in
  let float_path = sprintf "Lazyflt%d" unique_id in
  let slow_path = sprintf "Lazyslow%d" unique_id in
  let join_path = sprintf "Lazyjoin%d" unique_id in
  let result_slot = new_slot fn_state in
  let has_integer_path = match op with Add | Sub | Mul | IDiv | Mod -> true | _ -> false in

  (* When both operands are known integer scalars, the cache hit guard is the
     only check needed; add/sub/mul cannot raise a Lua error, so the whole
     guarded tag-check machinery is skipped on the common path. *)
  (match left.known, right.known with
   | Some (left_hit, Infer.TInt, left_bits), Some (right_hit, Infer.TInt, right_bits)
     when not !Lexer.lua51 && (op = Add || op = Sub || op = Mul) ->
     let ok = reg fn_state in
     ins fn_state "%s = and i1 %s, %s" ok left_hit right_hit;
     term fn_state "br i1 %s, label %%%s, label %%%s" ok fast_path generic_path;
     label fn_state fast_path;
     let fast_result = reg fn_state in
     (match op with
      | Add -> ins fn_state "%s = add i64 %s, %s" fast_result left_bits right_bits
      | Sub -> ins fn_state "%s = sub i64 %s, %s" fast_result left_bits right_bits
      | Mul -> ins fn_state "%s = mul i64 %s, %s" fast_result left_bits right_bits
      | _ -> assert false);
     set_tagged fn_state result_slot 2 "i64" fast_result;
     term fn_state "br label %%%s" join_path;
     label fn_state generic_path
   | _ -> ());

  (* Operands are evaluated once, in source order. Only the operation itself
     can fall back, so the error site is set here rather than in each branch. *)
  set_site fn_state line left_desc right_desc;

  let left_numeric = reg fn_state in
  let right_numeric = reg fn_state in
  let both_integer = reg fn_state in
  let both_numeric = reg fn_state in
  ins fn_state "%s = or i1 %s, %s" left_numeric left.is_int left.is_flt;
  ins fn_state "%s = or i1 %s, %s" right_numeric right.is_int right.is_flt;
  ins fn_state "%s = and i1 %s, %s" both_integer left.is_int right.is_int;
  ins fn_state "%s = and i1 %s, %s" both_numeric left_numeric right_numeric;

  (* Lua 5.1 has no integer arithmetic, and division/power always produce
     floats in both dialects. Those cases go straight through the float path. *)
  if not !Lexer.lua51 && has_integer_path then begin
    term fn_state "br i1 %s, label %%%s, label %%%s" both_integer integer_path float_check;
    label fn_state integer_path;
    let left_integer = left.payload_i () in
    let right_integer = right.payload_i () in
    let integer_result = reg fn_state in
    (match op with
     | Add -> ins fn_state "%s = add i64 %s, %s" integer_result left_integer right_integer
     | Sub -> ins fn_state "%s = sub i64 %s, %s" integer_result left_integer right_integer
     | Mul -> ins fn_state "%s = mul i64 %s, %s" integer_result left_integer right_integer
     | IDiv -> ins fn_state "%s = call i64 @lr_idiv_i(i64 %s, i64 %s)" integer_result left_integer right_integer
     | Mod -> ins fn_state "%s = call i64 @lr_mod_i(i64 %s, i64 %s)" integer_result left_integer right_integer
     | _ -> assert false);
    set_tagged fn_state result_slot 2 "i64" integer_result;
    term fn_state "br label %%%s" join_path;
    label fn_state float_check
  end;
  term fn_state "br i1 %s, label %%%s, label %%%s" both_numeric float_path slow_path;

  label fn_state float_path;
  let left_double = left.payload_d () in
  let right_double = right.payload_d () in
  let float_result = reg fn_state in
  (match op with
   | Add -> ins fn_state "%s = fadd double %s, %s" float_result left_double right_double
   | Sub -> ins fn_state "%s = fsub double %s, %s" float_result left_double right_double
   | Mul -> ins fn_state "%s = fmul double %s, %s" float_result left_double right_double
   | Div -> ins fn_state "%s = fdiv double %s, %s" float_result left_double right_double
   | Pow -> ins fn_state "%s = call double @llvm.pow.f64(double %s, double %s)" float_result left_double right_double
   | IDiv ->
     let quotient = reg fn_state in
     ins fn_state "%s = fdiv double %s, %s" quotient left_double right_double;
     ins fn_state "%s = call double @llvm.floor.f64(double %s)" float_result quotient
   | Mod -> ins fn_state "%s = call double @lr_mod_f(double %s, double %s)" float_result left_double right_double
   | _ -> assert false);
  set_tagged fn_state result_slot 3 "double" float_result;
  term fn_state "br label %%%s" join_path;

  label fn_state slow_path;
  ins fn_state "call void @%s(ptr %s, ptr %s, ptr %s)" (binop_fn op) result_slot left.slot right.slot;
  term fn_state "br label %%%s" join_path;

  label fn_state join_path;
  result_slot

and fast_field_slot fn_state fallback index field_key =
  let argument = sprintf "%%a%d" index in
  let destination = new_slot fn_state in
  let unique_id = fresh fn_state in
  let tab = sprintf "LfastTab%d" unique_id in
  let body = sprintf "LfastBody%d" unique_id in
  let join = sprintf "LfastJoin%d" unique_id in
  match field_key with
  | Fastcmp.IntegerKey value ->
    let numeric_key = Int64.to_string value in
    let found = sprintf "LfastFound%d" unique_id in
    let table_pointer = plain_table_check fn_state argument tab body fallback in
    label fn_state body;
    let inside = array_in_range fn_state table_pointer numeric_key in
    term fn_state "br i1 %s, label %%%s, label %%%s" inside found fallback;
    label fn_state found;
    let value_pointer = array_slot fn_state table_pointer numeric_key in
    let loaded = reg fn_state in
    ins fn_state "%s = load %%V, ptr %s" loaded value_pointer;
    ins fn_state "store %%V %s, ptr %s" loaded destination;
    term fn_state "br label %%%s" join;
    label fn_state join;
    destination
  | Fastcmp.StringKey key ->
    let key_value = key_const fn_state.module_state key in
    let table_pointer = plain_table_check fn_state argument tab body fallback in
    label fn_state body;
    let node_size = reg fn_state in
    ins fn_state "%s = load i64, ptr %s" node_size (offset_ptr fn_state table_pointer 32);
    string_probe fn_state table_pointer node_size key_value ~found:join ~slow:fallback
      (fun node ->
        let loaded = reg fn_state in
        ins fn_state "%s = load %%V, ptr %s" loaded (offset_ptr fn_state node 16);
        ins fn_state "store %%V %s, ptr %s" loaded destination);
    label fn_state join;
    destination

and fast_operand fn_state fallback = function
  | Fastcmp.Parameter index -> sprintf "%%a%d" index
  | Fastcmp.Field (index, field_key) -> fast_field_slot fn_state fallback index field_key

and fast_comparison_body fn_state comparison =
  let fallback = sprintf "LfastFallback%d" (fresh fn_state) in
  let left_slot = fast_operand fn_state fallback (Fastcmp.left_operand comparison) in
  let right_slot = fast_operand fn_state fallback (Fastcmp.right_operand comparison) in
  let relation = Fastcmp.relation comparison in
  let swapped = relation = Gt || relation = Ge in
  let compare_left = if swapped then right_slot else left_slot in
  let compare_right = if swapped then left_slot else right_slot in
  let normalized = match relation with Gt -> Lt | Ge -> Le | other -> other in
  let unique_id = fresh fn_state in
  let integer_path = sprintf "LfastInteger%d" unique_id in
  let float_check = sprintf "LfastFloatCheck%d" unique_id in
  let float_path = sprintf "LfastFloat%d" unique_id in

  (* A fast result is 1 for false and 2 for true. Zero asks the normal
     closure to run, which restores metatables, mixed numbers, and errors. *)
  let left_tag = tag_of fn_state compare_left in
  let right_tag = tag_of fn_state compare_right in
  let left_is_integer = reg fn_state in
  let right_is_integer = reg fn_state in
  let both_integer = reg fn_state in
  ins fn_state "%s = icmp eq i64 %s, 2" left_is_integer left_tag;
  ins fn_state "%s = icmp eq i64 %s, 2" right_is_integer right_tag;
  ins fn_state "%s = and i1 %s, %s" both_integer left_is_integer right_is_integer;
  term fn_state "br i1 %s, label %%%s, label %%%s" both_integer integer_path float_check;

  label fn_state integer_path;
  let left_integer = i64_payload fn_state compare_left in
  let right_integer = i64_payload fn_state compare_right in
  let integer_test = reg fn_state in
  let integer_predicate = if normalized = Lt then "slt" else "sle" in
  ins fn_state "%s = icmp %s i64 %s, %s" integer_test integer_predicate left_integer right_integer;
  let integer_bits = reg fn_state in
  let integer_result = reg fn_state in
  ins fn_state "%s = zext i1 %s to i32" integer_bits integer_test;
  ins fn_state "%s = add i32 %s, 1" integer_result integer_bits;
  term fn_state "ret i32 %s" integer_result;

  label fn_state float_check;
  let left_is_float = reg fn_state in
  let right_is_float = reg fn_state in
  let both_float = reg fn_state in
  ins fn_state "%s = icmp eq i64 %s, 3" left_is_float left_tag;
  ins fn_state "%s = icmp eq i64 %s, 3" right_is_float right_tag;
  ins fn_state "%s = and i1 %s, %s" both_float left_is_float right_is_float;
  term fn_state "br i1 %s, label %%%s, label %%%s" both_float float_path fallback;

  label fn_state float_path;
  let left_float = dbl_payload fn_state compare_left in
  let right_float = dbl_payload fn_state compare_right in
  let float_test = reg fn_state in
  let float_predicate = if normalized = Lt then "olt" else "ole" in
  ins fn_state "%s = fcmp %s double %s, %s" float_test float_predicate left_float right_float;
  let float_bits = reg fn_state in
  let float_result = reg fn_state in
  ins fn_state "%s = zext i1 %s to i32" float_bits float_test;
  ins fn_state "%s = add i32 %s, 1" float_result float_bits;
  term fn_state "ret i32 %s" float_result;

  label fn_state fallback;
  term fn_state "ret i32 0"

and cond fn_state e : string =
  match e with
  | True -> "true"
  | False -> "false"
  | Un (Not, a, _) ->
    let c = cond fn_state a in
    let r = reg fn_state in
    ins fn_state "%s = xor i1 %s, true" r c;
    r
  | Bin ((Lt | Le | Gt | Ge | Eq | Ne) as op, a, b, _) when same_typed (ty_of fn_state a) (ty_of fn_state b) ->
    let x = num fn_state a in
    let y = num fn_state b in
    let r = reg fn_state in
    if ty_of fn_state a = Infer.TInt then begin
      let c = match op with Lt -> "slt" | Le -> "sle" | Gt -> "sgt" | Ge -> "sge" | Eq -> "eq" | _ -> "ne" in
      ins fn_state "%s = icmp %s i64 %s, %s" r c x y
    end else begin
      let c = match op with Lt -> "olt" | Le -> "ole" | Gt -> "ogt" | Ge -> "oge" | Eq -> "oeq" | _ -> "une" in
      ins fn_state "%s = fcmp %s double %s, %s" r c x y
    end;
    r
  | Bin ((Lt | Le | Gt | Ge) as op, a, b, line)
    when table_access_expr a <> None || table_access_expr b <> None ->
    (* Keep Lua's left-to-right evaluation order even when the operator needs
       its operands swapped for the numeric fast path. *)
    let evaluated_left = expr fn_state a in
    let evaluated_right = expr fn_state b in
    let swapped = op = Gt || op = Ge in
    let compare_left = if swapped then evaluated_right else evaluated_left in
    let compare_right = if swapped then evaluated_left else evaluated_right in
    let normalized_op = match op with Gt -> Lt | Ge -> Le | other -> other in
    relational_compare_slots fn_state normalized_op compare_left compare_right line (describe a) (describe b)
  | _ -> truthy fn_state (expr fn_state e)

(* ---- calls ---- *)

and multi fn_state e =
  match e with
  | Vararg -> { count = "%nva"; extra = "%va" }
  | _ -> { count = call_raw fn_state e; extra = "null" }

and fill_args_capacity fn_state first fixed capacity =
  let arr = alloc_array fn_state capacity in
  let i = ref 0 in
  let put v = copy fn_state (elem fn_state arr !i) v; incr i in
  Option.iter put first;
  List.iter (fun e -> put (expr fn_state e)) fixed;
  (arr, !i)

and fill_args fn_state first fixed =
  let k = List.length fixed + (if first = None then 0 else 1) in
  let arr, _ = fill_args_capacity fn_state first fixed k in
  (arr, k)

and call_with fn_state callee first args line desc =
  let fixed, last = split_multi args in
  let flat = match last with Some e -> typed_call_plan fn_state e | None -> None in
  let base = List.length fixed + (if first = None then 0 else 1) in
  let capacity = base + (match flat with None -> 0 | Some _ -> 1) in
  let arr, used = fill_args_capacity fn_state first fixed capacity in
  set_site fn_state line desc None;
  let n = reg fn_state in
  (match flat with
   | Some (f, flat_args, l, return_type) ->
     let r, _ = typed_call fn_state f flat_args l in
     copy fn_state (elem fn_state arr used) (box_typed fn_state return_type r);
     ins fn_state "%s = call i32 @lr_call(ptr %s, ptr %s, i32 %d)" n callee arr (used + 1)
   | None ->
     (match last with
      | None -> ins fn_state "%s = call i32 @lr_call(ptr %s, ptr %s, i32 %d)" n callee arr used
      | Some m ->
        let multi_result = multi fn_state m in
        ins fn_state "%s = call i32 @lr_call_ext(ptr %s, ptr %s, i32 %d, ptr %s, i32 %s)"
          n callee arr used multi_result.extra multi_result.count));
  n

and fill_scalar_args fn_state args =
  let count = List.length args in
  let arr = alloc_array fn_state count in
  List.iteri
    (fun index arg ->
       let destination = elem fn_state arr index in
       box_typed_into fn_state destination (ty_of fn_state arg) (num fn_state arg))
    args;
  (arr, count)

(* Eligible field calls read the callee once, then write already-proven numeric
   arguments straight into the native argument array. The canonical lr_call
   still handles function values, __call, errors, and multiple returns. *)
and typed_field_call fn_state obj key field_line args call_line =
  let obj_slot = expr fn_state obj in
  let key_slot = expr fn_state (Str key) in
  let callee = string_index_slot fn_state obj_slot key_slot field_line (describe obj) in
  let arr, count = fill_scalar_args fn_state args in
  set_site fn_state call_line (Some (sprintf "field '%s'" key)) None;
  let result_count = reg fn_state in
  ins fn_state "%s = call i32 @lr_call(ptr %s, ptr %s, i32 %d)" result_count callee arr count;
  result_count

and typed_static_call fn_state e =
  match typed_call_plan fn_state e with
  | Some (f, args, l, _) -> Some (typed_call fn_state f args l)
  | None -> None

(* Static calls with a trailing single-result call place that scalar directly
   in the argument array. The canonical lr_call_ext path is still used for
   varargs and calls whose result count is not statically known. *)
and static_call_with_flat fn_state f fid args l =
  let fixed, last = split_multi args in
  let flat = match last with Some e -> typed_call_plan fn_state e | None -> None in
  let capacity = List.length fixed + (match flat with None -> 0 | Some _ -> 1) in
  let arr, used = fill_args_capacity fn_state None fixed capacity in
  (match flat with
   | Some (flat_f, flat_args, flat_l, return_type) ->
     let r, _ = typed_call fn_state flat_f flat_args flat_l in
     copy fn_state (elem fn_state arr used) (box_typed fn_state return_type r)
   | None -> ());
  match static_value_sig fn_state.module_state fid with
  | Some (arity, symbol) when arity = capacity ->
    let slots = List.init capacity (fun i -> elem fn_state arr i) in
    set_site fn_state l (describe f) None;
    let n = reg fn_state in
    ins fn_state "%s = call i32 %s(ptr %s%s)" n symbol (func_closure fn_state fid)
      (String.concat "" (List.map (fun slot -> ", ptr " ^ slot) slots));
    n
  | _ ->
    let n = reg fn_state in
    ins fn_state "%s = call i32 %s(ptr %s, ptr %s, i32 %d)" n (fname fid) (func_closure fn_state fid) arr capacity;
    n

and call_raw fn_state e =
  match typed_static_call fn_state e with
  | Some (r, return_type) ->
    let boxed = box_typed fn_state return_type r in
    let rp = reg fn_state in
    ins fn_state "%s = load ptr, ptr @lr_R" rp;
    copy fn_state rp boxed;
    "1"
  | None ->
    (match e with
     | Call (f, args, l) ->
        (match field_call_shape e with
         | Some (obj, key, field_line, fixed, call_line)
           when snd (split_multi fixed) = None && List.for_all (numeric fn_state) fixed ->
           typed_field_call fn_state obj key field_line fixed call_line
         | _ ->
           (match static_fid fn_state f with
            | Some fid ->
              (match snd (split_multi args) with
               | None -> static_call_with_flat fn_state f fid args l
               | Some e ->
                 (match typed_call_plan fn_state e with
                  | Some _ -> static_call_with_flat fn_state f fid args l
                  | None ->
                    let callee = expr fn_state f in call_with fn_state callee None args l (describe f)))
            | _ -> let callee = expr fn_state f in call_with fn_state callee None args l (describe f)))
     | MethCall (o, name, args, l) ->
       let obj = expr fn_state o in
       let callee = new_slot fn_state in
       set_site fn_state l (describe o) None;
       ins fn_state "call void @lr_index(ptr %s, ptr %s, ptr %s)" callee obj (key_const fn_state.module_state name);
       call_with fn_state callee (Some obj) args l (Some (sprintf "method '%s'" name))
     | _ -> failwith "internal error: not a call")

and func_closure fn_state fid =
  ignore (func_const fn_state.module_state fid);
  sprintf "@c%d" fid

and func_value fn_state (f : func) =
  Queue.add f fn_state.module_state.queue;
  let nup = Array.length f.upvals in
  if nup = 0 then func_const fn_state.module_state f.fid
  else begin
    let clo = reg fn_state in
    ins fn_state "%s = call ptr @lr_closure_new(ptr %s, i32 %d)" clo (fname f.fid) nup;
    Array.iteri
      (fun i id ->
         let box = box_for_capture fn_state id in
         let p = reg fn_state in
         ins fn_state "%s = getelementptr inbounds ptr, ptr %s, i64 %d" p clo (4 + i);
         ins fn_state "store ptr %s, ptr %s" box p)
      f.upvals;
    let v = new_slot fn_state in
    set_tagged fn_state v 6 "ptr" clo;
    v
  end

(* ---- tables ---- *)

and table_ctor fn_state fields =
  let npos = List.length (List.filter (function Pos _ -> true | _ -> false) fields) in
  let t = reg fn_state in
  ins fn_state "%s = call ptr @lr_table_new(i32 %d, i32 %d)" t npos (List.length fields - npos);
  let v = new_slot fn_state in
  set_tagged fn_state v 5 "ptr" t;
  let idx = ref 1 in
  let rec go = function
    | [] -> ()
    | Pos e :: [] when is_multi e ->
      let multi_result = multi fn_state e in
      if multi_result.extra = "null" then
        ins fn_state "call void @lr_table_append_multi(ptr %s, i64 %d, i32 %s)" t !idx multi_result.count
      else ins fn_state "call void @lr_table_append_va(ptr %s, i64 %d, ptr %s, i32 %s)" t !idx multi_result.extra multi_result.count
    | Pos e :: rest ->
      ins fn_state "call void @lr_table_seti(ptr %s, i64 %d, ptr %s)" t !idx (expr fn_state e);
      incr idx;
      go rest
    | Named (k, e) :: rest ->
      let kp = expr fn_state k in
      let vp = expr fn_state e in
      ins fn_state "call void @lr_table_rawset(ptr %s, ptr %s, ptr %s)" t kp vp;
      go rest
  in
  go fields;
  v

(* ---- guarded table access ---- *)

(* A raw fast path may only touch a table with no metatable. Keep the offset in
   one place; Table.meta is the last field at byte 56. *)
and table_has_no_meta fn_state tp =
  let mp = reg fn_state in
  ins fn_state "%s = getelementptr inbounds i8, ptr %s, i64 56" mp tp;
  let meta = reg fn_state in
  ins fn_state "%s = load ptr, ptr %s" meta mp;
  let nometa = reg fn_state in
  ins fn_state "%s = icmp eq ptr %s, null" nometa meta;
  nometa

and plain_table_check fn_state objv tab body slow =
  let otag = tag_of fn_state objv in
  let istable = reg fn_state in
  ins fn_state "%s = icmp eq i64 %s, 5" istable otag;
  term fn_state "br i1 %s, label %%%s, label %%%s" istable tab slow;
  label fn_state tab;
  let tp = ptr_payload fn_state objv in
  let nometa = table_has_no_meta fn_state tp in
  term fn_state "br i1 %s, label %%%s, label %%%s" nometa body slow;
  tp

and array_slot fn_state tp k =
  let arr = reg fn_state in
  ins fn_state "%s = load ptr, ptr %s" arr tp;
  let km = reg fn_state in
  ins fn_state "%s = sub i64 %s, 1" km k;
  let p = reg fn_state in
  ins fn_state "%s = getelementptr inbounds %%V, ptr %s, i64 %s" p arr km;
  p

and array_in_range fn_state tp k =
  let alen = reg fn_state in
  ins fn_state "%s = load i64, ptr %s" alen (offset_ptr fn_state tp 8);
  let ge = reg fn_state in
  ins fn_state "%s = icmp sge i64 %s, 1" ge k;
  let le = reg fn_state in
  ins fn_state "%s = icmp sle i64 %s, %s" le k alen;
  let both = reg fn_state in
  ins fn_state "%s = and i1 %s, %s" both ge le;
  both

and table_get_i fn_state obj k dst =
  let n = fresh fn_state in
  let tab = sprintf "Lgtab%d" n and body = sprintf "Lgbody%d" n
  and found = sprintf "Lgfound%d" n and slow = sprintf "Lgslow%d" n and join = sprintf "Lgjoin%d" n in
  let tp = plain_table_check fn_state obj tab body slow in
  label fn_state body;
  let inside = array_in_range fn_state tp k in
  term fn_state "br i1 %s, label %%%s, label %%%s" inside found slow;
  label fn_state found;
  let p = array_slot fn_state tp k in
  let v = reg fn_state in
  ins fn_state "%s = load %%V, ptr %s" v p;
  ins fn_state "store %%V %s, ptr %s" v dst;
  term fn_state "br label %%%s" join;
  label fn_state slow;
  ins fn_state "call void @lr_geti(ptr %s, ptr %s, i64 %s)" dst obj k;
  term fn_state "br label %%%s" join;
  label fn_state join

and table_set_i fn_state obj k v =
  let n = fresh fn_state in
  let tab = sprintf "Lstabb%d" n and body = sprintf "Lsbody%d" n
  and found = sprintf "Sfound%d" n and slow = sprintf "Lsslow%d" n and join = sprintf "Lsjoin%d" n in
  let tp = plain_table_check fn_state obj tab body slow in
  label fn_state body;
  let inside = array_in_range fn_state tp k in
  term fn_state "br i1 %s, label %%%s, label %%%s" inside found slow;
  label fn_state found;
  let p = array_slot fn_state tp k in
  let tmp = reg fn_state in
  ins fn_state "%s = load %%V, ptr %s" tmp v;
  ins fn_state "store %%V %s, ptr %s" tmp p;
  term fn_state "br label %%%s" join;
  label fn_state slow;
  ins fn_state "call void @lr_seti(ptr %s, i64 %s, ptr %s)" obj k v;
  term fn_state "br label %%%s" join;
  label fn_state join

(* One guarded string-key probe. The current block must be the body of a
   plain_table_check and nsize must already be loaded there. The probe inspects
   the same hash slot as table_findstr. Pointer identity is a fast hit; a
   different LStr with the same hash, length, and bytes is a hit as well, which
   covers baked keys and equal-content dynamic strings. Any other node or an
   empty slot branches to `slow` so the caller invokes the canonical helper.
   On a hit, on_hit runs in its own block and control joins `found`. *)
and string_probe fn_state tp nsize key ~found ~slow on_hit =
  let n = fresh fn_state in
  let probe = sprintf "Lsp%d" n and strkey = sprintf "Lspkey%d" n
  and content = sprintf "Lspcontent%d" n and hashcheck = sprintf "Lsphash%d" n
  and lengthcheck = sprintf "Lsplen%d" n and hit = sprintf "Lsphit%d" n in
  let nonzero = reg fn_state in
  ins fn_state "%s = icmp ne i64 %s, 0" nonzero nsize;
  term fn_state "br i1 %s, label %%%s, label %%%s" nonzero probe slow;
  label fn_state probe;
  let node = reg fn_state in
  let hk = reg fn_state and mask = reg fn_state and ix = reg fn_state
  and scaled = reg fn_state and nodes = reg fn_state in
  ins fn_state "%s = load ptr, ptr %s" nodes (offset_ptr fn_state tp 24);
  let probe_key = ptr_payload fn_state key in
  ins fn_state "%s = load i64, ptr %s" hk (offset_ptr fn_state probe_key 8);
  ins fn_state "%s = sub i64 %s, 1" mask nsize;
  ins fn_state "%s = and i64 %s, %s" ix hk mask;
  ins fn_state "%s = mul i64 %s, 32" scaled ix;
  ins fn_state "%s = getelementptr inbounds i8, ptr %s, i64 %s" node nodes scaled;
  let kt = tag_of_node fn_state node in
  let isstr = reg fn_state in
  ins fn_state "%s = icmp eq i64 %s, 4" isstr kt;
  term fn_state "br i1 %s, label %%%s, label %%%s" isstr strkey slow;

  (* The node key is known to be a string here, so its LStr fields are safe
     to read. Keep every miss on the existing canonical fallback path. *)
  label fn_state strkey;
  let node_key = reg fn_state in
  ins fn_state "%s = load ptr, ptr %s" node_key (offset_ptr fn_state node 8);
  let same = reg fn_state in
  ins fn_state "%s = icmp eq ptr %s, %s" same node_key probe_key;
  term fn_state "br i1 %s, label %%%s, label %%%s" same hit content;

  label fn_state content;
  let node_hash = reg fn_state and probe_hash = reg fn_state in
  ins fn_state "%s = load i64, ptr %s" node_hash (offset_ptr fn_state node_key 8);
  ins fn_state "%s = load i64, ptr %s" probe_hash (offset_ptr fn_state probe_key 8);
  let same_hash = reg fn_state in
  ins fn_state "%s = icmp eq i64 %s, %s" same_hash node_hash probe_hash;
  term fn_state "br i1 %s, label %%%s, label %%%s" same_hash hashcheck slow;

  label fn_state hashcheck;
  let node_len = reg fn_state and probe_len = reg fn_state in
  ins fn_state "%s = load i64, ptr %s" node_len node_key;
  ins fn_state "%s = load i64, ptr %s" probe_len probe_key;
  let same_len = reg fn_state in
  ins fn_state "%s = icmp eq i64 %s, %s" same_len node_len probe_len;
  term fn_state "br i1 %s, label %%%s, label %%%s" same_len lengthcheck slow;

  label fn_state lengthcheck;
  let node_data = offset_ptr fn_state node_key 16 in
  let probe_data = offset_ptr fn_state probe_key 16 in
  let cmp = reg fn_state in
  ins fn_state "%s = call i32 @memcmp(ptr %s, ptr %s, i64 %s)"
    cmp node_data probe_data node_len;
  let same_bytes = reg fn_state in
  ins fn_state "%s = icmp eq i32 %s, 0" same_bytes cmp;
  term fn_state "br i1 %s, label %%%s, label %%%s" same_bytes hit slow;

  label fn_state hit;
  on_hit node;
  term fn_state "br label %%%s" found

(* Guarded string field access with the usual metatable-safe fallback. The
   line id is a deterministic profile key. A training build counts probe hits
   and fallbacks; an advisor build may skip the inline probe at a site whose
   profile shows it essentially never hits. Skipping only removes an optional
   shortcut: the canonical runtime helper still handles every table, key, and
   metatable exactly as before. *)
and guarded_string_access fn_state obj key line on_hit fallback_call =
  let profile = fn_state.module_state.profile_path <> "" in
  if skip_string_probe fn_state.module_state line then begin
    fallback_call ()
  end else begin
    let n = fresh fn_state in
    let tab = sprintf "Lftab%d" n and body = sprintf "Lfbody%d" n
    and slow = sprintf "Lfslow%d" n and join = sprintf "Lfjoin%d" n in
    let tp = plain_table_check fn_state obj tab body slow in
    label fn_state body;
    let nsize = reg fn_state in
    ins fn_state "%s = load i64, ptr %s" nsize (offset_ptr fn_state tp 32);
    string_probe fn_state tp nsize key ~found:join ~slow
      (fun node ->
         if profile then profile_event fn_state line 0;
         on_hit node);
    label fn_state slow;
    if profile then profile_event fn_state line 1;
    fallback_call ();
    term fn_state "br label %%%s" join;
    label fn_state join
  end

and table_get_str fn_state obj key line dst =
  guarded_string_access fn_state obj key line
    (fun node ->
      let v = reg fn_state in
      ins fn_state "%s = load %%V, ptr %s" v (offset_ptr fn_state node 16);
      ins fn_state "store %%V %s, ptr %s" v dst)
    (fun () -> ins fn_state "call void @lr_index(ptr %s, ptr %s, ptr %s)" dst obj key)

(* One shared field read keeps the error site, the profile key, and the
   metatable-safe fallback identical for ordinary indexing and field calls. *)
and string_index_slot fn_state obj key line desc =
  let result = new_slot fn_state in
  set_site fn_state line desc None;
  table_get_str fn_state obj key line result;
  result

and table_set_str fn_state obj key line v =
  guarded_string_access fn_state obj key line
    (fun node ->
      let tmp = reg fn_state in
      ins fn_state "%s = load %%V, ptr %s" tmp v;
      ins fn_state "store %%V %s, ptr %s" tmp (offset_ptr fn_state node 16))
    (fun () -> ins fn_state "call void @lr_setindex(ptr %s, ptr %s, ptr %s)" obj key v)

(* A key that is only known at run time gets the same guarded probe as a
   literal field. Check the key tag before reading any raw pointer; non-string
   keys, metatables, and probe misses use the canonical runtime helper. *)
and guarded_runtime_string_access fn_state obj key line on_hit fallback_call =
  if skip_string_probe fn_state.module_state line then fallback_call ()
  else begin
    let n = fresh fn_state in
    let keycheck = sprintf "Lrvkey%d" n and tablecheck = sprintf "Lrvtab%d" n
    and entries = sprintf "Lrvnodes%d" n and slow = sprintf "Lrvslow%d" n
    and join = sprintf "Lrvjoin%d" n in
    let kt = tag_of fn_state key in
    let isstr = reg fn_state in
    ins fn_state "%s = icmp eq i64 %s, 4" isstr kt;
    term fn_state "br i1 %s, label %%%s, label %%%s" isstr keycheck slow;
    label fn_state keycheck;
    let tp = plain_table_check fn_state obj tablecheck entries slow in
    label fn_state entries;
    let nsize = reg fn_state in
    ins fn_state "%s = load i64, ptr %s" nsize (offset_ptr fn_state tp 32);
    string_probe fn_state tp nsize key ~found:join ~slow on_hit;
    label fn_state slow;
    fallback_call ();
    term fn_state "br label %%%s" join;
    label fn_state join
  end

(* ---- guarded numeric accumulation ---- *)

and table_access_expr = function
  | Index (o, k, l) -> Some (o, k, l)
  | Paren e -> table_access_expr e
  | _ -> None

and accum_shape _fn_state op a b =
  match op with
  | Add | Sub | Mul ->
    (match table_access_expr b with
     | Some (o, k, l) -> Some (true, a, o, k, l)
     | None ->
       (match table_access_expr a with
        | Some (o, k, l) -> Some (false, b, o, k, l)
        | _ -> None))
  | _ -> None

and as_double fn_state is_int i v =
  let d = reg fn_state in
  ins fn_state "%s = sitofp i64 %s to double" d i;
  let r = reg fn_state in
  ins fn_state "%s = select i1 %s, double %s, double %s" r is_int d v;
  r

and accum_finish fn_state dst op num_on_left numi numf nis vali valf vis join =
  let intcase = sprintf "Lakic%d" (fresh fn_state) and fltcase = sprintf "Lakfc%d" (fresh fn_state) in
  let ri, rf = if num_on_left then (numi, vali) else (vali, numi) in
  if not !Lexer.lua51 then begin
    let both = reg fn_state in
    ins fn_state "%s = and i1 %s, %s" both nis vis;
    term fn_state "br i1 %s, label %%%s, label %%%s" both intcase fltcase;
    label fn_state intcase;
    let r = reg fn_state in
    let inst = match op with Add -> "add" | Sub -> "sub" | _ -> "mul" in
    ins fn_state "%s = %s i64 %s, %s" r inst ri rf;
    set_tagged fn_state dst 2 "i64" r;
    term fn_state "br label %%%s" join;
    label fn_state fltcase
  end;
  let x = as_double fn_state nis numi numf in
  let y = as_double fn_state vis vali valf in
  let r = reg fn_state in
  let inst = match op with Add -> "fadd" | Sub -> "fsub" | _ -> "fmul" in
  ins fn_state "%s = %s double %s, %s" r inst x y;
  set_tagged fn_state dst 3 "double" r;
  term fn_state "br label %%%s" join

and accum_assign fn_state id op a b line =
  match accum_shape fn_state op a b with
  | None -> false
  | Some (num_on_left, nume, obj, key, idxline) ->
    let dst = local_ptr fn_state id in
    let slotv = new_slot fn_state in
    let numi = alloca_raw fn_state "i64" and numf = alloca_raw fn_state "double"
    and numtag = alloca_raw fn_state "i64" and vali = alloca_raw fn_state "i64"
    and valf = alloca_raw fn_state "double" and valtag = alloca_raw fn_state "i64" in
    ins fn_state "store i64 0, ptr %s" numi;
    ins fn_state "store double 0.0, ptr %s" numf;
    ins fn_state "store i64 0, ptr %s" numtag;
    ins fn_state "store i64 0, ptr %s" vali;
    ins fn_state "store double 0.0, ptr %s" valf;
    ins fn_state "store i64 0, ptr %s" valtag;
    let n = fresh fn_state in
    let numint = sprintf "Lakni%d" n and numfltcheck = sprintf "Laknf%d" n
    and numflt = sprintf "Laknfv%d" n and numok = sprintf "Laknok%d" n
    and strcheck = sprintf "Laks%d" n and intkey = sprintf "Laki%d" n
    and strkey = sprintf "Lakstr%d" n and inttab = sprintf "Lakit%d" n
    and intbody = sprintf "Lakib%d" n and strtab = sprintf "Lakst%d" n
    and strbody = sprintf "Laksb%d" n and foundint = sprintf "Lakfi%d" n
    and found = sprintf "Lakf%d" n
    and valint = sprintf "Lakvi%d" n and valfltcheck = sprintf "Lakvfc%d" n
    and valflt = sprintf "Lakvf%d" n and combine = sprintf "Lakcomb%d" n
    and slow = sprintf "Lakslow%d" n and join = sprintf "Lakjoin%d" n in
    let numv_ref = ref None in
    let objv =
      if num_on_left then begin
        numv_ref := Some (copy_tmp fn_state (expr fn_state nume));
        copy_tmp fn_state (expr fn_state obj)
      end else copy_tmp fn_state (expr fn_state obj)
    in
    let keyv = copy_tmp fn_state (expr fn_state key) in
    let numv = match !numv_ref with Some p -> p | None -> copy_tmp fn_state (expr fn_state nume) in
    let nt = tag_of fn_state numv in
    let nint = reg fn_state in
    ins fn_state "%s = icmp eq i64 %s, 2" nint nt;
    term fn_state "br i1 %s, label %%%s, label %%%s" nint numint numfltcheck;
    label fn_state numint;
    let nv = i64_payload fn_state numv in
    ins fn_state "store i64 %s, ptr %s" nv numi;
    ins fn_state "store i64 2, ptr %s" numtag;
    term fn_state "br label %%%s" numok;
    label fn_state numfltcheck;
    let nflt = reg fn_state in
    ins fn_state "%s = icmp eq i64 %s, 3" nflt nt;
    term fn_state "br i1 %s, label %%%s, label %%%s" nflt numflt slow;
    label fn_state numflt;
    let nv = dbl_payload fn_state numv in
    ins fn_state "store double %s, ptr %s" nv numf;
    ins fn_state "store i64 3, ptr %s" numtag;
    term fn_state "br label %%%s" numok;
    label fn_state numok;
    let kt = tag_of fn_state keyv in
    let isint = reg fn_state in
    ins fn_state "%s = icmp eq i64 %s, 2" isint kt;
    term fn_state "br i1 %s, label %%%s, label %%%s" isint intkey strcheck;
    label fn_state strcheck;
    let isstr = reg fn_state in
    ins fn_state "%s = icmp eq i64 %s, 4" isstr kt;
    term fn_state "br i1 %s, label %%%s, label %%%s" isstr strkey slow;
    label fn_state intkey;
    let k = i64_payload fn_state keyv in
    let tp = plain_table_check fn_state objv inttab intbody slow in
    label fn_state intbody;
    let inside = array_in_range fn_state tp k in
    term fn_state "br i1 %s, label %%%s, label %%%s" inside foundint slow;
    label fn_state foundint;
    let p = array_slot fn_state tp k in
    let v = reg fn_state in
    ins fn_state "%s = load %%V, ptr %s" v p;
    ins fn_state "store %%V %s, ptr %s" v slotv;
    term fn_state "br label %%%s" found;
    label fn_state strkey;
    let tp = plain_table_check fn_state objv strtab strbody slow in
    label fn_state strbody;
    let nsize = reg fn_state in
    ins fn_state "%s = load i64, ptr %s" nsize (offset_ptr fn_state tp 32);
    string_probe fn_state tp nsize keyv ~found ~slow
      (fun node ->
        let v = reg fn_state in
        ins fn_state "%s = load %%V, ptr %s" v (offset_ptr fn_state node 16);
        ins fn_state "store %%V %s, ptr %s" v slotv);
    label fn_state found;
    let vt = tag_of fn_state slotv in
    let isintv = reg fn_state in
    ins fn_state "%s = icmp eq i64 %s, 2" isintv vt;
    term fn_state "br i1 %s, label %%%s, label %%%s" isintv valint valfltcheck;
    label fn_state valint;
    let vv = i64_payload fn_state slotv in
    ins fn_state "store i64 %s, ptr %s" vv vali;
    ins fn_state "store i64 2, ptr %s" valtag;
    term fn_state "br label %%%s" combine;
    label fn_state valfltcheck;
    let isfltv = reg fn_state in
    ins fn_state "%s = icmp eq i64 %s, 3" isfltv vt;
    term fn_state "br i1 %s, label %%%s, label %%%s" isfltv valflt slow;
    label fn_state valflt;
    let vv = dbl_payload fn_state slotv in
    ins fn_state "store double %s, ptr %s" vv valf;
    ins fn_state "store i64 3, ptr %s" valtag;
    term fn_state "br label %%%s" combine;
    label fn_state combine;
    let ntv = reg fn_state and vtv = reg fn_state in
    ins fn_state "%s = load i64, ptr %s" ntv numtag;
    ins fn_state "%s = load i64, ptr %s" vtv valtag;
    let nis = reg fn_state and vis = reg fn_state in
    ins fn_state "%s = icmp eq i64 %s, 2" nis ntv;
    ins fn_state "%s = icmp eq i64 %s, 2" vis vtv;
    let ni = reg fn_state and nf = reg fn_state and vi = reg fn_state and vf = reg fn_state in
    ins fn_state "%s = load i64, ptr %s" ni numi;
    ins fn_state "%s = load double, ptr %s" nf numf;
    ins fn_state "%s = load i64, ptr %s" vi vali;
    ins fn_state "%s = load double, ptr %s" vf valf;
    accum_finish fn_state dst op num_on_left ni nf nis vi vf vis join;
    label fn_state slow;
    set_site fn_state idxline (describe obj) None;
    let tv = new_slot fn_state in
    ins fn_state "call void @lr_index(ptr %s, ptr %s, ptr %s)" tv objv keyv;
    set_site fn_state line (describe a) (describe b);
    let rv = new_slot fn_state in
    let p, q = if num_on_left then (numv, tv) else (tv, numv) in
    ins fn_state "call void @%s(ptr %s, ptr %s, ptr %s)" (binop_fn op) rv p q;
    copy fn_state dst rv;
    term fn_state "br label %%%s" join;
    label fn_state join;
    true

(* ---- value lists ---- *)

let fetch fn_state multi_result dst j =
  if multi_result.extra = "null" then ins fn_state "call void @lr_result(ptr %s, i32 %s, i32 %d)" dst multi_result.count j
  else ins fn_state "call void @lr_va_get(ptr %s, ptr %s, i32 %s, i32 %d)" dst multi_result.extra multi_result.count j

let explist fn_state exprs want =
  let n = List.length exprs in
  let out = ref [] in
  List.iteri
    (fun i e ->
       if i = n - 1 && is_multi e && want > i then begin
         let multi_result = multi fn_state e in
         for j = 0 to want - i - 1 do
           let t = new_slot fn_state in
           fetch fn_state multi_result t j;
           out := t :: !out
         done
       end else begin
         let v = expr fn_state e in
         if i < want then out := (if want > 1 then copy_tmp fn_state v else v) :: !out
       end)
    exprs;
  let missing = want - List.length !out in
  for _ = 1 to missing do
    let t = new_slot fn_state in
    set_nil fn_state t;
    out := t :: !out
  done;
  List.rev !out

(* ---- assignment ---- *)

let prep_lvalue fn_state ~dup = function
  | Var r -> LVar r
  | Index (o, (Str _ as k), l) ->
    let op = expr fn_state o in
    let op = if dup then copy_tmp fn_state op else op in
    LField (op, expr fn_state k, l, describe o)
  | Index (o, k, l) when numeric fn_state k ->
    let op = expr fn_state o in
    let kv = num fn_state k in
    let op = if dup then copy_tmp fn_state op else op in
    LNum (op, kv, ty_of fn_state k, l, describe o)
  | Index (o, k, l) ->
    let op = expr fn_state o in
    let kp = expr fn_state k in
    let d = describe o in
    if dup then LIndex (copy_tmp fn_state op, copy_tmp fn_state kp, l, d) else LIndex (op, kp, l, d)
  | _ -> failwith "internal error: bad assignment target"

let store_lvalue fn_state lv v =
  match lv with
  | LIndex (o, k, l, d) ->
    set_site fn_state l d None;
    guarded_runtime_string_access fn_state o k l
      (fun node ->
        let tmp = reg fn_state in
        ins fn_state "%s = load %%V, ptr %s" tmp v;
        ins fn_state "store %%V %s, ptr %s" tmp (offset_ptr fn_state node 16))
      (fun () -> ins fn_state "call void @lr_setindex(ptr %s, ptr %s, ptr %s)" o k v)
  | LField (o, k, l, d) ->
    set_site fn_state l d None;
    table_set_str fn_state o k l v
  | LNum (o, k, ty, l, d) ->
    set_site fn_state l d None;
    if ty = Infer.TInt then table_set_i fn_state o k v
    else ins fn_state "call void @lr_setd(ptr %s, double %s, ptr %s)" o k v
  | LVar r ->
    (match r.res with
     | RLocal id -> assign_local_value fn_state id v
     | RUpval (index, _) -> copy fn_state (upval_ptr fn_state index) v
     | RGlobal ->
       let key = key_const fn_state.module_state r.name in
       ins fn_state "call void @lr_setglobal_c(ptr %s, ptr %s, ptr %s)" key v (global_cache fn_state.module_state key)
     | RStatic _ | Unresolved -> failwith "internal error: bad assignment target")

(* A fused field read-modify-write may only bypass the second probe when both
   operands are already numeric values. Calls, indexing, and globals are
   excluded so the field node cannot be rehashed while we hold its pointer. *)
let rec simple_value_expr = function
  | Int _ | Float _ | Str _ | True | False | Nil -> true
  | Var { res = RLocal _ | RUpval _; _ } -> true
  | Paren e -> simple_value_expr e
  | _ -> false

let rec simple_table_expr = function
  | Var { res = RLocal _ | RUpval _; _ } -> true
  | Paren e -> simple_table_expr e
  | _ -> false

let field_rmw_shape obj key l e =
  match strip_parens e with
  | Bin ((Add | Sub | Mul) as op, a, b, el) when el = l ->
    (match strip_parens a with
     | Index (o, Str k, il) when il = l && strip_parens o = strip_parens obj && k = key ->
       Some (op, true, b)
     | _ ->
       (match strip_parens b with
        | Index (o, Str k, il) when il = l && strip_parens o = strip_parens obj && k = key ->
          Some (op, false, a)
        | _ -> None))
  | _ -> None

let numeric_pair fn_state a b =
  let at = tag_of fn_state a and bt = tag_of fn_state b in
  let ai = reg fn_state and af = reg fn_state and bi = reg fn_state and bf = reg fn_state in
  ins fn_state "%s = icmp eq i64 %s, 2" ai at;
  ins fn_state "%s = icmp eq i64 %s, 3" af at;
  ins fn_state "%s = icmp eq i64 %s, 2" bi bt;
  ins fn_state "%s = icmp eq i64 %s, 3" bf bt;
  let an = reg fn_state and bn = reg fn_state and both = reg fn_state in
  ins fn_state "%s = or i1 %s, %s" an ai af;
  ins fn_state "%s = or i1 %s, %s" bn bi bf;
  ins fn_state "%s = and i1 %s, %s" both an bn;
  both

let field_rmw_assign fn_state obj key op field_on_left other l =
  let objv = expr fn_state obj in
  let keyv = key_const fn_state.module_state key in
  set_site fn_state l (describe (Index (obj, Str key, l))) (describe other);
  let call_op dst left right =
    ins fn_state "call void @%s(ptr %s, ptr %s, ptr %s)" (binop_fn op) dst left right
  in
  guarded_string_access fn_state objv keyv l
    (fun node ->
       let old = new_slot fn_state in
       let loaded = reg fn_state in
       ins fn_state "%s = load %%V, ptr %s" loaded (offset_ptr fn_state node 16);
       ins fn_state "store %%V %s, ptr %s" loaded old;
       let otherv = expr fn_state other in
       let res = new_slot fn_state in
       if field_on_left then call_op res old otherv else call_op res otherv old;
       let direct = sprintf "Lrmwdirect%d" (fresh fn_state) in
       let canonical = sprintf "Lrmwcanon%d" (fresh fn_state) in
       term fn_state "br i1 %s, label %%%s, label %%%s" (numeric_pair fn_state old otherv) direct canonical;
       label fn_state canonical;
       ins fn_state "call void @lr_setindex(ptr %s, ptr %s, ptr %s)" objv keyv res;
       term fn_state "br label %%%s" direct;
       label fn_state direct;
       let tmp = reg fn_state in
       ins fn_state "%s = load %%V, ptr %s" tmp res;
       ins fn_state "store %%V %s, ptr %s" tmp (offset_ptr fn_state node 16))
    (fun () ->
       let old = new_slot fn_state in
       ins fn_state "call void @lr_index(ptr %s, ptr %s, ptr %s)" old objv keyv;
       let otherv = expr fn_state other in
       let res = new_slot fn_state in
       if field_on_left then call_op res old otherv else call_op res otherv old;
       ins fn_state "call void @lr_setindex(ptr %s, ptr %s, ptr %s)" objv keyv res)

(* ---- statements ---- *)

let ret_array fn_state arr k last =
  let n = reg fn_state in
  (match last with
   | None -> ins fn_state "%s = call i32 @lr_ret_array(ptr %s, i32 %d)" n arr k
   | Some m ->
     let multi_result = multi fn_state m in
     ins fn_state "%s = call i32 @lr_ret_spread(ptr %s, i32 %d, ptr %s, i32 %s)" n arr k multi_result.extra multi_result.count);
  ins fn_state "call void @lr_pop_frame()";
  term fn_state "ret i32 %s" n

let rec stmt fn_state = function
  | Local (decls, exprs, _) -> local_stmt fn_state decls exprs
  | Assign ([ Var { res = RLocal id; _ } ], [ e ], _)
    when typed_local fn_state id && not (contains_global e) ->
    store_typed fn_state id (num fn_state e)
  | Assign ([ Var { res = RLocal id; _ } ], [ e ], _)
    when guarded_local fn_state id && numeric fn_state e ->
    store_box_typed fn_state id (num fn_state e)
  | Assign ([ Var { res = RUpval (index, id); _ } ], [ e ], _)
    when guarded_local fn_state id && numeric fn_state e ->
    store_box_typed_ptr fn_state (upval_ptr fn_state index) (local_ty fn_state id) (num fn_state e)
  | Assign ([ Var ({ res = RLocal id; _ } as v) ], [ (Bin (op, a, b, l) as e) ], _)
    when not (typed_local fn_state id) ->
    if not (accum_assign fn_state id op a b l) then
      store_lvalue fn_state (LVar v) (expr fn_state e)
  | Assign ([ (Index (obj, Str key, l) as t) ], [ e ], _) when simple_table_expr obj ->
    (match field_rmw_shape obj key l e with
     | Some (op, field_on_left, other) when simple_value_expr other ->
       field_rmw_assign fn_state obj key op field_on_left other l
     | _ ->
       let lv = prep_lvalue fn_state ~dup:false t in
       store_lvalue fn_state lv (expr fn_state e))
  | Assign ([ t ], [ e ], _) ->
    let lv = prep_lvalue fn_state ~dup:false t in
    store_lvalue fn_state lv (expr fn_state e)
  | Assign (targets, exprs, _) ->
    let lvalues = List.map (prep_lvalue fn_state ~dup:true) targets in
    let vals = explist fn_state exprs (List.length targets) in
    List.iter2 (store_lvalue fn_state) lvalues vals
  | CallStmt e ->
    (match typed_static_call fn_state e with
     | Some _ -> ()
     | None -> ignore (call_raw fn_state e))
  | If (clauses, els) -> if_stmt fn_state clauses els
  | While (c, b) -> while_stmt fn_state c b
  | Repeat (b, c) -> repeat_stmt fn_state b c
  | NumFor (d, a, b, c, body, l) -> num_for fn_state d a b c body l
  | GenFor (decls, exprs, body, l) -> gen_for fn_state decls exprs body l
  | Return (exprs, _) -> return_stmt fn_state exprs
  | Break ->
    (match fn_state.breaks with
     | l :: _ -> term fn_state "br label %%%s" l
     | [] -> failwith "'break' outside a loop")
  | Goto (name, line) ->
    let rec find scopes =
      match scopes with
      | [] -> failwith (sprintf "line %d: no visible label '%s' for goto" line name)
      | scope :: rest ->
        (match Hashtbl.find_opt scope.names name with
         | Some info ->
           (* A forward jump may not enter the scope of a local declared
              between the goto and the label (at any block depth), except
              when the label is the last statement of its block. *)
           if not info.placed && info.decls > scope.decls && not info.at_end
           then failwith (sprintf "line %d: goto '%s' jumps into the scope of a local variable" line name);
           term fn_state "br label %%%s" info.ir
         | None -> find rest)
    in
    find fn_state.label_scopes
  | Label (name, _) ->
    let scope = List.hd fn_state.label_scopes in
    let info = Hashtbl.find scope.names name in
    info.placed <- true;
    label fn_state info.ir
  | Do b -> block fn_state b
  | LocalFunc (d, f) ->
    if Hashtbl.mem fn_state.module_state.info.Resolve.statics d.did then Queue.add f fn_state.module_state.queue
    else begin
      let p = new_local fn_state d.did in
      copy fn_state p (func_value fn_state f)
    end

and block fn_state b =
  let scope = { names = Hashtbl.create 4; decls = 0 } in
  (* Pre-scan labels so forward gotos know their IR names and how many local
     declarations precede each label. Captured locals live in heap boxes, so
     jumping out of a block needs no upvalue closing. *)
  let pending = ref 0 in
  List.iteri
    (fun i s ->
       match s with
       | Local _ | LocalFunc _ -> incr pending
       | Label (name, _) ->
         if Hashtbl.mem scope.names name then failwith (sprintf "duplicate label '%s'" name);
         Hashtbl.add scope.names name
           { ir = sprintf "Lgoto%d" (fresh fn_state); decls = !pending;
             at_end = i = List.length b - 1; placed = false }
       | _ -> ())
    b;
  fn_state.label_scopes <- scope :: fn_state.label_scopes;
  List.iter
    (fun s ->
       (match s with Local _ | LocalFunc _ -> scope.decls <- scope.decls + 1 | _ -> ());
       stmt fn_state s)
    b;
  fn_state.label_scopes <- List.tl fn_state.label_scopes

and local_stmt fn_state decls exprs =
  let simple = List.length decls = List.length exprs && not (List.exists is_multi exprs) in
  if simple then
    List.iter2
      (fun (d : decl) e ->
         if typed_local fn_state d.did then store_typed fn_state d.did (num fn_state e)
         else if guarded_local fn_state d.did then
           init_box_typed fn_state d.did (local_ty fn_state d.did) (num fn_state e)
         else begin
           let v = expr fn_state e in
           copy fn_state (new_local fn_state d.did) v
         end)
      decls exprs
  else begin
    let vals = explist fn_state exprs (List.length decls) in
    List.iter2 (fun (d : decl) v -> init_local_value fn_state d.did v) decls vals
  end

and loop_body fn_state exit_label b =
  fn_state.breaks <- exit_label :: fn_state.breaks;
  block fn_state b;
  fn_state.breaks <- List.tl fn_state.breaks

and if_stmt fn_state clauses els =
  let n = fresh fn_state in
  let fin = sprintf "Lend%d" n in
  List.iteri
    (fun i (c, b) ->
       let thn = sprintf "Lthen%d_%d" n i and nxt = sprintf "Lnext%d_%d" n i in
       let t = cond fn_state c in
       term fn_state "br i1 %s, label %%%s, label %%%s" t thn nxt;
       label fn_state thn;
       block fn_state b;
       if not fn_state.terminated then term fn_state "br label %%%s" fin;
       label fn_state nxt)
    clauses;
  Option.iter (block fn_state) els;
  label fn_state fin

and while_stmt fn_state c b =
  let n = fresh fn_state in
  let lcond = sprintf "Lcond%d" n and body = sprintf "Lbody%d" n and fin = sprintf "Lend%d" n in
  label fn_state lcond;
  let t = cond fn_state c in
  term fn_state "br i1 %s, label %%%s, label %%%s" t body fin;
  label fn_state body;
  loop_body fn_state fin b;
  if not fn_state.terminated then term fn_state "br label %%%s" lcond;
  label fn_state fin

and repeat_stmt fn_state b c =
  let n = fresh fn_state in
  let body = sprintf "Lbody%d" n and fin = sprintf "Lend%d" n in
  label fn_state body;
  fn_state.breaks <- fin :: fn_state.breaks;
  block fn_state b;
  let t = cond fn_state c in
  term fn_state "br i1 %s, label %%%s, label %%%s" t fin body;
  fn_state.breaks <- List.tl fn_state.breaks;
  label fn_state fin

and set_loop_var fn_state (d : decl) ty r =
  if typed_local fn_state d.did then store_typed fn_state d.did r
  else begin
    let p = new_local fn_state d.did in
    set_tagged fn_state p (if ty = Infer.TInt then 2 else 3) (llty ty) r
  end

and literal_step = function
  | None -> None
  | Some (Int k) when k <> 0L -> Some (`I k)
  | Some (Float f) when f <> 0.0 -> Some (`F f)
  | _ -> None

and int_loop_reg fn_state d s0 lim k b =
  let n = fresh fn_state in
  let chk = sprintf "Lchk%d" n and prep = sprintf "Lprep%d" n and body = sprintf "Lbody%d" n
  and stp = sprintf "Lstep%d" n and cont = sprintf "Lcont%d" n and fin = sprintf "Lend%d" n in
  let idx = alloca_raw fn_state "i64" and cnt = alloca_raw fn_state "i64" in
  label fn_state chk;
  let empty = reg fn_state in
  let up = Int64.compare k 0L > 0 in
  ins fn_state "%s = icmp %s i64 %s, %s" empty (if up then "sgt" else "slt") s0 lim;
  term fn_state "br i1 %s, label %%%s, label %%%s" empty fin prep;
  label fn_state prep;
  let diff = reg fn_state and c0 = reg fn_state in
  if up then ins fn_state "%s = sub i64 %s, %s" diff lim s0 else ins fn_state "%s = sub i64 %s, %s" diff s0 lim;
  ins fn_state "%s = udiv i64 %s, %Lu" c0 diff (if up then k else Int64.neg k);
  ins fn_state "store i64 %s, ptr %s" c0 cnt;
  ins fn_state "store i64 %s, ptr %s" s0 idx;
  label fn_state body;
  let cur = reg fn_state in
  ins fn_state "%s = load i64, ptr %s" cur idx;
  set_loop_var fn_state d Infer.TInt cur;
  loop_body fn_state fin b;
  label fn_state stp;
  let c = reg fn_state and z = reg fn_state in
  ins fn_state "%s = load i64, ptr %s" c cnt;
  ins fn_state "%s = icmp eq i64 %s, 0" z c;
  term fn_state "br i1 %s, label %%%s, label %%%s" z fin cont;
  label fn_state cont;
  let c1 = reg fn_state and i0 = reg fn_state and i1 = reg fn_state in
  ins fn_state "%s = sub i64 %s, 1" c1 c;
  ins fn_state "store i64 %s, ptr %s" c1 cnt;
  ins fn_state "%s = load i64, ptr %s" i0 idx;
  ins fn_state "%s = add i64 %s, %Ld" i1 i0 k;
  ins fn_state "store i64 %s, ptr %s" i1 idx;
  term fn_state "br label %%%s" body;
  label fn_state fin

and float_loop_reg fn_state d s0 lim k b =
  let n = fresh fn_state in
  let lcond = sprintf "Lcond%d" n and body = sprintf "Lbody%d" n
  and stp = sprintf "Lstep%d" n and fin = sprintf "Lend%d" n in
  let idx = alloca_raw fn_state "double" in
  let step_lit = sprintf "0x%016Lx" (Int64.bits_of_float k) in
  ins fn_state "store double %s, ptr %s" s0 idx;
  label fn_state lcond;
  let cur = reg fn_state and ok = reg fn_state in
  ins fn_state "%s = load double, ptr %s" cur idx;
  ins fn_state "%s = fcmp %s double %s, %s" ok (if k > 0.0 then "ole" else "oge") cur lim;
  term fn_state "br i1 %s, label %%%s, label %%%s" ok body fin;
  label fn_state body;
  set_loop_var fn_state d Infer.TFlt cur;
  loop_body fn_state fin b;
  label fn_state stp;
  let i0 = reg fn_state and i1 = reg fn_state in
  ins fn_state "%s = load double, ptr %s" i0 idx;
  ins fn_state "%s = fadd double %s, %s" i1 i0 step_lit;
  ins fn_state "store double %s, ptr %s" i1 idx;
  term fn_state "br label %%%s" lcond;
  label fn_state fin

and num_for fn_state d start stop step b line =
  match stop with
  | Un (Len, obj, _) -> len_for fn_state d start obj step b line
  | _ ->
    let info = fn_state.module_state.infer in
    set_site fn_state line None None;
    let lty = Infer.loop_ty info start step in
    let lit = if step = None then Some (if !Lexer.lua51 then `F 1.0 else `I 1L) else literal_step step in
    match (lty, lit) with
    | Infer.TInt, Some (`I k) -> int_loop fn_state d start stop k b
    | Infer.TFlt, Some lit when numeric fn_state start ->
      let k = match lit with `I k -> Int64.to_float k | `F f -> f in
      float_loop fn_state d start stop k b
    | _ -> generic_loop fn_state d start stop step b

and len_for fn_state d start obj step b line =
  let info = fn_state.module_state.infer in
  set_site fn_state line None None;
  let lty = Infer.loop_ty info start step in
  let lit = if step = None then Some (if !Lexer.lua51 then `F 1.0 else `I 1L) else literal_step step in
  match (lty, lit) with
  | (Infer.TInt | Infer.TFlt), Some lit ->
    let n = fresh fn_state in
    let tab = sprintf "Ltab%d" n and fast = sprintf "Lfast%d" n
    and slow = sprintf "Lslow%d" n and join = sprintf "Llenend%d" n in
    let startv = copy_tmp fn_state (expr fn_state start) in
    let objv = copy_tmp fn_state (expr fn_state obj) in
    let stepv =
      match step with
      | Some s -> copy_tmp fn_state (expr fn_state s)
      | None ->
        let p = new_slot fn_state in
        if !Lexer.lua51 then set_tagged fn_state p 3 "double" "0x3FF0000000000000"
        else set_tagged fn_state p 2 "i64" "1";
        p
    in
    let want_tag = if lty = Infer.TInt then 2L else 3L in
    let stag = tag_of fn_state startv in
    let sc = reg fn_state in
    ins fn_state "%s = icmp eq i64 %s, %Ld" sc stag want_tag;
    let okc = ref sc in
    (match step with
     | None -> ()
     | Some _ ->
       let stg = tag_of fn_state stepv in
       let stc = reg fn_state in
       ins fn_state "%s = icmp eq i64 %s, %Ld" stc stg want_tag;
       let both = reg fn_state in
       ins fn_state "%s = and i1 %s, %s" both !okc stc;
       okc := both);
    let otag = tag_of fn_state objv in
    let istable = reg fn_state in
    ins fn_state "%s = icmp eq i64 %s, 5" istable otag;
    let allok = reg fn_state in
    ins fn_state "%s = and i1 %s, %s" allok !okc istable;
    term fn_state "br i1 %s, label %%%s, label %%%s" allok tab slow;
    label fn_state tab;
    let tp = ptr_payload fn_state objv in
    let nometa = table_has_no_meta fn_state tp in
    term fn_state "br i1 %s, label %%%s, label %%%s" nometa fast slow;
    label fn_state fast;
    let s0 = if lty = Infer.TInt then i64_payload fn_state startv else dbl_payload fn_state startv in
    let lim = reg fn_state in
    let k = match lit with `I k -> Int64.to_float k | `F f -> f in
    (match lty with
     | Infer.TInt ->
       let ik = match lit with `I k -> k | `F f -> Int64.of_float f in
       ins fn_state "%s = call i64 @lr_len_i(ptr %s)" lim objv;
       int_loop_reg fn_state d s0 lim ik b
     | _ ->
       ins fn_state "%s = call double @lr_len_d(ptr %s)" lim objv;
       float_loop_reg fn_state d s0 lim k b);
    term fn_state "br label %%%s" join;
    label fn_state slow;
    let stopv = new_slot fn_state in
    ins fn_state "call void @lr_len(ptr %s, ptr %s)" stopv objv;
    generic_loop_slots fn_state d startv stopv stepv b;
    term fn_state "br label %%%s" join;
    label fn_state join
  | _ -> generic_loop fn_state d start (Un (Len, obj, line)) step b

and int_loop fn_state d start stop k b =
  let n = fresh fn_state in
  let chk = sprintf "Lchk%d" n and prep = sprintf "Lprep%d" n and body = sprintf "Lbody%d" n
  and stp = sprintf "Lstep%d" n and cont = sprintf "Lcont%d" n and fin = sprintf "Lend%d" n in
  let idx = alloca_raw fn_state "i64" and cnt = alloca_raw fn_state "i64" and skip = alloca_raw fn_state "i32" in
  let s0 = num fn_state start in
  ins fn_state "store i32 0, ptr %s" skip;
  let lim =
    if ty_of fn_state stop = Infer.TInt then num fn_state stop
    else begin
      let l = reg fn_state in
      ins fn_state "%s = call i64 @lr_forlimit(ptr %s, i64 %Ld, ptr %s)" l (expr fn_state stop) k skip;
      l
    end
  in
  let sk = reg fn_state and skb = reg fn_state in
  ins fn_state "%s = load i32, ptr %s" sk skip;
  ins fn_state "%s = icmp ne i32 %s, 0" skb sk;
  term fn_state "br i1 %s, label %%%s, label %%%s" skb fin chk;
  label fn_state chk;
  let empty = reg fn_state and diff = reg fn_state and c0 = reg fn_state in
  let up = Int64.compare k 0L > 0 in
  ins fn_state "%s = icmp %s i64 %s, %s" empty (if up then "sgt" else "slt") s0 lim;
  term fn_state "br i1 %s, label %%%s, label %%%s" empty fin prep;
  label fn_state prep;
  if up then ins fn_state "%s = sub i64 %s, %s" diff lim s0 else ins fn_state "%s = sub i64 %s, %s" diff s0 lim;
  ins fn_state "%s = udiv i64 %s, %Lu" c0 diff (if up then k else Int64.neg k);
  ins fn_state "store i64 %s, ptr %s" c0 cnt;
  ins fn_state "store i64 %s, ptr %s" s0 idx;
  label fn_state body;
  let cur = reg fn_state in
  ins fn_state "%s = load i64, ptr %s" cur idx;
  set_loop_var fn_state d Infer.TInt cur;
  loop_body fn_state fin b;
  label fn_state stp;
  let c = reg fn_state and z = reg fn_state in
  ins fn_state "%s = load i64, ptr %s" c cnt;
  ins fn_state "%s = icmp eq i64 %s, 0" z c;
  term fn_state "br i1 %s, label %%%s, label %%%s" z fin cont;
  label fn_state cont;
  let c1 = reg fn_state and i0 = reg fn_state and i1 = reg fn_state in
  ins fn_state "%s = sub i64 %s, 1" c1 c;
  ins fn_state "store i64 %s, ptr %s" c1 cnt;
  ins fn_state "%s = load i64, ptr %s" i0 idx;
  ins fn_state "%s = add i64 %s, %Ld" i1 i0 k;
  ins fn_state "store i64 %s, ptr %s" i1 idx;
  term fn_state "br label %%%s" body;
  label fn_state fin

and float_loop fn_state d start stop k b =
  let n = fresh fn_state in
  let lcond = sprintf "Lcond%d" n and body = sprintf "Lbody%d" n
  and stp = sprintf "Lstep%d" n and fin = sprintf "Lend%d" n in
  let idx = alloca_raw fn_state "double" in
  let s0 = to_double fn_state (ty_of fn_state start) (num fn_state start) in
  let lim =
    match ty_of fn_state stop with
    | (Infer.TInt | Infer.TFlt) as t -> to_double fn_state t (num fn_state stop)
    | _ ->
      let l = reg fn_state in
      ins fn_state "%s = call double @lr_forlimit_d(ptr %s)" l (expr fn_state stop);
      l
  in
  let step_lit = sprintf "0x%016Lx" (Int64.bits_of_float k) in
  ins fn_state "store double %s, ptr %s" s0 idx;
  label fn_state lcond;
  let cur = reg fn_state and ok = reg fn_state in
  ins fn_state "%s = load double, ptr %s" cur idx;
  ins fn_state "%s = fcmp %s double %s, %s" ok (if k > 0.0 then "ole" else "oge") cur lim;
  term fn_state "br i1 %s, label %%%s, label %%%s" ok body fin;
  label fn_state body;
  set_loop_var fn_state d Infer.TFlt cur;
  loop_body fn_state fin b;
  label fn_state stp;
  let i0 = reg fn_state and i1 = reg fn_state in
  ins fn_state "%s = load double, ptr %s" i0 idx;
  ins fn_state "%s = fadd double %s, %s" i1 i0 step_lit;
  ins fn_state "store double %s, ptr %s" i1 idx;
  term fn_state "br label %%%s" lcond;
  label fn_state fin

and generic_loop_slots fn_state d idx lim st b =
  let n = fresh fn_state in
  let lcond = sprintf "Lcond%d" n and body = sprintf "Lbody%d" n
  and stp = sprintf "Lstep%d" n and fin = sprintf "Lend%d" n in
  ins fn_state "call void @lr_for_prep(ptr %s, ptr %s, ptr %s)" idx lim st;
  label fn_state lcond;
  let ok = reg fn_state and okb = reg fn_state in
  ins fn_state "%s = call i32 @lr_for_check(ptr %s, ptr %s, ptr %s)" ok idx lim st;
  ins fn_state "%s = icmp ne i32 %s, 0" okb ok;
  term fn_state "br i1 %s, label %%%s, label %%%s" okb body fin;
  label fn_state body;
  init_local_value fn_state d.did idx;
  loop_body fn_state fin b;
  label fn_state stp;
  ins fn_state "call void @lr_for_step(ptr %s, ptr %s)" idx st;
  term fn_state "br label %%%s" lcond;
  label fn_state fin

and generic_loop fn_state d start stop step b =
  let idx = new_slot fn_state and lim = new_slot fn_state and st = new_slot fn_state in
  copy fn_state idx (expr fn_state start);
  copy fn_state lim (expr fn_state stop);
  (match step with
   | Some s -> copy fn_state st (expr fn_state s)
   | None ->
     if !Lexer.lua51 then set_tagged fn_state st 3 "double" "0x3FF0000000000000"
     else set_tagged fn_state st 2 "i64" "1");
  generic_loop_slots fn_state d idx lim st b

and gen_for fn_state decls exprs b line =
  if List.length decls <= 2 then gen_for_fast fn_state decls exprs b line else gen_for_generic fn_state decls exprs b line

and set_ipairs_key fn_state slot i =
  if !Lexer.lua51 then begin
    let d = reg fn_state in
    ins fn_state "%s = sitofp i64 %s to double" d i;
    set_tagged fn_state slot 3 "double" d
  end else set_tagged fn_state slot 2 "i64" i

and gen_for_fast fn_state decls exprs b line =
  let n = fresh fn_state in
  let lcond = sprintf "Lcond%d" n and body = sprintf "Lbody%d" n and fin = sprintf "Lend%d" n in
  let fast = sprintf "Lipairs%d" n and fastcond = sprintf "Lipaircond%d" n
  and fastread = sprintf "Lipairsread%d" n and fastbody = sprintf "Lipairsbody%d" n
  and fallback = sprintf "Lipairfallback%d" n in
  let vals = explist fn_state exprs 3 in
  let f = copy_tmp fn_state (List.nth vals 0) and s = copy_tmp fn_state (List.nth vals 1)
  and c = copy_tmp fn_state (List.nth vals 2) in
  let k = new_slot fn_state and v = new_slot fn_state in
  let ip = alloca_raw fn_state "i64" in
  set_site fn_state line None None;
  let ok = reg fn_state and okb = reg fn_state in
  ins fn_state "%s = call i32 @lr_ipairs_fast(ptr %s, ptr %s, ptr %s)" ok f s c;
  ins fn_state "%s = icmp ne i32 %s, 0" okb ok;
  term fn_state "br i1 %s, label %%%s, label %%%s" okb fast lcond;
  label fn_state fast;
  ins fn_state "store i64 1, ptr %s" ip;
  term fn_state "br label %%%s" fastcond;
  label fn_state fastcond;
  set_site fn_state line None None;
  let i = reg fn_state in
  ins fn_state "%s = load i64, ptr %s" i ip;
  let tp = ptr_payload fn_state s in
  let nometa = table_has_no_meta fn_state tp in
  term fn_state "br i1 %s, label %%%s, label %%%s" nometa fastread fallback;
  label fn_state fastread;
  let prev = reg fn_state in
  ins fn_state "%s = sub i64 %s, 1" prev i;
  set_ipairs_key fn_state c prev;
  let ep = reg fn_state in
  ins fn_state "%s = call ptr @table_getint(ptr %s, i64 %s)" ep tp i;
  let etag = tag_of fn_state ep in
  let isnil = reg fn_state in
  ins fn_state "%s = icmp eq i64 %s, 0" isnil etag;
  term fn_state "br i1 %s, label %%%s, label %%%s" isnil fin fastbody;
  label fn_state fastbody;
  set_ipairs_key fn_state k i;
  copy fn_state v ep;
  List.iteri (fun j (d : decl) -> init_local_value fn_state d.did (if j = 0 then k else v)) decls;
  loop_body fn_state fin b;
  if not fn_state.terminated then begin
    let next = reg fn_state in
    ins fn_state "%s = add i64 %s, 1" next i;
    ins fn_state "store i64 %s, ptr %s" next ip;
    term fn_state "br label %%%s" fastcond
  end;
  label fn_state fallback;
  let prev = reg fn_state in
  ins fn_state "%s = sub i64 %s, 1" prev i;
  set_ipairs_key fn_state c prev;
  term fn_state "br label %%%s" lcond;
  label fn_state lcond;
  set_site fn_state line None None;
  let ok2 = reg fn_state and ok2b = reg fn_state in
  ins fn_state "%s = call i32 @lr_forin(ptr %s, ptr %s, ptr %s, ptr %s, ptr %s)" ok2 f s c k v;
  ins fn_state "%s = icmp ne i32 %s, 0" ok2b ok2;
  term fn_state "br i1 %s, label %%%s, label %%%s" ok2b body fin;
  label fn_state body;
  List.iteri (fun j (d : decl) -> init_local_value fn_state d.did (if j = 0 then k else v)) decls;
  loop_body fn_state fin b;
  if not fn_state.terminated then term fn_state "br label %%%s" lcond;
  label fn_state fin

and gen_for_generic fn_state decls exprs b line =
  let n = fresh fn_state in
  let lcond = sprintf "Lcond%d" n and body = sprintf "Lbody%d" n and fin = sprintf "Lend%d" n in
  let vals = explist fn_state exprs 3 in
  let f = copy_tmp fn_state (List.nth vals 0) and s = copy_tmp fn_state (List.nth vals 1)
  and c = copy_tmp fn_state (List.nth vals 2) in
  let arr = alloc_array fn_state 2 in
  label fn_state lcond;
  copy fn_state (elem fn_state arr 0) s;
  copy fn_state (elem fn_state arr 1) c;
  let cnt = reg fn_state in
  set_site fn_state line None None;
  ins fn_state "%s = call i32 @lr_call(ptr %s, ptr %s, i32 2)" cnt f arr;
  let first = new_slot fn_state in
  ins fn_state "call void @lr_result(ptr %s, i32 %s, i32 0)" first cnt;
  let isnil = reg fn_state and isnilb = reg fn_state in
  ins fn_state "%s = call i32 @lr_isnil(ptr %s)" isnil first;
  ins fn_state "%s = icmp ne i32 %s, 0" isnilb isnil;
  term fn_state "br i1 %s, label %%%s, label %%%s" isnilb fin body;
  label fn_state body;
  copy fn_state c first;
  List.iteri
    (fun j (d : decl) ->
       let p = new_local fn_state d.did in
       ins fn_state "call void @lr_result(ptr %s, i32 %s, i32 %d)" p cnt j)
    decls;
  loop_body fn_state fin b;
  if not fn_state.terminated then term fn_state "br label %%%s" lcond;
  label fn_state fin

and return_stmt fn_state exprs =
  let fixed, last = split_multi exprs in
  match (fixed, last) with
  | [ e ], None when fn_state.ret_ty <> None ->
    let v = num fn_state e in
    let ty = match fn_state.ret_ty with Some t -> t | None -> Infer.TInt in
    ins fn_state "call void @lr_pop_frame()";
    term fn_state "ret %s %s" (llty ty) v
  | [], None ->
    ins fn_state "call void @lr_pop_frame()";
    term fn_state "ret i32 0"
  | [ e ], None ->
    let v = expr fn_state e in
    let r = reg fn_state in
    ins fn_state "%s = load ptr, ptr @lr_R" r;
    copy fn_state r v;
    ins fn_state "call void @lr_pop_frame()";
    term fn_state "ret i32 1"
  | [], Some Vararg ->
    let n = reg fn_state in
    ins fn_state "%s = call i32 @lr_ret_array(ptr %%va, i32 %%nva)" n;
    ins fn_state "call void @lr_pop_frame()";
    term fn_state "ret i32 %s" n
  | [], Some m ->
    let n = call_raw fn_state m in
    ins fn_state "call void @lr_pop_frame()";
    term fn_state "ret i32 %s" n
  | _ ->
    let arr, k = fill_args fn_state None fixed in
    ret_array fn_state arr k last
