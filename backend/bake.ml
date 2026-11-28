open Frontend
open Ast

(* Compact encoding for fully literal table constructors. The runtime decoder
   lives in runtime/table.c. Values use the same tags as the Lua Value struct. *)

exception Not_static

let put_u8 b n = Buffer.add_char b (Char.chr (n land 0xff))

let put_u32 b n =
  for i = 0 to 3 do put_u8 b ((n lsr (8 * i)) land 0xff) done

let put_i64 b v =
  for i = 0 to 7 do
    put_u8 b (Int64.to_int (Int64.logand (Int64.shift_right_logical v (8 * i)) 0xffL))
  done

let put_bytes b s =
  put_u32 b (String.length s);
  Buffer.add_string b s

let rec value b = function
  | Nil -> put_u8 b 0
  | False -> put_u8 b 1; put_u8 b 0
  | True -> put_u8 b 1; put_u8 b 1
  | Int n -> put_u8 b 2; put_i64 b n
  | Float f -> put_u8 b 3; put_i64 b (Int64.bits_of_float f)
  | Str s -> put_u8 b 4; put_bytes b s
  | Table fields ->
    put_u8 b 5;
    let blob = fields_blob fields in
    put_u32 b (String.length blob);
    Buffer.add_string b blob
  | Paren e -> value b e
  | _ -> raise Not_static

and fields_blob fields =
  let npos = List.length (List.filter (function Pos _ -> true | _ -> false) fields) in
  let nhash = List.length fields - npos in
  let b = Buffer.create (9 + 16 * List.length fields) in
  put_u8 b 1;
  put_u32 b npos;
  put_u32 b nhash;
  List.iter
    (function
     | Pos e -> put_u8 b 0; value b e
     | Named (k, v) -> put_u8 b 1; value b k; value b v)
    fields;
  Buffer.contents b

let table fields = try Some (fields_blob fields) with Not_static -> None
