# Offline memory-risk advisor

This is an opt-in, offline Stage 8 tool. It reads emitted LLVM IR text plus
normalized deterministic evidence, ranks sites for human review, and suggests
which deterministic check to run next. It is advisory only: it never declares
a program safe, suppresses a finding, removes a guard, changes emitted IR, or
approves a build.

The compiler does not read the advisor environment variable. Nothing changes
unless this tool is invoked explicitly, and `off` remains the default.

## Layout

- `tools/memory-advisor/memory-advisor.ps1`: thin opt-in wrapper.
- `tools/memory-advisor/memory-advisor.py`: Python entry point, standard library
  only.
- `tools/memory-advisor/memory_advisor/`: extraction, evidence normalization,
  fixed-weight ranking, strict checks, report, and CLI modules.
- `tools/memory-advisor/models/fixed-weights-v1.json`: versioned artifact.
- `tests/memory-advisor.ps1`: fixture-based test runner.
- `tests/memory-advisor/fixtures/`: IR shapes and evidence templates.

## Interface

`LUACOMP_MEMORY_ADVISOR=off|rank|strict` selects the mode. `off` is the default.

```powershell
# No report and no behavior change.
$env:LUACOMP_MEMORY_ADVISOR = 'off'

# Advisory ranking report. Never gates CI.
$env:LUACOMP_MEMORY_ADVISOR = 'rank'
powershell -NoProfile -ExecutionPolicy Bypass -File .\tools\memory-advisor\memory-advisor.ps1 `
  analyze --ir path\to\program.ll --workload program `
  --evidence path\to\program-evidence.json --out path\to\report.json

# Same report plus deterministic evidence checks. Nonzero exit on failure.
$env:LUACOMP_MEMORY_ADVISOR = 'strict'
powershell -NoProfile -ExecutionPolicy Bypass -File .\tools\memory-advisor\memory-advisor.ps1 `
  analyze --ir path\to\program.ll --workload program `
  --evidence path\to\program-evidence.json --out path\to\strict-report.json
```

`--mode rank|strict|off` overrides the environment for one invocation. The
Python entry point accepts the same arguments. `--ir` and `--evidence` repeat;
`--workload` names each IR file in the same order. A workload is the unit of
evidence joining, and a future learned artifact must split by whole workload,
never by individual site.

### Mode behavior

| Mode | Report | Deterministic checks | Exit behavior |
| --- | --- | --- | --- |
| `off` | none | none | always 0, no output |
| `rank` | JSON written | none | 0 even with missing, stale, or malformed evidence |
| `strict` | same JSON plus check results | runs | fails closed with 1 on any failed check |

Strict is not model approval. A passing strict run only means the supplied
evidence was fresh, well formed, internally consistent, and free of recorded
deterministic findings. A deterministic finding fails regardless of score in
both ranking and strict reporting; in `strict` it also produces a nonzero exit.

## Features

The extractor works on emitted LLVM IR text only. No LLVM pass, runtime hook,
ABI change, layout change, or IR rewrite is used. Counting is textual and
bounded; loops are recognized by branches to earlier emitted labels, which is a
review heuristic rather than a control-flow proof.

- Allocations: `lr_box_new`, `lr_closure_new`, `lr_table_new`,
  `lr_table_from_data`.
- Mutations: `lr_table_seti`, `lr_table_rawset`, `lr_setindex`,
  `lr_table_append_*`.
- Results and varargs: `lr_ret_array`, `lr_ret_spread`, `lr_call_ext`,
  `lr_va_get`, `lr_result`.
- Error sites: `store ptr @sN, ptr @lr_site`, including sites inside loops, and
  fallible helpers after a site store.
- Retention: `lr_getglobal_c`, `lr_setglobal_c`, `lr_register_module`, and
  emitted global-cache symbols.
- Coroutine shapes: emitted `create`, `resume`, `yield`, and `coroutine` string
  keys used with index and call helpers.
- Allocation inside a loop, per-site and workload-wide totals.

## Normalized evidence

The advisor does not parse raw sanitizer logs. It reads JSON summaries produced
from authoritative harness output. Allowed ground-truth sources are `asan`,
`ubsan`, `lsan`, `valgrind`, and `growth_check`; any other source is rejected in
strict mode. Each source has a status of `clean`, `findings`, or `unavailable`,
and an array of findings with `kind`, `message`, and optional `site`.

