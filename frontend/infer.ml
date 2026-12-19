open Ast

type ty = TBot | TInt | TFlt | TAny

type info = {
  tys : (int, ty) Hashtbl.t;
  boxed : (int, unit) Hashtbl.t;
  lua51 : bool;
  off : bool;
  ret : (int, ty) Hashtbl.t;
  escaped : (int, unit) Hashtbl.t;
  sfuncs : (int, func) Hashtbl.t;
  by_fid : (int, int) Hashtbl.t;
  gtys : (string, ty) Hashtbl.t;
  (* The typed side-entry pass keeps parameter types even when a function is
     used as a value. Its results only feed guarded static-call side entries;
     the normal pass still drives closure bodies and value calls. *)
  ignore_escape : bool;
}

let join a b =
  match (a, b) with
  | TBot, x | x, TBot -> x
  | x, y when x = y -> x
  | _ -> TAny

let is_multi = function Call _ | MethCall _ | Vararg -> true | _ -> false

let local_ty info id =
  if info.off then TAny
  else Option.value (Hashtbl.find_opt info.tys id) ~default:TBot

let arith op a b =
  match (a, b) with
  | TBot, _ | _, TBot -> TBot
  | TAny, _ | _, TAny -> TAny
  | TInt, TInt ->
    (match op with Add | Sub | Mul | IDiv | Mod -> TInt | Div | Pow -> TFlt | _ -> TAny)
  | _ -> (match op with Add | Sub | Mul | Div | Pow | IDiv | Mod -> TFlt | _ -> TAny)

let is_num_ty = function TInt | TFlt -> true | _ -> false

let call_ty info id args ~ret =
  match Hashtbl.find_opt info.sfuncs id with
  | Some fn
    when (info.ignore_escape || not (Hashtbl.mem info.escaped id)) && (not fn.vararg)
         && List.length args = List.length fn.params
         && not (List.exists is_multi args)
         && List.for_all (fun (d : decl) -> not (Hashtbl.mem info.boxed d.did)) fn.params
         && List.for_all
              (fun (d : decl) ->
                 match local_ty info d.did with TBot | TInt | TFlt -> true | TAny -> false)
              fn.params ->
    ret fn.fid
  | _ -> TAny

let rec type_of info e =
  if info.off then TAny
  else
    match e with
    | Call (Var { res = RStatic id; _ }, args, _) ->
      call_ty info id args ~ret:(fun fid -> Option.value (Hashtbl.find_opt info.ret fid) ~default:TBot)
    | Int _ -> TInt
    | Float _ -> TFlt
    | Var { res = RLocal id; _ } -> local_ty info id
    | Var { res = RUpval (_, id); _ } -> local_ty info id
    (* A global read stays TBot here: its type is tracked in gtys only for the
       guarded typed cache read, never as a guarantee for local scalars. *)
    | Var { res = RGlobal; _ } -> TBot
    | Paren e -> type_of info e
    | Un (Neg, a, _) -> (match type_of info a with (TBot | TInt | TFlt) as t -> t | _ -> TAny)
    | Bin ((Add | Sub | Mul | Div | Pow | IDiv | Mod) as op, a, b, _) ->
      arith op (type_of info a) (type_of info b)
    (* and/or always yields one of its operands: if both are numeric the
       result is numeric. TBot operands stay TAny because they may be any
       runtime value, not just an unproven number. *)
    | Bin ((And | Or), a, b, _) ->
      let ta = type_of info a and tb = type_of info b in
      if is_num_ty ta && is_num_ty tb then join ta tb else TAny
    (* Bitwise ops have no metamethods in this runtime (there are no __band /
       __bor / __shl entries in the MM table), so they only succeed on
       numbers and always return integers. *)
    | Bin ((BAnd | BOr | BXor | Shl | Shr), _, _, _) -> TInt
    | Un (BNot, _, _) -> TInt
    | _ -> TAny

let loop_ty info start step =
  let ta = type_of info start in
  let tc = match step with Some e -> type_of info e | None -> if info.lua51 then TFlt else TInt in
  match (ta, tc) with
  | TBot, _ | _, TBot -> TBot
  | TInt, TInt -> TInt
  | (TInt | TFlt), (TInt | TFlt) -> TFlt
  | _ -> TAny

let rec always_returns = function
  | [] -> false
  | stmts ->
    (match List.nth stmts (List.length stmts - 1) with
     | Return _ -> true
     | If (clauses, Some els) -> List.for_all (fun (_, b) -> always_returns b) clauses && always_returns els
     | Do b -> always_returns b
     | _ -> false)

let sig_of_fid info fid =
  match Hashtbl.find_opt info.by_fid fid with
  | None -> None
  | Some id when info.off || (not info.ignore_escape && Hashtbl.mem info.escaped id) -> None
  | Some id ->
    let fn = Hashtbl.find info.sfuncs id in
    let ptys = List.map (fun (d : decl) -> local_ty info d.did) fn.params in
    let rty = Option.value (Hashtbl.find_opt info.ret fid) ~default:TAny in
    let unboxed = List.for_all (fun (d : decl) -> not (Hashtbl.mem info.boxed d.did)) fn.params in
    if (not fn.vararg) && unboxed && List.for_all is_num_ty ptys && is_num_ty rty
    then Some (ptys, rty)
    else None

