open Frontend
open Ast

(* Compact encoding for fully literal table constructors. The runtime decoder
   lives in runtime/table.c. Values use the same tags as the Lua Value struct. *)

exception Not_static

(* The loop index is encoder bookkeeping only; bytes are written least
   significant first, matching the runtime decoder. *)
let put_u8 buffer byte_value = Buffer.add_char buffer (Char.chr (byte_value land 0xff))

let put_u32 buffer integer_value =
  for byte_index = 0 to 3 do
    put_u8 buffer ((integer_value lsr (8 * byte_index)) land 0xff)
  done

let put_i64 buffer integer_value =
  for byte_index = 0 to 7 do
    put_u8 buffer
      (Int64.to_int
         (Int64.logand
            (Int64.shift_right_logical integer_value (8 * byte_index))
            0xffL))
  done

let put_bytes buffer text =
  put_u32 buffer (String.length text);
  Buffer.add_string buffer text

let rec value buffer = function
  | Nil -> put_u8 buffer 0
  | False -> put_u8 buffer 1; put_u8 buffer 0
  | True -> put_u8 buffer 1; put_u8 buffer 1
  | Int integer -> put_u8 buffer 2; put_i64 buffer integer
  | Float float_value -> put_u8 buffer 3; put_i64 buffer (Int64.bits_of_float float_value)
  | Str text -> put_u8 buffer 4; put_bytes buffer text
  | Table fields ->
    put_u8 buffer 5;
    let blob = fields_blob fields in
    put_u32 buffer (String.length blob);
    Buffer.add_string buffer blob
  | Paren expression -> value buffer expression
  | _ -> raise Not_static

(* The header counts positional entries first, then named entries. *)
and fields_blob fields =
  let positional_count =
    List.length (List.filter (function Pos _ -> true | _ -> false) fields)
  in
  let named_count = List.length fields - positional_count in
  let blob_buffer = Buffer.create (9 + 16 * List.length fields) in
  put_u8 blob_buffer 1;
  put_u32 blob_buffer positional_count;
  put_u32 blob_buffer named_count;
  List.iter
    (function
     | Pos element ->
       put_u8 blob_buffer 0;
       value blob_buffer element
     | Named (key, element_value) ->
       put_u8 blob_buffer 1;
       value blob_buffer key;
       value blob_buffer element_value)
    fields;
  Buffer.contents blob_buffer

let table fields = try Some (fields_blob fields) with Not_static -> None
