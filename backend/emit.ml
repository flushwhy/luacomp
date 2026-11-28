open Frontend
open Ast
open Printf

type modstate = {
  consts : Buffer.t;
  funcs : Buffer.t;
  queue : func Queue.t;
  info : Resolve.info;
  infer : Infer.info;
  keys : (string, string) Hashtbl.t;
  fconsts : (int, unit) Hashtbl.t;
  bakes : (string, string) Hashtbl.t;
  modules : (string * func) list;
  love : bool;
  files : string array;
  sites : (string, string) Hashtbl.t;
  mutable nkey : int;
  mutable nbake : int;
}

type fn_state = {
  module_state : modstate;
  fn : func;
  body : Buffer.t;
  allocas : Buffer.t;
  declared : (int, unit) Hashtbl.t;
  mutable tmp : int;
  mutable terminated : bool;
  mutable breaks : string list;
  mutable ret_ty : Infer.ty option;
}

let fresh fn_state = fn_state.tmp <- fn_state.tmp + 1; fn_state.tmp
let reg fn_state = sprintf "%%t%d" (fresh fn_state)
let raw_label fn_state l = Buffer.add_string fn_state.body (l ^ ":\n"); fn_state.terminated <- false
let open_block fn_state = if fn_state.terminated then raw_label fn_state (sprintf "dead%d" (fresh fn_state))

let ins fn_state fmt =
  ksprintf (fun s -> open_block fn_state; Buffer.add_string fn_state.body ("  " ^ s ^ "\n")) fmt

let term fn_state fmt =
  ksprintf
    (fun s -> open_block fn_state; Buffer.add_string fn_state.body ("  " ^ s ^ "\n"); fn_state.terminated <- true)
    fmt

let label fn_state l =
  if not fn_state.terminated then term fn_state "br label %%%s" l;
  raw_label fn_state l

let fname fid = if fid = 0 then "@lua_main" else sprintf "@f%d" fid

(* ---- stack slots ---- *)

let new_slot fn_state =
  let n = sprintf "%%v%d" (fresh fn_state) in
  bprintf fn_state.allocas "  %s = alloca %%V, align 8\n" n;
  n

let alloc_array fn_state k =
  if k = 0 then "null"
  else begin
    let a = sprintf "%%a%d" (fresh fn_state) in
    bprintf fn_state.allocas "  %s = alloca %%V, i32 %d, align 8\n" a k;
    a
  end

let elem fn_state arr i =
  let r = reg fn_state in
  ins fn_state "%s = getelementptr inbounds %%V, ptr %s, i64 %d" r arr i;
  r

let field fn_state p i =
  let r = reg fn_state in
  ins fn_state "%s = getelementptr inbounds %%V, ptr %s, i32 0, i32 %d" r p i;
  r

let set_tagged fn_state p tag ty payload =
  ins fn_state "store i64 %d, ptr %s" tag (field fn_state p 0);
  ins fn_state "store %s %s, ptr %s" ty payload (field fn_state p 1)

let set_nil fn_state p = set_tagged fn_state p 0 "i64" "0"

let copy fn_state dst src =
  let t = reg fn_state in
  ins fn_state "%s = load %%V, ptr %s" t src;
  ins fn_state "store %%V %s, ptr %s" t dst

let copy_tmp fn_state src =
  let t = new_slot fn_state in
  copy fn_state t src;
  t

let tag_of fn_state p =
  let fp = field fn_state p 0 in
  let r = reg fn_state in
  ins fn_state "%s = load i64, ptr %s" r fp;
  r

let ptr_payload fn_state p =
  let fp = field fn_state p 1 in
  let r = reg fn_state in
  ins fn_state "%s = load ptr, ptr %s" r fp;
  r

let i64_payload fn_state p =
  let fp = field fn_state p 1 in
  let r = reg fn_state in
  ins fn_state "%s = load i64, ptr %s" r fp;
  r

let dbl_payload fn_state p =
  let fp = field fn_state p 1 in
  let r = reg fn_state in
  ins fn_state "%s = load double, ptr %s" r fp;
  r

