"""Baseline evaluator and trainer for guarded fast-path profitability.

Compares three policies on a strict whole-workload train/test split:
  1. Existing `should_skip_entry` heuristic from `backend/profile.ml`:
     `falls >= 100 and falls * 20 > total * 19`
  2. L2-regularized Logistic Regression (pure NumPy; no scikit-learn required)
  3. Gradient-Boosted Decision Stumps (pure NumPy tree-based baseline)

Note: If scikit-learn is installed in a downstream research environment, you
can swap in `sklearn.linear_model.LogisticRegression` and
`sklearn.ensemble.GradientBoostingClassifier` behind the same interface.
"""

from __future__ import annotations

import json
import math
from pathlib import Path
from typing import Any, Dict, List, Tuple

import numpy as np

from . import FEATURES_SCHEMA, MODEL_SCHEMA
from .schema import (
    compute_artifact_digest,
    load_jsonl,
    validate_dataset_record,
    validate_features_record,
    validate_model_artifact,
)

NUMERIC_FEATURES = (
    "loop_depth",
    "local_num_count",
    "table_ops",
    "metatable_ops",
    "ir_branch_count",
    "profile_hits",
    "profile_falls",
    "profile_total",
    "fall_ratio",
)


def should_skip_entry(hits: int, falls: int) -> bool:
    """Exact port of `Backend.Profile.should_skip_entry` in `backend/profile.ml`."""
    total = hits + falls
    return falls >= 100 and falls * 20 > total * 19


def split_by_workload(
    workload_ids: List[str],
    test_fraction: float = 0.30,
) -> Tuple[np.ndarray, np.ndarray]:
    """Deterministic split by whole workload_id so no project leaks across splits."""
    unique_workloads = sorted(set(workload_ids))
    split_point = max(1, int(round(len(unique_workloads) * (1.0 - test_fraction))))
    train_workloads = set(unique_workloads[:split_point])
    train_mask = np.array([wid in train_workloads for wid in workload_ids], dtype=bool)
    return train_mask, ~train_mask


def _sigmoid(logits: np.ndarray) -> np.ndarray:
    clipped = np.clip(logits, -30.0, 30.0)
    return 1.0 / (1.0 + np.exp(-clipped))


def fit_logistic_regression(
    features_train: np.ndarray,
    labels_train: np.ndarray,
    learning_rate: float = 0.25,
    l2_strength: float = 0.01,
    steps: int = 800,
) -> Dict[str, Any]:
    mean = features_train.mean(axis=0)
    std = np.where(features_train.std(axis=0) > 1e-8, features_train.std(axis=0), 1.0)
    scaled = (features_train - mean) / std

    weights = np.zeros(scaled.shape[1], dtype=np.float64)
    bias = 0.0
    count = float(len(labels_train))

    for _ in range(steps):
        probs = _sigmoid(scaled @ weights + bias)
        error = probs - labels_train
        grad_w = (scaled.T @ error) / count + l2_strength * weights
        grad_b = float(error.mean())
        weights -= learning_rate * grad_w
        bias -= learning_rate * grad_b

    return {
        "mean": [round(float(v), 8) for v in mean],
        "std": [round(float(v), 8) for v in std],
        "weights": [round(float(v), 8) for v in weights],
        "bias": round(float(bias), 8),
        "threshold": 0.5,
    }


def predict_logistic_regression(model: Dict[str, Any], features: np.ndarray) -> np.ndarray:
    mean = np.array(model["mean"], dtype=np.float64)
    std = np.array(model["std"], dtype=np.float64)
    weights = np.array(model["weights"], dtype=np.float64)
    bias = float(model["bias"])
    probs = _sigmoid(((features - mean) / std) @ weights + bias)
    return probs >= float(model["threshold"])


