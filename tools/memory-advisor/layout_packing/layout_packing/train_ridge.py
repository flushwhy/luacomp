"""Ridge linear trainer, CV sweep, checkpointing, and artifact export."""

from __future__ import annotations

import argparse
import json
import math
import time
from pathlib import Path
from typing import Any, Dict, List, Sequence, Tuple

import numpy as np

from .env import LAYOUTS, build_dataset, make_workloads
from .export_artifact import build_artifact, save_json, verify_artifact

# Feature columns (numeric). Layout identity is one-hot; workload features are numeric.
FEATURES_BASE: Tuple[str, ...] = (
    "n_records", "log_n_records", "hot_rate", "cold_rate", "write_rate",
    "sequential", "random_access", "coaccess_hot_hot", "coaccess_hot_cold",
    "iterations", "working_set_bytes", "ws_over_l1", "ws_over_l2", "ws_over_l3",
    "stride", "hot_span", "cold_span", "padding_bytes", "padding_ratio",
    "indirection", "guard_penalty", "deopt_risk", "split", "packed",
) + tuple(f"layout_is_{name}" for name in LAYOUTS)

# Extra interaction features: workload pressure x layout property.
INTERACTION_TERMS: Tuple[Tuple[str, str], ...] = (
    ("ws_over_l2", "stride"),
    ("ws_over_l3", "stride"),
    ("random_access", "indirection"),
    ("random_access", "stride"),
    ("sequential", "stride"),
    ("hot_rate", "hot_span"),
    ("cold_rate", "cold_span"),
    ("coaccess_hot_cold", "split"),
    ("write_rate", "guard_penalty"),
    ("write_rate", "indirection"),
    ("hot_rate", "padding_ratio"),
)

FEATURE_SUBSETS: Dict[str, Tuple[str, ...]] = {
    "base": FEATURES_BASE,
    "no_layout_onehot": tuple(f for f in FEATURES_BASE if not f.startswith("layout_is_")),
    "compact": (
        "log_n_records", "hot_rate", "cold_rate", "write_rate", "sequential", "random_access",
        "coaccess_hot_hot", "coaccess_hot_cold", "ws_over_l1", "ws_over_l2", "ws_over_l3",
        "stride", "hot_span", "padding_ratio", "indirection", "guard_penalty", "deopt_risk", "split",
    ) + tuple(f"layout_is_{name}" for name in LAYOUTS),
}


def feature_names_for(subset: str, interactions: bool) -> List[str]:
    names = list(FEATURE_SUBSETS[subset])
    if interactions:
        names.extend([f"{a}*{b}" for a, b in INTERACTION_TERMS])
    return names


def _row_features(row: Dict[str, object], names: Sequence[str]) -> np.ndarray:
    values: List[float] = []
    for name in names:
        if "*" in name:
            a, b = name.split("*", 1)
            values.append(float(row[a]) * float(row[b]))  # type: ignore[index]
        else:
            values.append(float(row[name]))  # type: ignore[index]
    return np.asarray(values, dtype=np.float64)


def vectorize(rows: Sequence[Dict[str, object]], names: Sequence[str]) -> np.ndarray:
    return np.vstack([_row_features(row, names) for row in rows])


def fit_standardizer(x: np.ndarray) -> Tuple[np.ndarray, np.ndarray]:
    mean = x.mean(axis=0)
    std = x.std(axis=0)
    std = np.where(std < 1e-9, 1.0, std)
    return mean, std


def apply_standardizer(x: np.ndarray, mean: np.ndarray, std: np.ndarray) -> np.ndarray:
    return (x - mean) / std


