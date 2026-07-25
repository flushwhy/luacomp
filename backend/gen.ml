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

let split_multi es =
  match List.rev es with
  | last :: init when is_multi last -> (List.rev init, Some last)
  | _ -> (es, None)

let binop_fn = function
  | Add -> "lr_add" | Sub -> "lr_sub" | Mul -> "lr_mul" | Div -> "lr_div"
  | IDiv -> "lr_idiv" | Mod -> "lr_mod" | Pow -> "lr_pow" | Concat -> "lr_concat"
  | Eq -> "lr_eq" | Ne -> "lr_ne" | Lt | Gt -> "lr_lt" | Le | Ge -> "lr_le"
  | BAnd -> "lr_band" | BOr -> "lr_bor" | BXor -> "lr_bxor" | Shl -> "lr_shl" | Shr -> "lr_shr"
  | And | Or -> assert false

let static_fid fs = function
  | Var { res = RStatic id; _ } -> Some (Hashtbl.find fs.ms.info.Resolve.statics id)
  | _ -> None

let ty_of fs e = Infer.type_of fs.ms.infer e
let numeric fs e = match ty_of fs e with Infer.TInt | Infer.TFlt -> true | _ -> false
let same_typed a b = (a = Infer.TInt && b = Infer.TInt) || (a = Infer.TFlt && b = Infer.TFlt)

let describe = function
  | Var { res = RGlobal; name; _ } -> Some (sprintf "global '%s'" name)
  | Var { res = RLocal _; name; _ } -> Some (sprintf "local '%s'" name)
  | Var { name; _ } -> Some (sprintf "upvalue '%s'" name)
  | Index (_, Str k, _) -> Some (sprintf "field '%s'" k)
  | _ -> None

let rec expr fs (e : expr) : string =
  match e with
  | ( Bin ((Add | Sub | Mul | Div | Pow | IDiv | Mod), _, _, _)
    | Un (Neg, _, _)
    | Call (Var { res = RStatic _; _ }, _, _) )
    when numeric fs e ->
    box_typed fs (ty_of fs e) (num fs e)
  | Nil -> let p = new_slot fs in set_nil fs p; p
  | True -> let p = new_slot fs in set_tagged fs p 1 "i64" "1"; p
  | False -> let p = new_slot fs in set_tagged fs p 1 "i64" "0"; p
  | Int n -> let p = new_slot fs in set_tagged fs p 2 "i64" (Int64.to_string n); p
  | Float f ->
    let p = new_slot fs in
    set_tagged fs p 3 "double" (sprintf "0x%016Lx" (Int64.bits_of_float f));
    p
  | Str s -> key_const fs.ms s
  | Var r -> var_get fs r
  | Paren e -> expr fs e
  | Index (o, (Str _ as k), l) ->
    let obj = expr fs o in
    let key = expr fs k in
    let r = new_slot fs in
    set_site fs l (describe o) None;
    ins fs "call void @lr_getfield(ptr %s, ptr %s, ptr %s)" r obj key;
    r
  | Index (o, k, l) when numeric fs k ->
    let obj = expr fs o in
    let kv = num fs k in
    let r = new_slot fs in
    set_site fs l (describe o) None;
    (match ty_of fs k with
     | Infer.TInt -> ins fs "call void @lr_geti(ptr %s, ptr %s, i64 %s)" r obj kv
     | _ -> ins fs "call void @lr_getd(ptr %s, ptr %s, double %s)" r obj kv);
    r
  | Index (o, k, l) ->
    let obj = expr fs o in
    let key = expr fs k in
    let r = new_slot fs in
    set_site fs l (describe o) None;
    ins fs "call void @lr_index(ptr %s, ptr %s, ptr %s)" r obj key;
    r
  | Call _ | MethCall _ ->
    let n = call_raw fs e in
    let r = new_slot fs in
    ins fs "call void @lr_first(ptr %s, i32 %s)" r n;
    r
  | Vararg ->
    let r = new_slot fs in
    ins fs "call void @lr_va_get(ptr %s, ptr %%va, i32 %%nva, i32 0)" r;
    r
  | Func f -> func_value fs f
  | Table fields -> table_ctor fs fields
  | Un (op, a, l) ->
    let x = expr fs a in
    let r = new_slot fs in
    set_site fs l (describe a) None;
    let f = match op with Neg -> "lr_neg" | Not -> "lr_not" | Len -> "lr_len" | BNot -> "lr_bnot" in
    ins fs "call void @%s(ptr %s, ptr %s)" f r x;
    r
  | Bin ((And | Or) as op, a, b, _) -> short_circuit fs op a b
  | Bin (op, a, b, l) ->
    let x = expr fs a in
    let y = expr fs b in
    let r = new_slot fs in
    let p, q = match op with Gt | Ge -> (y, x) | _ -> (x, y) in
    set_site fs l (describe a) (describe b);
    ins fs "call void @%s(ptr %s, ptr %s, ptr %s)" (binop_fn op) r p q;
    r

