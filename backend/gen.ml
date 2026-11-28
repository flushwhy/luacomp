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

let is_multi = function Call _ | MethCall _ | Vararg -> true | _ -> false

let split_multi exprs =
  match List.rev exprs with
  | last :: init when is_multi last -> (List.rev init, Some last)
  | _ -> (exprs, None)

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
let numeric fn_state e = match ty_of fn_state e with Infer.TInt | Infer.TFlt -> true | _ -> false
let same_typed a b = (a = Infer.TInt && b = Infer.TInt) || (a = Infer.TFlt && b = Infer.TFlt)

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
    let r = new_slot fn_state in
    set_site fn_state l (describe o) None;
    table_get_str fn_state obj key r;
    r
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
    ins fn_state "call void @lr_index(ptr %s, ptr %s, ptr %s)" r obj key;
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
  | Un (op, a, l) ->
    let x = expr fn_state a in
    let r = new_slot fn_state in
    set_site fn_state l (describe a) None;
    let f = match op with Neg -> "lr_neg" | Not -> "lr_not" | Len -> "lr_len" | BNot -> "lr_bnot" in
    ins fn_state "call void @%s(ptr %s, ptr %s)" f r x;
    r
  | Bin ((And | Or) as op, a, b, _) -> short_circuit fn_state op a b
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
  | RUpval i -> upval_ptr fn_state i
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
  | Var { res = RLocal id; _ } -> load_typed fn_state id
  | Un (Neg, a, _) ->
    let x = num fn_state a in
    let r = reg fn_state in
    if ty_of fn_state a = Infer.TInt then ins fn_state "%s = sub i64 0, %s" r x
    else ins fn_state "%s = fneg double %s" r x;
    r
  | Bin (op, a, b, l) -> num_bin fn_state op a b l
  | Call (f, args, l) -> fst (typed_call fn_state f args l)
  | _ -> failwith "internal error: not a numeric expression"

and typed_call fn_state f args l =
  let fid = match static_fid fn_state f with Some fid -> fid | None -> failwith "internal error: untyped call" in
  match Infer.sig_of_fid fn_state.module_state.infer fid with
  | None -> failwith "internal error: no typed signature"
  | Some (param_types, return_type) ->
    let regs = List.rev (List.fold_left (fun acc a -> num fn_state a :: acc) [] args) in
    let argl = String.concat ", " (List.map2 (fun t r -> sprintf "%s %s" (llty t) r) param_types regs) in
    let r = reg fn_state in
    set_site fn_state l None None;
    ins fn_state "%s = call %s %s(%s)" r (llty return_type) (fname fid) argl;
    (r, return_type)

and num_bin fn_state op a b line =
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
  | _ -> truthy fn_state (expr fn_state e)

(* ---- calls ---- *)

and multi fn_state e =
  match e with
  | Vararg -> { count = "%nva"; extra = "%va" }
  | _ -> { count = call_raw fn_state e; extra = "null" }

and fill_args fn_state first fixed =
  let k = List.length fixed + (if first = None then 0 else 1) in
  let arr = alloc_array fn_state k in
  let i = ref 0 in
  let put v = copy fn_state (elem fn_state arr !i) v; incr i in
  Option.iter put first;
  List.iter (fun e -> put (expr fn_state e)) fixed;
  (arr, k)

and call_with fn_state callee first args line desc =
  let fixed, last = split_multi args in
  let arr, k = fill_args fn_state first fixed in
  set_site fn_state line desc None;
  let n = reg fn_state in
  (match last with
   | None -> ins fn_state "%s = call i32 @lr_call(ptr %s, ptr %s, i32 %d)" n callee arr k
   | Some m ->
     let multi_result = multi fn_state m in
     ins fn_state "%s = call i32 @lr_call_ext(ptr %s, ptr %s, i32 %d, ptr %s, i32 %s)"
       n callee arr k multi_result.extra multi_result.count);
  n

and typed_static_call fn_state e =
  match e with
  | Call (f, args, l)
    when (match static_fid fn_state f with
          | Some fid -> Infer.sig_of_fid fn_state.module_state.infer fid <> None
          | None -> false) ->
    Some (typed_call fn_state f args l)
  | _ -> None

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
       (match static_fid fn_state f with
        | Some fid when snd (split_multi args) = None ->
          let arr, k = fill_args fn_state None args in
          let n = reg fn_state in
          ins fn_state "%s = call i32 %s(ptr %s, ptr %s, i32 %d)" n (fname fid) (func_closure fn_state fid) arr k;
          n
        | _ -> let callee = expr fn_state f in call_with fn_state callee None args l (describe f))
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
         ins fn_state "%s = getelementptr inbounds ptr, ptr %s, i64 %d" p clo (2 + i);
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