def ridge_fit(x: np.ndarray, y: np.ndarray, alpha: float, sample_weight: np.ndarray | None = None) -> Tuple[np.ndarray, float]:
    """Closed-form ridge with intercept (intercept not regularized)."""
    n, d = x.shape
    if sample_weight is None:
        w = np.ones(n, dtype=np.float64)
    else:
        w = sample_weight.astype(np.float64)
    w_sum = float(np.sum(w))
    if w_sum <= 0:
        raise ValueError("sample weights must sum > 0")
    w = w / w_sum * n

    x_aug = np.hstack([np.ones((n, 1), dtype=np.float64), x])
    sw = np.sqrt(w).reshape(-1, 1)
    xw = x_aug * sw
    yw = y * sw[:, 0]

    reg = np.eye(d + 1, dtype=np.float64)
    reg[0, 0] = 0.0
    xtx = xw.T @ xw + alpha * reg
    xty = xw.T @ yw
    try:
        coef = np.linalg.solve(xtx, xty)
    except np.linalg.LinAlgError:
        coef = np.linalg.pinv(xtx) @ xty
    bias = float(coef[0])
    weights = coef[1:].astype(np.float64)
    return weights, bias


def ridge_predict(x: np.ndarray, weights: np.ndarray, bias: float) -> np.ndarray:
    return x @ weights + bias


def deterministic_heuristic(rows: Sequence[Dict[str, object]]) -> str:
    """Simple rule baseline (no training). Returns a layout name."""
    r = rows[0]
    ws_l2 = float(r["ws_over_l2"])
    ws_l3 = float(r["ws_over_l3"])
    hot = float(r["hot_rate"])
    cold = float(r["cold_rate"])
    random_access = float(r["random_access"])
    sequential = float(r["sequential"])
    write_rate = float(r["write_rate"])
    hot_cold = float(r["coaccess_hot_cold"])

    if ws_l3 > 1.2 and sequential > 0.6 and hot > 0.7 and cold < 0.25:
        return "aos_hot_first_packed"
    if ws_l2 > 1.0 and sequential > 0.5 and hot_cold < 0.25:
        return "aos_split_cold_hot"
    if sequential > 0.7 and cold < 0.3 and hot > 0.6:
        return "soa_columnar"
    if write_rate > 0.5 and random_access > 0.5 and ws_l2 <= 1.0:
        return "aos_alignment_packed"
    if cold > 0.7 and hot_cold > 0.4:
        return "aos_alignment_packed"
    if random_access > 0.7 and ws_l2 <= 0.8:
        return "aos_hot_first_packed"
    return "aos_hot_first_packed"

def evaluate_predictions(
    rows: Sequence[Dict[str, object]],
    pred_mean_ns: np.ndarray,
) -> Dict[str, object]:
    """Compute decision metrics from per-row mean-latency predictions."""
    by_workload: Dict[str, List[int]] = {}
    for i, row in enumerate(rows):
        by_workload.setdefault(str(row["workload_id"]), []).append(i)

    top1 = 0
    regrets: List[float] = []
    oracle_means: List[float] = []
    chosen_means: List[float] = []
    details: List[Dict[str, object]] = []
    for workload_id, idxs in by_workload.items():
        best_i = min(idxs, key=lambda i: float(pred_mean_ns[i]))
        chosen_layout = str(rows[best_i]["layout"])
        chosen_mean = float(rows[best_i]["target_mean_ns"])
        oracle_layout = str(rows[idxs[0]]["oracle_layout"])
        oracle_mean = float(rows[idxs[0]]["oracle_mean_ns"])
        regret = chosen_mean - oracle_mean
        top1 += 1 if chosen_layout == oracle_layout else 0
        regrets.append(float(regret))
        oracle_means.append(oracle_mean)
        chosen_means.append(chosen_mean)
        details.append({
            "workload_id": workload_id,
            "family": str(rows[idxs[0]]["family"]),
            "oracle_layout": oracle_layout,
            "chosen_layout": chosen_layout,
            "oracle_mean_ns": oracle_mean,
            "chosen_mean_ns": chosen_mean,
            "regret_ns": float(regret),
        })

    n = max(1, len(by_workload))
    regrets_arr = np.asarray(regrets, dtype=np.float64)
    oracle_arr = np.asarray(oracle_means, dtype=np.float64)
    chosen_arr = np.asarray(chosen_means, dtype=np.float64)
    slowdown = chosen_arr / np.maximum(1e-9, oracle_arr)
    return {
        "workloads": n,
        "top1_accuracy": float(top1 / n),
        "mean_regret_ns": float(np.mean(regrets_arr)),
        "p95_regret_ns": float(np.quantile(regrets_arr, 0.95)),
        "worst_regret_ns": float(np.max(regrets_arr)),
        "mean_slowdown": float(np.mean(slowdown)),
        "p95_slowdown": float(np.quantile(slowdown, 0.95)),
        "details": details,
    }


