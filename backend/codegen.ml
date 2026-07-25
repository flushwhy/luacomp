open Frontend
open Ast
open Printf
open Emit

let binops =
  [ "add"; "sub"; "mul"; "div"; "idiv"; "mod"; "pow"; "concat"; "eq"; "ne"; "lt"; "le";
    "band"; "bor"; "bxor"; "shl"; "shr" ]

let unops = [ "neg"; "not"; "len"; "bnot" ]

let declarations =
  "declare i32 @lr_truthy(ptr)\n\
   declare i32 @lr_isnil(ptr)\n\
   declare void @lr_first(ptr, i32)\n\
   declare void @lr_result(ptr, i32, i32)\n\
   declare void @lr_va_get(ptr, ptr, i32, i32)\n\
   declare void @lr_index(ptr, ptr, ptr)\n\
   declare void @lr_setindex(ptr, ptr, ptr)\n\
   declare void @lr_getglobal(ptr, ptr)\n\
   declare void @lr_setglobal(ptr, ptr)\n\
   declare ptr @lr_table_new(i32, i32)\n\
   declare void @lr_table_seti(ptr, i64, ptr)\n\
   declare void @lr_table_rawset(ptr, ptr, ptr)\n\
   declare void @lr_table_append_multi(ptr, i64, i32)\n\
   declare void @lr_table_append_va(ptr, i64, ptr, i32)\n\
   declare ptr @lr_box_new()\n\
   declare ptr @lr_closure_new(ptr, i32)\n\
   declare i32 @lr_call(ptr, ptr, i32)\n\
   declare i32 @lr_call_ext(ptr, ptr, i32, ptr, i32)\n\
   declare i32 @lr_ret_array(ptr, i32)\n\
   declare i32 @lr_ret_spread(ptr, i32, ptr, i32)\n\
   declare void @lr_arg(ptr, ptr, i32, i32)\n\
   declare void @lr_for_prep(ptr, ptr, ptr)\n\
   declare i32 @lr_for_check(ptr, ptr, ptr)\n\
   declare void @lr_for_step(ptr, ptr)\n\
   declare void @lr_register_module(ptr, ptr)\n\
   declare void @lr_register_file(i32, ptr)\n\
   declare void @lr_getglobal_c(ptr, ptr, ptr)\n\
   declare i32 @lr_forin(ptr, ptr, ptr, ptr, ptr)\n\
   declare void @lr_setglobal_c(ptr, ptr, ptr)\n\
   declare void @lr_geti(ptr, ptr, i64)\n\
   declare void @lr_getfield(ptr, ptr, ptr)\n\
   declare void @lr_setfield(ptr, ptr, ptr)\n\
   declare void @lr_getd(ptr, ptr, double)\n\
   declare void @lr_seti(ptr, i64, ptr)\n\
   declare void @lr_setd(ptr, double, ptr)\n\
   @lr_site = external global ptr\n\
   declare i64 @lr_forlimit(ptr, i64, ptr)\n\
   declare double @lr_forlimit_d(ptr)\n\
   declare i64 @lr_idiv_i(i64, i64)\n\
   declare i64 @lr_mod_i(i64, i64)\n\
   declare double @lr_mod_f(double, double)\n\
   declare double @llvm.pow.f64(double, double)\n\
   declare double @llvm.floor.f64(double)\n\
   @lr_R = external global ptr\n"

let header love =
  let b = Buffer.create 1024 in
  Buffer.add_string b "%V = type { i64, i64 }\n";
  List.iter (fun o -> bprintf b "declare void @lr_%s(ptr, ptr, ptr)\n" o) binops;
  List.iter (fun o -> bprintf b "declare void @lr_%s(ptr, ptr)\n" o) unops;
  Buffer.add_string b declarations;
  if love then Buffer.add_string b "declare void @lr_love_boot()\n";
  Buffer.contents b

