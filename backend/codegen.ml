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
   declare ptr @lr_table_from_data(ptr)\n\
   declare void @lr_table_seti(ptr, i64, ptr)\n\
   declare void @lr_table_rawset(ptr, ptr, ptr)\n\
   declare void @lr_table_append_multi(ptr, i64, i32)\n\
   declare void @lr_table_append_va(ptr, i64, ptr, i32)\n\
   declare ptr @lr_box_new()\n\
   declare ptr @lr_closure_new(ptr, i32)\n\
   declare i32 @lr_call(ptr, ptr, i32)\n\
   declare i32 @lr_call_ext(ptr, ptr, i32, ptr, i32)\n\
   declare void @lr_register_fast(ptr, ptr)\n\
   declare void @lr_register_call(ptr, i32, ptr)\n\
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
   declare i32 @lr_getglobal_typed(ptr, ptr, ptr, i64, ptr)\n\
   declare void @lr_push_frame(ptr)\n\
   declare void @lr_pop_frame()\n\
   declare void @lr_geti(ptr, ptr, i64)\n\
   declare void @lr_getd(ptr, ptr, double)\n\
   declare void @lr_seti(ptr, i64, ptr)\n\
   declare void @lr_setd(ptr, double, ptr)\n\
   @lr_site = external global ptr\n\
   declare i64 @lr_forlimit(ptr, i64, ptr)\n\
   declare double @lr_forlimit_d(ptr)\n\
    declare i64 @lr_len_i(ptr)\n\
    declare double @lr_len_d(ptr)\n\
    declare i32 @lr_ipairs_fast(ptr, ptr, ptr)\n\
    declare ptr @table_getint(ptr, i64)\n\
   declare i64 @lr_idiv_i(i64, i64)\n\
   declare i64 @lr_mod_i(i64, i64)\n\
   declare double @lr_mod_f(double, double)\n\
   declare double @llvm.pow.f64(double, double)\n\
   declare double @llvm.floor.f64(double)\n\
   declare i32 @memcmp(ptr, ptr, i64)\n\
   @lr_R = external global ptr\n"

let header love ~profile =
  let b = Buffer.create 1024 in
  Buffer.add_string b "%V = type { i64, i64 }\n";
  List.iter (fun o -> bprintf b "declare void @lr_%s(ptr, ptr, ptr)\n" o) binops;
  List.iter (fun o -> bprintf b "declare void @lr_%s(ptr, ptr)\n" o) unops;
  Buffer.add_string b declarations;
  if profile then
    Buffer.add_string b "declare void @lr_profile_init(ptr, ptr)\ndeclare void @lr_profile_event(i64, i32)\n";
  if love then Buffer.add_string b "declare void @lr_love_boot()\n";
  Buffer.contents b

let register_files fn_state =
  Array.iteri
    (fun i name -> ins fn_state "call void @lr_register_file(i32 %d, ptr %s)" i (c_string fn_state.module_state "file:" name))
    fn_state.module_state.files

let register_modules fn_state =
  List.iter
    (fun (name, (mf : func)) ->
       Queue.add mf fn_state.module_state.queue;
       ins fn_state "call void @lr_register_module(ptr %s, ptr %s)" (key_const fn_state.module_state name) (func_const fn_state.module_state mf.fid))
    fn_state.module_state.modules

let trace_name (f : func) = if f.fid = 0 then "main chunk" else sprintf "f%d" f.fid

let entry_code fn_state (f : func) =
  ins fn_state "call void @lr_push_frame(ptr %s)"
    (c_string fn_state.module_state "trace:" (trace_name f));
  (* Load shared boxes once. Guarded upvalue reads and writes then reuse the
     cached pointer instead of walking the closure on every operation. *)
  Array.iteri (fun i _ -> ignore (upval_ptr fn_state i)) f.upvals;
  List.iteri
    (fun i (d : decl) ->
       if typed_local fn_state d.did then begin
         let tmp = new_slot fn_state in
         ins fn_state "call void @lr_arg(ptr %s, ptr %%args, i32 %%nargs, i32 %d)" tmp i;
         store_typed fn_state d.did (payload_load fn_state (local_ty fn_state d.did) tmp)
       end else if guarded_local fn_state d.did then begin
         let ty = local_ty fn_state d.did in
         let tmp = new_slot fn_state in
         ins fn_state "call void @lr_arg(ptr %s, ptr %%args, i32 %%nargs, i32 %d)" tmp i;
         init_box_typed fn_state d.did ty (payload_load fn_state ty tmp)
       end else
         ins fn_state "call void @lr_arg(ptr %s, ptr %%args, i32 %%nargs, i32 %d)" (new_local fn_state d.did) i)
    f.params;
  if f.vararg then begin
    let np = List.length f.params in
    ins fn_state "%%va = getelementptr inbounds %%V, ptr %%args, i64 %d" np;
    ins fn_state "%%vd = sub i32 %%nargs, %d" np;
    ins fn_state "%%vc = icmp sgt i32 %%vd, 0";
    ins fn_state "%%nva = select i1 %%vc, i32 %%vd, i32 0"
  end;
  if f.fid = 0 then begin
    if fn_state.module_state.profile_path <> "" then
      ins fn_state "call void @lr_profile_init(ptr %s, ptr %s)"
        (c_string fn_state.module_state "profile:" fn_state.module_state.profile_path)
        (c_string fn_state.module_state "profile-digest:" fn_state.module_state.source_digest);
    register_files fn_state;
    register_modules fn_state;
    Hashtbl.iter
      (fun fid _ -> ins fn_state "call void @lr_register_fast(ptr @c%d, ptr %s)" fid (fast_symbol fid))
      fn_state.module_state.fast_names;
    Hashtbl.iter
      (fun fid (arity, symbol) ->
         ins fn_state "call void @lr_register_call(ptr @c%d, i32 %d, ptr %s)" fid arity symbol)
      fn_state.module_state.value_calls;
    if fn_state.module_state.love then ins fn_state "call void @lr_love_boot()"
  end

