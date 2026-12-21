"""Cross-check the offline exporter contract without third-party packages."""
import importlib.util
import json
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
SPEC = importlib.util.spec_from_file_location("export_artifact", ROOT / "tools/advisors/export_artifact.py")
EXPORT = importlib.util.module_from_spec(SPEC)
assert SPEC and SPEC.loader
SPEC.loader.exec_module(EXPORT)


class ExportArtifactTests(unittest.TestCase):
    def test_ridge_linear_round_trips_with_canonical_digest(self):
        source = {
            "model_type": "ridge_linear", "task": "layout_packing",
            "feature_names": ["width", "height"], "weights": [0.72, 0.31],
            "bias": -0.25, "labels": ["small", "large"], "min_confidence": 0.55,
            "source_digest": "must-not-leak",
        }
        artifact = EXPORT.export(source)
        self.assertEqual(artifact["schema"], "luacomp.advisor_model/v1")
        self.assertEqual(artifact["model_type"], "linear")
        self.assertNotIn("source_digest", artifact)
        payload = {key: value for key, value in artifact.items() if key != "sha256"}
        self.assertEqual(artifact["sha256"], EXPORT.digest_payload(payload))
        self.assertEqual(json.loads(json.dumps(artifact)), artifact)

    def test_rejects_mismatched_weight_count(self):
        source = {
            "model_type": "ridge_linear", "task": "layout_packing",
            "feature_names": ["width", "height"], "weights": [0.5],
            "bias": 0.0,
        }
        with self.assertRaises(ValueError):
            EXPORT.export(source)


if __name__ == "__main__":
    unittest.main()