def evaluate_heuristic(rows: Sequence[Dict[str, object]]) -> Dict[str, object]:
    by_workload: Dict[str, List[int]] = {}
    for i, row in enumerate(rows):
        by_workload.setdefault(str(row["workload_id"]), []).append(i)
    pred = np.zeros(len(rows), dtype=np.float64)
    for _, idxs in by_workload.items():
        chosen = deterministic_heuristic([rows[i] for i in idxs])
        for i in idxs:
            pred[i] = -1.0 if str(rows[i]["layout"]) == chosen else 0.0
    metrics = evaluate_predictions(rows, pred)
    metrics["name"] = "deterministic_heuristic"
    return metrics


def _workload_ids(rows: Sequence[Dict[str, object]]) -> List[str]:
    seen = set()
    ids: List[str] = []
    for row in rows:
        wid = str(row["workload_id"])
        if wid not in seen:
            seen.add(wid)
            ids.append(wid)
    return ids


def whole_workload_kfold(workload_ids: Sequence[str], k: int, seed: int) -> List[Tuple[set[str], set[str]]]:
    """Split by whole workload id (no row leakage)."""
    ids = list(workload_ids)
    rng = np.random.default_rng(seed)
    rng.shuffle(ids)
    k = max(2, min(k, len(ids)))
    folds: List[List[str]] = [[] for _ in range(k)]
    for i, wid in enumerate(ids):
        folds[i % k].append(wid)
    out: List[Tuple[set[str], set[str]]] = []
    for i in range(k):
        test = set(folds[i])
        train = set(ids) - test
        if train and test:
            out.append((train, test))
    return out


def _weights_for_rows(rows: Sequence[Dict[str, object]], scheme: str) -> np.ndarray:
    if scheme == "uniform":
        return np.ones(len(rows), dtype=np.float64)
    if scheme == "inverse_oracle":
        by_w: Dict[str, List[int]] = {}
        for i, row in enumerate(rows):
            by_w.setdefault(str(row["workload_id"]), []).append(i)
        w = np.zeros(len(rows), dtype=np.float64)
        for idxs in by_w.values():
            oracle = float(rows[idxs[0]]["oracle_mean_ns"])
            scale = 1.0 / max(1.0, math.log2(oracle + 2.0))
            for i in idxs:
                w[i] = scale
        return w
    if scheme == "family_balanced":
        by_family: Dict[str, int] = {}
        for row in rows:
            fam = str(row["family"])
            by_family[fam] = by_family.get(fam, 0) + 1
        return np.asarray([1.0 / by_family[str(row["family"])] for row in rows], dtype=np.float64)
    raise ValueError(f"unknown weighting scheme: {scheme}")


