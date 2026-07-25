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
  modules : (string * func) list;
  love : bool;
  files : string array;
  sites : (string, string) Hashtbl.t;
  mutable nkey : int;
}

type fs = {
  ms : modstate;
  fn : func;
  body : Buffer.t;
  allocas : Buffer.t;
  declared : (int, unit) Hashtbl.t;
  mutable tmp : int;
  mutable terminated : bool;
  mutable breaks : string list;
  mutable ret_ty : Infer.ty option;
}

let fresh fs = fs.tmp <- fs.tmp + 1; fs.tmp
let reg fs = sprintf "%%t%d" (fresh fs)
let raw_label fs l = Buffer.add_string fs.body (l ^ ":\n"); fs.terminated <- false
let open_block fs = if fs.terminated then raw_label fs (sprintf "dead%d" (fresh fs))

let ins fs fmt =
  ksprintf (fun s -> open_block fs; Buffer.add_string fs.body ("  " ^ s ^ "\n")) fmt

let term fs fmt =
  ksprintf
    (fun s -> open_block fs; Buffer.add_string fs.body ("  " ^ s ^ "\n"); fs.terminated <- true)
    fmt

let label fs l =
  if not fs.terminated then term fs "br label %%%s" l;
  raw_label fs l

let fname fid = if fid = 0 then "@lua_main" else sprintf "@f%d" fid

(* ---- stack slots ---- *)

let new_slot fs =
  let n = sprintf "%%v%d" (fresh fs) in
  bprintf fs.allocas "  %s = alloca %%V, align 8\n" n;
  n

let alloc_array fs k =
  if k = 0 then "null"
  else begin
    let a = sprintf "%%a%d" (fresh fs) in
    bprintf fs.allocas "  %s = alloca %%V, i32 %d, align 8\n" a k;
    a
  end

let elem fs arr i =
  let r = reg fs in
  ins fs "%s = getelementptr inbounds %%V, ptr %s, i64 %d" r arr i;
  r

let field fs p i =
  let r = reg fs in
  ins fs "%s = getelementptr inbounds %%V, ptr %s, i32 0, i32 %d" r p i;
  r

let set_tagged fs p tag ty payload =
  ins fs "store i64 %d, ptr %s" tag (field fs p 0);
  ins fs "store %s %s, ptr %s" ty payload (field fs p 1)

let set_nil fs p = set_tagged fs p 0 "i64" "0"

let copy fs dst src =
  let t = reg fs in
  ins fs "%s = load %%V, ptr %s" t src;
  ins fs "store %%V %s, ptr %s" t dst

let copy_tmp fs src =
  let t = new_slot fs in
  copy fs t src;
  t

let truthy fs p =
  let t = reg fs and u = reg fs in
  ins fs "%s = call i32 @lr_truthy(ptr %s)" t p;
  ins fs "%s = icmp ne i32 %s, 0" u t;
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

let key_const ms s =
  match Hashtbl.find_opt ms.keys s with
  | Some k -> k
  | None ->
    let id = ms.nkey in
    ms.nkey <- id + 1;
    let n = String.length s in
    bprintf ms.consts
      "@.s%d = private unnamed_addr constant { i64, i64, [%d x i8] } { i64 %d, i64 %Ld, [%d x i8] c\"%s\\00\" }\n"
      id (n + 1) n (fnv s) (n + 1) (ir_bytes s);
    bprintf ms.consts "@k%d = internal constant %%V { i64 4, i64 ptrtoint (ptr @.s%d to i64) }\n" id id;
    let name = sprintf "@k%d" id in
    Hashtbl.add ms.keys s name;
    name

let func_const ms fid =
  if not (Hashtbl.mem ms.fconsts fid) then begin
    Hashtbl.add ms.fconsts fid ();
    bprintf ms.consts "@c%d = internal global { ptr, i64 } { ptr %s, i64 0 }\n" fid (fname fid);
    bprintf ms.consts "@v%d = internal constant %%V { i64 6, i64 ptrtoint (ptr @c%d to i64) }\n" fid fid
  end;
  sprintf "@v%d" fid

(* ---- locals, boxes, upvalues ---- *)

let is_boxed fs id = Hashtbl.mem fs.ms.info.Resolve.boxed id
let slot id = sprintf "%%l%d" id

let local_ty fs id = Infer.local_ty fs.ms.infer id
let typed_local fs id = match local_ty fs id with Infer.TInt | Infer.TFlt -> true | _ -> false
let llty = function Infer.TInt -> "i64" | _ -> "double"

