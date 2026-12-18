(* LuaLS stub generation for C plugins. Plain text scanning, no clang: doc
   comments (/// @field name(x: number): string) right above a NATIVE
   definition or its lib_register call provide signatures; unannotated
   plugins still get stubs with module/function names discovered from the
   registration calls. *)

(* "/// text" or "//@field ..." doc lines carry the annotation text. *)
let annotation_text line =
  if String.length line > 3 && String.sub line 0 3 = "///" then
    Some (String.trim (String.sub line 3 (String.length line - 3)))
  else if String.length line > 2 && String.sub line 0 2 = "//@"
  then Some (String.trim (String.sub line 2 (String.length line - 2)))
  else None

let contains text needle =
  let text_length = String.length text and needle_length = String.length needle in
  let rec matches_at offset =
    offset + needle_length <= text_length
    && (String.sub text offset needle_length = needle || matches_at (offset + 1))
  in
  matches_at 0

let is_ident_char c =
  c = '_' || (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || (c >= '0' && c <= '9')

(* First "..."-quoted string on the line, if any. *)
let quoted_string line =
  match String.index_opt line '"' with
  | None -> None
  | Some open_index ->
    (match String.index_from_opt line (open_index + 1) '"' with
     | None -> None
     | Some close_index ->
       Some (String.sub line (open_index + 1) (close_index - open_index - 1)))

(* Identifier following "keyword(", e.g. NATIVE(p_add) -> "p_add". *)
let ident_after line keyword =
  let keyword_length = String.length keyword in
  let rec find_keyword pos =
    if pos + keyword_length >= String.length line then None
    else if String.sub line pos keyword_length = keyword && line.[pos + keyword_length] = '('
    then Some (pos + keyword_length + 1)
    else find_keyword (pos + 1)
  in
  match find_keyword 0 with
  | None -> None
  | Some start ->
    let rec go pos =
      if pos >= String.length line || not (is_ident_char line.[pos]) then
        if pos = start then None else Some (String.sub line start (pos - start))
      else go (pos + 1)
    in
    go start

(* lib_register(t, "lua_name", c_symbol): the Lua name is the first quoted
   string, the C symbol is the first identifier after it. *)
let parse_lib_register line =
  match quoted_string line with
  | None | Some "" -> None
  | Some lua_name ->
    match String.index_opt line '"' with
    | None -> None
    | Some open_index ->
      (match String.index_from_opt line (open_index + 1) '"' with
       | None -> None
       | Some close_index ->
         let rec go pos =
           if pos >= String.length line then None
           else if is_ident_char line.[pos] then
             let rec end_of pos =
               if pos < String.length line && is_ident_char line.[pos] then end_of (pos + 1)
               else pos
             in
             Some (lua_name, String.sub line pos (end_of pos - pos))
           else go (pos + 1)
         in
         go (close_index + 1))

type entry =
  | Field of string * string  (* name, type *)
  | Func of string * (string * string) list * string list  (* name, params, returns *)

(* End of the field name: at '(' for functions, whitespace/':' for fields. *)
let name_end rest =
  let rec go i =
    if i >= String.length rest then String.length rest
    else
      match rest.[i] with
      | '(' | ' ' | '\t' | ':' -> i
      | _ -> go (i + 1)
  in
  go 0

(* "name(x: number, y: number): string" after "@field". *)
let parse_field rest =
  let cut = name_end rest in
  let name = String.trim (String.sub rest 0 cut) in
  if name = "" then None
  else if cut < String.length rest && rest.[cut] = '(' then
    match String.rindex_opt rest ')' with
    | None -> Some (Func (name, [], []))
    | Some close_index ->
      let params =
        String.sub rest (cut + 1) (close_index - cut - 1)
        |> String.split_on_char ','
        |> List.map String.trim
        |> List.filter (( <> ) "")
        |> List.map (fun param ->
               match String.index_opt param ':' with
               | Some colon_index ->
                 ( String.trim (String.sub param 0 colon_index),
                   String.trim (String.sub param (colon_index + 1) (String.length param - colon_index - 1)) )
               | None -> (param, "any"))
      in
      let returns =
        if close_index + 1 >= String.length rest then []
        else
          let text = String.trim (String.sub rest (close_index + 1) (String.length rest - close_index - 1)) in
          if text = "" || text.[0] <> ':' then []
          else
            String.sub text 1 (String.length text - 1)
            |> String.split_on_char ','
            |> List.map String.trim
            |> List.filter (( <> ) "")
      in
      Some (Func (name, params, returns))
  else begin
    (* plain field: "name: type" or "name type" *)
    let ty = String.trim (String.sub rest cut (String.length rest - cut)) in
    let ty = if ty <> "" && ty.[0] = ':' then String.trim (String.sub ty 1 (String.length ty - 1)) else ty in
    Some (Field (name, if ty = "" then "any" else ty))
  end

(* "@field ..." only; other tags (@meta, ...) are accepted and ignored. *)
let parse_annotation text =
  match String.index_opt text '@' with
  | None -> None
  | Some at_index ->
    let after = String.sub text (at_index + 1) (String.length text - at_index - 1) in
    if after = "field" then None
    else if String.length after > 6 && String.sub after 0 6 = "field " then
      parse_field (String.trim (String.sub after 6 (String.length after - 6)))
    else None

(* The global published with table_setstr(lr_G, str_cstr("name"), ...). *)
let module_name lines label =
  let published =
    match
      List.find_opt
        (fun line -> contains line "table_setstr(lr_G" && quoted_string line <> None)
          lines
    with
    | Some line -> quoted_string line
    | None -> None
  in
  match published with Some name when name <> "" -> name | _ -> Filename.remove_extension label

let generate ~source ~label =
  let lines = String.split_on_char '\n' source in
  let symbol_doc = Hashtbl.create 8 in
  let entries = ref [] and seen = Hashtbl.create 8 in
  let add_entry entry = entries := !entries @ [ entry ] in
  let pending = ref [] in
  let add_doc texts =
    List.iter (fun text -> match parse_annotation text with Some e -> add_entry e | None -> ()) texts
  in
  let add_binding lua_name docs =
    if not (Hashtbl.mem seen lua_name) then begin
      Hashtbl.add seen lua_name ();
      match List.filter_map parse_annotation docs with
      | [] -> add_entry (Func (lua_name, [], []))
      (* "_" as the @field name takes the registered Lua name instead. *)
      | Func ("_", params, returns) :: rest ->
        add_entry (Func (lua_name, params, returns));
        List.iter add_entry rest
      | first :: rest -> add_entry first; List.iter add_entry rest
    end
  in
  List.iter
    (fun line ->
       match annotation_text line with
       | Some text when text <> "" -> pending := !pending @ [ text ]
       | Some _ -> ()
       | None ->
         if String.trim line = "" then ()
         else begin
           if contains line "LR_PLUGIN" then (add_doc !pending; pending := []);
           match ident_after line "NATIVE" with
           | Some symbol when !pending <> [] ->
             Hashtbl.replace symbol_doc symbol !pending;
             pending := []
           | _ ->
             if contains line "lib_register" then begin
               match parse_lib_register line with
               | Some (lua_name, symbol) ->
                 let docs =
                   if !pending <> [] then !pending
                   else (try Hashtbl.find symbol_doc symbol with Not_found -> [])
                 in
                 pending := [];
                 add_binding lua_name docs
               | None -> pending := []
             end else pending := []
         end)
    lines;
  add_doc !pending;
  let module_name = module_name lines label in
  let fields =
    List.filter_map (function Field (name, ty) -> Some (name, ty) | Func _ -> None) !entries
  in
  let funcs =
    List.filter_map (function Func (n, p, r) -> Some (n, p, r) | Field _ -> None) !entries
  in
  let buf = Buffer.create 512 in
  Buffer.add_string buf "---@meta\n";
  Buffer.add_string buf
    (Printf.sprintf "-- LuaLS definitions generated by 'luacomp plugin-stubs' from %s; do not edit.\n\n"
       label);
  Buffer.add_string buf ("---@class " ^ module_name ^ "\n");
  List.iter
    (fun (name, ty) -> Buffer.add_string buf (Printf.sprintf "---@field %s %s\n" name ty))
    fields;
  Buffer.add_string buf (Printf.sprintf "local %s = {}\n" module_name);
  List.iter
    (fun (name, params, returns) ->
       Buffer.add_char buf '\n';
       List.iter
         (fun (param_name, param_type) ->
            Buffer.add_string buf (Printf.sprintf "---@param %s %s\n" param_name param_type))
         params;
       List.iter
         (fun return_type -> Buffer.add_string buf (Printf.sprintf "---@return %s\n" return_type))
         returns;
       Buffer.add_string buf
         (Printf.sprintf "function %s.%s(%s) end\n" module_name name
            (String.concat ", " (List.map fst params))))
    funcs;
  Buffer.add_string buf ("\nreturn " ^ module_name ^ "\n");
  Buffer.contents buf
