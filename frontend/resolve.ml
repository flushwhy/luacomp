open Ast

exception Error of string * int

type info = {
  boxed : (int, unit) Hashtbl.t;
  statics : (int, int) Hashtbl.t;
  sfuncs : (int, func) Hashtbl.t;
  owner : (int, int) Hashtbl.t;
}

type ctx = { fn : func; mutable scopes : (string * int) list list }

let run (chunks : func list) : info =
  let owner = Hashtbl.create 64 in
  let assigned = Hashtbl.create 16 in
  let local_fns = Hashtbl.create 16 in
  let funcs = Hashtbl.create 16 in
  let caps = Hashtbl.create 16 in
  let refs = ref [] in
  let stack = ref [] in
  let cur () = List.hd !stack in
  let push_scope () = let c = cur () in c.scopes <- [] :: c.scopes in
  let pop_scope () = let c = cur () in c.scopes <- List.tl c.scopes in
  let declare (d : decl) =
    let c = cur () in
    Hashtbl.replace owner d.did c.fn.fid;
    match c.scopes with
    | s :: rest -> c.scopes <- ((d.dname, d.did) :: s) :: rest
    | [] -> assert false
  in
  let lookup name =
    List.find_map (fun c -> List.find_map (List.assoc_opt name) c.scopes) !stack
  in
  let add_cap fid id =
    let l = Option.value (Hashtbl.find_opt caps fid) ~default:[] in
    if not (List.mem id l) then Hashtbl.replace caps fid (id :: l)
  in
  let capture_chain id owner_fid =
    let rec go = function
      | c :: rest when c.fn.fid <> owner_fid -> add_cap c.fn.fid id; go rest
      | _ -> ()
    in
    go !stack
  in
  let resolve_ref (r : var_ref) assign =
    match lookup r.name with
    | None -> r.res <- RGlobal
    | Some id ->
      if assign then Hashtbl.replace assigned id ();
      let o = Hashtbl.find owner id in
      let here = (cur ()).fn.fid in
      if o <> here then capture_chain id o;
      refs := (r, id, here) :: !refs
  in
  let rec expr = function
    | Nil | True | False | Int _ | Float _ | Str _ | Vararg -> ()
    | Var r -> resolve_ref r false
    | Index (o, k, _) -> expr o; expr k
    | Call (f, args, _) -> expr f; List.iter expr args
    | MethCall (o, _, args, _) -> expr o; List.iter expr args
    | Func f -> func f
    | Paren e -> expr e
    | Bin (_, a, b, _) -> expr a; expr b
    | Un (_, a, _) -> expr a
    | Table fields ->
      List.iter (function Pos e -> expr e | Named (k, v) -> expr k; expr v) fields
  and lvalue = function
    | Var r -> resolve_ref r true
    | Index (o, k, _) -> expr o; expr k
    | _ -> ()
  and func f =
    Hashtbl.replace funcs f.fid f;
    stack := { fn = f; scopes = [ [] ] } :: !stack;
    List.iter declare f.params;
    block f.body;
    stack := List.tl !stack
  and block b = List.iter stmt b
  and scoped b = push_scope (); block b; pop_scope ()
  and stmt = function
    | Local (ds, es, _) -> List.iter expr es; List.iter declare ds
    | Assign (ts, es, _) -> List.iter lvalue ts; List.iter expr es
    | CallStmt e -> expr e
    | If (cl, els) ->
      List.iter (fun (c, b) -> expr c; scoped b) cl;
      Option.iter scoped els
    | While (c, b) -> expr c; scoped b
    | Repeat (b, c) -> push_scope (); block b; expr c; pop_scope ()
    | NumFor (d, a, b, c, body, _) ->
      expr a; expr b; Option.iter expr c;
      push_scope (); declare d; block body; pop_scope ()
    | GenFor (ds, es, body, _) ->
      List.iter expr es;
      push_scope (); List.iter declare ds; block body; pop_scope ()
    | Return (es, _) -> List.iter expr es
    | Break -> ()
    | Do b -> scoped b
    | LocalFunc (d, f) -> declare d; Hashtbl.replace local_fns d.did f; func f
  in
  List.iter func chunks;
  let candidates = Hashtbl.create 16 in
  Hashtbl.iter (fun id _ -> if not (Hashtbl.mem assigned id) then Hashtbl.replace candidates id ()) local_fns;
  let caps_of fid = Option.value (Hashtbl.find_opt caps fid) ~default:[] in
  let changed = ref true in
  while !changed do
    changed := false;
    Hashtbl.iter
      (fun id () ->
         let f = Hashtbl.find local_fns id in
         let blocked c = c <> id && not (Hashtbl.mem candidates c) in
         if List.exists blocked (caps_of f.fid) then begin
           Hashtbl.remove candidates id;
           changed := true
         end)
      (Hashtbl.copy candidates)
  done;
  let boxed = Hashtbl.create 16 in
  Hashtbl.iter
    (fun _ f ->
       let ups = List.rev (caps_of f.fid) |> List.filter (fun c -> not (Hashtbl.mem candidates c)) in
       f.upvals <- Array.of_list ups;
       List.iter (fun c -> Hashtbl.replace boxed c ()) ups)
    funcs;
  let index_of arr id =
    let rec go i = if arr.(i) = id then i else go (i + 1) in
    go 0
  in
  List.iter
    (fun ((r : var_ref), id, here) ->
       if Hashtbl.mem candidates id then r.res <- RStatic id
       else if Hashtbl.find owner id = here then r.res <- RLocal id
       else r.res <- RUpval (index_of (Hashtbl.find funcs here).upvals id))
    !refs;
  let statics = Hashtbl.create 16 in
  Hashtbl.iter (fun id () -> Hashtbl.replace statics id (Hashtbl.find local_fns id).fid) candidates;
  let sfuncs = Hashtbl.create 16 in
  Hashtbl.iter (fun id () -> Hashtbl.replace sfuncs id (Hashtbl.find local_fns id)) candidates;
  { boxed; statics; sfuncs; owner }
