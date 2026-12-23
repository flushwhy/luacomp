"""Generate a deterministic synthetic JSONL fixture for guarded fast-path profitability.

Each workload_id represents a whole Lua program/project. Multiple fast-path
candidate sites belong to the same workload_id so evaluation splits strictly by
whole workload (no row-level leakage).
"""

from __future__ import annotations

import hashlib
import os
import sys
from pathlib import Path
from typing import Any, Dict, List, Tuple

import numpy as np

sys.path.insert(0, str(Path(__file__).resolve().parent.parent))
from intelligence import DATASET_SCHEMA, FEATURES_SCHEMA  # noqa: E402
from intelligence.schema import save_jsonl  # noqa: E402

CANDIDATE_KINDS = (
    "guarded-table-read",
    "field-rmw",
    "sort-comparator",
    "ipairs-loop",
    "len-expr",
)


def _digest_for(workload_id: str) -> str:
    return "sha256:" + hashlib.sha256(workload_id.encode("utf-8")).hexdigest()


def generate_fixture(
    out_dir: Path,
    num_workloads: int = 24,
    sites_per_workload: int = 12,
    seed: int = 42,
) -> Tuple[List[Dict[str, Any]], List[Dict[str, Any]]]:
    rng = np.random.default_rng(seed)
    features_rows: List[Dict[str, Any]] = []
    dataset_rows: List[Dict[str, Any]] = []

    for w_idx in range(num_workloads):
        workload_id = f"synth_workload_{w_idx:03d}"
        source_digest = _digest_for(workload_id)
        dialect = "5.4" if w_idx % 3 != 0 else "5.1"
        # Workload-level propensity creates realistic project clustering.
        is_dynamic_heavy = (w_idx % 4 == 0)

        for s_idx in range(sites_per_workload):
            obs_id = f"{workload_id}:site_{s_idx:02d}"
            candidate = CANDIDATE_KINDS[(w_idx + s_idx) % len(CANDIDATE_KINDS)]

            loop_depth = int(rng.integers(0, 4))
            local_num_count = int(rng.integers(0, 12))
            table_ops = int(rng.integers(1, 30))
            metatable_ops = int(rng.integers(0, 6 if is_dynamic_heavy else 3))
            ir_branch_count = int(rng.integers(2, 24))
            total_execs = int(rng.integers(50, 5000))

            if is_dynamic_heavy:
                fall_rate = float(np.clip(rng.normal(0.84, 0.14), 0.0, 1.0))
            else:
                fall_rate = float(np.clip(rng.normal(0.22, 0.25), 0.0, 1.0))

            falls = int(round(total_execs * fall_rate))
            hits = total_execs - falls

            # True net speedup (ns) when guarded fast path is KEPT vs SKIPPED.
            # Notice the realistic gray zone around 55%-95% fallbacks where
            # the strict heuristic (falls >= 100 && falls * 20 > total * 19)
            # keeps a fast path even though guard overhead hurts runtime!
            fast_path_gain_per_hit_ns = 14.0 + 3.0 * loop_depth + 0.5 * local_num_count
            guard_penalty_per_fall_ns = 26.0 + 2.5 * metatable_ops + 0.4 * ir_branch_count
            if candidate == "sort-comparator":
                guard_penalty_per_fall_ns += 6.0
            noise_ns = float(rng.normal(0.0, 1800.0))

            net_gain_if_kept_ns = (
                hits * fast_path_gain_per_hit_ns
                - falls * guard_penalty_per_fall_ns
                + noise_ns
            )
            base_runtime_ns = float(max(20_000.0, total_execs * 80.0 + rng.normal(0.0, 5000.0)))
            runtime_kept_ns = max(5_000.0, base_runtime_ns - net_gain_if_kept_ns)
            runtime_skipped_ns = base_runtime_ns

            # Ground-truth label: fast path is profitable iff keeping it reduces runtime.
            is_profitable = bool(runtime_kept_ns < runtime_skipped_ns)
            heuristic_skip = bool(falls >= 100 and falls * 20 > total_execs * 19)

            features_rows.append(
                {
                    "schema": FEATURES_SCHEMA,
                    "workload_id": workload_id,
                    "source_digest": source_digest,
                    "compiler_revision": "fe54ba6",
                    "dialect": dialect,
                    "configuration": {"optimization": "O2", "inference": True},
                    "profile_ref": obs_id,
                    "environment": {
                        "os": "linux",
                        "architecture": "x86_64",
                        "compiler": "clang",
                        "compiler_version": "18",
                    },
                    "features": {
                        "candidate": candidate,
                        "loop_depth": loop_depth,
                        "local_num_count": local_num_count,
                        "table_ops": table_ops,
                        "metatable_ops": metatable_ops,
                        "ir_branch_count": ir_branch_count,
                        "profile_hits": hits,
                        "profile_falls": falls,
                        "profile_total": total_execs,
                        "fall_ratio": round(fall_rate, 6),
                    },
                }
            )

            dataset_rows.append(
                {
                    "schema": DATASET_SCHEMA,
                    "experiment_id": "fast-path-profitability-v1",
                    "workload_id": workload_id,
                    "source_digest": source_digest,
                    "compiler_revision": "fe54ba6",
                    "dialect": dialect,
                    "configuration": {"optimization": "O2", "inference": True},
                    "environment": {
                        "os": "linux",
                        "architecture": "x86_64",
                        "compiler": "clang",
                        "compiler_version": "18",
                    },
                    "observation_ref": obs_id,
                    "decision": {
                        "candidate": candidate,
                        "policy": "current-heuristic",
                        "selected": not heuristic_skip,
                    },
                    "outcome": {
                        "correct": True,
                        "runtime_ns_median": round(runtime_kept_ns, 2),
                        "runtime_ns_variance": round(abs(noise_ns) + 120.0, 2),
                        "binary_bytes": 40960 + 64 * ir_branch_count,
                        "compile_time_ns": 120_000_000 + 200_000 * table_ops,
                    },
                    "paired_baseline": {
                        "runtime_ns_skipped": round(runtime_skipped_ns, 2),
                        "profitable_to_keep": is_profitable,
                    },
                }
            )

    os.makedirs(out_dir, exist_ok=True)
    save_jsonl(str(out_dir / "features.jsonl"), features_rows)
    save_jsonl(str(out_dir / "dataset.jsonl"), dataset_rows)
    return features_rows, dataset_rows


if __name__ == "__main__":
    target_dir = Path(__file__).resolve().parent
    f_rows, d_rows = generate_fixture(target_dir)
    print(f"Wrote {len(f_rows)} feature rows and {len(d_rows)} dataset rows to {target_dir}")
