(* Local-only research telemetry foundation for LuaComp (PR #6 contract).
   Strictly typed allowlist construction: events are built from validated
   fields rather than serializing arbitrary compiler state and scrubbing later.
   No network transport or remote uploader lives in this module. *)

type mode =
  | Normal
  | Local_research
  | Shared_research

type os_family =
  | Linux
  | Windows
  | Macos
  | Other_os

type cpu_arch =
  | X86_64
  | Arm64
  | Other_arch

type lua_dialect =
  | Lua_51
  | Lua_54

type outcome =
  | Success
  | Compile_error
  | Runtime_error
  | Internal_error
  | Cancelled

type event = {
  schema_version : string;
  event_version : int;
  release_version : string;
  source_revision : string option;
  os_family : os_family;
  cpu_arch : cpu_arch;
  llvm_major_version : int;
  backend_id : string;
  lua_dialect : lua_dialect;
  build_mode_flags : string list;
  compile_duration_ms : int;
  peak_memory_kb : int option;
  opt_candidates : int;
  opt_selections : int;
  fast_path_hits : int;
  fast_path_fallbacks : int;
  outcome : outcome;
  diagnostic_code : string option;
  experiment_id : string option;
}

type validation_error =
  | Unsupported_schema of string
  | Unsupported_event_version of int
  | Excluded_field of string
  | Unknown_field of string
  | Invalid_field_value of string * string
  | Disallowed_build_flag of string
  | Disallowed_experiment_id of string
  | Negative_counter of string
  | Payload_too_large of int * int

type consent_record = {
  notice_version : string;
  accepted_at_utc : string;
  sharing_enabled : bool;
  recipient_defined : bool;
}

type status_info = {
  active_mode : mode;
  instrumentation_enabled : bool;
  remote_upload_supported : bool;
  sharing_enabled : bool;
  accepted_notice_version : string option;
  queue_path : string;
  queued_bytes : int;
  max_queue_bytes : int;
}

let schema_version = "luacomp.telemetry/v1"
let event_version = 1
let notice_version = "2026-draft-1"
let default_max_queue_bytes = 5 * 1024 * 1024
let max_event_bytes = 4096

let default_mode = Normal

let mode_to_string = function
  | Normal -> "normal"
  | Local_research -> "local_research"
  | Shared_research -> "shared_research"

let mode_of_string raw_value =
  match String.lowercase_ascii (String.trim raw_value) with
  | "normal" -> Some Normal
  | "local_research" | "local-research" -> Some Local_research
  | "shared_research" | "shared-research" -> Some Shared_research
  | _ -> None

let is_instrumentation_enabled = function
  | Normal -> false
  | Local_research | Shared_research -> true

let allowed_field_names =
  [
    "schema_version";
    "event_version";
    "release_version";
    "source_revision";
    "os_family";
    "cpu_arch";
    "llvm_major_version";
    "backend_id";
    "lua_dialect";
    "build_mode_flags";
    "compile_duration_ms";
    "peak_memory_kb";
    "opt_candidates";
    "opt_selections";
    "fast_path_hits";
    "fast_path_fallbacks";
    "outcome";
    "diagnostic_code";
    "experiment_id";
  ]

(* Explicitly excluded by PR #6, including digests even when hashed. *)
let excluded_field_names =
  [
    "source_digest";
    "file_name";
    "file_path";
    "directory_path";
    "path";
    "username";
    "home_dir";
    "hostname";
    "machine_name";
    "repo_url";
    "project_name";
    "env";
    "env_vars";
    "raw_cli_args";
    "cli_args";
    "argv";
    "secret";
    "credential";
    "access_token";
    "private_key";
    "raw_error_text";
    "error_message";
    "lua_source";
    "source";
    "llvm_ir";
    "binary";
    "program_output";
    "hardware_id";
    "advertising_id";
    "user_id";
    "cross_project_id";
    "consent_id";
  ]

let allowed_build_mode_flags =
  [
    "opt-o0";
    "opt-o1";
    "opt-o2";
    "opt-o3";
    "infer-local-num";
    "profile-guided";
    "static-require";
    "debug-symbols";
  ]

let allowed_experiment_ids =
  [
    "fast-path-profitability-v1";
    "compile-latency-baseline-v1";
  ]

let os_family_to_string = function
  | Linux -> "linux"
  | Windows -> "windows"
  | Macos -> "macos"
  | Other_os -> "other"

let cpu_arch_to_string = function
  | X86_64 -> "x86_64"
  | Arm64 -> "arm64"
  | Other_arch -> "other"

let lua_dialect_to_string = function
  | Lua_51 -> "5.1"
  | Lua_54 -> "5.4"

let outcome_to_string = function
  | Success -> "success"
  | Compile_error -> "compile_error"
  | Runtime_error -> "runtime_error"
  | Internal_error -> "internal_error"
  | Cancelled -> "cancelled"

let validation_error_to_string = function
  | Unsupported_schema value -> "unsupported telemetry schema: " ^ value
  | Unsupported_event_version value ->
    Printf.sprintf "unsupported event version: %d" value
  | Excluded_field field_name -> "excluded telemetry field: " ^ field_name
  | Unknown_field field_name -> "unknown telemetry field: " ^ field_name
  | Invalid_field_value (field_name, reason) ->
    Printf.sprintf "invalid value for %s: %s" field_name reason
  | Disallowed_build_flag flag_name ->
    "disallowed build-mode flag: " ^ flag_name
  | Disallowed_experiment_id experiment_id ->
    "disallowed experiment id: " ^ experiment_id
  | Negative_counter field_name -> "negative counter: " ^ field_name
  | Payload_too_large (actual_bytes, limit_bytes) ->
    Printf.sprintf "event payload too large: %d > %d bytes" actual_bytes limit_bytes

let contains_substring text needle =
  let text_length = String.length text in
  let needle_length = String.length needle in
  let rec matches_at offset =
    if offset + needle_length > text_length then false
    else if String.sub text offset needle_length = needle then true
    else matches_at (offset + 1)
  in
  if needle_length = 0 then true else matches_at 0

let is_ascii_hex_char ch =
  (ch >= '0' && ch <= '9')
  || (ch >= 'a' && ch <= 'f')
  || (ch >= 'A' && ch <= 'F')

let is_safe_token_char ch =
  (ch >= 'a' && ch <= 'z')
  || (ch >= 'A' && ch <= 'Z')
  || (ch >= '0' && ch <= '9')
  || ch = '.' || ch = '_' || ch = '-'

let is_safe_token text =
  let text_length = String.length text in
  let rec check_index index =
    if index >= text_length then true
    else if is_safe_token_char text.[index] then check_index (index + 1)
    else false
  in
  text_length > 0 && text_length <= 64 && check_index 0

let is_hex_revision text =
  let text_length = String.length text in
  let rec check_index index =
    if index >= text_length then true
    else if is_ascii_hex_char text.[index] then check_index (index + 1)
    else false
  in
  text_length >= 7 && text_length <= 40 && check_index 0

let looks_sensitive_value text =
  let lowered = String.lowercase_ascii text in
  contains_substring lowered "http://"
  || contains_substring lowered "https://"
  || contains_substring lowered "sha256:"
  || contains_substring lowered "/home/"
  || contains_substring lowered "/users/"
  || contains_substring lowered "c:\\"
  || contains_substring lowered "c:/"
  || contains_substring lowered "bearer "
  || contains_substring lowered "api_key"
  || contains_substring lowered "private key"
  || contains_substring lowered "\n"
  || contains_substring lowered "\r"

let escape_json_string text =
  let buffer = Buffer.create (String.length text + 8) in
  String.iter
    (fun ch ->
      match ch with
      | '"' -> Buffer.add_string buffer "\\\""
      | '\\' -> Buffer.add_string buffer "\\\\"
      | '\b' -> Buffer.add_string buffer "\\b"
      | '\012' -> Buffer.add_string buffer "\\f"
      | '\n' -> Buffer.add_string buffer "\\n"
      | '\r' -> Buffer.add_string buffer "\\r"
      | '\t' -> Buffer.add_string buffer "\\t"
      | other when Char.code other < 0x20 ->
        Buffer.add_string buffer (Printf.sprintf "\\u%04x" (Char.code other))
      | other -> Buffer.add_char buffer other)
    text;
  Buffer.contents buffer

let json_string text = "\"" ^ escape_json_string text ^ "\""

let json_string_option = function
  | None -> "null"
  | Some value -> json_string value

let json_int_option = function
  | None -> "null"
  | Some value -> string_of_int value

let json_string_list values =
  let encoded = List.map json_string values in
  "[" ^ String.concat "," encoded ^ "]"

let encode_event_unchecked record =
  let fields =
    [
      ("\"schema_version\"", json_string record.schema_version);
      ("\"event_version\"", string_of_int record.event_version);
      ("\"release_version\"", json_string record.release_version);
      ("\"source_revision\"", json_string_option record.source_revision);
      ("\"os_family\"", json_string (os_family_to_string record.os_family));
      ("\"cpu_arch\"", json_string (cpu_arch_to_string record.cpu_arch));
      ("\"llvm_major_version\"", string_of_int record.llvm_major_version);
      ("\"backend_id\"", json_string record.backend_id);
      ("\"lua_dialect\"", json_string (lua_dialect_to_string record.lua_dialect));
      ("\"build_mode_flags\"", json_string_list record.build_mode_flags);
      ("\"compile_duration_ms\"", string_of_int record.compile_duration_ms);
      ("\"peak_memory_kb\"", json_int_option record.peak_memory_kb);
      ("\"opt_candidates\"", string_of_int record.opt_candidates);
      ("\"opt_selections\"", string_of_int record.opt_selections);
      ("\"fast_path_hits\"", string_of_int record.fast_path_hits);
      ("\"fast_path_fallbacks\"", string_of_int record.fast_path_fallbacks);
      ("\"outcome\"", json_string (outcome_to_string record.outcome));
      ("\"diagnostic_code\"", json_string_option record.diagnostic_code);
      ("\"experiment_id\"", json_string_option record.experiment_id);
    ]
  in
  let body = List.map (fun (key, value) -> key ^ ":" ^ value) fields in
  "{" ^ String.concat "," body ^ "}"

let validate_non_negative errors field_name value =
  if value < 0 then Negative_counter field_name :: errors else errors

let validate_event record =
  let errors = ref [] in
  let add err = errors := err :: !errors in

  if record.schema_version <> schema_version then
    add (Unsupported_schema record.schema_version);
  if record.event_version <> event_version then
    add (Unsupported_event_version record.event_version);

  if not (is_safe_token record.release_version) then
    add (Invalid_field_value ("release_version", "must be a safe version token"));
  if looks_sensitive_value record.release_version then
    add (Invalid_field_value ("release_version", "contains path/url/digest pattern"));

  (match record.source_revision with
   | None -> ()
   | Some revision ->
     if not (is_hex_revision revision) then
       add (Invalid_field_value ("source_revision", "must be 7-40 hex characters")));

  if record.llvm_major_version < 0 || record.llvm_major_version > 99 then
    add (Invalid_field_value ("llvm_major_version", "out of expected range 0..99"));

  if not (is_safe_token record.backend_id) then
    add (Invalid_field_value ("backend_id", "must be a safe identifier"));

  List.iter
    (fun flag_name ->
      if not (List.mem flag_name allowed_build_mode_flags) then
        add (Disallowed_build_flag flag_name))
    record.build_mode_flags;

  errors := validate_non_negative !errors "compile_duration_ms" record.compile_duration_ms;
  errors := validate_non_negative !errors "opt_candidates" record.opt_candidates;
  errors := validate_non_negative !errors "opt_selections" record.opt_selections;
  errors := validate_non_negative !errors "fast_path_hits" record.fast_path_hits;
  errors := validate_non_negative !errors "fast_path_fallbacks" record.fast_path_fallbacks;

  (match record.peak_memory_kb with
   | None -> ()
   | Some memory_kb ->
     if memory_kb < 0 then add (Negative_counter "peak_memory_kb"));

  (match record.diagnostic_code with
   | None -> ()
   | Some code ->
     if not (is_safe_token code) || looks_sensitive_value code then
       add (Invalid_field_value ("diagnostic_code", "must be a stable code, not raw text")));

  (match record.experiment_id with
   | None -> ()
   | Some experiment_id ->
     if not (List.mem experiment_id allowed_experiment_ids) then
       add (Disallowed_experiment_id experiment_id));

  let encoded = encode_event_unchecked record in
  let encoded_length = String.length encoded in
  if encoded_length > max_event_bytes then
    add (Payload_too_large (encoded_length, max_event_bytes));

  match List.rev !errors with
  | [] -> Ok record
  | found -> Error found

let validate_raw_fields pairs =
  let errors = ref [] in
  let add err = errors := err :: !errors in

  List.iter
    (fun (field_name, field_value) ->
      let normalized = String.lowercase_ascii (String.trim field_name) in
      if List.mem normalized excluded_field_names then
        add (Excluded_field normalized)
      else if not (List.mem normalized allowed_field_names) then
        add (Unknown_field normalized)
      else if looks_sensitive_value field_value then
        add (Invalid_field_value (normalized, "contains path/url/digest/secret pattern")))
    pairs;

  match List.rev !errors with
  | [] -> Ok ()
  | found -> Error found

let event_to_json record =
  match validate_event record with
  | Error errs -> Error errs
  | Ok valid -> Ok (encode_event_unchecked valid)

let file_size_bytes path =
  try
    let input = open_in_bin path in
    let size = in_channel_length input in
    close_in_noerr input;
    size
  with
  | Sys_error _ -> 0

let append_event_jsonl queue_path max_queue_bytes json_line =
  let line_bytes = String.length json_line + 1 in
  let current_bytes = file_size_bytes queue_path in
  if current_bytes + line_bytes > max_queue_bytes then
    Error "local telemetry queue is full (bounded limit reached)"
  else
    try
      let flags = [ Open_creat; Open_append; Open_wronly; Open_binary ] in
      let output = open_out_gen flags 0o600 queue_path in
      output_string output json_line;
      output_char output '\n';
      flush output;
      close_out_noerr output;
      Ok true
    with
    | Sys_error message -> Error message

let record_event_if_enabled
    active_mode
    ~queue_path
    ?(max_queue_bytes = default_max_queue_bytes)
    record =
  if not (is_instrumentation_enabled active_mode) then
    (* Zero overhead when Normal mode is active. *)
    Ok false
  else
    match event_to_json record with
    | Error errs ->
      let joined = String.concat "; " (List.map validation_error_to_string errs) in
      Error ("telemetry validation rejected event: " ^ joined)
    | Ok json_line ->
      append_event_jsonl queue_path max_queue_bytes json_line

let status_summary
    active_mode
    (consent_opt : consent_record option)
    ~queue_path
    ?(max_queue_bytes = default_max_queue_bytes)
    () =
  let sharing_enabled, accepted_notice_version =
    match consent_opt with
    | None -> (false, None)
    | Some record -> (record.sharing_enabled, Some record.notice_version)
  in
  {
    active_mode;
    instrumentation_enabled = is_instrumentation_enabled active_mode;
    remote_upload_supported = false;
    sharing_enabled;
    accepted_notice_version;
    queue_path;
    queued_bytes = file_size_bytes queue_path;
    max_queue_bytes;
  }

let write_file_atomic destination_path content =
  let temp_path = destination_path ^ ".tmp" in
  try
    let output = open_out_bin temp_path in
    output_string output content;
    flush output;
    close_out_noerr output;
    Sys.rename temp_path destination_path;
    Ok ()
  with
  | Sys_error message ->
    (try Sys.remove temp_path with Sys_error _ -> ());
    Error message

let export_jsonl ~queue_path ~destination_path =
  if not (Sys.file_exists queue_path) then
    match write_file_atomic destination_path "" with
    | Ok () -> Ok 0
    | Error message -> Error message
  else
    try
      let input = open_in_bin queue_path in
      let buffer = Buffer.create (file_size_bytes queue_path) in
      let line_count = ref 0 in
      let rec copy_lines () =
        match input_line input with
        | line ->
          if String.trim line <> "" then begin
            incr line_count;
            Buffer.add_string buffer line;
            Buffer.add_char buffer '\n'
          end;
          copy_lines ()
        | exception End_of_file -> ()
      in
      copy_lines ();
      close_in_noerr input;
      match write_file_atomic destination_path (Buffer.contents buffer) with
      | Ok () -> Ok !line_count
      | Error message -> Error message
    with
    | Sys_error message -> Error message

let clear_queue ~queue_path =
  if not (Sys.file_exists queue_path) then Ok ()
  else
    try
      Sys.remove queue_path;
      Ok ()
    with
    | Sys_error message -> Error message

let format_consent record =
  Printf.sprintf
    "notice_version=%s\naccepted_at_utc=%s\nsharing_enabled=%b\nrecipient_defined=%b\n"
    record.notice_version
    record.accepted_at_utc
    record.sharing_enabled
    record.recipient_defined

let parse_consent text =
  let lines = String.split_on_char '\n' text in
  let notice_ref = ref None in
  let accepted_ref = ref None in
  let sharing_ref = ref None in
  let recipient_ref = ref false in
  List.iter
    (fun raw_line ->
      let line = String.trim raw_line in
      match String.split_on_char '=' line with
      | [ "notice_version"; value ] -> notice_ref := Some value
      | [ "accepted_at_utc"; value ] -> accepted_ref := Some value
      | [ "sharing_enabled"; "true" ] -> sharing_ref := Some true
      | [ "sharing_enabled"; "false" ] -> sharing_ref := Some false
      | [ "recipient_defined"; "true" ] -> recipient_ref := true
      | [ "recipient_defined"; "false" ] -> recipient_ref := false
      | _ -> ())
    lines;
  match (!notice_ref, !accepted_ref, !sharing_ref) with
  | Some ver, Some accepted, Some sharing ->
    Ok
      (Some
         {
           notice_version = ver;
           accepted_at_utc = accepted;
           sharing_enabled = sharing;
           recipient_defined = !recipient_ref;
         })
  | _ -> Error "malformed consent record"

let read_consent path =
  if not (Sys.file_exists path) then Ok None
  else
    try
      let input = open_in_bin path in
      let length = in_channel_length input in
      let text = really_input_string input length in
      close_in_noerr input;
      parse_consent text
    with
    | Sys_error message -> Error message

let write_consent path record =
  write_file_atomic path (format_consent record)

let revoke_consent path =
  match read_consent path with
  | Error message -> Error message
  | Ok None -> Ok ()
  | Ok (Some record) ->
    write_consent path { record with sharing_enabled = false }
