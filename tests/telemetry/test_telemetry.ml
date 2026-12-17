(* Unit tests for Backend.Telemetry (PR #6 local-only foundation).
   Covers allowlist round-trip, Normal-mode zero-emit behavior, excluded-field
   rejection (especially source_digest even hashed), JSONL export/clear, and
   versioned consent state helpers. *)

open Backend

let passed = ref 0
let failed = ref 0

let assert_true name condition =
  if condition then incr passed
  else begin
    incr failed;
    Printf.eprintf "FAIL: %s\n" name
  end

let contains_substring text needle =
  let text_length = String.length text in
  let needle_length = String.length needle in
  let rec matches_at offset =
    if offset + needle_length > text_length then false
    else if String.sub text offset needle_length = needle then true
    else matches_at (offset + 1)
  in
  if needle_length = 0 then true else matches_at 0

let sample_valid_event () =
  Telemetry.
    {
      schema_version = Telemetry.schema_version;
      event_version = Telemetry.event_version;
      release_version = "0.2.0";
      source_revision = Some "fe54ba6";
      os_family = Linux;
      cpu_arch = X86_64;
      llvm_major_version = 18;
      backend_id = "llvm-ir-c-runtime";
      lua_dialect = Lua_54;
      build_mode_flags = [ "opt-o2"; "infer-local-num" ];
      compile_duration_ms = 142;
      peak_memory_kb = Some 65536;
      opt_candidates = 12;
      opt_selections = 9;
      fast_path_hits = 4800;
      fast_path_fallbacks = 120;
      outcome = Success;
      diagnostic_code = Some "OK_BUILD";
      experiment_id = Some "fast-path-profitability-v1";
    }

let test_positive_roundtrip () =
  let event = sample_valid_event () in
  match Telemetry.event_to_json event with
  | Error errs ->
    let summary = String.concat "; " (List.map Telemetry.validation_error_to_string errs) in
    assert_true ("valid event should serialize: " ^ summary) false
  | Ok json_line ->
    assert_true "json contains schema_version"
      (contains_substring json_line "\"schema_version\":\"luacomp.telemetry/v1\"");
    assert_true "json contains aggregate fast_path_hits"
      (contains_substring json_line "\"fast_path_hits\":4800");
    assert_true "json omits source_digest"
      (not (contains_substring json_line "source_digest"))

let test_normal_mode_no_emit () =
  let queue_path = Filename.temp_file "luacomp_tel_normal_" ".jsonl" in
  Sys.remove queue_path;
  let event = sample_valid_event () in
  match Telemetry.record_event_if_enabled Telemetry.Normal ~queue_path event with
  | Ok false ->
    assert_true "normal mode must not create queue file" (not (Sys.file_exists queue_path))
  | _ ->
    assert_true "normal mode should return Ok false" false

let test_local_queue_export_and_clear () =
  let queue_path = Filename.temp_file "luacomp_tel_local_" ".jsonl" in
  let export_path = Filename.temp_file "luacomp_tel_export_" ".jsonl" in
  Sys.remove queue_path;
  Sys.remove export_path;
  let event = sample_valid_event () in
  (match Telemetry.record_event_if_enabled Telemetry.Local_research ~queue_path event with
   | Ok true -> assert_true "local research emits event" true
   | _ -> assert_true "local research emits event" false);
  (match Telemetry.export_jsonl ~queue_path ~destination_path:export_path with
   | Ok 1 -> assert_true "export reports 1 event" true
   | _ -> assert_true "export reports 1 event" false);
  (match Telemetry.clear_queue ~queue_path with
   | Ok () -> assert_true "clear removes queue file" (not (Sys.file_exists queue_path))
   | Error _ -> assert_true "clear removes queue file" false);
  if Sys.file_exists export_path then Sys.remove export_path

let test_rejects_every_excluded_field () =
  List.iter
    (fun field_name ->
      let sample_value =
        if field_name = "source_digest" then
          "sha256:e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855"
        else
          "redacted-test-value"
      in
      match Telemetry.validate_raw_fields [ (field_name, sample_value) ] with
      | Error [ Telemetry.Excluded_field rejected ] ->
        assert_true ("rejected excluded field " ^ field_name) (rejected = field_name)
      | _ ->
        assert_true ("must reject excluded field " ^ field_name) false)
    Telemetry.excluded_field_names

let test_rejects_sensitive_values_and_invalid_typed_fields () =
  let bad_pairs =
    [
      ("backend_id", "sha256:0123456789abcdef");
      ("backend_id", "https://github.com/flushwhy/luacomp");
      ("diagnostic_code", "/home/alice/project/main.lua:12");
      ("diagnostic_code", "C:\\Users\\alice\\main.lua");
      ("unknown_extra_field", "value");
    ]
  in
  List.iter
    (fun (field_name, field_value) ->
      match Telemetry.validate_raw_fields [ (field_name, field_value) ] with
      | Error _ -> assert_true ("rejected bad pair " ^ field_name) true
      | Ok () -> assert_true ("must reject bad pair " ^ field_name) false)
    bad_pairs;

  let bad_flag = { (sample_valid_event ()) with build_mode_flags = [ "--raw-arg=/tmp/a.lua" ] } in
  assert_true "rejects raw CLI flag"
    (match Telemetry.validate_event bad_flag with Error _ -> true | Ok _ -> false);

  let bad_experiment = { (sample_valid_event ()) with experiment_id = Some "unlisted-exp" } in
  assert_true "rejects unlisted experiment id"
    (match Telemetry.validate_event bad_experiment with Error _ -> true | Ok _ -> false);

  let bad_count = { (sample_valid_event ()) with fast_path_hits = -1 } in
  assert_true "rejects negative counter"
    (match Telemetry.validate_event bad_count with Error _ -> true | Ok _ -> false)

let test_consent_lifecycle () =
  let path = Filename.temp_file "luacomp_consent_" ".conf" in
  Sys.remove path;
  let record =
    Telemetry.
      {
        notice_version = Telemetry.notice_version;
        accepted_at_utc = "2026-12-17T09:00:00Z";
        sharing_enabled = true;
        recipient_defined = false;
      }
  in
  assert_true "write consent" (Telemetry.write_consent path record = Ok ());
  (match Telemetry.read_consent path with
   | Ok (Some loaded) ->
     assert_true "consent notice matches" (loaded.notice_version = Telemetry.notice_version);
     assert_true "consent sharing initially true" loaded.sharing_enabled
   | _ -> assert_true "read consent" false);
  assert_true "revoke consent" (Telemetry.revoke_consent path = Ok ());
  (match Telemetry.read_consent path with
   | Ok (Some loaded) ->
     assert_true "consent sharing revoked" (not loaded.sharing_enabled)
   | _ -> assert_true "read revoked consent" false);
  if Sys.file_exists path then Sys.remove path

let () =
  test_positive_roundtrip ();
  test_normal_mode_no_emit ();
  test_local_queue_export_and_clear ();
  test_rejects_every_excluded_field ();
  test_rejects_sensitive_values_and_invalid_typed_fields ();
  test_consent_lifecycle ();
  Printf.printf "Telemetry tests: %d passed, %d failed\n" !passed !failed;
  if !failed > 0 then exit 1