let run (chunks : func list) (res : Resolve.info) ~lua51 ~enabled ~ignore_escape : info =
  let by_fid = Hashtbl.create 16 in
  Hashtbl.iter (fun id fid -> Hashtbl.replace by_fid fid id) res.Resolve.statics;
  let info =
    { tys = Hashtbl.create 64; boxed = res.Resolve.boxed; lua51; off = not enabled;
      ret = Hashtbl.create 16; escaped = Hashtbl.create 16; sfuncs = res.Resolve.sfuncs; by_fid;
      gtys = Hashtbl.create 32; ignore_escape }
  in
  let cur_fid = ref 0 in
  let changed = ref false in
  let set id ty =
    let old = Option.value (Hashtbl.find_opt info.tys id) ~default:TBot in
    let nw = join old ty in
    if nw <> old then (Hashtbl.replace info.tys id nw; changed := true)
  in
  let set_ret fid ty =
    let old = Option.value (Hashtbl.find_opt info.ret fid) ~default:TBot in
    let nw = join old ty in
    if nw <> old then (Hashtbl.replace info.ret fid nw; changed := true)
  in
  let set_global name ty =
    let old = Option.value (Hashtbl.find_opt info.gtys name) ~default:TBot in
    let nw = join old ty in
    if nw <> old then (Hashtbl.replace info.gtys name nw; changed := true)
  in
  let escape id =
    if not (Hashtbl.mem info.escaped id) then (Hashtbl.replace info.escaped id (); changed := true);
    if not info.ignore_escape then
      match Hashtbl.find_opt info.sfuncs id with
      | Some fn -> List.iter (fun (d : decl) -> set d.did TAny) fn.params
      | None -> ()
  in
  let value_ty exprs i =
    let n = List.length exprs in
    if i < n && not (i = n - 1 && is_multi (List.nth exprs i)) then type_of info (List.nth exprs i) else TAny
  in
  let rec expr = function
    | Call (Var { res = RStatic id; _ }, args, _) ->
      (match Hashtbl.find_opt info.sfuncs id with
       | Some fn ->
         if List.length args <> List.length fn.params || List.exists is_multi args then escape id
         else List.iter2
                 (fun (d : decl) a ->
                    let t = type_of info a in
                    if info.ignore_escape then begin
                      (* Non-numeric call sites use the generic closure body. *)
                      if is_num_ty t then set d.did t
                    end else set d.did t)
                 fn.params args
       | None -> ());
      List.iter expr args
    | Var { res = RStatic id; _ } -> escape id
    | Func current_func -> func current_func
    | Index (o, k, _) -> expr o; expr k
    | Call (current_func, args, _) -> expr current_func; List.iter expr args
    | MethCall (o, _, args, _) -> expr o; List.iter expr args
    | Paren e | Un (_, e, _) -> expr e
    | Bin (_, a, b, _) -> expr a; expr b
    | Table fields -> List.iter (function Pos e -> expr e | Named (k, v) -> expr k; expr v) fields
    | _ -> ()
  and func current_func =
    let is_static = Hashtbl.mem by_fid current_func.fid in
    if not is_static then List.iter (fun (d : decl) -> set d.did TAny) current_func.params;
    let saved = !cur_fid in
    cur_fid := current_func.fid;
    block current_func.body;
    if is_static && not (always_returns current_func.body) then set_ret current_func.fid TAny;
    cur_fid := saved
  and block b = List.iter stmt b
  and stmt = function
    | Local (decls, exprs, _) ->
      List.iter expr exprs;
      List.iteri (fun i (d : decl) -> set d.did (value_ty exprs i)) decls
    | Assign (targets, exprs, _) ->
      List.iter expr targets;
      List.iter expr exprs;
      List.iteri
        (fun i t ->
           match t with
           | Var { res = RLocal id; _ } -> set id (value_ty exprs i)
           | Var { res = RUpval (_, id); _ } -> set id (value_ty exprs i)
           | Var { res = RGlobal; name; _ } -> set_global name (value_ty exprs i)
           | _ -> ())
        targets
    | CallStmt e -> expr e
    | If (cl, els) -> List.iter (fun (c, b) -> expr c; block b) cl; Option.iter block els
    | While (c, b) -> expr c; block b
    | Repeat (b, c) -> block b; expr c
    | NumFor (d, a, b, c, body, _) ->
      expr a; expr b; Option.iter expr c;
      set d.did (loop_ty info a c);
      block body
    | GenFor (decls, exprs, body, _) ->
      List.iter expr exprs;
      List.iter (fun (d : decl) -> set d.did TAny) decls;
      block body
    | Return (exprs, _) ->
      List.iter expr exprs;
      if Hashtbl.mem by_fid !cur_fid then
        set_ret !cur_fid (match exprs with [ e ] when not (is_multi e) -> type_of info e | _ -> TAny)
    | Break | Goto _ | Label _ -> ()
    | Do b -> block b
    | LocalFunc (d, current_func) -> set d.did TAny; func current_func
  in
  if not info.off then begin
    changed := true;
    while !changed do
      changed := false;
      List.iter func chunks
    done;
    Hashtbl.filter_map_inplace (fun _ t -> Some (if t = TBot then TAny else t)) info.tys;
    Hashtbl.filter_map_inplace (fun _ t -> Some (if t = TBot then TAny else t)) info.ret;
    Hashtbl.filter_map_inplace (fun _ t -> Some (if t = TBot then TAny else t)) info.gtys
  end;
  info