and plain_table_check fn_state objv tab body slow =
  let otag = tag_of fn_state objv in
  let istable = reg fn_state in
  ins fn_state "%s = icmp eq i64 %s, 5" istable otag;
  term fn_state "br i1 %s, label %%%s, label %%%s" istable tab slow;
  label fn_state tab;
  let tp = ptr_payload fn_state objv in
  let mp = reg fn_state in
  ins fn_state "%s = getelementptr inbounds i8, ptr %s, i64 56" mp tp;
  let meta = reg fn_state in
  ins fn_state "%s = load ptr, ptr %s" meta mp;
  let nometa = reg fn_state in
  ins fn_state "%s = icmp eq ptr %s, null" nometa meta;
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

and table_get_str fn_state obj key dst =
  let n = fresh fn_state in
  let tab = sprintf "Lgstab%d" n and body = sprintf "Lgsbody%d" n
  and probe = sprintf "Lgsprobe%d" n and cmp = sprintf "LGscmp%d" n
  and found = sprintf "Lgsfound%d" n and slow = sprintf "Lgsslow%d" n and join = sprintf "Lgsjoin%d" n in
  let tp = plain_table_check fn_state obj tab body slow in
  label fn_state body;
  let node = reg fn_state in
  let lhash = reg fn_state in
  let nsize = reg fn_state in
  ins fn_state "%s = load i64, ptr %s" nsize (offset_ptr fn_state tp 32);
  let nonzero = reg fn_state in
  ins fn_state "%s = icmp ne i64 %s, 0" nonzero nsize;
  term fn_state "br i1 %s, label %%%s, label %%%s" nonzero probe slow;
  label fn_state probe;
  let hn = reg fn_state and hk = reg fn_state and mask = reg fn_state and ix = reg fn_state
  and scaled = reg fn_state and nodes = reg fn_state in
  ins fn_state "%s = load i64, ptr %s" hn (offset_ptr fn_state tp 32);
  ins fn_state "%s = load ptr, ptr %s" nodes (offset_ptr fn_state tp 24);
  let lstr = ptr_payload fn_state key in
  ins fn_state "%s = load i64, ptr %s" hk (offset_ptr fn_state lstr 8);
  ins fn_state "%s = sub i64 %s, 1" mask hn;
  ins fn_state "%s = and i64 %s, %s" ix hk mask;
  ins fn_state "%s = mul i64 %s, 32" scaled ix;
  ins fn_state "%s = getelementptr inbounds i8, ptr %s, i64 %s" node nodes scaled;
  let kt = tag_of_node fn_state node in
  let isstr = reg fn_state in
  ins fn_state "%s = icmp eq i64 %s, 4" isstr kt;
  term fn_state "br i1 %s, label %%%s, label %%%s" isstr cmp slow;
  label fn_state cmp;
  let kp = reg fn_state in
  ins fn_state "%s = load ptr, ptr %s" kp (offset_ptr fn_state node 8);
  let same = reg fn_state in
  ins fn_state "%s = icmp eq ptr %s, %s" same kp lstr;
  term fn_state "br i1 %s, label %%%s, label %%%s" same found slow;
  label fn_state found;
  let v = reg fn_state in
  ins fn_state "%s = load %%V, ptr %s" v (offset_ptr fn_state node 16);
  ins fn_state "store %%V %s, ptr %s" v dst;
  term fn_state "br label %%%s" join;
  label fn_state slow;
  ins fn_state "call void @lr_getfield(ptr %s, ptr %s, ptr %s)" dst obj key;
  term fn_state "br label %%%s" join;
  label fn_state join