```json
{
  "schema": "luacomp.memory-advisor.evidence/v1",
  "workload": "program",
  "generated_at": "2026-11-29T12:00:00Z",
  "ir_digest": "sha256:<hex>",
  "compiler_digest": "<optional hex>",
  "runtime_digest": "<optional hex>",
  "source_digest": "<optional hex>",
  "run": { "status": "completed", "exit_code": 0, "truncated": false },
  "summary": {
    "asan": {
      "status": "clean",
      "findings": []
    },
    "growth_check": {
      "status": "findings",
      "findings": [
        {
          "site": null,
          "kind": "retained-growth-failure",
          "message": "fixture growth failure"
        }
      ]
    }
  }
}
```

Hex digests may use a `sha256:` prefix or be plain hex. Digests are compared to
the IR bytes and to any compiler, runtime, or source digests supplied with
`--compiler-digest`, `--runtime-digest`, and `--source-digest`. `--now` supplies
a reproducible reference time for age checks.

## Ranking artifact

The first artifact is `fixed-weights-v1`. It is **not learned**: weights are
hand-set, there is no training step, and calibration is null. A fixed ranker was
chosen because there are not yet trustworthy workload-level labels from the
deterministic leak harnesses. Logistic regression with external dependencies or
a learned artifact is deliberately deferred.

The score is `1 - exp(-sum(weight * min(count, cap)))`, rounded to six places.
Bands are `high`, `medium`, and `low`. Reasons name the contributing features
with their observed counts. The artifact carries its schema, id, kind, learned
flag, weights, caps, range limits, bands, reason text, check text, and digests.
`validate-model` checks the schema, digest, range policy, and ground-truth
policy.

Ground truth enters scoring only through normalized deterministic findings.
A workload-level finding applies to every site in that workload; a site-level
finding applies only to the matching emitted site symbol. Findings force the
`needs deterministic follow-up` disposition. Every other site is `ranked for
review`. Those are the only dispositions in the report.

## Report schema

The JSON report is UTF-8 with top-level fields:

- `version` and `schema`: `1.0` and `luacomp.memory-advisor.report/v1`.
- `mode` and `status`: selected mode and `report_written`,
  `strict_checks_completed`, or `strict_checks_failed`.
- `model`: id, kind, learned flag, model digest, calibration, training policy,
  and description.
- `digests`: feature, compiler, runtime, source, and per-workload IR digests.
  Unavailable compiler/runtime/source digests are null.
- `inputs`: IR files with workloads and digests, plus evidence paths.
- `evidence`: record count, finding count, findings, and per-record source
  status.
- `feature_names`: the exact features used by the artifact.
- `sites`: rank, id, workload, source, function, site symbol and line, score,
  band, disposition, features, reasons, deterministic finding count, next
  deterministic check, and check reason. Sites are sorted by score descending
  and then id.
- `follow_ups`: grouped next deterministic checks with site counts and example
  site ids.
- `checks`: strict check results. In `rank` this contains only the language
  guard.
- `warnings`: evidence and run problems that do not gate `rank`.
- `note`: review and follow-up language only.

A language guard scans every report string. It fails if the report contains a
safety, approval, or guarantee claim, and a failed guard makes strict mode fail
closed.

## Strict checks

- `evidence_present`: every workload has at least one evidence record.
- `evidence_joined`: no evidence record names an unknown workload.
- `evidence_schema`: schema, timestamps, digests, run fields, sources, and
  finding objects are well formed.
- `evidence_fresh`: evidence has a valid timestamp, is within the allowed age,
  is not in the future, is not older than the IR file, and matches the IR
  digest.
- `digests_consistent`: supplied compiler, runtime, and source digests match.
- `run_normal`: recorded runs completed with exit code 0 and were not
  truncated.
- `features_in_range`: every feature is a non-negative integer within artifact
  limits.
- `deterministic_findings_absent`: no normalized deterministic findings.
- `report_language`: only review and follow-up language appears.

The authoritative tools remain `tests/asan.ps1`, Linux LSan and Valgrind via
`tests/leak.sh`, `tests/leak.ps1`, and the existing runtime guards. This advisor
does not replace them.

## Validation and limitations

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\tests\memory-advisor.ps1
```

The fixture suite covers default-off behavior, rank schema, seeded leak ranking
above clean ranking, strict evidence failures, deterministic findings at high
and low scores, out-of-range features, and forbidden report language.

Not attempted here: training inside `luacomp build` or `emit-ir`, LLVM opt
passes, runtime instrumentation, guard removal, ABI or layout changes, deep
models, raw-log models, and IR changes. Default builds and default emitted IR
are unchanged because this tool is separate from the compiler and defaults to
`off`.
