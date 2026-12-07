# Phase 0: baseline and optimization audit

Status: audit in progress  
Roadmap items: LC-ML-001 and LC-ML-002  
Base revision: `4511cec8b97bfdcec297d2c7ecd3da6ff20c47ea`

This is an implementation audit, not a performance report. No benchmark numbers are claimed here. The goal is to establish what LuaComp already measures, which optimization choices exist, and what must be fixed before collecting training labels.

## 1. Current compiler path

The documented pipeline is:

```text
Lua source
  -> lexer / parser
  -> name resolution
  -> narrow local-number inference
  -> literal-table baking
  -> LLVM IR generation
  -> clang + lld and the C runtime
  -> native executable
```

The backend emits LLVM IR directly. There is no internal SSA representation or general optimization-pass framework yet. Several optimizations are implemented as guarded code-generation paths, with the normal runtime helper retained as the semantic fallback.

Relevant implementation areas:

- `frontend/infer.ml`: narrow local numeric inference.
- `backend/bake.ml`: serialization of fully literal table constructors.
- `backend/gen.ml`: guarded arithmetic, table access, string-field probes, and specialized loop/call paths.
- `backend/emit.ml`: profile event emission and advisor decision plumbing.
- `backend/profile.ml`: profile parsing and fixed-threshold decisions.
- `runtime/value.c`: optional runtime profile counters.
- `compiler/build.ml` and `compiler/main.ml`: profile build configuration, source digest validation, and compiler integration.

## 2. Existing optimization inventory

| Area | Current behaviour | Safety boundary / fallback |
| --- | --- | --- |
| Local numeric inference | Locals proven to remain integer or float use native scalar representations | Escaping, captured, parameter, or uncertain values remain boxed |
| Numeric expressions and loops | Eligible numeric operations and numeric loops lower to LLVM operations | Generic Lua operations remain available when inference cannot prove the shape |
| Guarded arithmetic | Numeric operands are checked before taking the raw arithmetic path | Tag mismatch branches to generic runtime arithmetic |
| Integer table access | Raw integer array access is used for eligible plain tables | Non-table, metatable, or miss cases use runtime helpers |
| String-key table access | Inline probes handle eligible plain-table reads and writes | Metatables and probe misses use `lr_index` / `lr_setindex` |
| Runtime string-key access | Key type and table shape are checked before probing | Non-string keys and misses use the canonical runtime path |
| Literal table baking | Fully static constructors are encoded into compact data | Dynamic constructors keep the normal construction path |
| Static function calls | Non-reassigned, non-capturing local functions can use direct calls; numeric signatures can avoid boxing | Generic closure bodies remain available |
| Comparator side entries | A narrow two-argument comparator shape gets a specialized numeric/table-field entry | Unsupported values and unusual cases use the ordinary Lua comparator |
| Profile-guided probe removal | An opt-in advisor can omit selected optional string probes | Canonical runtime helpers remain in generated code |

This inventory is based on the current architecture notes and code paths. It is not yet a complete per-site audit of every guard condition.

## 3. Existing profile and advisor behaviour

The current profile mechanism is deliberately opt-in:

- `LUACOMP_PROFILE=path` creates a training build with runtime counters.
- The runtime records hit and fallback counts for guarded string-field probes.
- The profile format is `luacomp-profile-v1`, followed by a source digest and rows of `site-id hits falls`.
- `LUACOMP_ADVISOR=auto` reads a matching profile and may remove an inline string probe when it has at least 100 fallbacks and more than 95% of observations are fallbacks.
- `LUACOMP_ADVISOR=conservative` removes the optional string probes.
- Invalid, unsupported, or stale profiles fall back to normal emission.
- Advisor builds do not emit profile counters.

The current thresholds are hand-written heuristics. They are not trained ML and should remain a baseline for the first learned model.

### Audit findings

1. **Profile identity is only a source line number.** The code generator passes the line as the profile key, and the profile reader stores integer IDs. A multi-file program can have multiple candidate sites on the same line number. Those sites can be merged into one counter and one advisor decision. The project-wide source digest detects stale input, but it does not make line numbers unique within that input.
2. **The profile is narrower than the optimization inventory.** The observed counters are emitted by `guarded_string_access`. Integer table probes, numeric arithmetic, loop fast paths, and specialized calls are not represented in this profile.
3. **Dynamic string-key access shares advisor lookup but does not emit its own observations.** `guarded_runtime_string_access` checks the advisor skip set, but the inspected path does not emit the hit/fallback events. A line-key collision can therefore make a decision based on another probe at that line.
4. **Runtime counter updates use a linear search.** Each profile event scans the current rows before updating a counter. This is acceptable as an opt-in diagnostic starting point, but the overhead should be measured before using these profiles as performance labels.
5. **Profile metadata is minimal.** The file records a format version and source digest, but not compiler revision, dialect, build flags, platform, workload identity, or profile completeness. Those belong in the research observation/dataset layer.
6. **The current advisor has useful safety tests.** `tests/advisor.ps1` checks that normal builds have no counters, training builds write profiles, stale/unknown profiles fall back, advisor mode preserves canonical helpers, and output remains correct.