and table_set_str fn_state obj key v =
  let n = fresh fn_state in
  let tab = sprintf "Lsstab%d" n and body = sprintf "Lssbody%d" n
  and probe = sprintf "Lssprobe%d" n and cmp = sprintf "LSscmp%d" n
  and found = sprintf "Lssfound%d" n and slow = sprintf "Lssslow%d" n and join = sprintf "Lssjoin%d" n in
  let tp = plain_table_check fn_state obj tab body slow in
  label fn_state body;
  let node = reg fn_state in
  let nsize = reg fn_state in
  ins fn_state "%s = load i64, ptr %s" nsize (offset_ptr fn_state tp 32);
  let nonzero = reg fn_state in
  ins fn_state "%s = icmp ne i64 %s, 0" nonzero nsize;
  term fn_state "br i1 %s, label %%%s, label %%%s" nonzero probe slow;
  label fn_state probe;
  let hn = reg fn_state and hk = reg fn_state and mask = reg fn_state and ix = reg fn_state
  and scaled = reg fn_state and nodes = reg fn_state in
  ins fn_state "%s = load i64, ptr %s" hn (offset_ptr fn_state tp 32);
  ins fn_state "%s = load ptr, ptr %s" nodes (offset_ptr fn_state tp 24);
  let lstr = ptr_payload fn_state key in
  ins fn_state "%s = load i64, ptr %s" hk (offset_ptr fn_state lstr 8);
  ins fn_state "%s = sub i64 %s, 1" mask hn;
  ins fn_state "%s = and i64 %s, %s" ix hk mask;
  ins fn_state "%s = mul i64 %s, 32" scaled ix;
  ins fn_state "%s = getelementptr inbounds i8, ptr %s, i64 %s" node nodes scaled;
  let kt = tag_of_node fn_state node in
  let isstr = reg fn_state in
  ins fn_state "%s = icmp eq i64 %s, 4" isstr kt;
  term fn_state "br i1 %s, label %%%s, label %%%s" isstr cmp slow;
  label fn_state cmp;
  let kp = reg fn_state in
  ins fn_state "%s = load ptr, ptr %s" kp (offset_ptr fn_state node 8);
  let same = reg fn_state in
  ins fn_state "%s = icmp eq ptr %s, %s" same kp lstr;
  term fn_state "br i1 %s, label %%%s, label %%%s" same found slow;
  label fn_state found;
  let tmp = reg fn_state in
  ins fn_state "%s = load %%V, ptr %s" tmp v;
  ins fn_state "store %%V %s, ptr %s" tmp (offset_ptr fn_state node 16);
  term fn_state "br label %%%s" join;
  label fn_state slow;
  ins fn_state "call void @lr_setfield(ptr %s, ptr %s, ptr %s)" obj key v;
  term fn_state "br label %%%s" join;
  label fn_state join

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
    and strbody = sprintf "Laksb%d" n and strprobe = sprintf "Laksp%d" n
    and strcmp = sprintf "Laksc%d" n and foundint = sprintf "Lakfi%d" n
    and foundstr = sprintf "Lakfs%d" n and found = sprintf "Lakf%d" n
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
    let nonzero = reg fn_state in
    ins fn_state "%s = icmp ne i64 %s, 0" nonzero nsize;
    term fn_state "br i1 %s, label %%%s, label %%%s" nonzero strprobe slow;
    label fn_state strprobe;
    let nodes = reg fn_state and hk = reg fn_state and mask = reg fn_state
    and ix = reg fn_state and scaled = reg fn_state and node = reg fn_state in
    ins fn_state "%s = load ptr, ptr %s" nodes (offset_ptr fn_state tp 24);
    let lstr = ptr_payload fn_state keyv in
    ins fn_state "%s = load i64, ptr %s" hk (offset_ptr fn_state lstr 8);
    ins fn_state "%s = sub i64 %s, 1" mask nsize;
    ins fn_state "%s = and i64 %s, %s" ix hk mask;
    ins fn_state "%s = mul i64 %s, 32" scaled ix;
    ins fn_state "%s = getelementptr inbounds i8, ptr %s, i64 %s" node nodes scaled;
    let kt = tag_of_node fn_state node in
    let isstr = reg fn_state in
    ins fn_state "%s = icmp eq i64 %s, 4" isstr kt;
    term fn_state "br i1 %s, label %%%s, label %%%s" isstr strcmp slow;
    label fn_state strcmp;
    let kp = reg fn_state in
    ins fn_state "%s = load ptr, ptr %s" kp (offset_ptr fn_state node 8);
    let same = reg fn_state in
    ins fn_state "%s = icmp eq ptr %s, %s" same kp lstr;
    term fn_state "br i1 %s, label %%%s, label %%%s" same foundstr slow;
    label fn_state foundstr;
    let v = reg fn_state in
    ins fn_state "%s = load %%V, ptr %s" v (offset_ptr fn_state node 16);
    ins fn_state "store %%V %s, ptr %s" v slotv;
    term fn_state "br label %%%s" found;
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
    ins fn_state "call void @lr_setindex(ptr %s, ptr %s, ptr %s)" o k v
  | LField (o, k, l, d) ->
    set_site fn_state l d None;
    table_set_str fn_state o k v
  | LNum (o, k, ty, l, d) ->
    set_site fn_state l d None;
    if ty = Infer.TInt then table_set_i fn_state o k v
    else ins fn_state "call void @lr_setd(ptr %s, double %s, ptr %s)" o k v
  | LVar r ->
    (match r.res with
     | RLocal id -> assign_local_value fn_state id v
     | RUpval i -> copy fn_state (upval_ptr fn_state i) v
     | RGlobal ->
       let key = key_const fn_state.module_state r.name in
       ins fn_state "call void @lr_setglobal_c(ptr %s, ptr %s, ptr %s)" key v (global_cache fn_state.module_state key)
     | RStatic _ | Unresolved -> failwith "internal error: bad assignment target")

