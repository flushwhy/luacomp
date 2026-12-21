#!/usr/bin/env python3
"""Export a trained ridge_linear model as a portable LuaComp advisor artifact."""

from __future__ import annotations

import argparse
import hashlib
import json
from pathlib import Path
from typing import Any

SCHEMA = "luacomp.advisor_model/v1"
TASKS = {"layout_packing", "guard_outcome"}


def canonical_payload(payload: dict[str, Any]) -> bytes:
    """Canonical UTF-8 JSON shared with the OCaml reader."""
    return json.dumps(
        payload, sort_keys=True, separators=(",", ":"), ensure_ascii=False,
        allow_nan=False,
    ).encode("utf-8")


def digest_payload(payload: dict[str, Any]) -> str:
    return hashlib.sha256(canonical_payload(payload)).hexdigest()


def validate_artifact(artifact: dict[str, Any]) -> None:
    if artifact.get("schema") != SCHEMA:
        raise ValueError("unsupported advisor artifact schema")
    if artifact.get("task") not in TASKS:
        raise ValueError("task must be layout_packing or guard_outcome")
    if artifact.get("model_type") != "linear":
        raise ValueError("model_type must be linear")
    names = artifact.get("feature_names")
    weights = artifact.get("weights")
    if not isinstance(names, list) or not names or not all(isinstance(n, str) and n for n in names):
        raise ValueError("feature_names must be a non-empty ordered string list")
    if len(set(names)) != len(names):
        raise ValueError("feature_names must not contain duplicates")
    if not isinstance(weights, list) or len(weights) != len(names):
        raise ValueError("weights must match feature_names")
    values = [*weights, artifact.get("bias"), artifact.get("min_confidence")]
    if any(not isinstance(value, (int, float)) or isinstance(value, bool) for value in values):
        raise ValueError("weights, bias, and min_confidence must be finite numbers")
    if any(not __import__("math").isfinite(value) for value in values):
        raise ValueError("weights, bias, and min_confidence must be finite numbers")
    if not 0 <= artifact["min_confidence"] <= 1:
        raise ValueError("min_confidence must be between 0 and 1")
    labels = artifact.get("labels")
    if labels is not None and (not isinstance(labels, list) or not all(isinstance(label, str) for label in labels)):
        raise ValueError("labels must be an optional string list")
    if labels is not None and len(set(labels)) != len(labels):
        raise ValueError("labels must not contain duplicates")


def export(source: dict[str, Any]) -> dict[str, Any]:
    if source.get("model_type") != "ridge_linear":
        raise ValueError("source model_type must be ridge_linear")
    payload: dict[str, Any] = {
        "schema": SCHEMA,
        "task": source.get("task"),
        "model_type": "linear",
        "feature_names": source.get("feature_names"),
        "weights": source.get("weights"),
        "bias": source.get("bias"),
        "min_confidence": source.get("min_confidence", 0.5),
    }
    if "labels" in source:
        payload["labels"] = source["labels"]
    validate_artifact(payload)
    artifact = {**payload, "sha256": digest_payload(payload)}
    # Round-trip the exact serialized bytes before writing anything to disk.
    decoded = json.loads(json.dumps(artifact, ensure_ascii=False, allow_nan=False))
    validate_artifact({key: value for key, value in decoded.items() if key != "sha256"})
    if decoded["sha256"] != digest_payload({key: value for key, value in decoded.items() if key != "sha256"}):
        raise ValueError("artifact failed SHA-256 round-trip validation")
    return decoded


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("input", nargs="?", type=Path, help="ridge_linear model JSON")
    parser.add_argument("output", nargs="?", type=Path, help="versioned artifact JSON")
    args = parser.parse_args()
    try:
        if args.input is None or args.output is None:
            parser.error("input and output are required")
        source = json.loads(args.input.read_text(encoding="utf-8"))
        artifact = export(source)
        args.output.write_text(json.dumps(artifact, indent=2, ensure_ascii=False) + "\n", encoding="utf-8")
    except (OSError, ValueError, TypeError) as error:
        parser.exit(2, f"export_artifact.py: {error}\n")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