let new_fs module_state f =
  { module_state; fn = f; body = Buffer.create 1024; allocas = Buffer.create 256;
    declared = Hashtbl.create 8; tmp = 0; terminated = false; breaks = [];
    label_scopes = []; upvals = Hashtbl.create 8; ret_ty = None }

let gen_fast_comparison module_state (f : func) comparison =
  let symbol = variant_symbol f.fid FastCompare in
  if claim_function module_state f FastCompare symbol then begin
    Hashtbl.replace module_state.fast_names f.fid symbol;
    let fn_state = new_fs module_state f in
    Gen.fast_comparison_body fn_state comparison;
    bprintf module_state.funcs
      "define internal i32 %s(ptr %%a0, ptr %%a1) {\nentry:\n%s  br label %%start\nstart:\n%s}\n\n"
      symbol (Buffer.contents fn_state.allocas) (Buffer.contents fn_state.body)
  end

let gen_typed_function_with module_state ?(variant = Typed) ?symbol (f : func) param_types return_type =
  let symbol = Option.value symbol ~default:(variant_symbol f.fid Typed) in
  if claim_function module_state f variant symbol then begin
    let fn_state = new_fs module_state f in
    fn_state.ret_ty <- Some return_type;
    ins fn_state "call void @lr_push_frame(ptr %s)"
      (c_string fn_state.module_state "trace:" (trace_name f));
    List.iteri
      (fun i (d : decl) ->
         ensure_slot fn_state d.did;
         store_typed fn_state d.did (sprintf "%%a%d" i))
      f.params;
    Gen.block fn_state f.body;
    if not fn_state.terminated then term fn_state "unreachable";
    let params = String.concat ", " (List.mapi (fun i t -> sprintf "%s %%a%d" (llty t) i) param_types) in
    bprintf module_state.funcs "define internal %s %s(%s) {\nentry:\n%s  br label %%start\nstart:\n%s}\n\n"
      (llty return_type) symbol params (Buffer.contents fn_state.allocas) (Buffer.contents fn_state.body)
  end

let gen_typed_function module_state (f : func) param_types return_type =
  gen_typed_function_with module_state f param_types return_type

(* An escaped numeric function keeps its generic closure body for value calls.
   This second scalar body is emitted under a side symbol for direct static
   calls, so taking the function as a value does not disable its typed ABI. *)
let gen_typed_side_entry module_state (f : func) param_types return_type =
  let typed_state = { module_state with infer = module_state.typed_infer } in
  gen_typed_function_with typed_state ~variant:TypedSide ~symbol:(variant_symbol f.fid TypedSide) f param_types return_type

let gen_value_direct_function module_state (f : func) =
  let symbol = value_symbol f.fid in
  if claim_function module_state f ValueDirect symbol then begin
    let fn_state = new_fs module_state f in
    ins fn_state "call void @lr_push_frame(ptr %s)"
      (c_string fn_state.module_state "trace:" (trace_name f));
    Array.iteri (fun i _ -> ignore (upval_ptr fn_state i)) f.upvals;
    List.iteri
      (fun i (d : decl) ->
         let arg = sprintf "%%a%d" (i + 1) in
         if typed_local fn_state d.did then begin
           let tmp = new_slot fn_state in
           copy fn_state tmp arg;
           store_typed fn_state d.did (payload_load fn_state (local_ty fn_state d.did) tmp)
         end else if guarded_local fn_state d.did then begin
           let ty = local_ty fn_state d.did in
           let tmp = new_slot fn_state in
           copy fn_state tmp arg;
           init_box_typed fn_state d.did ty (payload_load fn_state ty tmp)
         end else
           copy fn_state (new_local fn_state d.did) arg)
      f.params;
    Gen.block fn_state f.body;
    if not fn_state.terminated then begin
      ins fn_state "call void @lr_pop_frame()";
      term fn_state "ret i32 0"
    end;
    let params = "ptr %self" ^ String.concat ""
      (List.mapi (fun i _ -> sprintf ", ptr %%a%d" (i + 1)) f.params) in
    bprintf module_state.funcs
      "define internal i32 %s(%s) {\nentry:\n%s  br label %%start\nstart:\n%s}\n\n"
      symbol params (Buffer.contents fn_state.allocas) (Buffer.contents fn_state.body)
  end