and short_circuit fs op a b =
  let r = new_slot fs in
  let n = fresh fs in
  let rhs = sprintf "Lrhs%d" n and fin = sprintf "Lend%d" n in
  copy fs r (expr fs a);
  let c = truthy fs r in
  if op = And then term fs "br i1 %s, label %%%s, label %%%s" c rhs fin
  else term fs "br i1 %s, label %%%s, label %%%s" c fin rhs;
  label fs rhs;
  copy fs r (expr fs b);
  label fs fin;
  r

and var_get fs (r : var_ref) =
  match r.res with
  | RLocal id when typed_local fs id -> box_typed fs (local_ty fs id) (load_typed fs id)
  | RLocal id -> local_ptr fs id
  | RUpval i -> upval_ptr fs i
  | RStatic id -> func_const fs.ms (Hashtbl.find fs.ms.info.Resolve.statics id)
  | RGlobal ->
    let t = new_slot fs in
    let key = key_const fs.ms r.name in
    ins fs "call void @lr_getglobal_c(ptr %s, ptr %s, ptr %s)" t key (global_cache fs.ms key);
    t
  | Unresolved -> failwith "internal error: unresolved variable"

(* ---- unboxed numbers and conditions ---- *)

and num fs e : string =
  match e with
  | Int n -> Int64.to_string n
  | Float f -> sprintf "0x%016Lx" (Int64.bits_of_float f)
  | Paren e -> num fs e
  | Var { res = RLocal id; _ } -> load_typed fs id
  | Un (Neg, a, _) ->
    let x = num fs a in
    let r = reg fs in
    if ty_of fs a = Infer.TInt then ins fs "%s = sub i64 0, %s" r x
    else ins fs "%s = fneg double %s" r x;
    r
  | Bin (op, a, b, l) -> num_bin fs op a b l
  | Call (f, args, l) -> fst (typed_call fs f args l)
  | _ -> failwith "internal error: not a numeric expression"

and typed_call fs f args l =
  let fid = match static_fid fs f with Some fid -> fid | None -> failwith "internal error: untyped call" in
  match Infer.sig_of_fid fs.ms.infer fid with
  | None -> failwith "internal error: no typed signature"
  | Some (ptys, rty) ->
    let regs = List.rev (List.fold_left (fun acc a -> num fs a :: acc) [] args) in
    let argl = String.concat ", " (List.map2 (fun t r -> sprintf "%s %s" (llty t) r) ptys regs) in
    let r = reg fs in
    set_site fs l None None;
    ins fs "%s = call %s %s(%s)" r (llty rty) (fname fid) argl;
    (r, rty)

