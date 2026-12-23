"""Schema validators for LuaComp local research records and model artifacts."""

from __future__ import annotations

import hashlib
import json
import math
import re
from typing import Any, Dict, Iterable, List

from . import (
    DATASET_SCHEMA,
    FEATURES_SCHEMA,
    MODEL_SCHEMA,
    TELEMETRY_EXCLUDED_FIELDS,
    TELEMETRY_SCHEMA,
)

SHA256_RE = re.compile(r"^sha256:[0-9a-f]{64}$")
ALLOWED_DIALECTS = frozenset({"5.1", "5.4"})
ALLOWED_FAST_PATH_KINDS = frozenset(
    {
        "guarded-table-read",
        "field-rmw",
        "sort-comparator",
        "ipairs-loop",
        "len-expr",
    }
)


class SchemaError(ValueError):
    """Raised when a feature, dataset, telemetry, or model record fails validation."""


def _require_non_empty_str(record: Dict[str, Any], field_name: str, label: str) -> str:
    value = record.get(field_name)
    if not isinstance(value, str) or not value.strip():
        raise SchemaError(f"{label}: '{field_name}' must be a non-empty string")
    return value


def _require_finite_number(value: Any, field_name: str, label: str, non_negative: bool = True) -> float:
    if isinstance(value, bool) or not isinstance(value, (int, float)):
        raise SchemaError(f"{label}: '{field_name}' must be a finite number")
    numeric = float(value)
    if not math.isfinite(numeric):
        raise SchemaError(f"{label}: '{field_name}' must be finite")
    if non_negative and numeric < 0.0:
        raise SchemaError(f"{label}: '{field_name}' must be non-negative")
    return numeric


def validate_features_record(record: Dict[str, Any]) -> Dict[str, Any]:
    """Validate a `luacomp.features/v1` local research record (allows source_digest)."""
    label = "features"
    if not isinstance(record, dict):
        raise SchemaError(f"{label}: record must be a JSON object")
    if record.get("schema") != FEATURES_SCHEMA:
        raise SchemaError(f"{label}: unsupported schema {record.get('schema')!r}")

    for field_name in ("workload_id", "source_digest", "compiler_revision", "dialect"):
        _require_non_empty_str(record, field_name, label)

    if not SHA256_RE.match(record["source_digest"]):
        raise SchemaError(f"{label}: 'source_digest' must match sha256:<64 lowercase hex>")
    if record["dialect"] not in ALLOWED_DIALECTS:
        raise SchemaError(f"{label}: unsupported Lua dialect {record['dialect']!r}")

    for obj_field in ("configuration", "features", "environment"):
        if not isinstance(record.get(obj_field), dict) or not record[obj_field]:
            raise SchemaError(f"{label}: '{obj_field}' must be a non-empty object")

    if "profile_ref" in record and record["profile_ref"] is not None:
        if not isinstance(record["profile_ref"], str) or not record["profile_ref"].strip():
            raise SchemaError(f"{label}: 'profile_ref' must be a non-empty string or null")

    for feature_name, value in record["features"].items():
        if isinstance(value, str):
            continue
        if isinstance(value, bool):
            continue
        _require_finite_number(value, f"features.{feature_name}", label, non_negative=True)

    return record


def validate_dataset_record(record: Dict[str, Any], require_completed: bool = False) -> Dict[str, Any]:
    """Validate a `luacomp.dataset/v1` local experiment record."""
    label = "dataset"
    if not isinstance(record, dict):
        raise SchemaError(f"{label}: record must be a JSON object")
    if record.get("schema") != DATASET_SCHEMA:
        raise SchemaError(f"{label}: unsupported schema {record.get('schema')!r}")

    for field_name in (
        "experiment_id",
        "workload_id",
        "source_digest",
        "compiler_revision",
        "dialect",
        "observation_ref",
    ):
        _require_non_empty_str(record, field_name, label)

    if not SHA256_RE.match(record["source_digest"]):
        raise SchemaError(f"{label}: 'source_digest' must match sha256:<64 lowercase hex>")
    if record["dialect"] not in ALLOWED_DIALECTS:
        raise SchemaError(f"{label}: unsupported Lua dialect {record['dialect']!r}")

    for obj_field in ("configuration", "environment", "decision", "outcome"):
        if not isinstance(record.get(obj_field), dict):
            raise SchemaError(f"{label}: '{obj_field}' must be an object")

    decision = record["decision"]
    if decision.get("candidate") not in ALLOWED_FAST_PATH_KINDS:
        raise SchemaError(f"{label}: unknown fast-path candidate {decision.get('candidate')!r}")
    if not isinstance(decision.get("selected"), bool):
        raise SchemaError(f"{label}: 'decision.selected' must be a boolean")

    outcome = record["outcome"]
    if not isinstance(outcome.get("correct"), bool):
        raise SchemaError(f"{label}: 'outcome.correct' must be a boolean")
    if require_completed and not outcome["correct"]:
        raise SchemaError(f"{label}: cannot train on incorrect/failed benchmark run")

    # Missing measurements must be null, never encoded as zero.
    for metric_name in ("runtime_ns_median", "runtime_ns_variance", "binary_bytes", "compile_time_ns"):
        value = outcome.get(metric_name)
        if value is not None:
            _require_finite_number(value, f"outcome.{metric_name}", label, non_negative=True)

    if require_completed and outcome.get("runtime_ns_median") is None:
        raise SchemaError(f"{label}: missing 'outcome.runtime_ns_median' for training record")

    return record