def fit_gbdt_stumps(
    features_train: np.ndarray,
    labels_train: np.ndarray,
    num_rounds: int = 40,
    learning_rate: float = 0.25,
    num_thresholds: int = 16,
) -> Dict[str, Any]:
    """Fit a compact pure-NumPy gradient-boosted decision stump ensemble."""
    pos_rate = float(np.clip(labels_train.mean(), 1e-4, 1.0 - 1e-4))
    base_score = math.log(pos_rate / (1.0 - pos_rate))
    raw_scores = np.full(len(labels_train), base_score, dtype=np.float64)
    stumps: List[Dict[str, Any]] = []

    num_features = features_train.shape[1]
    for _ in range(num_rounds):
        probs = _sigmoid(raw_scores)
        residuals = labels_train - probs
        hessians = np.maximum(probs * (1.0 - probs), 1e-4)

        best_gain = -1.0
        best_stump: Dict[str, Any] | None = None

        for feat_idx in range(num_features):
            col = features_train[:, feat_idx]
            candidates = np.unique(np.quantile(col, np.linspace(0.05, 0.95, num_thresholds)))
            for threshold in candidates:
                left_mask = col <= threshold
                right_mask = ~left_mask
                if left_mask.sum() < 2 or right_mask.sum() < 2:
                    continue
                left_g = float(residuals[left_mask].sum())
                left_h = float(hessians[left_mask].sum())
                right_g = float(residuals[right_mask].sum())
                right_h = float(hessians[right_mask].sum())
                gain = (left_g * left_g) / (left_h + 1.0) + (right_g * right_g) / (right_h + 1.0)
                if gain > best_gain:
                    best_gain = gain
                    best_stump = {
                        "feature_index": int(feat_idx),
                        "threshold": round(float(threshold), 8),
                        "left_value": round(float(learning_rate * left_g / (left_h + 1.0)), 8),
                        "right_value": round(float(learning_rate * right_g / (right_h + 1.0)), 8),
                    }

        if best_stump is None:
            break
        stumps.append(best_stump)
        col = features_train[:, best_stump["feature_index"]]
        update = np.where(col <= best_stump["threshold"], best_stump["left_value"], best_stump["right_value"])
        raw_scores += update

    return {
        "base_score": round(base_score, 8),
        "stumps": stumps,
        "threshold": 0.5,
    }


def predict_gbdt_stumps(model: Dict[str, Any], features: np.ndarray) -> np.ndarray:
    scores = np.full(features.shape[0], float(model["base_score"]), dtype=np.float64)
    for stump in model["stumps"]:
        col = features[:, stump["feature_index"]]
        scores += np.where(col <= stump["threshold"], stump["left_value"], stump["right_value"])
    return _sigmoid(scores) >= float(model["threshold"])


def evaluate_policy(
    name: str,
    y_true_keep: np.ndarray,
    y_pred_keep: np.ndarray,
    runtime_kept_ns: np.ndarray,
    runtime_skipped_ns: np.ndarray,
    baseline_runtime_ns: np.ndarray,
) -> Dict[str, Any]:
    tp = int(np.sum((y_true_keep == 1) & (y_pred_keep == 1)))
    fp = int(np.sum((y_true_keep == 0) & (y_pred_keep == 1)))
    fn = int(np.sum((y_true_keep == 1) & (y_pred_keep == 0)))
    tn = int(np.sum((y_true_keep == 0) & (y_pred_keep == 0)))

    precision = tp / (tp + fp) if (tp + fp) > 0 else 0.0
    recall = tp / (tp + fn) if (tp + fn) > 0 else 0.0
    f1 = (2 * precision * recall / (precision + recall)) if (precision + recall) > 0 else 0.0
    # False-skip rate: fraction of truly profitable fast paths wrongly skipped.
    false_skip_rate = fn / (tp + fn) if (tp + fn) > 0 else 0.0

    policy_runtime_ns = np.where(y_pred_keep == 1, runtime_kept_ns, runtime_skipped_ns)
    total_policy_ms = float(policy_runtime_ns.sum() / 1e6)
    total_baseline_ms = float(baseline_runtime_ns.sum() / 1e6)
    delta_ms = total_baseline_ms - total_policy_ms
    delta_pct = (delta_ms / total_baseline_ms * 100.0) if total_baseline_ms > 0 else 0.0

    return {
        "policy": name,
        "precision": round(precision, 4),
        "recall": round(recall, 4),
        "f1": round(f1, 4),
        "false_skip_rate": round(false_skip_rate, 4),
        "tp": tp,
        "fp": fp,
        "fn": fn,
        "tn": tn,
        "total_runtime_ms": round(total_policy_ms, 3),
        "speedup_delta_ms_vs_heuristic": round(delta_ms, 3),
        "speedup_delta_pct_vs_heuristic": round(delta_pct, 2),
    }