let register_files fs =
  Array.iteri
    (fun i name -> ins fs "call void @lr_register_file(i32 %d, ptr %s)" i (c_string fs.ms "file:" name))
    fs.ms.files

let register_modules fs =
  List.iter
    (fun (name, (mf : func)) ->
       Queue.add mf fs.ms.queue;
       ins fs "call void @lr_register_module(ptr %s, ptr %s)" (key_const fs.ms name) (func_const fs.ms mf.fid))
    fs.ms.modules

let entry_code fs (f : func) =
  List.iteri
    (fun i (d : decl) ->
       if typed_local fs d.did then begin
         let tmp = new_slot fs in
         ins fs "call void @lr_arg(ptr %s, ptr %%args, i32 %%nargs, i32 %d)" tmp i;
         store_typed fs d.did (payload_load fs (local_ty fs d.did) tmp)
       end else
         ins fs "call void @lr_arg(ptr %s, ptr %%args, i32 %%nargs, i32 %d)" (new_local fs d.did) i)
    f.params;
  if f.vararg then begin
    let np = List.length f.params in
    ins fs "%%va = getelementptr inbounds %%V, ptr %%args, i64 %d" np;
    ins fs "%%vd = sub i32 %%nargs, %d" np;
    ins fs "%%vc = icmp sgt i32 %%vd, 0";
    ins fs "%%nva = select i1 %%vc, i32 %%vd, i32 0"
  end;
  if f.fid = 0 then begin
    register_files fs;
    register_modules fs;
    if fs.ms.love then ins fs "call void @lr_love_boot()"
  end

let new_fs ms f =
  { ms; fn = f; body = Buffer.create 1024; allocas = Buffer.create 256;
    declared = Hashtbl.create 8; tmp = 0; terminated = false; breaks = []; ret_ty = None }

let gen_typed_function ms (f : func) ptys rty =
  let fs = new_fs ms f in
  fs.ret_ty <- Some rty;
  List.iteri
    (fun i (d : decl) ->
       ensure_slot fs d.did;
       store_typed fs d.did (sprintf "%%a%d" i))
    f.params;
  Gen.block fs f.body;
  if not fs.terminated then term fs "unreachable";
  let params = String.concat ", " (List.mapi (fun i t -> sprintf "%s %%a%d" (llty t) i) ptys) in
  bprintf ms.funcs "define internal %s %s(%s) {\nentry:\n%s  br label %%start\nstart:\n%s}\n\n"
    (llty rty) (fname f.fid) params (Buffer.contents fs.allocas) (Buffer.contents fs.body)

let gen_function ms (f : func) =
  match Infer.sig_of_fid ms.infer f.fid with
  | Some (ptys, rty) -> gen_typed_function ms f ptys rty
  | None ->
    let fs = new_fs ms f in
    entry_code fs f;
    Gen.block fs f.body;
    if not fs.terminated then term fs "ret i32 0";
    let linkage = if f.fid = 0 then "" else "internal" in
    bprintf ms.funcs
      "define %s i32 %s(ptr %%self, ptr %%args, i32 %%nargs) {\nentry:\n%s  br label %%start\nstart:\n%s}\n\n"
      linkage (fname f.fid) (Buffer.contents fs.allocas) (Buffer.contents fs.body)

let compile (chunk : func) (modules : (string * func) list) (info : Resolve.info) (infer : Infer.info) ~(love : bool) ~(files : string array) : string =
  let ms =
    { consts = Buffer.create 1024; funcs = Buffer.create 4096; queue = Queue.create ();
      info; infer; keys = Hashtbl.create 64; fconsts = Hashtbl.create 16; modules; love; files; sites = Hashtbl.create 64; nkey = 0 }
  in
  gen_function ms chunk;
  while not (Queue.is_empty ms.queue) do
    gen_function ms (Queue.pop ms.queue)
  done;
  String.concat "\n" [ "; generated by luacomp"; header love; Buffer.contents ms.consts; Buffer.contents ms.funcs ]