let gen_value_call_adapter module_state (f : func) =
  match static_value_sig module_state f.fid with
  | Some (arity, symbol) when f.fid <> 0 && not (func_has_upvals module_state f.fid) ->
    let adapter = variant_symbol f.fid ValueCallAdapter in
    if claim_function module_state f ValueCallAdapter adapter then begin
      ignore (func_const module_state f.fid);
      Hashtbl.replace module_state.value_calls f.fid (arity, adapter);
      let b = Buffer.create 256 in
      bprintf b "define internal i32 %s(ptr %%self, ptr %%args) {\nentry:\n" adapter;
      for i = 0 to arity - 1 do
        bprintf b "  %%v%d = getelementptr inbounds %%V, ptr %%args, i64 %d\n" i i
      done;
      let arguments = String.concat "" (List.init arity (fun i -> sprintf ", ptr %%v%d" i)) in
      bprintf b "  %%r = call i32 %s(ptr %%self%s)\n  ret i32 %%r\n}\n\n" symbol arguments;
      Buffer.add_string module_state.funcs (Buffer.contents b)
    end
  | _ -> ()

let gen_function module_state (f : func) =
  match Infer.sig_of_fid module_state.infer f.fid with
  | Some (param_types, return_type) -> gen_typed_function module_state f param_types return_type
  | None ->
    if claim_function module_state f Generic (variant_symbol f.fid Generic) then begin
      if f.fid <> 0 && not f.vararg then gen_value_direct_function module_state f;
      let fn_state = new_fs module_state f in
      entry_code fn_state f;
      Gen.block fn_state f.body;
      if not fn_state.terminated then begin
        ins fn_state "call void @lr_pop_frame()";
        term fn_state "ret i32 0"
      end;
      let linkage = if f.fid = 0 then "" else "internal" in
      bprintf module_state.funcs
        "define %s i32 %s(ptr %%self, ptr %%args, i32 %%nargs) {\nentry:\n%s  br label %%start\nstart:\n%s}\n\n"
        linkage (variant_symbol f.fid Generic) (Buffer.contents fn_state.allocas) (Buffer.contents fn_state.body)
    end

let compile (chunk : func) (modules : (string * func) list) (info : Resolve.info) (infer : Infer.info) (typed_infer : Infer.info) ~(love : bool) ~(files : string array) ~profile_path ~source_digest ~advisor_conservative ~field_probe ~skip_probe_lines : string =
  let module_state =
    { consts = Buffer.create 1024; funcs = Buffer.create 4096; queue = Queue.create ();
      info; infer; typed_infer; keys = Hashtbl.create 64; fconsts = Hashtbl.create 16;
      emitted = Hashtbl.create 32; symbol_owner = Hashtbl.create 32;
      fast_names = Hashtbl.create 16; value_calls = Hashtbl.create 16; bakes = Hashtbl.create 16;
      modules; love; files; sites = Hashtbl.create 64;
      profile_path; source_digest; advisor_conservative; field_probe; skip_probe_lines;
      nkey = ref 0; nbake = ref 0 }
  in
  let prepared = Hashtbl.create 16 in
  let prepared_side = Hashtbl.create 16 in
  let prepared_call = Hashtbl.create 16 in
  let prepare_fast f =
    if not (Hashtbl.mem prepared f.fid) then begin
      Hashtbl.add prepared f.fid ();
      match Fastcmp.plan f with
      | Some comparison -> gen_fast_comparison module_state f comparison
      | None -> ()
    end
  in
  let prepare_side_entry f =
    let fid = f.fid in
    if fid <> 0 && not (Hashtbl.mem prepared_side fid || func_has_upvals module_state fid)
       && Infer.sig_of_fid infer fid = None then
      match Infer.sig_of_fid typed_infer fid with
      | Some (param_types, return_type) ->
        Hashtbl.add prepared_side fid ();
        gen_typed_side_entry module_state f param_types return_type
      | None -> ()
  in
  let prepare_value_call f =
    let fid = f.fid in
    if fid <> 0 && not (Hashtbl.mem prepared_call fid) then begin
      Hashtbl.add prepared_call fid ();
      gen_value_call_adapter module_state f
    end
  in
  List.iter prepare_fast (Fastcmp.all_functions chunk);
  List.iter (fun (_, f) -> List.iter prepare_fast (Fastcmp.all_functions f)) modules;
  List.iter prepare_side_entry (Fastcmp.all_functions chunk);
  List.iter (fun (_, f) -> List.iter prepare_side_entry (Fastcmp.all_functions f)) modules;
  List.iter prepare_value_call (Fastcmp.all_functions chunk);
  List.iter (fun (_, f) -> List.iter prepare_value_call (Fastcmp.all_functions f)) modules;
  gen_function module_state chunk;
  while not (Queue.is_empty module_state.queue) do
    gen_function module_state (Queue.pop module_state.queue)
  done;
  String.concat "\n"
    [ "; generated by luacomp"; header love ~profile:(profile_path <> "");
      Buffer.contents module_state.consts; Buffer.contents module_state.funcs ]