let offset_ptr fn_state p off =
  let r = reg fn_state in
  ins fn_state "%s = getelementptr inbounds i8, ptr %s, i64 %d" r p off;
  r

let tag_of_node fn_state p =
  let r = reg fn_state in
  ins fn_state "%s = load i64, ptr %s" r p;
  r

let truthy fn_state p =
  let t = reg fn_state and u = reg fn_state in
  ins fn_state "%s = call i32 @lr_truthy(ptr %s)" t p;
  ins fn_state "%s = icmp ne i32 %s, 0" u t;
  u

(* ---- static constants ---- *)

let fnv s =
  let h = ref 0xcbf29ce484222325L in
  String.iter (fun c -> h := Int64.mul (Int64.logxor !h (Int64.of_int (Char.code c))) 0x100000001b3L) s;
  !h

let ir_bytes s =
  let b = Buffer.create (String.length s * 2) in
  String.iter
    (fun c ->
       let k = Char.code c in
       if k >= 32 && k < 127 && c <> '"' && c <> '\\' then Buffer.add_char b c
       else Buffer.add_string b (sprintf "\\%02X" k))
    s;
  Buffer.contents b

let key_const module_state s =
  match Hashtbl.find_opt module_state.keys s with
  | Some k -> k
  | None ->
    let id = module_state.nkey in
    module_state.nkey <- id + 1;
    let n = String.length s in
    bprintf module_state.consts
      "@.s%d = private unnamed_addr constant { i64, i64, [%d x i8] } { i64 %d, i64 %Ld, [%d x i8] c\"%s\\00\" }\n"
      id (n + 1) n (fnv s) (n + 1) (ir_bytes s);
    bprintf module_state.consts "@k%d = internal constant %%V { i64 4, i64 ptrtoint (ptr @.s%d to i64) }\n" id id;
    let name = sprintf "@k%d" id in
    Hashtbl.add module_state.keys s name;
    name

let func_const module_state fid =
  if not (Hashtbl.mem module_state.fconsts fid) then begin
    Hashtbl.add module_state.fconsts fid ();
    bprintf module_state.consts "@c%d = internal global { ptr, i64 } { ptr %s, i64 0 }\n" fid (fname fid);
    bprintf module_state.consts "@v%d = internal constant %%V { i64 6, i64 ptrtoint (ptr @c%d to i64) }\n" fid fid
  end;
  sprintf "@v%d" fid

let bake_const module_state blob =
  match Hashtbl.find_opt module_state.bakes blob with
  | Some name -> name
  | None ->
    let id = module_state.nbake in
    module_state.nbake <- id + 1;
    let name = sprintf "@b%d" id in
    bprintf module_state.consts "@b%d = private unnamed_addr constant [%d x i8] c\"%s\"\n"
      id (String.length blob) (ir_bytes blob);
    Hashtbl.add module_state.bakes blob name;
    name

(* ---- locals, boxes, upvalues ---- *)

let is_boxed fn_state id = Hashtbl.mem fn_state.module_state.info.Resolve.boxed id
let slot id = sprintf "%%l%d" id

let local_ty fn_state id = Infer.local_ty fn_state.module_state.infer id
let typed_local fn_state id = match local_ty fn_state id with Infer.TInt | Infer.TFlt -> true | _ -> false
let llty = function Infer.TInt -> "i64" | _ -> "double"

let slot_type fn_state id =
  if is_boxed fn_state id then "ptr"
  else match local_ty fn_state id with Infer.TInt -> "i64" | Infer.TFlt -> "double" | _ -> "%V"

let ensure_slot fn_state id =
  if not (Hashtbl.mem fn_state.declared id) then begin
    Hashtbl.add fn_state.declared id ();
    bprintf fn_state.allocas "  %s = alloca %s, align 8\n" (slot id) (slot_type fn_state id)
  end

let load_slot fn_state id =
  let r = reg fn_state in
  ins fn_state "%s = load ptr, ptr %s" r (slot id);
  r

let local_ptr fn_state id =
  ensure_slot fn_state id;
  if is_boxed fn_state id then load_slot fn_state id else slot id

