(* Local-only research telemetry foundation for LuaComp (PR #6 contract).
   This module contains zero network code. Normal builds perform no telemetry
   work, emit no events, and never fail or slow down compilation. *)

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

val schema_version : string
val event_version : int
val notice_version : string
val default_max_queue_bytes : int
val max_event_bytes : int

val default_mode : mode
val mode_to_string : mode -> string
val mode_of_string : string -> mode option
val is_instrumentation_enabled : mode -> bool

val allowed_field_names : string list
val excluded_field_names : string list
val allowed_build_mode_flags : string list
val allowed_experiment_ids : string list

val validation_error_to_string : validation_error -> string

val validate_event : event -> (event, validation_error list) result
val validate_raw_fields :
  (string * string) list -> (unit, validation_error list) result

val event_to_json : event -> (string, validation_error list) result

(* Local JSONL queue and consent helpers. All write/record paths fail open:
   errors are returned explicitly rather than raising into compiler logic. *)
val record_event_if_enabled :
  mode ->
  queue_path:string ->
  ?max_queue_bytes:int ->
  event ->
  (bool, string) result

val status_summary :
  mode ->
  consent_record option ->
  queue_path:string ->
  ?max_queue_bytes:int ->
  unit ->
  status_info

val export_jsonl :
  queue_path:string ->
  destination_path:string ->
  (int, string) result

val clear_queue : queue_path:string -> (unit, string) result

val read_consent : string -> (consent_record option, string) result
val write_consent : string -> consent_record -> (unit, string) result
val revoke_consent : string -> (unit, string) result
