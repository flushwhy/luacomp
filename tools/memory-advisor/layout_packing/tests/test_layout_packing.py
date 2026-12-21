"""Unit tests for layout packing harness."""
from __future__ import annotations

import json
import tempfile
import unittest
from pathlib import Path

import numpy as np

from layout_packing.env import LAYOUTS, build_dataset, make_workloads
from layout_packing.export_artifact import build_artifact, canonical_sha256, verify_artifact
from layout_packing.train_ridge import (
    _config_key,
    evaluate_predictions,
    feature_names_for,
    run_cv,
    vectorize,
    whole_workload_kfold,
)


class LayoutPackingTests(unittest.TestCase):
    def test_deterministic_dataset(self) -> None:
        specs_a = make_workloads(n_per_family=3, seed=7)
        specs_b = make_workloads(n_per_family=3, seed=7)
        rows_a, sum_a = build_dataset(specs_a, n_samples=32)
        rows_b, sum_b = build_dataset(specs_b, n_samples=32)
        self.assertEqual([r["workload_id"] for r in rows_a], [r["workload_id"] for r in rows_b])
        self.assertTrue(np.allclose(
            [float(r["target_mean_ns"]) for r in rows_a],
            [float(r["target_mean_ns"]) for r in rows_b],
        ))
        self.assertEqual(sum_a[0]["oracle_layout"], sum_b[0]["oracle_layout"])

    def test_whole_workload_cv_no_leakage(self) -> None:
        specs = make_workloads(n_per_family=2, seed=11)
        rows, _ = build_dataset(specs, n_samples=16)
        workload_ids = sorted({str(r["workload_id"]) for r in rows})
        folds = whole_workload_kfold(workload_ids, k=3, seed=5)
        for train, test in folds:
            self.assertFalse(train & test)
            self.assertEqual(train | test, set(workload_ids))
            # row-level check: no workload id appears on both sides
            train_rows = {str(r["workload_id"]) for r in rows if str(r["workload_id"]) in train}
            test_rows = {str(r["workload_id"]) for r in rows if str(r["workload_id"]) in test}
            self.assertFalse(train_rows & test_rows)

    def test_resume_checkpoint_recovery(self) -> None:
        # simulate two-phase run by reading/writing checkpoint JSONL
        with tempfile.TemporaryDirectory() as td:
            ckpt = Path(td) / "checkpoints.jsonl"
            cfg1 = {"alpha": 1.0, "subset": "compact", "interactions": False, "weighting": "uniform", "k": 3, "seed": 7}
            cfg2 = {"alpha": 10.0, "subset": "compact", "interactions": False, "weighting": "uniform", "k": 3, "seed": 7}
            rec = {"type": "result", "config": cfg1, "metrics": {"top1_accuracy": 0.5, "mean_regret_ns": 1.0, "p95_regret_ns": 2.0, "worst_regret_ns": 3.0, "mean_slowdown": 1.01, "p95_slowdown": 1.02, "workloads": 12}}
            ckpt.write_text(json.dumps(rec, sort_keys=True) + "\n", encoding="utf-8")
            # "resume": load keys
            done = set()
            for line in ckpt.read_text(encoding="utf-8").splitlines():
                obj = json.loads(line)
                done.add(_config_key(obj["config"]))
            self.assertIn(_config_key(cfg1), done)
            self.assertNotIn(_config_key(cfg2), done)
            # append second record
            rec2 = {"type": "result", "config": cfg2, "metrics": rec["metrics"]}
            with ckpt.open("a", encoding="utf-8") as f:
                f.write(json.dumps(rec2, sort_keys=True) + "\n")
            lines = [json.loads(l) for l in ckpt.read_text(encoding="utf-8").splitlines() if l.strip()]
            self.assertEqual(len(lines), 2)
            self.assertEqual(lines[0]["config"]["alpha"], 1.0)
            self.assertEqual(lines[1]["config"]["alpha"], 10.0)

    def test_export_sha256_round_trip(self) -> None:
        payload = build_artifact(
            weights=[0.1, -0.2, 0.3],
            bias=1.5,
            feature_names=["a", "b", "c"],
            feature_mean=[0.0, 1.0, 2.0],
            feature_std=[1.0, 1.0, 1.0],
            legal_layout_labels=LAYOUTS,
            min_confidence=0.7,
            model_name="test",
            metrics={"mean_slowdown": 1.01, "p95_slowdown": 1.05, "p95_regret_ns": 1.0},
        )
        self.assertTrue(verify_artifact(payload))
        tampered = dict(payload)
        tampered["bias"] = 9.9
        self.assertFalse(verify_artifact(tampered))
        # canonical hash excludes sha256 and source_digest
        with_extra = dict(payload)
        with_extra["source_digest"] = "should-not-affect"
        with_extra["sha256"] = "wrong"
        self.assertEqual(canonical_sha256(with_extra), canonical_sha256(payload))

    def test_cv_runs_and_scores(self) -> None:
        specs = make_workloads(n_per_family=2, seed=3)
        rows, _ = build_dataset(specs, n_samples=16)
        names = feature_names_for("compact", interactions=False)
        metrics = run_cv(rows, names, alpha=1.0, k=3, seed=7, weighting="uniform")
        self.assertIn("top1_accuracy", metrics)
        self.assertGreaterEqual(metrics["top1_accuracy"], 0.0)
        self.assertLessEqual(metrics["top1_accuracy"], 1.0)
        self.assertGreaterEqual(metrics["mean_regret_ns"], 0.0)


if __name__ == "__main__":
    unittest.main()