and num_bin fs op a b line =
  let ta = ty_of fs a and tb = ty_of fs b in
  let x = num fs a in
  let y = num fs b in
  let r = reg fs in
  (match Infer.arith op ta tb with
   | Infer.TInt ->
     (match op with
      | Add -> ins fs "%s = add i64 %s, %s" r x y
      | Sub -> ins fs "%s = sub i64 %s, %s" r x y
      | Mul -> ins fs "%s = mul i64 %s, %s" r x y
      | IDiv -> set_site fs line None None; ins fs "%s = call i64 @lr_idiv_i(i64 %s, i64 %s)" r x y
      | _ -> set_site fs line None None; ins fs "%s = call i64 @lr_mod_i(i64 %s, i64 %s)" r x y)
   | _ ->
     let xd = to_double fs ta x in
     let yd = to_double fs tb y in
     (match op with
      | Add -> ins fs "%s = fadd double %s, %s" r xd yd
      | Sub -> ins fs "%s = fsub double %s, %s" r xd yd
      | Mul -> ins fs "%s = fmul double %s, %s" r xd yd
      | Div -> ins fs "%s = fdiv double %s, %s" r xd yd
      | Pow -> ins fs "%s = call double @llvm.pow.f64(double %s, double %s)" r xd yd
      | IDiv ->
        let q = reg fs in
        ins fs "%s = fdiv double %s, %s" q xd yd;
        ins fs "%s = call double @llvm.floor.f64(double %s)" r q
      | _ -> ins fs "%s = call double @lr_mod_f(double %s, double %s)" r xd yd));
  r

and cond fs e : string =
  match e with
  | True -> "true"
  | False -> "false"
  | Un (Not, a, _) ->
    let c = cond fs a in
    let r = reg fs in
    ins fs "%s = xor i1 %s, true" r c;
    r
  | Bin ((Lt | Le | Gt | Ge | Eq | Ne) as op, a, b, _) when same_typed (ty_of fs a) (ty_of fs b) ->
    let x = num fs a in
    let y = num fs b in
    let r = reg fs in
    if ty_of fs a = Infer.TInt then begin
      let c = match op with Lt -> "slt" | Le -> "sle" | Gt -> "sgt" | Ge -> "sge" | Eq -> "eq" | _ -> "ne" in
      ins fs "%s = icmp %s i64 %s, %s" r c x y
    end else begin
      let c = match op with Lt -> "olt" | Le -> "ole" | Gt -> "ogt" | Ge -> "oge" | Eq -> "oeq" | _ -> "une" in
      ins fs "%s = fcmp %s double %s, %s" r c x y
    end;
    r
  | _ -> truthy fs (expr fs e)

(* ---- calls ---- *)

and multi fs e =
  match e with
  | Vararg -> { count = "%nva"; extra = "%va" }
  | _ -> { count = call_raw fs e; extra = "null" }

and fill_args fs first fixed =
  let k = List.length fixed + (if first = None then 0 else 1) in
  let arr = alloc_array fs k in
  let i = ref 0 in
  let put v = copy fs (elem fs arr !i) v; incr i in
  Option.iter put first;
  List.iter (fun e -> put (expr fs e)) fixed;
  (arr, k)

and call_with fs callee first args line desc =
  let fixed, last = split_multi args in
  let arr, k = fill_args fs first fixed in
  set_site fs line desc None;
  let n = reg fs in
  (match last with
   | None -> ins fs "%s = call i32 @lr_call(ptr %s, ptr %s, i32 %d)" n callee arr k
   | Some m ->
     let mu = multi fs m in
     ins fs "%s = call i32 @lr_call_ext(ptr %s, ptr %s, i32 %d, ptr %s, i32 %s)"
       n callee arr k mu.extra mu.count);
  n

and call_raw fs e =
  match e with
  | Call (f, args, l)
    when (match static_fid fs f with
          | Some fid -> Infer.sig_of_fid fs.ms.infer fid <> None
          | None -> false) ->
    let r, rty = typed_call fs f args l in
    let boxed = box_typed fs rty r in
    let rp = reg fs in
    ins fs "%s = load ptr, ptr @lr_R" rp;
    copy fs rp boxed;
    "1"
  | Call (f, args, l) ->
    (match static_fid fs f with
     | Some fid when snd (split_multi args) = None ->
       let arr, k = fill_args fs None args in
       let n = reg fs in
       ins fs "%s = call i32 %s(ptr %s, ptr %s, i32 %d)" n (fname fid) (func_closure fs fid) arr k;
       n
     | _ -> let callee = expr fs f in call_with fs callee None args l (describe f))
  | MethCall (o, name, args, l) ->
    let obj = expr fs o in
    let callee = new_slot fs in
    set_site fs l (describe o) None;
    ins fs "call void @lr_index(ptr %s, ptr %s, ptr %s)" callee obj (key_const fs.ms name);
    call_with fs callee (Some obj) args l (Some (sprintf "method '%s'" name))
  | _ -> failwith "internal error: not a call"

