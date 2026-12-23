"""Unit tests for the LuaComp Intelligence starter package."""

from __future__ import annotations

import json
import sys
import tempfile
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent.parent))

from fixtures.make_synthetic_fixture import generate_fixture  # noqa: E402
from intelligence import DATASET_SCHEMA, FEATURES_SCHEMA, TELEMETRY_SCHEMA  # noqa: E402
from intelligence.evaluate import (  # noqa: E402
    run_experiment,
    should_skip_entry,
    split_by_workload,
)
from intelligence.schema import (  # noqa: E402
    SchemaError,
    assert_no_telemetry_leak,
    validate_dataset_record,
    validate_features_record,
    validate_model_artifact,
)


class IntelligenceStarterTests(unittest.TestCase):
    def test_heuristic_matches_backend_profile_ml(self) -> None:
        # falls >= 100 && falls * 20 > total * 19
        self.assertFalse(should_skip_entry(hits=0, falls=99))
        self.assertTrue(should_skip_entry(hits=5, falls=100))
        self.assertFalse(should_skip_entry(hits=6, falls=100))  # 100*20=2000 <= 106*19=2014

    def test_telemetry_boundary_rejects_source_digest(self) -> None:
        valid_event = {"schema_version": TELEMETRY_SCHEMA, "fast_path_hits": 100}
        assert_no_telemetry_leak(valid_event)

        leaked = {
            "schema_version": TELEMETRY_SCHEMA,
            "source_digest": "sha256:" + "0" * 64,
        }
        with self.assertRaises(SchemaError):
            assert_no_telemetry_leak(leaked)

    def test_features_schema_allows_local_source_digest(self) -> None:
        row = {
            "schema": FEATURES_SCHEMA,
            "workload_id": "proj_a",
            "source_digest": "sha256:" + "a" * 64,
            "compiler_revision": "fe54ba6",
            "dialect": "5.4",
            "configuration": {"optimization": "O2"},
            "environment": {"os": "linux"},
            "features": {"loop_depth": 2, "fall_ratio": 0.25},
        }
        self.assertEqual(validate_features_record(row)["workload_id"], "proj_a")

    def test_dataset_rejects_failed_run_for_training(self) -> None:
        row = {
            "schema": DATASET_SCHEMA,
            "experiment_id": "fast-path-profitability-v1",
            "workload_id": "proj_a",
            "source_digest": "sha256:" + "b" * 64,
            "compiler_revision": "fe54ba6",
            "dialect": "5.4",
            "configuration": {"optimization": "O2"},
            "environment": {"os": "linux"},
            "observation_ref": "proj_a:site_00",
            "decision": {"candidate": "guarded-table-read", "selected": True},
            "outcome": {"correct": False, "runtime_ns_median": None},
        }
        validate_dataset_record(row, require_completed=False)
        with self.assertRaises(SchemaError):
            validate_dataset_record(row, require_completed=True)

    def test_whole_workload_split_has_zero_overlap(self) -> None:
        wids = ["w1", "w1", "w2", "w2", "w3", "w3", "w4", "w4"]
        train_mask, test_mask = split_by_workload(wids, test_fraction=0.25)
        train_set = {w for w, flag in zip(wids, train_mask) if flag}
        test_set = {w for w, flag in zip(wids, test_mask) if flag}
        self.assertEqual(train_set & test_set, set())

    def test_end_to_end_experiment_and_artifact_digest(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            tmp_path = Path(tmp)
            generate_fixture(tmp_path, num_workloads=16, sites_per_workload=8, seed=7)
            artifact_path = tmp_path / "model.json"
            summary = run_experiment(tmp_path, artifact_out=artifact_path)
            self.assertEqual(len(summary["results"]), 3)
            artifact = json.loads(artifact_path.read_text(encoding="utf-8"))
            validate_model_artifact(artifact)
            artifact["parameters"]["base_score"] = 999.0
            with self.assertRaises(SchemaError):
                validate_model_artifact(artifact)


if __name__ == "__main__":
    unittest.main()