def run_cv(
    rows: Sequence[Dict[str, object]],
    feature_names: Sequence[str],
    alpha: float,
    k: int,
    seed: int,
    weighting: str,
) -> Dict[str, object]:
    ids = _workload_ids(rows)
    folds = whole_workload_kfold(ids, k=k, seed=seed)
    all_pred = np.zeros(len(rows), dtype=np.float64)

    index_by_w: Dict[str, List[int]] = {}
    for i, row in enumerate(rows):
        index_by_w.setdefault(str(row["workload_id"]), []).append(i)

    fold_metrics: List[Dict[str, object]] = []
    for fold_index, (train_w, test_w) in enumerate(folds):
        train_idx = [i for wid in train_w for i in index_by_w[wid]]
        test_idx = [i for wid in test_w for i in index_by_w[wid]]
        train_rows = [rows[i] for i in train_idx]
        test_rows = [rows[i] for i in test_idx]

        x_train = vectorize(train_rows, feature_names)
        y_train = np.asarray([float(r["target_mean_ns"]) for r in train_rows], dtype=np.float64)
        x_test = vectorize(test_rows, feature_names)

        mean, std = fit_standardizer(x_train)
        x_train_s = apply_standardizer(x_train, mean, std)
        x_test_s = apply_standardizer(x_test, mean, std)
        sw = _weights_for_rows(train_rows, weighting)
        weights, bias = ridge_fit(x_train_s, y_train, alpha=alpha, sample_weight=sw)
        pred = ridge_predict(x_test_s, weights, bias)
        for local_i, global_i in enumerate(test_idx):
            all_pred[global_i] = float(pred[local_i])
        m = evaluate_predictions(test_rows, pred)
        m["fold"] = fold_index
        m["train_workloads"] = len(train_w)
        m["test_workloads"] = len(test_w)
        fold_metrics.append(m)

    overall = evaluate_predictions(rows, all_pred)
    overall["folds"] = fold_metrics
    return overall
def _now() -> float:
    return time.time()


def _load_jsonl(path: Path) -> List[Dict[str, Any]]:
    if not path.is_file():
        return []
    rows: List[Dict[str, Any]] = []
    for line in path.read_text(encoding="utf-8").splitlines():
        line = line.strip()
        if line:
            rows.append(json.loads(line))
    return rows


def _append_jsonl(path: Path, row: Dict[str, Any]) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    with path.open("a", encoding="utf-8") as f:
        f.write(json.dumps(row, sort_keys=True) + "\n")


def _config_key(cfg: Dict[str, Any]) -> str:
    return json.dumps(cfg, sort_keys=True, separators=(",", ":"))


def _default_grid(smoke: bool) -> Dict[str, List[Any]]:
    if smoke:
        return {
            "alpha": [0.1, 1.0, 10.0],
            "subset": ["compact", "base"],
            "interactions": [False, True],
            "weighting": ["uniform", "family_balanced"],
            "k": [3],
        }
    return {
        "alpha": [0.01, 0.03, 0.1, 0.3, 1.0, 3.0, 10.0, 30.0, 100.0],
        "subset": ["compact", "base", "no_layout_onehot"],
        "interactions": [False, True],
        "weighting": ["uniform", "family_balanced", "inverse_oracle"],
        "k": [5],
    }


def _configs(grid: Dict[str, List[Any]], seeds: Sequence[int]) -> List[Dict[str, Any]]:
    out: List[Dict[str, Any]] = []
    for alpha in grid["alpha"]:
        for subset in grid["subset"]:
            for interactions in grid["interactions"]:
                for weighting in grid["weighting"]:
                    for k in grid["k"]:
                        for seed in seeds:
                            out.append({
                                "alpha": float(alpha),
                                "subset": str(subset),
                                "interactions": bool(interactions),
                                "weighting": str(weighting),
                                "k": int(k),
                                "seed": int(seed),
                            })
    return out


def _score_tuple(metrics: Dict[str, Any]) -> Tuple[float, float, float, float]:
    # higher is better for top1, lower better for others
    return (
        float(metrics.get("top1_accuracy", 0.0)),
        -float(metrics.get("mean_regret_ns", 1e9)),
        -float(metrics.get("p95_regret_ns", 1e9)),
        -float(metrics.get("worst_regret_ns", 1e9)),
    )


def _print_summary_table(best: Dict[str, Any], heuristic: Dict[str, Any]) -> None:
    def row(name: str, m: Dict[str, Any]) -> str:
        return (
            f"{name:<28} {m['top1_accuracy']*100:7.2f}% "
            f"{m['mean_regret_ns']:10.4f} {m['p95_regret_ns']:10.4f} "
            f"{m['worst_regret_ns']:10.4f} {m['mean_slowdown']:10.4f}"
        )

    header = (
        f"{'model':<28} {'top1':>8} {'mean_regret':>10} {'p95_regret':>10} "
        f"{'worst_regret':>12} {'mean_slowdown':>13}"
    )
    print(header)
    print("-" * len(header))
    print(row("deterministic_heuristic", heuristic))
    print(row("ridge_linear(best)", best))