and func_closure fs fid =
  ignore (func_const fs.ms fid);
  sprintf "@c%d" fid

and func_value fs (f : func) =
  Queue.add f fs.ms.queue;
  let nup = Array.length f.upvals in
  if nup = 0 then func_const fs.ms f.fid
  else begin
    let clo = reg fs in
    ins fs "%s = call ptr @lr_closure_new(ptr %s, i32 %d)" clo (fname f.fid) nup;
    Array.iteri
      (fun i id ->
         let box = box_for_capture fs id in
         let p = reg fs in
         ins fs "%s = getelementptr inbounds ptr, ptr %s, i64 %d" p clo (2 + i);
         ins fs "store ptr %s, ptr %s" box p)
      f.upvals;
    let v = new_slot fs in
    set_tagged fs v 6 "ptr" clo;
    v
  end

(* ---- tables ---- *)

and table_ctor fs fields =
  let npos = List.length (List.filter (function Pos _ -> true | _ -> false) fields) in
  let t = reg fs in
  ins fs "%s = call ptr @lr_table_new(i32 %d, i32 %d)" t npos (List.length fields - npos);
  let v = new_slot fs in
  set_tagged fs v 5 "ptr" t;
  let idx = ref 1 in
  let rec go = function
    | [] -> ()
    | Pos e :: [] when is_multi e ->
      let mu = multi fs e in
      if mu.extra = "null" then
        ins fs "call void @lr_table_append_multi(ptr %s, i64 %d, i32 %s)" t !idx mu.count
      else ins fs "call void @lr_table_append_va(ptr %s, i64 %d, ptr %s, i32 %s)" t !idx mu.extra mu.count
    | Pos e :: rest ->
      ins fs "call void @lr_table_seti(ptr %s, i64 %d, ptr %s)" t !idx (expr fs e);
      incr idx;
      go rest
    | Named (k, e) :: rest ->
      let kp = expr fs k in
      let vp = expr fs e in
      ins fs "call void @lr_table_rawset(ptr %s, ptr %s, ptr %s)" t kp vp;
      go rest
  in
  go fields;
  v

(* ---- value lists ---- *)

let fetch fs mu dst j =
  if mu.extra = "null" then ins fs "call void @lr_result(ptr %s, i32 %s, i32 %d)" dst mu.count j
  else ins fs "call void @lr_va_get(ptr %s, ptr %s, i32 %s, i32 %d)" dst mu.extra mu.count j

let explist fs es want =
  let n = List.length es in
  let out = ref [] in
  List.iteri
    (fun i e ->
       if i = n - 1 && is_multi e && want > i then begin
         let mu = multi fs e in
         for j = 0 to want - i - 1 do
           let t = new_slot fs in
           fetch fs mu t j;
           out := t :: !out
         done
       end else begin
         let v = expr fs e in
         if i < want then out := (if want > 1 then copy_tmp fs v else v) :: !out
       end)
    es;
  let missing = want - List.length !out in
  for _ = 1 to missing do
    let t = new_slot fs in
    set_nil fs t;
    out := t :: !out
  done;
  List.rev !out

(* ---- assignment ---- *)