### Required profile work before training

- Give each observation site a stable, collision-resistant identity that includes the source module and source location (and an explicit site kind).
- Decide and document which guarded paths are instrumented in the first experiment. Do not imply that the current profile covers every fast path.
- Ensure every advisor decision is based on observations from the same site kind and identity.
- Measure instrumentation overhead and keep training builds separate from ordinary benchmark runs.
- Extend profile metadata or join it to a versioned observation record containing compiler, workload, dialect, flags, and environment identity.
- Add multi-file collision and dynamic-key regression tests.

A profile format change should be versioned. Do not silently reinterpret v1 line IDs as globally unique IDs.

## 4. Existing benchmark coverage

Current benchmark-related scripts include:

- `tests/bench.sh` and `tests/bench.ps1`: compile the small `tests/bench/*.lua` set and compare execution with stock Lua and LuaJIT when installed. They check output and report median runtime.
- `tests/stability.ps1`: runs repeated comparisons with warm-ups and reports median, tail percentiles, standard deviation, coefficient of variation, and outliers.
- `tests/game-stability.ps1` and `tests/game-bench.ps1`: exercise LÖVE-oriented workloads.

Strengths:

- There are correctness expectations for the microbenchmark programs.
- LuaComp, stock Lua, and LuaJIT comparisons are already supported where available.
- The stability script includes warm-up and distribution-oriented metrics.
- The repository has larger examples and game workloads that can broaden the evaluation set.

Gaps before these scripts can serve as a research dataset:

- The simple benchmark scripts default to only three repetitions and do not perform explicit warm-up.
- The shell and PowerShell scripts are not yet a single cross-platform experiment interface.
- Results are printed for humans rather than emitted as a stable, machine-readable dataset.
- Environment metadata (CPU, OS build, compiler revision, LLVM/clang version, dialect, flags) is not consistently captured with each result.
- The current harness does not consistently preserve raw samples, compilation time, executable size, and profile counters together.
- The microbenchmark set is useful for regression checks but too narrow to represent the full LuaComp workload space.
- Timing a newly launched process includes startup cost. That can be useful for CLI applications, but it should be distinguished from steady-state workload time where the experiment permits it.

## 5. Baseline requirements

The first research baseline should compare the same source and input under explicitly recorded configurations:

1. LuaComp default configuration.
2. LuaComp with optional inference disabled where applicable (`--no-infer`).
3. LuaComp conservative advisor mode.
4. Stock Lua 5.1 or 5.4 matching the source dialect.
5. LuaJIT where the workload and dialect are compatible.

For the first fast-path profitability experiment, also preserve the current profile-driven heuristic as a distinct policy. Do not mix training-build timings with normal executable timings.

Each experiment should retain:

- Workload and input identity, source digest, and dialect.
- Compiler revision, build flags, optimization level, and policy.
- OS, architecture, CPU identity, LLVM/clang version, and relevant runtime versions.
- Correctness result and output digest.
- Raw timing samples, warm-up count, repetition count, and summary statistics.
- Compile time, executable size, and profile counters when collected.
- A clear status for missing or unsupported engines; never encode a skipped measurement as zero.

## 6. First implementation sequence

The safest next steps are:

1. Complete the per-site guard inventory in `backend/gen.ml` and map each optimization to its existing correctness test.
2. Fix profile-site identity and coverage, with a versioned profile schema and multi-module regression tests.
3. Add a machine-readable output mode to the existing benchmark harness rather than creating a competing benchmark framework.
4. Capture environment and compiler metadata alongside raw samples.
5. Add a repeatable benchmark configuration with warm-ups and enough samples to estimate variance.
6. Collect a baseline dataset from existing tests and representative examples.
7. Only then train the first linear and tree-based profitability models.

No learned model should influence emitted code during these steps. The first model should run in advisory mode and be evaluated on held-out workloads.

## 7. CI status at the audit revision

At the merge revision for PR #4:

- Linux build, correctness tests, ASan/Valgrind checks: passed.
- Windows/MSVC build, correctness tests, IR checks, advisor checks, memory-advisor fixtures: passed.
- macOS build and correctness tests: passed.
- Repository workflow/config validation: passed.
- CodeQL analysis: still running when inspected.

This confirms the current cross-platform baseline CI is healthy for the tested revision. It does not establish benchmark performance or validate the profile identity concerns above.

## 8. Exit criteria

Phase 0 is complete when:

- Every existing optimization has a documented decision point, guard, fallback, and correctness test.
- Profile IDs are unique for the scope in which they are consumed, or the format explicitly represents collisions.
- Profile collection coverage and overhead are documented.
- The benchmark suite has a reproducible configuration and machine-readable raw output.
- A baseline run can be repeated on Windows/MSVC, Linux, and macOS with environment metadata.
- No benchmark result is accepted unless correctness checks pass.

The immediate implementation priority is profile identity and benchmark result capture. The compiler remains unchanged in normal builds throughout this phase.
