let fail message = prerr_endline ("FAIL " ^ message); exit 1
let check condition message = if condition then print_endline ("ok    " ^ message) else fail message

let read path = In_channel.with_open_bin path In_channel.input_all
let fixture = read "../tests/advisor-artifact/linear-v1.json"
let replace_once text old replacement =
  let start = Str.search_forward (Str.regexp_string old) text 0 in
  String.sub text 0 start ^ replacement ^ String.sub text (start + String.length old) (String.length text - start - String.length old)
let redigest text =
  match Advisor_artifact.parse_json text with
  | Advisor_artifact.Object fields ->
    let payload = Advisor_artifact.Object (List.filter (fun (key,_) -> key <> "sha256") fields) in
    let digest = Advisor_artifact.sha256 (Advisor_artifact.canonical payload) in
    let marker = "\"sha256\": \"" in
    let at = Str.search_forward (Str.regexp_string marker) text 0 + String.length marker in
    let finish = String.index_from text at '"' in
    String.sub text 0 at ^ digest ^ String.sub text finish (String.length text - finish)
  | _ -> fail "fixture must be an object"
let features = [ "width"; "height" ]
let fallback_for text =
  let path = Filename.temp_file "advisor-invalid" ".json" in
  let oc = open_out_bin path in output_string oc text; close_out oc;
  let result = Advisor_artifact.load_for_compilation ~task:"layout_packing" ~feature_names:features path in
  Sys.remove path;
  result = None
let candidates =
  [ { Advisor_artifact.label = "small"; features = [| 1.; 1. |] };
    { Advisor_artifact.label = "large"; features = [| 4.; 3. |] } ]

let () =
  let loaded = Advisor_artifact.load_string ~task:"layout_packing" ~feature_names:features fixture in
  check (Result.is_ok loaded) "valid artifact loads and verifies digest";
  (match loaded with
   | Error _ -> fail "valid fixture unexpectedly rejected"
   | Ok model ->
     let ranked = Advisor_artifact.score_candidates model candidates in
     check (List.length ranked = 2 && (List.hd ranked).label = "large")
       "legal candidates are scored and ranked";
     check ((List.hd ranked).confidence > 0.9)
       "linear score is converted to a calibrated sigmoid confidence");
  let marker = "\"sha256\": \"" in
  let digest_start = (try Str.search_forward (Str.regexp_string marker) fixture 0 + String.length marker with Not_found -> fail "fixture sha256 missing") in
  let digest_end = String.index_from fixture digest_start '"' in
  let bad_digest = String.sub fixture 0 digest_start ^ String.make 64 '0' ^ String.sub fixture digest_end (String.length fixture - digest_end) in
  check (Result.is_error (Advisor_artifact.load_string ~task:"layout_packing" ~feature_names:features bad_digest))
    "bad SHA-256 is rejected";
  check (fallback_for bad_digest) "bad SHA-256 uses compiler fallback";
  let wrong_schema = Str.global_replace (Str.regexp_string "luacomp.advisor_model/v1") "wrong/v9" fixture in
  check (Result.is_error (Advisor_artifact.load_string ~task:"layout_packing" ~feature_names:features wrong_schema))
    "wrong schema is rejected";
  let wrong_order = redigest (replace_once fixture "\"width\",\n    \"height\"" "\"height\",\n    \"width\"") in
  check (Result.is_error (Advisor_artifact.load_string ~task:"layout_packing" ~feature_names:features wrong_order))
    "feature order mismatch is rejected";
  check (fallback_for wrong_schema) "wrong schema uses compiler fallback";
  check (fallback_for "{not json") "parse errors use compiler fallback";
  check (Result.is_error (Advisor_artifact.load_file ~task:"layout_packing" ~feature_names:features "../tests/advisor-artifact/missing.json"))
    "missing file is rejected";
  let low_confidence = redigest (replace_once fixture "\"min_confidence\": 0.55" "\"min_confidence\": 0.999999") in
  (match Advisor_artifact.load_string ~task:"layout_packing" ~feature_names:features low_confidence with
   | Error _ -> fail "low-confidence fixture failed to load"
   | Ok model ->
     let fallback = { Advisor_artifact.label = "heuristic"; score = 0.; confidence = 1. } in
     let selected = Advisor_artifact.score_with_fallback model candidates ~fallback:(fun () -> Some fallback) in
     check (Option.map (fun result -> result.Advisor_artifact.label) selected = Some "heuristic")
       "low-confidence score uses deterministic fallback");
  check (Advisor_artifact.load_file ~task:"guard_outcome" ~feature_names:features "../tests/advisor-artifact/linear-v1.json" |> Result.is_error)
    "task mismatch is rejected";
  let forbidden_source = redigest (replace_once fixture "\"bias\": -0.25" "\"bias\": -0.25, \"source_digest\": \"abc\"") in
  check (Result.is_error (Advisor_artifact.load_string ~task:"layout_packing" ~feature_names:features forbidden_source))
    "source_digest is forbidden in shared artifacts";
  check (Advisor_artifact.load_for_compilation ~task:"layout_packing" ~feature_names:features "../tests/advisor-artifact/missing.json" = None)
    "missing artifact returns clean compiler fallback";
  let illegal = { Advisor_artifact.label = "not-legal"; features = [| 4.; 3. |] } in
  (match loaded with Ok model -> check (Advisor_artifact.score_candidates model [illegal] = []) "model labels cannot add caller-illegal candidates" | Error _ -> fail "fixture unavailable")