let prep_lvalue fs ~dup = function
  | Var r -> LVar r
  | Index (o, (Str _ as k), l) ->
    let op = expr fs o in
    let op = if dup then copy_tmp fs op else op in
    LField (op, expr fs k, l, describe o)
  | Index (o, k, l) when numeric fs k ->
    let op = expr fs o in
    let kv = num fs k in
    let op = if dup then copy_tmp fs op else op in
    LNum (op, kv, ty_of fs k, l, describe o)
  | Index (o, k, l) ->
    let op = expr fs o in
    let kp = expr fs k in
    let d = describe o in
    if dup then LIndex (copy_tmp fs op, copy_tmp fs kp, l, d) else LIndex (op, kp, l, d)
  | _ -> failwith "internal error: bad assignment target"

let store_lvalue fs lv v =
  match lv with
  | LIndex (o, k, l, d) ->
    set_site fs l d None;
    ins fs "call void @lr_setindex(ptr %s, ptr %s, ptr %s)" o k v
  | LField (o, k, l, d) ->
    set_site fs l d None;
    ins fs "call void @lr_setfield(ptr %s, ptr %s, ptr %s)" o k v
  | LNum (o, k, ty, l, d) ->
    set_site fs l d None;
    if ty = Infer.TInt then ins fs "call void @lr_seti(ptr %s, i64 %s, ptr %s)" o k v
    else ins fs "call void @lr_setd(ptr %s, double %s, ptr %s)" o k v
  | LVar r ->
    (match r.res with
     | RLocal id -> assign_local_value fs id v
     | RUpval i -> copy fs (upval_ptr fs i) v
     | RGlobal ->
       let key = key_const fs.ms r.name in
       ins fs "call void @lr_setglobal_c(ptr %s, ptr %s, ptr %s)" key v (global_cache fs.ms key)
     | RStatic _ | Unresolved -> failwith "internal error: bad assignment target")

(* ---- statements ---- *)

let ret_array fs arr k last =
  let n = reg fs in
  (match last with
   | None -> ins fs "%s = call i32 @lr_ret_array(ptr %s, i32 %d)" n arr k
   | Some m ->
     let mu = multi fs m in
     ins fs "%s = call i32 @lr_ret_spread(ptr %s, i32 %d, ptr %s, i32 %s)" n arr k mu.extra mu.count);
  term fs "ret i32 %s" n

let rec stmt fs = function
  | Local (ds, es, _) -> local_stmt fs ds es
  | Assign ([ Var { res = RLocal id; _ } ], [ e ], _) when typed_local fs id ->
    store_typed fs id (num fs e)
  | Assign ([ t ], [ e ], _) ->
    let lv = prep_lvalue fs ~dup:false t in
    store_lvalue fs lv (expr fs e)
  | Assign (ts, es, _) ->
    let lvs = List.map (prep_lvalue fs ~dup:true) ts in
    let vals = explist fs es (List.length ts) in
    List.iter2 (store_lvalue fs) lvs vals
  | CallStmt e -> ignore (call_raw fs e)
  | If (clauses, els) -> if_stmt fs clauses els
  | While (c, b) -> while_stmt fs c b
  | Repeat (b, c) -> repeat_stmt fs b c
  | NumFor (d, a, b, c, body, l) -> num_for fs d a b c body l
  | GenFor (ds, es, body, l) -> gen_for fs ds es body l
  | Return (es, _) -> return_stmt fs es
  | Break ->
    (match fs.breaks with
     | l :: _ -> term fs "br label %%%s" l
     | [] -> failwith "'break' outside a loop")
  | Do b -> block fs b
  | LocalFunc (d, f) ->
    if Hashtbl.mem fs.ms.info.Resolve.statics d.did then Queue.add f fs.ms.queue
    else begin
      let p = new_local fs d.did in
      copy fs p (func_value fs f)
    end

and block fs b = List.iter (stmt fs) b

and local_stmt fs ds es =
  let simple = List.length ds = List.length es && not (List.exists is_multi es) in
  if simple then
    List.iter2
      (fun (d : decl) e ->
         if typed_local fs d.did then store_typed fs d.did (num fs e)
         else begin
           let v = expr fs e in
           copy fs (new_local fs d.did) v
         end)
      ds es
  else begin
    let vals = explist fs es (List.length ds) in
    List.iter2 (fun (d : decl) v -> init_local_value fs d.did v) ds vals
  end