def _fit_full(rows: List[Dict[str, Any]], cfg: Dict[str, Any]) -> Dict[str, Any]:
    names = feature_names_for(cfg["subset"], cfg["interactions"])
    x = vectorize(rows, names)
    y = np.asarray([float(r["target_mean_ns"]) for r in rows], dtype=np.float64)
    mean, std = fit_standardizer(x)
    xs = apply_standardizer(x, mean, std)
    wts = _weights_for_rows(rows, cfg["weighting"])
    weights, bias = ridge_fit(xs, y, alpha=float(cfg["alpha"]), sample_weight=wts)
    pred = ridge_predict(xs, weights, bias)
    metrics = evaluate_predictions(rows, pred)
    return {
        "feature_names": names,
        "weights": weights.tolist(),
        "bias": float(bias),
        "scaler_mean": mean.tolist(),
        "scaler_std": std.tolist(),
        "fit_metrics_on_full": metrics,
    }


def main(argv: Sequence[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description="Train/sweep ridge_linear layout packer")
    parser.add_argument("--seeds", default="7,17,29", help="comma-separated seeds")
    parser.add_argument("--workloads", type=int, default=12, help="workloads per family")
    parser.add_argument("--time-budget-minutes", type=float, default=0.0,
                        help="max wall time; 0 means no limit")
    parser.add_argument("--resume", action="store_true", help="resume from output-dir/checkpoints.jsonl")
    parser.add_argument("--output-dir", default="out")
    parser.add_argument("--smoke", action="store_true", help="small deterministic smoke run")
    parser.add_argument("--export", action="store_true", help="export best model artifact (also saved by default)")
    args = parser.parse_args(argv)

    if args.smoke:
        seeds = [7]
        workloads_per_family = min(args.workloads, 4)
        grid = _default_grid(smoke=True)
        time_budget_minutes = 0.0
    else:
        seeds = [int(s.strip()) for s in str(args.seeds).split(",") if s.strip()]
        workloads_per_family = int(args.workloads)
        grid = _default_grid(smoke=False)
        time_budget_minutes = float(args.time_budget_minutes)

    out_dir = Path(args.output_dir)
    out_dir.mkdir(parents=True, exist_ok=True)
    ckpt_path = out_dir / "checkpoints.jsonl"

    families = ("point_lookup", "scan_hot", "scan_mixed", "update_hot", "cold_report", "churn")
    specs = make_workloads(n_per_family=workloads_per_family, seed=seeds[0], families=families)
    rows, summaries = build_dataset(specs, n_samples=64 if args.smoke else 96)

    done_keys = set()
    best: Dict[str, Any] | None = None
    if args.resume:
        for rec in _load_jsonl(ckpt_path):
            if rec.get("type") == "result":
                cfg = rec.get("config")
                if isinstance(cfg, dict):
                    done_keys.add(_config_key(cfg))
                metrics = rec.get("metrics")
                if isinstance(metrics, dict):
                    cand = {"config": cfg, "metrics": metrics}
                    if best is None or _score_tuple(metrics) > _score_tuple(best["metrics"]):
                        best = cand

    heuristic = evaluate_heuristic(rows)
    save_json(out_dir / "heuristic_report.json", heuristic)

    configs = _configs(grid, seeds)
    deadline = _now() + time_budget_minutes * 60.0 if time_budget_minutes > 0 else None
    started = _now()
    completed = 0
    skipped = 0

    for cfg in configs:
        key = _config_key(cfg)
        if key in done_keys:
            skipped += 1
            continue
        if deadline is not None and _now() >= deadline:
            break

        names = feature_names_for(cfg["subset"], cfg["interactions"])
        metrics = run_cv(
            rows,
            feature_names=names,
            alpha=float(cfg["alpha"]),
            k=int(cfg["k"]),
            seed=int(cfg["seed"]),
            weighting=str(cfg["weighting"]),
        )
        metrics.pop("details", None)
        for f in metrics.get("folds", []):
            f.pop("details", None)
        record = {
            "type": "result",
            "ts": _now(),
            "config": cfg,
            "metrics": {
                "top1_accuracy": metrics["top1_accuracy"],
                "mean_regret_ns": metrics["mean_regret_ns"],
                "p95_regret_ns": metrics["p95_regret_ns"],
                "worst_regret_ns": metrics["worst_regret_ns"],
                "mean_slowdown": metrics["mean_slowdown"],
                "p95_slowdown": metrics["p95_slowdown"],
                "workloads": metrics["workloads"],
            },
        }
        _append_jsonl(ckpt_path, record)
        completed += 1

        cand = {"config": cfg, "metrics": record["metrics"]}
        if best is None or _score_tuple(cand["metrics"]) > _score_tuple(best["metrics"]):
            best = cand
            save_json(out_dir / "best_so_far.json", {
                "best": best,
                "heuristic": {k: heuristic[k] for k in (
                    "top1_accuracy", "mean_regret_ns", "p95_regret_ns", "worst_regret_ns", "mean_slowdown", "p95_slowdown"
                )},
                "completed": completed,
                "skipped": skipped,
                "elapsed_s": round(_now() - started, 3),
            })

    elapsed = _now() - started
    if best is None:
        best = {
            "config": configs[0],
            "metrics": {
                "top1_accuracy": 0.0, "mean_regret_ns": 0.0, "p95_regret_ns": 0.0,
                "worst_regret_ns": 0.0, "mean_slowdown": 1.0, "p95_slowdown": 1.0, "workloads": len(_workload_ids(rows)),
            },
        }

    full = _fit_full(rows, best["config"])
    cv = best["metrics"]
    min_confidence = float(max(0.0, min(1.0, 1.0 - (cv["mean_slowdown"] - 1.0) * 2.0)))
    artifact = build_artifact(
        weights=full["weights"],
        bias=full["bias"],
        feature_names=full["feature_names"],
        feature_mean=full["scaler_mean"],
        feature_std=full["scaler_std"],
        legal_layout_labels=LAYOUTS,
        min_confidence=min_confidence,
        model_name="ridge_linear_layout_packing_v1",
        metrics=cv,
    )
    if not verify_artifact(artifact):
        raise SystemExit("exported artifact failed SHA-256 verification")

    report = {
        "schema": "luacomp.layout_packing.report/v1",
        "best_config": best["config"],
        "best_cv_metrics": cv,
        "heuristic_metrics": {k: heuristic[k] for k in (
            "top1_accuracy", "mean_regret_ns", "p95_regret_ns", "worst_regret_ns", "mean_slowdown", "p95_slowdown", "workloads"
        )},
        "dataset": {
            "workloads": len(summaries),
            "families": sorted({s["family"] for s in summaries}),
            "rows": len(rows),
            "layouts": list(LAYOUTS),
        },
        "run": {
            "completed": completed,
            "skipped": skipped,
            "elapsed_s": round(elapsed, 3),
            "resume": bool(args.resume),
            "smoke": bool(args.smoke),
            "checkpoint": str(ckpt_path),
        },
        "artifact_sha256": artifact["sha256"],
        "notes": [
            "Whole-workload CV only; no row-level leakage.",
            "Output is ranking/risk information only.",
        ],
    }

    save_json(out_dir / "best_report.json", report)
    save_json(out_dir / "best_model.json", artifact)

    _print_summary_table(cv, report["heuristic_metrics"])
    print("")
    print(f"completed={completed} skipped={skipped} elapsed_s={elapsed:.2f}")
    print(f"best_config={json.dumps(best['config'], sort_keys=True)}")
    print(f"artifact_sha256={artifact['sha256']}")
    print(f"report={out_dir / 'best_report.json'}")
    print(f"model={out_dir / 'best_model.json'}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