def assert_no_telemetry_leak(telemetry_event: Dict[str, Any]) -> None:
    """Enforce the PR #6 boundary: reject source_digest and excluded keys in telemetry."""
    if telemetry_event.get("schema_version") != TELEMETRY_SCHEMA:
        raise SchemaError(f"telemetry: unsupported schema {telemetry_event.get('schema_version')!r}")
    leaked = sorted(k for k in telemetry_event if k.lower() in TELEMETRY_EXCLUDED_FIELDS)
    if leaked:
        raise SchemaError(f"telemetry: excluded field(s) leaked into shared schema: {', '.join(leaked)}")


def compute_artifact_digest(artifact: Dict[str, Any]) -> str:
    """Compute SHA-256 over canonical artifact JSON excluding `model_digest`."""
    payload = {key: value for key, value in artifact.items() if key != "model_digest"}
    encoded = json.dumps(payload, sort_keys=True, separators=(",", ":"))
    return f"sha256:{hashlib.sha256(encoded.encode('utf-8')).hexdigest()}"


def validate_model_artifact(artifact: Dict[str, Any]) -> Dict[str, Any]:
    """Validate a versioned ML model artifact for future native inference."""
    label = "model_artifact"
    if not isinstance(artifact, dict):
        raise SchemaError(f"{label}: must be a JSON object")
    if artifact.get("schema") != MODEL_SCHEMA:
        raise SchemaError(f"{label}: unsupported schema {artifact.get('schema')!r}")

    required = (
        "model_id",
        "model_kind",
        "feature_schema",
        "input_features",
        "output_schema",
        "training_data",
        "training_config",
        "evaluation",
        "model_digest",
        "runtime_requirements",
        "parameters",
    )
    for field_name in required:
        if field_name not in artifact:
            raise SchemaError(f"{label}: missing required field '{field_name}'")

    if artifact["feature_schema"] != FEATURES_SCHEMA:
        raise SchemaError(f"{label}: feature_schema mismatch {artifact['feature_schema']!r}")

    if artifact["training_data"].get("split_by") != "whole-workload":
        raise SchemaError(f"{label}: training_data.split_by must be 'whole-workload'")

    expected_digest = compute_artifact_digest(artifact)
    if artifact["model_digest"] != expected_digest:
        raise SchemaError(f"{label}: digest mismatch (expected {expected_digest})")

    _validate_finite_tree(artifact["parameters"], label)
    return artifact


def _validate_finite_tree(value: Any, label: str) -> None:
    if isinstance(value, bool) or value is None or isinstance(value, str):
        return
    if isinstance(value, (int, float)):
        if not math.isfinite(float(value)):
            raise SchemaError(f"{label}: non-finite parameter detected")
        return
    if isinstance(value, list):
        for item in value:
            _validate_finite_tree(item, label)
        return
    if isinstance(value, dict):
        for sub_value in value.values():
            _validate_finite_tree(sub_value, label)
        return
    raise SchemaError(f"{label}: unsupported parameter type {type(value).__name__}")


def load_jsonl(path: str) -> List[Dict[str, Any]]:
    records: List[Dict[str, Any]] = []
    with open(path, "r", encoding="utf-8") as handle:
        for line_number, line in enumerate(handle, start=1):
            stripped = line.strip()
            if not stripped:
                continue
            try:
                records.append(json.loads(stripped))
            except json.JSONDecodeError as error:
                raise SchemaError(f"{path}:{line_number}: invalid JSON: {error}") from error
    return records


def save_jsonl(path: str, records: Iterable[Dict[str, Any]]) -> None:
    with open(path, "w", encoding="utf-8") as handle:
        for record in records:
            handle.write(json.dumps(record, sort_keys=True))
            handle.write("\n")
