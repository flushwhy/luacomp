# LuaComp Starter Implementation Package

Copy-ready drop-in starter bundle matching `flushwhy/luacomp` (`main` @ `fe54ba6`) and draft PR #6 (`727aaa1`):

## Directory Layout

- `backend/telemetry.mli` & `backend/telemetry.ml` — Local-only PR #6 telemetry foundation (3 modes: `Normal`, `Local_research`, `Shared_research`; default `Normal`, zero overhead when off, zero network code). Strict allowlist for `luacomp.telemetry/v1`, explicit rejection of excluded fields (including `source_digest` even hashed), bounded fail-open JSONL queue, atomic `export_jsonl`, `clear_queue`, and versioned consent record helpers.
- `tests/telemetry/dune` & `tests/telemetry/test_telemetry.ml` — Zero-dependency OCaml test suite covering allowlist round-trip, `Normal` mode no-emit, local queue export/clear, consent lifecycle, and negative rejection for every excluded field.
- `tools/intelligence/` — External Python starter for the first ML experiment (guarded fast-path profitability):
  - `intelligence/schema.py` — Validators for `luacomp.features/v1`, `luacomp.dataset/v1` (allows local SHA-256 `source_digest`), telemetry boundary leak check (rejects `source_digest`), and SHA-256-digest-verified model artifacts (`luacomp.intelligence.model/v1`).
  - `fixtures/make_synthetic_fixture.py` — Deterministic synthetic fixture generator grouped by whole `workload_id`.
  - `intelligence/evaluate.py` — Pure-NumPy evaluator comparing `Backend.Profile.should_skip_entry`, L2 Logistic Regression, and Gradient-Boosted Decision Stumps (reports precision, recall, F1, false-skip rate, and net speedup delta vs. the heuristic; exports a validated model artifact JSON).
  - `tests/test_intelligence.py` — `unittest` suite.

## Quick Verification

```bash
# Python ML starter (requires Python 3 + NumPy; scikit-learn optional)
cd tools/intelligence
python3 fixtures/make_synthetic_fixture.py
python3 -m intelligence.evaluate
python3 -m unittest discover -s tests -v

# OCaml telemetry tests (run inside flushwhy/luacomp with dune 3.0+)
dune runtest tests/telemetry
```
