# LuaComp Intelligence: research infrastructure

This document describes the data, model, and experiment boundaries for the compiler-intelligence work in [the roadmap](LUACOMP-INTELLIGENCE-ROADMAP.md).

The first version should be deliberately boring. We need trustworthy observations and repeatable experiments before we need large models or complicated training systems.

## Design rules

- Training and dataset processing happen outside normal compilation.
- Normal builds do not require Python, a GPU, a network connection, or model downloads.
- Every feature set, dataset, experiment, and model artifact has a version.
- Training data is split by whole workload or project, not random functions.
- Model output is a suggestion or a choice from a bounded set, never an unchecked compiler transformation.
- Missing, invalid, unsupported, or uncertain models fall back to deterministic compiler behaviour.
- A model is useful only if it improves on simple baselines and its inference cost is justified.

## System boundaries

There are four main parts.

### Compiler observation

The compiler exposes structured observations at stable points in the pipeline. The first sources are:

- Lua AST and source metadata.
- Existing type inference results.
- Emitted LLVM IR and basic IR statistics.
- Optimization decisions and fast-path guards.
- Runtime profile counters.

The observation interface should not require the compiler to know which ML framework is used for training.

### Research and training

This side can use Python and whichever libraries are appropriate for a particular experiment. Initial candidates include scikit-learn and PyTorch, with tree-based models as a strong baseline.

Training code must not be imported by the compiler or run as part of `luacomp build`.

### Model artifact and inference

Training exports a versioned artifact. A validator checks it before it can be used. The compiler loads it through a narrow interface and asks for bounded predictions or rankings.

Choose the inference implementation based on actual size, startup, latency, portability, and maintenance measurements. ONNX can be evaluated as an interchange format, but it should not be a requirement until it proves to be the right fit.

### Evaluation and feedback

The evaluation harness compares predictions and compiler outcomes with the established baselines. Runtime measurements and correctness results are recorded as experiment data. They are not silently fed back into production decisions.

## Feature schema

Feature schemas should describe what was observed, not encode assumptions about a particular model.

A feature record should include:

| Field | Meaning |
| --- | --- |
| `schema` | Stable schema identifier, for example `luacomp.features/v1` |
| `workload_id` | Stable workload or project identity |
| `source_digest` | Digest of the source input |
| `compiler_revision` | Compiler revision that produced the observation |
| `dialect` | Lua dialect used for the build |
| `configuration` | Relevant compiler flags and optimization settings |
| `features` | Named, typed feature values |
| `profile_ref` | Optional reference to a matching runtime profile |
| `environment` | Platform, CPU, LLVM/clang, and relevant toolchain details |

Feature names should be explicit and stable. Avoid relying on positional arrays without a schema that defines every position.

### Initial static features

Start with features that are cheap to collect and easy to validate:

- AST node counts and nesting depth.
- Function count, function size, and call shape.
- Local numeric inference counts.
- Table, closure, vararg, and metatable operation counts.
- LLVM instruction counts by broad category.
- Basic block and branch counts.
- Loop counts and approximate loop depth.
- Counts of runtime helper calls.
- Number and kind of candidate fast paths.

These are observations, not proofs. For example, a count of table operations does not prove that a table has a particular runtime shape.

### Initial dynamic features

When a matching profile is available, collect:

- Function and loop execution counts.
- Fast-path hit and fallback counts.
- Branch frequencies where available.
- Type distributions at profiled operations.
- Allocation and GC counters where available.
- Workload duration and profile completeness.

A profile must identify the compiler and source it belongs to. Stale or mismatched profiles should be rejected or ignored with a clear reason.

## Dataset records

Keep separate records for observations, decisions, and measured outcomes. They have different lifecycles and should not be forced into one giant JSON object.

A dataset example:

```json
{
  "schema": "luacomp.dataset/v1",
  "experiment_id": "fast-path-cost-0001",
  "workload_id": "numeric-table-loop",
  "source_digest": "sha256:...",
  "compiler_revision": "...",
  "dialect": "5.4",
  "configuration": {
    "optimization": "O2",
    "inference": true
  },
  "environment": {
    "os": "windows",
    "architecture": "x86_64",
    "compiler": "clang",
    "compiler_version": "..."
  },
  "observation_ref": "observations/...",
  "decision": {
    "candidate": "guarded-table-read",
    "policy": "current-heuristic",
    "selected": true
  },
  "outcome": {
    "correct": true,
    "runtime_ns_median": 0,
    "runtime_ns_variance": 0,
    "binary_bytes": 0,
    "compile_time_ns": 0
  }
}
```

The zero values above are placeholders for schema illustration, not benchmark results. Missing measurements should be represented as missing or null, not as zero.

A single workload can have multiple candidate decisions and outcomes. Preserve the link between the candidate, the compiler configuration, and the measured result.

## Dataset quality

Before training, validate:

- Schema version and required fields.
- Source and compiler identity.
- Numeric ranges and finite values.
- Profile/source/compiler digest agreement.
- Correctness status and completed benchmark runs.
- Hardware and toolchain metadata.
- Duplicate and conflicting records.
- Missing values and feature availability.

Do not train on failed or truncated benchmark runs as if they were valid performance labels. Keep them as diagnostic records if they are useful.

Split by whole program or project. If several functions come from one project, they must stay in the same split. This reduces leakage from duplicated code and shared project structure.

Keep a final test set untouched during model selection. Do not repeatedly tune against it.

## Experiment runner

An experiment should be described by a versioned configuration containing:

- Workload set and dataset revision.
- Compiler revision and build configuration.
- Candidate policies or model versions.
- Warm-up and repetition settings.
- Measurement and correctness commands.
- Environment metadata.
- Evaluation metrics and acceptance thresholds.

The runner should make it easy to compare:

1. No optional optimization.
2. The current hand-written heuristic.
3. A simple hand-tuned policy.
4. The learned advisory or selection policy.

The same source, compiler configuration, and environment should be used for each comparison wherever possible.

Store raw measurements as well as summaries. Summaries are useful for reports; raw measurements let us inspect variance and revisit the analysis.

## Model artifact contract

A model artifact needs enough metadata to reject the wrong model before inference.

The first contract should include:

| Field | Purpose |
| --- | --- |
| `schema` | Artifact format version |
| `model_id` | Stable identifier |
| `model_kind` | Model family and task |
| `feature_schema` | Exact input schema and version |
| `input_features` | Names, types, and expected ranges |
| `output_schema` | Prediction or ranking format |
| `training_data` | Dataset revision or digest |
| `training_config` | Reproducible training configuration |
| `evaluation` | Held-out evaluation summary |
| `model_digest` | Integrity digest of model payload |
| `runtime_requirements` | Inference format and requirements |

The validator should reject:

- Unknown or unsupported artifact versions.
- Missing required fields.
- Feature names or types that do not match.
- Non-finite parameters or invalid numeric ranges.
- Unexpected output shapes or labels.
- A payload whose digest does not match its metadata.
- Models that exceed configured size or inference limits.

A model should not become trusted just because it can be loaded.

## Inference interface

Keep the interface small. The compiler should pass a validated feature record and receive a typed result.

Conceptually:

```text
load_model(artifact) -> validated_model | error

predict(validated_model, features) ->
    prediction | unsupported_features | inference_error
```

For optimization selection, the result should be one of a fixed set of allowed choices, plus confidence or uncertainty and a reason code. The compiler validates the choice again before using it.

The interface should support:

- Model and feature-schema version checks.
- Bounded input size and inference time.
- Explicit error results.
- No network access.
- No arbitrary code execution from an artifact.
- Deterministic fallback behaviour.
- Optional diagnostic output without changing normal build output.

The first integration should be advisory-only. It can report what it would choose and why, while the existing compiler remains in control.

