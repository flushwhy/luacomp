# Layout Packing Ridge Harness

Self-contained synthetic harness for ranking Lua table/record layouts with a standardized `ridge_linear` model.
No GPU, no OCaml compiler dependency. Pure Python + NumPy.

## Layouts (6)

- `dynamic_table`
- `aos_alignment_packed`
- `aos_hot_first_packed`
- `aos_split_cold_hot`
- `soa_columnar`
- `soa_compact_packed`

## What it simulates

- 64-byte cache-line crossing pressure
- L1/L2/L3 working-set boundary cliffs
- alignment/padding waste
- hot/cold field co-access (field-clustering effect)
- guard/deopt penalties for packed/guarded layouts
- warm-up-trimmed latency distributions (p50/p95/p99/mean)
- whole-workload synthetic families (`point_lookup`, `scan_hot`, `scan_mixed`, `update_hot`, `cold_report`, `churn`)

## Metrics / safety

Reports only ranking/risk metrics:
- top-1 accuracy vs oracle
- mean regret vs oracle
- p95 / worst-case regret
- mean / p95 slowdown
- comparison against deterministic heuristic baseline

Output is ranking/risk information only. Export includes a risk band (`low`/`medium`/`high`).

## Smoke test (<30s)

From `tools/memory-advisor/layout_packing`:

```powershell
python -m unittest discover -s tests -p "test_*.py"
python -m layout_packing.train_ridge --smoke --output-dir out_smoke
```

## Long sweep (resumable)

```powershell
python -m layout_packing.train_ridge --seeds 7,17,29,43,71 --workloads 12 --time-budget-minutes 120 --resume --output-dir out_long
```

Or use launchers:

- Windows: `run_long.bat`
- macOS/Linux: `./run_long.sh`

Checkpoints are appended to `<output-dir>/checkpoints.jsonl`; rerun with `--resume` to continue safely.

## Outputs

- `best_report.json` - best CV config + heuristic comparison
- `best_model.json` - `luacomp.advisor_model/v1` artifact (weights/bias/scaler/feature names/legal labels/min_confidence/metrics/sha256)
- `heuristic_report.json`
- `best_so_far.json` (periodic)
- `checkpoints.jsonl`

Artifact SHA-256 is canonical over the payload excluding `sha256` and never including `source_digest`.