and loop_body fs exit_label b =
  fs.breaks <- exit_label :: fs.breaks;
  block fs b;
  fs.breaks <- List.tl fs.breaks

and if_stmt fs clauses els =
  let n = fresh fs in
  let fin = sprintf "Lend%d" n in
  List.iteri
    (fun i (c, b) ->
       let thn = sprintf "Lthen%d_%d" n i and nxt = sprintf "Lnext%d_%d" n i in
       let t = cond fs c in
       term fs "br i1 %s, label %%%s, label %%%s" t thn nxt;
       label fs thn;
       block fs b;
       if not fs.terminated then term fs "br label %%%s" fin;
       label fs nxt)
    clauses;
  Option.iter (block fs) els;
  label fs fin

and while_stmt fs c b =
  let n = fresh fs in
  let lcond = sprintf "Lcond%d" n and body = sprintf "Lbody%d" n and fin = sprintf "Lend%d" n in
  label fs lcond;
  let t = cond fs c in
  term fs "br i1 %s, label %%%s, label %%%s" t body fin;
  label fs body;
  loop_body fs fin b;
  if not fs.terminated then term fs "br label %%%s" lcond;
  label fs fin

and repeat_stmt fs b c =
  let n = fresh fs in
  let body = sprintf "Lbody%d" n and fin = sprintf "Lend%d" n in
  label fs body;
  fs.breaks <- fin :: fs.breaks;
  block fs b;
  let t = cond fs c in
  term fs "br i1 %s, label %%%s, label %%%s" t fin body;
  fs.breaks <- List.tl fs.breaks;
  label fs fin

and set_loop_var fs (d : decl) ty r =
  if typed_local fs d.did then store_typed fs d.did r
  else begin
    let p = new_local fs d.did in
    set_tagged fs p (if ty = Infer.TInt then 2 else 3) (llty ty) r
  end

and literal_step = function
  | None -> None
  | Some (Int k) when k <> 0L -> Some (`I k)
  | Some (Float f) when f <> 0.0 -> Some (`F f)
  | _ -> None