## Evaluation

Evaluate prediction quality and compiler value separately.

Prediction metrics depend on the task. For a cost model, use error metrics and calibration checks. For ranking, use ranking metrics and top-choice accuracy. For uncertainty, check whether low-confidence predictions are actually less reliable.

Compiler value is measured by:

- Runtime improvement or regression.
- Binary size.
- Memory and allocation behaviour.
- Compile-time overhead.
- Inference overhead.
- Correctness.
- Stability across repeated runs and workloads.

Report per-workload results and aggregate results. A model that improves the average but causes severe regressions on important workloads needs more work.

Compare against simple baselines. A more complex model must demonstrate a meaningful advantage over the existing heuristic or a small model.

## Model lifecycle

A model moves through these stages:

1. **Research:** trained and evaluated outside the compiler.
2. **Candidate:** artifact passes schema and integrity validation.
3. **Advisory:** compiler reports predictions without changing decisions.
4. **Experimental selection:** opt-in selection among validated alternatives.
5. **Supported:** documented model and compiler versions, with regression coverage.

Promotion is not automatic. A new model should not silently replace an existing model because its training score is higher.

Keep the model artifact, training configuration, dataset revision, and evaluation report linked together.

## Repository layout as the work grows

Do not reorganize the repository before the boundaries are needed. A possible destination is:

```text
compiler/
  frontend/
  analysis/
  optimizer/
  backend/
  intelligence/

intelligence/
  features/
  artifacts/
  inference/
  policies/

research/
  datasets/
  training/
  experiments/
  evaluation/
  environments/
  models/

tests/
  correctness/
  intelligence/
  optimization/
  regression/
```

This is a direction, not a request to move the current files now. Keep the existing `frontend/`, `backend/`, `runtime/`, and `tools/memory-advisor/` structure until a concrete change benefits from a new boundary.

The memory advisor remains an offline review tool. Its current fixed-weight model is not trained and must not be presented as the first compiler cost model. Its schema validation and deterministic evidence handling may still provide useful patterns.

## CI and platform support

The compiler and any native inference path need coverage on:

- Windows with the MSVC toolchain.
- Linux.
- macOS.

Keep the existing platform matrix. Add focused checks for:

- Feature extraction and schema validation.
- Dataset validation.
- Artifact validation.
- Inference determinism and invalid-input handling.
- Compiler correctness with advisory mode enabled.
- Correctness when a model is missing or rejected.
- Performance regressions for model-driven decisions.

Pull requests should run deterministic tests. Longer benchmark comparisons and research experiments can run on main or on a schedule. CI should not need to train a large model on every pull request.

## First experiment: guarded fast-path profitability

The first model should answer a narrow question:

**Given the available compiler and profile features, is this existing guarded fast path likely to be worthwhile for this workload?**

Use features already available or straightforward to collect:

- Candidate operation and fast-path kind.
- Static operation and function characteristics.
- Inferred local types.
- Relevant IR counts.
- Profile hit and fallback counts.
- Workload execution count.
- Compile-time and runtime measurements.

Compare at least:

- Existing heuristic.
- A simple linear baseline.
- A tree-based model.

Initially, run the model in advisory mode. Evaluate it on workloads that were not used during training. Look at false positives as well as false negatives: an optimization that is selected too often can cause regressions even if its average prediction error looks good.

Only after the result is repeatable should we test controlled selection between existing validated paths.

## Open questions

These should be answered by experiments rather than decided by preference:

- Which native inference format gives the best portability and maintenance cost?
- How much profile data is enough to make a useful prediction?
- Which cost labels are stable across hardware, and which need hardware-specific models?
- Does a richer LLVM IR or internal SSA representation materially improve prediction quality?
- Are graph models better than simpler feature models for our workloads?
- How much compile-time overhead is acceptable for each optimization class?
- When should models be shared across platforms, and when should they be platform-specific?

The point of this infrastructure is to make those questions answerable with evidence.