def run_experiment(fixtures_dir: Path, artifact_out: Path | None = None) -> Dict[str, Any]:
    features_rows = [validate_features_record(row) for row in load_jsonl(str(fixtures_dir / "features.jsonl"))]
    dataset_rows = [
        validate_dataset_record(row, require_completed=True)
        for row in load_jsonl(str(fixtures_dir / "dataset.jsonl"))
    ]

    features_by_ref = {row["profile_ref"]: row for row in features_rows}

    matrix: List[List[float]] = []
    labels_keep: List[int] = []
    workload_ids: List[str] = []
    hits_list: List[int] = []
    falls_list: List[int] = []
    rt_kept_list: List[float] = []
    rt_skip_list: List[float] = []

    for row in dataset_rows:
        obs = features_by_ref[row["observation_ref"]]
        feat = obs["features"]
        matrix.append([float(feat[name]) for name in NUMERIC_FEATURES])
        labels_keep.append(1 if row["paired_baseline"]["profitable_to_keep"] else 0)
        workload_ids.append(row["workload_id"])
        hits_list.append(int(feat["profile_hits"]))
        falls_list.append(int(feat["profile_falls"]))
        rt_kept_list.append(float(row["outcome"]["runtime_ns_median"]))
        rt_skip_list.append(float(row["paired_baseline"]["runtime_ns_skipped"]))

    x_all = np.array(matrix, dtype=np.float64)
    y_all = np.array(labels_keep, dtype=np.int64)
    rt_kept_all = np.array(rt_kept_list, dtype=np.float64)
    rt_skip_all = np.array(rt_skip_list, dtype=np.float64)

    train_mask, test_mask = split_by_workload(workload_ids, test_fraction=0.30)

    x_train, y_train = x_all[train_mask], y_all[train_mask]
    x_test, y_test = x_all[test_mask], y_all[test_mask]
    rt_kept_test = rt_kept_all[test_mask]
    rt_skip_test = rt_skip_all[test_mask]

    heuristic_keep_test = np.array(
        [0 if should_skip_entry(h, f) else 1 for h, f in zip(np.array(hits_list)[test_mask], np.array(falls_list)[test_mask])],
        dtype=np.int64,
    )
    heuristic_runtime_test = np.where(heuristic_keep_test == 1, rt_kept_test, rt_skip_test)

    logreg_params = fit_logistic_regression(x_train, y_train.astype(np.float64))
    logreg_keep_test = predict_logistic_regression(logreg_params, x_test).astype(np.int64)

    gbdt_params = fit_gbdt_stumps(x_train, y_train.astype(np.float64))
    gbdt_keep_test = predict_gbdt_stumps(gbdt_params, x_test).astype(np.int64)

    results = [
        evaluate_policy("heuristic_should_skip_entry", y_test, heuristic_keep_test, rt_kept_test, rt_skip_test, heuristic_runtime_test),
        evaluate_policy("logistic_regression_numpy", y_test, logreg_keep_test, rt_kept_test, rt_skip_test, heuristic_runtime_test),
        evaluate_policy("gbdt_stumps_numpy", y_test, gbdt_keep_test, rt_kept_test, rt_skip_test, heuristic_runtime_test),
    ]

    summary = {
        "train_rows": int(train_mask.sum()),
        "test_rows": int(test_mask.sum()),
        "train_workloads": len(set(np.array(workload_ids)[train_mask].tolist())),
        "test_workloads": len(set(np.array(workload_ids)[test_mask].tolist())),
        "results": results,
    }

    if artifact_out is not None:
        artifact = {
            "schema": MODEL_SCHEMA,
            "model_id": "fast-path-profitability-gbdt-v1",
            "model_kind": "gbdt_stumps_binary_classifier",
            "feature_schema": FEATURES_SCHEMA,
            "input_features": [
                {"name": name, "type": "float64", "min": 0.0}
                for name in NUMERIC_FEATURES
            ],
            "output_schema": {
                "type": "binary_choice",
                "labels": ["skip", "keep"],
                "fallback": "keep_unless_heuristic_skips",
            },
            "training_data": {
                "dataset": "synthetic-guarded-fast-path-v1",
                "split_by": "whole-workload",
                "train_workloads": summary["train_workloads"],
                "test_workloads": summary["test_workloads"],
                "train_rows": summary["train_rows"],
                "test_rows": summary["test_rows"],
            },
            "training_config": {
                "num_rounds": 40,
                "learning_rate": 0.25,
                "num_thresholds": 16,
                "implementation": "pure-numpy-no-sklearn",
            },
            "evaluation": results[-1],
            "runtime_requirements": {
                "format": "json-stump-ensemble",
                "python_required_at_compile_time": False,
                "network_access": False,
                "max_inference_ops": 40,
            },
            "parameters": gbdt_params,
        }
        artifact["model_digest"] = compute_artifact_digest(artifact)
        validate_model_artifact(artifact)
        artifact_out.parent.mkdir(parents=True, exist_ok=True)
        artifact_out.write_text(json.dumps(artifact, indent=2, sort_keys=True) + "\n", encoding="utf-8")

    return summary


if __name__ == "__main__":
    base = Path(__file__).resolve().parent.parent
    report = run_experiment(
        fixtures_dir=base / "fixtures",
        artifact_out=base / "models" / "fast_path_profitability_v1.json",
    )
    print(json.dumps(report, indent=2))