and num_for fs d start stop step b line =
  let info = fs.ms.infer in
  set_site fs line None None;
  let lty = Infer.loop_ty info start step in
  let lit = if step = None then Some (if !Lexer.lua51 then `F 1.0 else `I 1L) else literal_step step in
  match (lty, lit) with
  | Infer.TInt, Some (`I k) -> int_loop fs d start stop k b
  | Infer.TFlt, Some lit when numeric fs start ->
    let k = match lit with `I k -> Int64.to_float k | `F f -> f in
    float_loop fs d start stop k b
  | _ -> generic_loop fs d start stop step b

and int_loop fs d start stop k b =
  let n = fresh fs in
  let chk = sprintf "Lchk%d" n and prep = sprintf "Lprep%d" n and body = sprintf "Lbody%d" n
  and stp = sprintf "Lstep%d" n and cont = sprintf "Lcont%d" n and fin = sprintf "Lend%d" n in
  let idx = alloca_raw fs "i64" and cnt = alloca_raw fs "i64" and skip = alloca_raw fs "i32" in
  let s0 = num fs start in
  ins fs "store i32 0, ptr %s" skip;
  let lim =
    if ty_of fs stop = Infer.TInt then num fs stop
    else begin
      let l = reg fs in
      ins fs "%s = call i64 @lr_forlimit(ptr %s, i64 %Ld, ptr %s)" l (expr fs stop) k skip;
      l
    end
  in
  let sk = reg fs and skb = reg fs in
  ins fs "%s = load i32, ptr %s" sk skip;
  ins fs "%s = icmp ne i32 %s, 0" skb sk;
  term fs "br i1 %s, label %%%s, label %%%s" skb fin chk;
  label fs chk;
  let empty = reg fs and diff = reg fs and c0 = reg fs in
  let up = Int64.compare k 0L > 0 in
  ins fs "%s = icmp %s i64 %s, %s" empty (if up then "sgt" else "slt") s0 lim;
  term fs "br i1 %s, label %%%s, label %%%s" empty fin prep;
  label fs prep;
  if up then ins fs "%s = sub i64 %s, %s" diff lim s0 else ins fs "%s = sub i64 %s, %s" diff s0 lim;
  ins fs "%s = udiv i64 %s, %Lu" c0 diff (if up then k else Int64.neg k);
  ins fs "store i64 %s, ptr %s" c0 cnt;
  ins fs "store i64 %s, ptr %s" s0 idx;
  label fs body;
  let cur = reg fs in
  ins fs "%s = load i64, ptr %s" cur idx;
  set_loop_var fs d Infer.TInt cur;
  loop_body fs fin b;
  label fs stp;
  let c = reg fs and z = reg fs in
  ins fs "%s = load i64, ptr %s" c cnt;
  ins fs "%s = icmp eq i64 %s, 0" z c;
  term fs "br i1 %s, label %%%s, label %%%s" z fin cont;
  label fs cont;
  let c1 = reg fs and i0 = reg fs and i1 = reg fs in
  ins fs "%s = sub i64 %s, 1" c1 c;
  ins fs "store i64 %s, ptr %s" c1 cnt;
  ins fs "%s = load i64, ptr %s" i0 idx;
  ins fs "%s = add i64 %s, %Ld" i1 i0 k;
  ins fs "store i64 %s, ptr %s" i1 idx;
  term fs "br label %%%s" body;
  label fs fin

and float_loop fs d start stop k b =
  let n = fresh fs in
  let lcond = sprintf "Lcond%d" n and body = sprintf "Lbody%d" n
  and stp = sprintf "Lstep%d" n and fin = sprintf "Lend%d" n in
  let idx = alloca_raw fs "double" in
  let s0 = to_double fs (ty_of fs start) (num fs start) in
  let lim =
    match ty_of fs stop with
    | (Infer.TInt | Infer.TFlt) as t -> to_double fs t (num fs stop)
    | _ ->
      let l = reg fs in
      ins fs "%s = call double @lr_forlimit_d(ptr %s)" l (expr fs stop);
      l
  in
  let step_lit = sprintf "0x%016Lx" (Int64.bits_of_float k) in
  ins fs "store double %s, ptr %s" s0 idx;
  label fs lcond;
  let cur = reg fs and ok = reg fs in
  ins fs "%s = load double, ptr %s" cur idx;
  ins fs "%s = fcmp %s double %s, %s" ok (if k > 0.0 then "ole" else "oge") cur lim;
  term fs "br i1 %s, label %%%s, label %%%s" ok body fin;
  label fs body;
  set_loop_var fs d Infer.TFlt cur;
  loop_body fs fin b;
  label fs stp;
  let i0 = reg fs and i1 = reg fs in
  ins fs "%s = load double, ptr %s" i0 idx;
  ins fs "%s = fadd double %s, %s" i1 i0 step_lit;
  ins fs "store double %s, ptr %s" i1 idx;
  term fs "br label %%%s" lcond;
  label fs fin

and generic_loop fs d start stop step b =
  let n = fresh fs in
  let lcond = sprintf "Lcond%d" n and body = sprintf "Lbody%d" n
  and stp = sprintf "Lstep%d" n and fin = sprintf "Lend%d" n in
  let idx = new_slot fs and lim = new_slot fs and st = new_slot fs in
  copy fs idx (expr fs start);
  copy fs lim (expr fs stop);
  (match step with
   | Some s -> copy fs st (expr fs s)
   | None ->
     if !Lexer.lua51 then set_tagged fs st 3 "double" "0x3FF0000000000000"
     else set_tagged fs st 2 "i64" "1");
  ins fs "call void @lr_for_prep(ptr %s, ptr %s, ptr %s)" idx lim st;
  label fs lcond;
  let ok = reg fs and okb = reg fs in
  ins fs "%s = call i32 @lr_for_check(ptr %s, ptr %s, ptr %s)" ok idx lim st;
  ins fs "%s = icmp ne i32 %s, 0" okb ok;
  term fs "br i1 %s, label %%%s, label %%%s" okb body fin;
  label fs body;
  init_local_value fs d.did idx;
  loop_body fs fin b;
  label fs stp;
  ins fs "call void @lr_for_step(ptr %s, ptr %s)" idx st;
  term fs "br label %%%s" lcond;
  label fs fin

and gen_for fs ds es b line =
  if List.length ds <= 2 then gen_for_fast fs ds es b line else gen_for_generic fs ds es b line

and gen_for_fast fs ds es b line =
  let n = fresh fs in
  let lcond = sprintf "Lcond%d" n and body = sprintf "Lbody%d" n and fin = sprintf "Lend%d" n in
  let vals = explist fs es 3 in
  let f = copy_tmp fs (List.nth vals 0) and s = copy_tmp fs (List.nth vals 1)
  and c = copy_tmp fs (List.nth vals 2) in
  let k = new_slot fs and v = new_slot fs in
  label fs lcond;
  set_site fs line None None;
  let ok = reg fs and okb = reg fs in
  ins fs "%s = call i32 @lr_forin(ptr %s, ptr %s, ptr %s, ptr %s, ptr %s)" ok f s c k v;
  ins fs "%s = icmp ne i32 %s, 0" okb ok;
  term fs "br i1 %s, label %%%s, label %%%s" okb body fin;
  label fs body;
  List.iteri (fun j (d : decl) -> init_local_value fs d.did (if j = 0 then k else v)) ds;
  loop_body fs fin b;
  if not fs.terminated then term fs "br label %%%s" lcond;
  label fs fin

and gen_for_generic fs ds es b line =
  let n = fresh fs in
  let lcond = sprintf "Lcond%d" n and body = sprintf "Lbody%d" n and fin = sprintf "Lend%d" n in
  let vals = explist fs es 3 in
  let f = copy_tmp fs (List.nth vals 0) and s = copy_tmp fs (List.nth vals 1)
  and c = copy_tmp fs (List.nth vals 2) in
  let arr = alloc_array fs 2 in
  label fs lcond;
  copy fs (elem fs arr 0) s;
  copy fs (elem fs arr 1) c;
  let cnt = reg fs in
  set_site fs line None None;
  ins fs "%s = call i32 @lr_call(ptr %s, ptr %s, i32 2)" cnt f arr;
  let first = new_slot fs in
  ins fs "call void @lr_result(ptr %s, i32 %s, i32 0)" first cnt;
  let isnil = reg fs and isnilb = reg fs in
  ins fs "%s = call i32 @lr_isnil(ptr %s)" isnil first;
  ins fs "%s = icmp ne i32 %s, 0" isnilb isnil;
  term fs "br i1 %s, label %%%s, label %%%s" isnilb fin body;
  label fs body;
  copy fs c first;
  List.iteri
    (fun j (d : decl) ->
       let p = new_local fs d.did in
       ins fs "call void @lr_result(ptr %s, i32 %s, i32 %d)" p cnt j)
    ds;
  loop_body fs fin b;
  if not fs.terminated then term fs "br label %%%s" lcond;
  label fs fin

and return_stmt fs es =
  let fixed, last = split_multi es in
  match (fixed, last) with
  | [ e ], None when fs.ret_ty <> None ->
    let v = num fs e in
    let ty = match fs.ret_ty with Some t -> t | None -> Infer.TInt in
    term fs "ret %s %s" (llty ty) v
  | [], None -> term fs "ret i32 0"
  | [ e ], None ->
    let v = expr fs e in
    let r = reg fs in
    ins fs "%s = load ptr, ptr @lr_R" r;
    copy fs r v;
    term fs "ret i32 1"
  | [], Some Vararg ->
    let n = reg fs in
    ins fs "%s = call i32 @lr_ret_array(ptr %%va, i32 %%nva)" n;
    term fs "ret i32 %s" n
  | [], Some m ->
    let n = call_raw fs m in
    term fs "ret i32 %s" n
  | _ ->
    let arr, k = fill_args fs None fixed in
    ret_array fs arr k last
