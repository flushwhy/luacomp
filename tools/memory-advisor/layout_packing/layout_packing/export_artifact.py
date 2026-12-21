"""Export winning ridge model to luacomp.advisor_model/v1 JSON."""

from __future__ import annotations

import hashlib
import json
from pathlib import Path
from typing import Any, Dict, Sequence

from . import ARTIFACT_SCHEMA
from .env import LAYOUTS


def canonical_payload(payload: Dict[str, Any]) -> Dict[str, Any]:
    """Return payload without sha256 and without source_digest."""
    out = dict(payload)
    out.pop("sha256", None)
    out.pop("source_digest", None)
    return out


def canonical_sha256(payload: Dict[str, Any]) -> str:
    canon = canonical_payload(payload)
    encoded = json.dumps(canon, sort_keys=True, separators=(",", ":"), ensure_ascii=True).encode("utf-8")
    return hashlib.sha256(encoded).hexdigest()


def risk_band(mean_slowdown: float, p95_slowdown: float, p95_regret_ns: float) -> str:
    # Never "safe"/"approved" - only risk bands.
    if mean_slowdown <= 1.02 and p95_slowdown <= 1.08 and p95_regret_ns <= 5.0:
        return "low"
    if mean_slowdown <= 1.10 and p95_slowdown <= 1.25 and p95_regret_ns <= 20.0:
        return "medium"
    return "high"


def build_artifact(
    *,
    weights: Sequence[float],
    bias: float,
    feature_names: Sequence[str],
    feature_mean: Sequence[float],
    feature_std: Sequence[float],
    legal_layout_labels: Sequence[str] = LAYOUTS,
    min_confidence: float,
    model_name: str,
    metrics: Dict[str, Any],
) -> Dict[str, Any]:
    payload: Dict[str, Any] = {
        "schema": ARTIFACT_SCHEMA,
        "model_name": model_name,
        "model_type": "ridge_linear",
        "feature_names": list(feature_names),
        "weights": [float(x) for x in weights],
        "bias": float(bias),
        "scaler": {
            "mean": [float(x) for x in feature_mean],
            "std": [float(x) for x in feature_std],
        },
        "legal_layout_labels": list(legal_layout_labels),
        "min_confidence": float(min_confidence),
        "metrics": metrics,
        "risk_band": risk_band(
            float(metrics.get("mean_slowdown", 9.9)),
            float(metrics.get("p95_slowdown", 9.9)),
            float(metrics.get("p95_regret_ns", 999.0)),
        ),
    }
    # canonical SHA-256 digest over payload (excluding sha256 and never including source_digest)
    payload["sha256"] = canonical_sha256(payload)
    return payload


def verify_artifact(payload: Dict[str, Any]) -> bool:
    expected = payload.get("sha256")
    if not isinstance(expected, str):
        return False
    return canonical_sha256(payload) == expected


def save_json(path: Path, payload: Dict[str, Any]) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(json.dumps(payload, indent=2, sort_keys=True) + "\n", encoding="utf-8")


def load_json(path: Path) -> Dict[str, Any]:
    return json.loads(path.read_text(encoding="utf-8"))


def main(argv: Sequence[str] | None = None) -> int:
    import argparse

    parser = argparse.ArgumentParser(description="Verify/export layout packing artifact")
    parser.add_argument("--verify", help="artifact JSON to verify")
    args = parser.parse_args(argv)
    if args.verify:
        payload = load_json(Path(args.verify))
        ok = verify_artifact(payload)
        print(json.dumps({"ok": ok, "sha256": payload.get("sha256")}, sort_keys=True))
        return 0 if ok else 1
    parser.print_help()
    return 2


if __name__ == "__main__":
    raise SystemExit(main())