let slot_type fs id =
  if is_boxed fs id then "ptr"
  else match local_ty fs id with Infer.TInt -> "i64" | Infer.TFlt -> "double" | _ -> "%V"

let ensure_slot fs id =
  if not (Hashtbl.mem fs.declared id) then begin
    Hashtbl.add fs.declared id ();
    bprintf fs.allocas "  %s = alloca %s, align 8\n" (slot id) (slot_type fs id)
  end

let load_slot fs id =
  let r = reg fs in
  ins fs "%s = load ptr, ptr %s" r (slot id);
  r

let local_ptr fs id =
  ensure_slot fs id;
  if is_boxed fs id then load_slot fs id else slot id

let new_local fs id =
  ensure_slot fs id;
  if is_boxed fs id then begin
    let b = reg fs in
    ins fs "%s = call ptr @lr_box_new()" b;
    ins fs "store ptr %s, ptr %s" b (slot id);
    b
  end else slot id

let upval_ptr fs idx =
  let p = reg fs and b = reg fs in
  ins fs "%s = getelementptr inbounds ptr, ptr %%self, i64 %d" p (2 + idx);
  ins fs "%s = load ptr, ptr %s" b p;
  b

let index_of arr id =
  let rec go i = if arr.(i) = id then i else go (i + 1) in
  go 0

let box_for_capture fs id =
  if Hashtbl.find fs.ms.info.Resolve.owner id = fs.fn.fid then load_slot fs id
  else upval_ptr fs (index_of fs.fn.upvals id)

(* ---- unboxed numbers ---- *)

let alloca_raw fs ty =
  let n = sprintf "%%r%d" (fresh fs) in
  bprintf fs.allocas "  %s = alloca %s, align 8\n" n ty;
  n

let store_typed fs id r =
  ensure_slot fs id;
  ins fs "store %s %s, ptr %s" (llty (local_ty fs id)) r (slot id)

let load_typed fs id =
  ensure_slot fs id;
  let r = reg fs in
  ins fs "%s = load %s, ptr %s" r (llty (local_ty fs id)) (slot id);
  r

let payload_load fs ty v =
  let p = field fs v 1 in
  let r = reg fs in
  ins fs "%s = load %s, ptr %s" r (llty ty) p;
  r

let box_typed fs ty r =
  let p = new_slot fs in
  set_tagged fs p (if ty = Infer.TInt then 2 else 3) (llty ty) r;
  p

let to_double fs ty r =
  if ty = Infer.TInt then begin
    let d = reg fs in
    ins fs "%s = sitofp i64 %s to double" d r;
    d
  end else r

let init_local_value fs id v =
  if typed_local fs id then store_typed fs id (payload_load fs (local_ty fs id) v)
  else copy fs (new_local fs id) v

let assign_local_value fs id v =
  if typed_local fs id then store_typed fs id (payload_load fs (local_ty fs id) v)
  else copy fs (local_ptr fs id) v

(* ---- error sites: one pointer store per fallible operation ---- *)

let c_string ms prefix s =
  match Hashtbl.find_opt ms.keys (prefix ^ s) with
  | Some n -> n
  | None ->
    let id = ms.nkey in
    ms.nkey <- id + 1;
    let n = String.length s in
    bprintf ms.consts "@d%d = private unnamed_addr constant [%d x i8] c\"%s\\00\"\n" id (n + 1) (ir_bytes s);
    let name = sprintf "@d%d" id in
    Hashtbl.add ms.keys (prefix ^ s) name;
    name

let site_global ms line d0 d1 =
  let name_of = function None -> "null" | Some s -> c_string ms "desc:" s in
  let a = name_of d0 and b = name_of d1 in
  let key = sprintf "%d|%s|%s" line a b in
  match Hashtbl.find_opt ms.sites key with
  | Some n -> n
  | None ->
    let n = sprintf "@s%d" (Hashtbl.length ms.sites) in
    bprintf ms.consts "%s = private constant { i32, i32, ptr, ptr } { i32 %d, i32 0, ptr %s, ptr %s }\n" n line a b;
    Hashtbl.add ms.sites key n;
    n

let set_site fs line d0 d1 =
  ins fs "store ptr %s, ptr @lr_site" (site_global fs.ms line d0 d1)

let global_cache ms key =
  let name = "@gc" ^ String.sub key 2 (String.length key - 2) in
  if not (Hashtbl.mem ms.keys ("gc:" ^ name)) then begin
    Hashtbl.add ms.keys ("gc:" ^ name) name;
    bprintf ms.consts "%s = internal global { i64, ptr } zeroinitializer\n" name
  end;
  name