let new_local fn_state id =
  ensure_slot fn_state id;
  if is_boxed fn_state id then begin
    let b = reg fn_state in
    ins fn_state "%s = call ptr @lr_box_new()" b;
    ins fn_state "store ptr %s, ptr %s" b (slot id);
    b
  end else slot id

let upval_ptr fn_state idx =
  let p = reg fn_state and b = reg fn_state in
  ins fn_state "%s = getelementptr inbounds ptr, ptr %%self, i64 %d" p (2 + idx);
  ins fn_state "%s = load ptr, ptr %s" b p;
  b

let index_of arr id =
  let rec go i = if arr.(i) = id then i else go (i + 1) in
  go 0

let box_for_capture fn_state id =
  if Hashtbl.find fn_state.module_state.info.Resolve.owner id = fn_state.fn.fid then load_slot fn_state id
  else upval_ptr fn_state (index_of fn_state.fn.upvals id)

(* ---- unboxed numbers ---- *)

let alloca_raw fn_state ty =
  let n = sprintf "%%r%d" (fresh fn_state) in
  bprintf fn_state.allocas "  %s = alloca %s, align 8\n" n ty;
  n

let store_typed fn_state id r =
  ensure_slot fn_state id;
  ins fn_state "store %s %s, ptr %s" (llty (local_ty fn_state id)) r (slot id)

let load_typed fn_state id =
  ensure_slot fn_state id;
  let r = reg fn_state in
  ins fn_state "%s = load %s, ptr %s" r (llty (local_ty fn_state id)) (slot id);
  r

let payload_load fn_state ty v =
  let p = field fn_state v 1 in
  let r = reg fn_state in
  ins fn_state "%s = load %s, ptr %s" r (llty ty) p;
  r

let box_typed fn_state ty r =
  let p = new_slot fn_state in
  set_tagged fn_state p (if ty = Infer.TInt then 2 else 3) (llty ty) r;
  p

let to_double fn_state ty r =
  if ty = Infer.TInt then begin
    let d = reg fn_state in
    ins fn_state "%s = sitofp i64 %s to double" d r;
    d
  end else r

let init_local_value fn_state id v =
  if typed_local fn_state id then store_typed fn_state id (payload_load fn_state (local_ty fn_state id) v)
  else copy fn_state (new_local fn_state id) v

let assign_local_value fn_state id v =
  if typed_local fn_state id then store_typed fn_state id (payload_load fn_state (local_ty fn_state id) v)
  else copy fn_state (local_ptr fn_state id) v

(* ---- error sites: one pointer store per fallible operation ---- *)

let c_string module_state prefix s =
  match Hashtbl.find_opt module_state.keys (prefix ^ s) with
  | Some n -> n
  | None ->
    let id = module_state.nkey in
    module_state.nkey <- id + 1;
    let n = String.length s in
    bprintf module_state.consts "@d%d = private unnamed_addr constant [%d x i8] c\"%s\\00\"\n" id (n + 1) (ir_bytes s);
    let name = sprintf "@d%d" id in
    Hashtbl.add module_state.keys (prefix ^ s) name;
    name

let site_global module_state line d0 d1 =
  let name_of = function None -> "null" | Some s -> c_string module_state "desc:" s in
  let a = name_of d0 and b = name_of d1 in
  let key = sprintf "%d|%s|%s" line a b in
  match Hashtbl.find_opt module_state.sites key with
  | Some n -> n
  | None ->
    let n = sprintf "@s%d" (Hashtbl.length module_state.sites) in
    bprintf module_state.consts "%s = private constant { i32, i32, ptr, ptr } { i32 %d, i32 0, ptr %s, ptr %s }\n" n line a b;
    Hashtbl.add module_state.sites key n;
    n

let set_site fn_state line d0 d1 =
  ins fn_state "store ptr %s, ptr @lr_site" (site_global fn_state.module_state line d0 d1)

let global_cache module_state key =
  let name = "@gc" ^ String.sub key 2 (String.length key - 2) in
  if not (Hashtbl.mem module_state.keys ("gc:" ^ name)) then begin
    Hashtbl.add module_state.keys ("gc:" ^ name) name;
    bprintf module_state.consts "%s = internal global { i64, ptr } zeroinitializer\n" name
  end;
  name