(* ---- statements ---- *)

let ret_array fn_state arr k last =
  let n = reg fn_state in
  (match last with
   | None -> ins fn_state "%s = call i32 @lr_ret_array(ptr %s, i32 %d)" n arr k
   | Some m ->
     let multi_result = multi fn_state m in
     ins fn_state "%s = call i32 @lr_ret_spread(ptr %s, i32 %d, ptr %s, i32 %s)" n arr k multi_result.extra multi_result.count);
  term fn_state "ret i32 %s" n

let rec stmt fn_state = function
  | Local (decls, exprs, _) -> local_stmt fn_state decls exprs
  | Assign ([ Var { res = RLocal id; _ } ], [ e ], _) when typed_local fn_state id ->
    store_typed fn_state id (num fn_state e)
  | Assign ([ Var ({ res = RLocal id; _ } as v) ], [ (Bin (op, a, b, l) as e) ], _)
    when not (typed_local fn_state id) ->
    if not (accum_assign fn_state id op a b l) then
      store_lvalue fn_state (LVar v) (expr fn_state e)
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
  | Do b -> block fn_state b
  | LocalFunc (d, f) ->
    if Hashtbl.mem fn_state.module_state.info.Resolve.statics d.did then Queue.add f fn_state.module_state.queue
    else begin
      let p = new_local fn_state d.did in
      copy fn_state p (func_value fn_state f)
    end

and block fn_state b = List.iter (stmt fn_state) b

and local_stmt fn_state decls exprs =
  let simple = List.length decls = List.length exprs && not (List.exists is_multi exprs) in
  if simple then
    List.iter2
      (fun (d : decl) e ->
         if typed_local fn_state d.did then store_typed fn_state d.did (num fn_state e)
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
    let mp = reg fn_state in
    ins fn_state "%s = getelementptr inbounds i8, ptr %s, i64 56" mp tp;
    let meta = reg fn_state in
    ins fn_state "%s = load ptr, ptr %s" meta mp;
    let nometa = reg fn_state in
    ins fn_state "%s = icmp eq ptr %s, null" nometa meta;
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

and gen_for_fast fn_state decls exprs b line =
  let n = fresh fn_state in
  let lcond = sprintf "Lcond%d" n and body = sprintf "Lbody%d" n and fin = sprintf "Lend%d" n in
  let vals = explist fn_state exprs 3 in
  let f = copy_tmp fn_state (List.nth vals 0) and s = copy_tmp fn_state (List.nth vals 1)
  and c = copy_tmp fn_state (List.nth vals 2) in
  let k = new_slot fn_state and v = new_slot fn_state in
  label fn_state lcond;
  set_site fn_state line None None;
  let ok = reg fn_state and okb = reg fn_state in
  ins fn_state "%s = call i32 @lr_forin(ptr %s, ptr %s, ptr %s, ptr %s, ptr %s)" ok f s c k v;
  ins fn_state "%s = icmp ne i32 %s, 0" okb ok;
  term fn_state "br i1 %s, label %%%s, label %%%s" okb body fin;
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
    term fn_state "ret %s %s" (llty ty) v
  | [], None -> term fn_state "ret i32 0"
  | [ e ], None ->
    let v = expr fn_state e in
    let r = reg fn_state in
    ins fn_state "%s = load ptr, ptr @lr_R" r;
    copy fn_state r v;
    term fn_state "ret i32 1"
  | [], Some Vararg ->
    let n = reg fn_state in
    ins fn_state "%s = call i32 @lr_ret_array(ptr %%va, i32 %%nva)" n;
    term fn_state "ret i32 %s" n
  | [], Some m ->
    let n = call_raw fn_state m in
    term fn_state "ret i32 %s" n
  | _ ->
    let arr, k = fill_args fn_state None fixed in
    ret_array fn_state arr k last
