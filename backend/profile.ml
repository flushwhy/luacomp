(* Optional guard-outcome profiles. The compiler only reads these files; the
   runtime writes them during a training run. Ids are encoded source lines, so
   they are stable for a given source digest and never depend on pointers or
   hash-table order. *)

type entry = { hits : int; falls : int }

type t = {
  version : string;
  digest : string;
  entries : (int, entry) Hashtbl.t;
}

let version = "luacomp-profile-v1"

let read path =
  try
    let input = open_in_bin path in
    let finish () = close_in_noerr input in
    let header = String.trim (input_line input) in
    if header <> version then begin
      finish ();
      Error "unsupported profile version"
    end else
      try
        let digest = String.trim (input_line input) in
        let entries = Hashtbl.create 64 in
        let rec rows () =
          match input_line input with
          | line ->
            let fields =
              String.split_on_char ' ' (String.trim line)
              |> List.filter (fun field -> field <> "")
            in
            (match fields with
             | [] -> rows ()
             | [ id; hits; falls ] ->
               let id = int_of_string id in
               let hits = int_of_string hits in
               let falls = int_of_string falls in
               if hits < 0 || falls < 0 then failwith "negative counter";
               Hashtbl.replace entries id { hits; falls };
               rows ()
             | _ -> failwith "malformed profile row")
          | exception End_of_file ->
            finish ();
            Ok { version = header; digest; entries }
        in
        rows ()
      with
      | End_of_file ->
        finish ();
        Error "profile is missing its digest"
      | Failure message ->
        finish ();
        Error ("malformed profile: " ^ message)
  with
  | Sys_error message -> Error message

(* Only remove a fast path with enough evidence and a very lopsided result.
   These are fixed thresholds, not learned weights shipped in the compiler. *)
let should_skip_entry entry =
  let total = entry.hits + entry.falls in
  entry.falls >= 100 && entry.falls * 20 > total * 19

let should_skip t id =
  match Hashtbl.find_opt t.entries id with
  | None -> false
  | Some entry -> should_skip_entry entry

let skip_lines t =
  let result = Hashtbl.create 32 in
  Hashtbl.iter
    (fun id entry -> if should_skip_entry entry then Hashtbl.add result id ())
    t.entries;
  result

(* Stable, sorted view for offline advisor candidate generation. *)
let all_entries t =
  Hashtbl.fold (fun id entry acc -> (id, entry) :: acc) t.entries []
  |> List.sort (fun (left, _) (right, _) -> Int.compare left right)
