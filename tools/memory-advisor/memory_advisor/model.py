"""Load and validate the versioned, fixed-weight ranking artifact."""

from __future__ import annotations

import hashlib
import json
from pathlib import Path
from typing import Any, Dict, Optional

from . import FORBIDDEN_LANGUAGE, MODEL_SCHEMA


class ModelError(ValueError):
    """The artifact cannot be used for offline ranking."""


def _read_artifact(path: str | Path) -> Dict[str, Any]:
    artifact_path = Path(path)
    if not artifact_path.is_file():
        raise ModelError(f"model artifact not found: {artifact_path}")
    try:
        with artifact_path.open("r", encoding="utf-8-sig") as handle:
            artifact = json.load(handle)
    except (OSError, ValueError) as error:
        raise ModelError(f"malformed model artifact: {error}") from error
    if not isinstance(artifact, dict):
        raise ModelError("model artifact must be a JSON object")
    return artifact


def compute_model_digest(artifact: Dict[str, Any]) -> str:
    """Hash the meaningful artifact fields, excluding any stored digest."""
    digest_input = {name: value for name, value in artifact.items() if name != "digest"}
    encoded = json.dumps(digest_input, sort_keys=True, separators=(",", ":"))
    return hashlib.sha256(encoded.encode("utf-8")).hexdigest()


def compute_feature_digest(artifact: Dict[str, Any]) -> str:
    """Hash the feature schema, weights, caps, and range limits."""
    feature_input = {
        "feature_names": sorted(artifact["weights"]),
        "weights": artifact["weights"],
        "caps": artifact["caps"],
        "limits": artifact["limits"],
    }
    encoded = json.dumps(feature_input, sort_keys=True, separators=(",", ":"))
    return hashlib.sha256(encoded.encode("utf-8")).hexdigest()


def normalize_model_digest(value: Any) -> Optional[str]:
    """Return a comparable lowercase digest or None for non-strings."""
    if isinstance(value, str):
        return value.strip().lower()
    return None


def load_model(path: str | Path) -> Dict[str, Any]:
    artifact = _read_artifact(path)
    if artifact.get("schema") != MODEL_SCHEMA:
        raise ModelError(f"unsupported model schema: {artifact.get('schema')!r}")
    if artifact.get("learned") is not False:
        raise ModelError("only an explicitly non-learned fixed-weight artifact is supported")
    if artifact.get("kind") != "fixed-weight":
        raise ModelError("model kind must be fixed-weight for this first artifact")

    required_fields = ("id", "weights", "caps", "limits", "bands", "strict", "reason_text")
    for field_name in required_fields:
        if field_name not in artifact:
            raise ModelError(f"model artifact is missing {field_name}")

    weights = artifact["weights"]
    for name in ("caps", "limits"):
        if not isinstance(artifact[name], dict):
            raise ModelError(f"model {name} must be an object")
    if not isinstance(weights, dict) or not weights:
        raise ModelError("model weights must be a non-empty object")
    for feature_name, weight in weights.items():
        if not isinstance(weight, (int, float)) or weight < 0:
            raise ModelError(f"weight for {feature_name} must be a non-negative number")
        if feature_name not in artifact["limits"]:
            raise ModelError(f"feature {feature_name} has no range limit")

    policy = artifact.get("training_policy", {})
    if policy.get("split_by") != "whole-workload":
        raise ModelError("training policy must split by whole workload")
    allowed_truth = set(policy.get("allowed_ground_truth", []))
    expected_truth = {"asan", "ubsan", "lsan", "valgrind", "growth_check"}
    if allowed_truth != expected_truth:
        raise ModelError("training policy lists unexpected ground-truth sources")

    combined_text = json.dumps(artifact.get("reason_text", {})) + json.dumps(
        artifact.get("check_text", {})
    )
    lowered = combined_text.lower()
    if any(word in lowered for word in FORBIDDEN_LANGUAGE):
        raise ModelError("model artifact contains forbidden report language")

    if artifact.get("digest") is not None:
        stored_digest = normalize_model_digest(artifact["digest"])
        if stored_digest != compute_model_digest(artifact):
            raise ModelError("model artifact digest does not match its contents")

    artifact["digest"] = compute_model_digest(artifact)
    artifact["feature_digest"] = compute_feature_digest(artifact)
    return artifact
