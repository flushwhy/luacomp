"""Synthetic layout/workload simulator for ridge_linear layout packing.

Pure NumPy/Python. No GPU, no compiler dependency.
"""

from __future__ import annotations

import hashlib
from dataclasses import dataclass
from typing import Dict, List, Sequence, Tuple

import numpy as np

LAYOUTS: Tuple[str, ...] = (
    "dynamic_table",
    "aos_alignment_packed",
    "aos_hot_first_packed",
    "aos_split_cold_hot",
    "soa_columnar",
    "soa_compact_packed",
)

# Logical record fields: (name, size_bytes, align_bytes, temperature)
# temperature: hot/warm/cold
FIELDS: Tuple[Tuple[str, int, int, str], ...] = (
    ("id", 8, 8, "warm"),
    ("hot_a", 8, 8, "hot"),
    ("hot_b", 4, 4, "hot"),
    ("hot_c", 4, 4, "hot"),
    ("warm_a", 8, 8, "warm"),
    ("cold_a", 16, 8, "cold"),
    ("cold_b", 16, 8, "cold"),
    ("cold_c", 8, 8, "cold"),
)

L1_BYTES = 32 * 1024
L2_BYTES = 256 * 1024
L3_BYTES = 8 * 1024 * 1024
CACHE_LINE = 64

WORKLOAD_FAMILIES: Tuple[str, ...] = (
    "point_lookup",
    "scan_hot",
    "scan_mixed",
    "update_hot",
    "cold_report",
    "churn",
)


@dataclass(frozen=True)
class WorkloadSpec:
    workload_id: str
    family: str
    n_records: int
    hot_rate: float
    cold_rate: float
    write_rate: float
    sequential: float  # 0..1
    random_access: float  # 0..1
    coaccess_hot_hot: float
    coaccess_hot_cold: float
    iterations: int
    seed: int

    def as_features(self) -> Dict[str, float]:
        logical_record = sum(size for _, size, _, _ in FIELDS)
        working_set = float(self.n_records * logical_record)
        return {
            "n_records": float(self.n_records),
            "log_n_records": float(np.log2(max(2, self.n_records))),
            "hot_rate": float(self.hot_rate),
            "cold_rate": float(self.cold_rate),
            "write_rate": float(self.write_rate),
            "sequential": float(self.sequential),
            "random_access": float(self.random_access),
            "coaccess_hot_hot": float(self.coaccess_hot_hot),
            "coaccess_hot_cold": float(self.coaccess_hot_cold),
            "iterations": float(self.iterations),
            "working_set_bytes": working_set,
            "ws_over_l1": working_set / L1_BYTES,
            "ws_over_l2": working_set / L2_BYTES,
            "ws_over_l3": working_set / L3_BYTES,
        }


def _align(offset: int, align: int) -> int:
    rem = offset % align
    return offset if rem == 0 else offset + (align - rem)


def _layout_descriptor(name: str) -> Dict[str, float]:
    """Static layout properties used by both simulation and features."""
    if name not in LAYOUTS:
        raise ValueError(f"unknown layout: {name}")

    # Dynamic table: hash/array node overhead, pointer-heavy, poor locality.
    if name == "dynamic_table":
        # node: key ptr + value tag+payload + next ptr + hash = ~40, plus table overhead amortized
        stride = 96
        hot_span = 72  # hot fields spread across nodes/slots
        cold_span = 96
        padding = 24
        indirection = 2.0
        guard = 1.0
        deopt = 0.08
        split = 0.0
        packed = 0.0
    elif name == "aos_alignment_packed":
        # natural alignment but packed field order by declaration (mixed)
        offset = 0
        max_align = 1
        hot_offsets: List[int] = []
        cold_offsets: List[int] = []
        for field_name, size, align, temp in FIELDS:
            offset = _align(offset, align)
            if temp == "hot":
                hot_offsets.extend([offset, offset + size])
            if temp == "cold":
                cold_offsets.extend([offset, offset + size])
            offset += size
            max_align = max(max_align, align)
        stride = _align(offset, max_align)
        hot_span = (max(hot_offsets) - min(hot_offsets)) if hot_offsets else stride
        cold_span = (max(cold_offsets) - min(cold_offsets)) if cold_offsets else stride
        padding = stride - sum(size for _, size, _, _ in FIELDS)
        indirection = 0.0
        guard = 0.0
        deopt = 0.0
        split = 0.0
        packed = 1.0
    elif name == "aos_hot_first_packed":
        ordered = sorted(FIELDS, key=lambda f: {"hot": 0, "warm": 1, "cold": 2}[f[3]])
        offset = 0
        max_align = 1
        hot_offsets = []
        cold_offsets = []
        for field_name, size, align, temp in ordered:
            offset = _align(offset, align)
            if temp == "hot":
                hot_offsets.extend([offset, offset + size])
            if temp == "cold":
                cold_offsets.extend([offset, offset + size])
            offset += size
            max_align = max(max_align, align)
        stride = _align(offset, max_align)
        hot_span = (max(hot_offsets) - min(hot_offsets)) if hot_offsets else stride
        cold_span = (max(cold_offsets) - min(cold_offsets)) if cold_offsets else stride
        padding = stride - sum(size for _, size, _, _ in FIELDS)
        indirection = 0.0
        guard = 0.0
        deopt = 0.0
        split = 0.0
        packed = 1.0
    elif name == "aos_split_cold_hot":
        hot = [(n, s, a, t) for n, s, a, t in FIELDS if t in ("hot", "warm")]
        cold = [(n, s, a, t) for n, s, a, t in FIELDS if t == "cold"]
        def pack(group):
            off = 0
            ma = 1
            for _, size, align, _ in group:
                off = _align(off, align)
                off += size
                ma = max(ma, align)
            return _align(off, ma), off
        hot_stride, hot_used = pack(hot)
        cold_stride, cold_used = pack(cold)
        stride = hot_stride + cold_stride
        hot_span = hot_stride
        cold_span = cold_stride
        padding = (hot_stride - sum(s for _, s, _, _ in hot)) + (cold_stride - sum(s for _, s, _, _ in cold))
        indirection = 0.2  # one extra base pointer for cold block
        guard = 0.0
        deopt = 0.0
        split = 1.0
        packed = 1.0
        return {
            "stride": float(stride),
            "hot_span": float(hot_span),
            "cold_span": float(cold_span),
            "padding_bytes": float(padding),
            "indirection": float(indirection),
            "guard_penalty": float(guard),
            "deopt_risk": float(deopt),
            "split": float(split),
            "packed": float(packed),
        }
    elif name == "soa_columnar":
        # separate arrays per field, natural alignment, no packing across fields
        stride = float(sum(size for _, size, _, _ in FIELDS))  # amortized per record across columns
        hot_fields = [s for _, s, _, t in FIELDS if t == "hot"]
        cold_fields = [s for _, s, _, t in FIELDS if t == "cold"]
        hot_span = float(sum(hot_fields))
        cold_span = float(sum(cold_fields))
        padding = 0.0
        indirection = 0.1  # column base pointers
        guard = 0.0
        deopt = 0.0
        split = 1.0
        packed = 0.0
    else:  # soa_compact_packed
        # SoA but compact widths where safe (hot_b/hot_c packed as 4, ids can be 4 in this synthetic model)
        compact_sizes = {
            "id": 4, "hot_a": 8, "hot_b": 4, "hot_c": 4,
            "warm_a": 8, "cold_a": 8, "cold_b": 8, "cold_c": 4,
        }
        stride = float(sum(compact_sizes[n] for n, _, _, _ in FIELDS))
        hot_span = float(sum(compact_sizes[n] for n, _, _, t in FIELDS if t == "hot"))
        cold_span = float(sum(compact_sizes[n] for n, _, _, t in FIELDS if t == "cold"))
        padding = 0.0
        indirection = 0.1
        guard = 0.15  # guards for narrowed/packed representation
        deopt = 0.02
        split = 1.0
        packed = 1.0

    return {
        "stride": float(stride),
        "hot_span": float(hot_span),
        "cold_span": float(cold_span),
        "padding_bytes": float(padding),
        "indirection": float(indirection),
        "guard_penalty": float(guard),
        "deopt_risk": float(deopt),
        "split": float(split),
        "packed": float(packed),
    }


LAYOUT_DESCRIPTORS: Dict[str, Dict[str, float]] = {name: _layout_descriptor(name) for name in LAYOUTS}
for descriptor in LAYOUT_DESCRIPTORS.values():
    descriptor["padding_ratio"] = descriptor["padding_bytes"] / max(1.0, descriptor["stride"])


def layout_features(name: str) -> Dict[str, float]:
    d = dict(LAYOUT_DESCRIPTORS[name])
    for layout_name in LAYOUTS:
        d[f"layout_is_{layout_name}"] = 1.0 if layout_name == name else 0.0
    d["padding_ratio"] = d["padding_bytes"] / max(1.0, d["stride"])
    return d

def _cache_line_crossings(stride: float, hot_span: float, accesses_per_record: float) -> float:
    # Probability-like penalty: larger hot span/stride relative to 64B means more line crossings.
    span_lines = hot_span / CACHE_LINE
    stride_lines = stride / CACHE_LINE
    # fractional line boundary crossings per record touch
    return accesses_per_record * (0.35 * max(0.0, span_lines - 0.5) + 0.15 * max(0.0, stride_lines - 1.0))


def _working_set_penalty(working_set_bytes: float, active_bytes: float) -> float:
    # Non-linear cliffs at L1/L2/L3.
    def cliff(active: float, limit: float, slope: float) -> float:
        if active <= limit:
            return slope * (active / limit)
        over = (active - limit) / limit
        return slope + 1.8 * slope * (1.0 - np.exp(-2.2 * over)) + 0.25 * slope * over

    # blend: hot path touches active_bytes, but full working set creates pressure
    a = 0.65 * active_bytes + 0.35 * working_set_bytes
    p = cliff(a, L1_BYTES, 0.8)
    p += cliff(a, L2_BYTES, 1.4)
    p += cliff(a, L3_BYTES, 3.2)
    return float(p)


def _layout_runtime_cost(spec: WorkloadSpec, layout: str, rng: np.random.Generator) -> Dict[str, float]:
    d = LAYOUT_DESCRIPTORS[layout]
    ws = spec.as_features()["working_set_bytes"]

    hot_fields = sum(1 for _, _, _, t in FIELDS if t == "hot")
    cold_fields = sum(1 for _, _, _, t in FIELDS if t == "cold")
    warm_fields = sum(1 for _, _, _, t in FIELDS if t == "warm")
    total_fields = len(FIELDS)

    # Active bytes depend on what the workload actually touches.
    touched_fields = (
        hot_fields * spec.hot_rate
        + cold_fields * spec.cold_rate
        + warm_fields * (0.4 * spec.hot_rate + 0.2)
    )
    touched_fields = max(1.0, touched_fields)
    # approximate bytes touched per record
    avg_field = sum(size for _, size, _, _ in FIELDS) / total_fields
    active_per_record = touched_fields * avg_field
    if d["split"] > 0.5 and spec.cold_rate < 0.15:
        # split/SoA layouts avoid dragging cold bytes through hot scans
        active_per_record = max(avg_field * hot_fields, active_per_record - spec.cold_rate * d["cold_span"] * 0.2)
    active_bytes = spec.n_records * active_per_record

    base = 12.0  # ns/op baseline
    # field access cost
    access_count = spec.hot_rate * 2.2 + spec.cold_rate * 1.4 + 0.6
    stride_cost = 0.015 * d["stride"] * access_count
    hot_span_cost = 0.02 * d["hot_span"] * (spec.hot_rate * 1.5 + spec.coaccess_hot_hot)
    cold_drag = 0.012 * d["cold_span"] * spec.cold_rate
    # when coaccess hot-cold is high, split layouts pay pointer/extra-line costs
    split_penalty = d["split"] * (0.9 * spec.coaccess_hot_cold + 0.25 * spec.random_access)
    # dynamic table / indirection hurts random access and updates
    indirect = d["indirection"] * (3.5 + 4.0 * spec.random_access + 2.0 * spec.write_rate)
    # guard/deopt
    guard = d["guard_penalty"] * (2.5 + 1.5 * spec.hot_rate)
    deopt = d["deopt_risk"] * (120.0 * spec.random_access + 40.0 * spec.write_rate)

    # alignment/padding: wasted bandwidth on scans
    pad = d["padding_ratio"] * (1.8 * spec.sequential + 0.6 * spec.hot_rate) * 8.0

    # cache line crossings
    cl = _cache_line_crossings(d["stride"], d["hot_span"], access_count) * (2.5 + 1.5 * spec.random_access)

    ws_pen = _working_set_penalty(ws, active_bytes)

    # write amplification
    write = spec.write_rate * (1.2 + 0.01 * d["stride"] + 0.8 * d["indirection"] + 0.5 * d["guard_penalty"])

    # sequential scans favor compact contiguous layouts
    seq_bonus = -0.8 * spec.sequential * max(0.0, 1.2 - d["stride"] / 96.0)
    # random point lookups dislike big strides / indirection
    random_pen = spec.random_access * (0.01 * d["stride"] + 1.2 * d["indirection"])

    # small deterministic workload/layout interaction noise (not measurement noise)
    stable_hash = int.from_bytes(hashlib.sha256(f"{spec.workload_id}|{layout}".encode()).digest()[:4], "big")
    interact = 0.15 * ((stable_hash % 100) / 100.0 - 0.5)

    mean_ns = (
        base + stride_cost + hot_span_cost + cold_drag + split_penalty + indirect
        + guard + deopt + pad + cl + ws_pen + write + seq_bonus + random_pen + interact
    )
    mean_ns = float(max(5.0, mean_ns))

    # Warm-up trimmed latency distribution: lognormal around mean.
    # Heavier tail for deopt/guard/random/dynamic layouts.
    tail = 0.10 + 0.08 * spec.random_access + 0.9 * d["deopt_risk"] + 0.03 * d["indirection"]
    tail += 0.05 * max(0.0, active_bytes / L3_BYTES - 0.7)
    sigma = float(np.clip(tail, 0.05, 0.60))
    mu = float(np.log(mean_ns) - 0.5 * sigma * sigma)
    return {"mean_ns": mean_ns, "mu": mu, "sigma": sigma}


def simulate_latencies(
    spec: WorkloadSpec, layout: str, rng: np.random.Generator, n_samples: int = 96
) -> np.ndarray:
    """Return warm-up-trimmed latency samples (ns/op)."""
    dist = _layout_runtime_cost(spec, layout, rng)
    samples = rng.lognormal(mean=dist["mu"], sigma=dist["sigma"], size=n_samples)
    # trim warmup/outliers like a real benchmark harness would
    lo = np.quantile(samples, 0.05)
    hi = np.quantile(samples, 0.95)
    trimmed = samples[(samples >= lo) & (samples <= hi)]
    if trimmed.size < 8:
        trimmed = samples
    return trimmed.astype(np.float64)

def _family_base(family: str) -> Dict[str, float]:
    # rates/sizes chosen so different layouts win in different regimes
    if family == "point_lookup":
        return dict(hot_rate=0.9, cold_rate=0.05, write_rate=0.05, sequential=0.05, random_access=0.95,
                    coaccess_hot_hot=0.9, coaccess_hot_cold=0.05, n_lo=256, n_hi=8192, it=600)
    if family == "scan_hot":
        return dict(hot_rate=1.0, cold_rate=0.02, write_rate=0.02, sequential=0.95, random_access=0.05,
                    coaccess_hot_hot=0.8, coaccess_hot_cold=0.02, n_lo=4096, n_hi=262144, it=1200)
    if family == "scan_mixed":
        return dict(hot_rate=0.8, cold_rate=0.6, write_rate=0.05, sequential=0.80, random_access=0.20,
                    coaccess_hot_hot=0.6, coaccess_hot_cold=0.55, n_lo=4096, n_hi=131072, it=1000)
    if family == "update_hot":
        return dict(hot_rate=0.9, cold_rate=0.05, write_rate=0.75, sequential=0.30, random_access=0.70,
                    coaccess_hot_hot=0.8, coaccess_hot_cold=0.05, n_lo=1024, n_hi=65536, it=900)
    if family == "cold_report":
        return dict(hot_rate=0.2, cold_rate=0.95, write_rate=0.01, sequential=0.85, random_access=0.15,
                    coaccess_hot_hot=0.2, coaccess_hot_cold=0.7, n_lo=2048, n_hi=65536, it=700)
    if family == "churn":
        return dict(hot_rate=0.7, cold_rate=0.2, write_rate=0.45, sequential=0.10, random_access=0.90,
                    coaccess_hot_hot=0.7, coaccess_hot_cold=0.2, n_lo=512, n_hi=32768, it=800)
    raise ValueError(f"unknown family: {family}")


def make_workloads(
    n_per_family: int = 12,
    seed: int = 7,
    families: Sequence[str] = WORKLOAD_FAMILIES,
) -> List[WorkloadSpec]:
    rng = np.random.default_rng(seed)
    specs: List[WorkloadSpec] = []
    for family in families:
        base = _family_base(family)
        for i in range(n_per_family):
            # log-uniform sizes so we cross cache boundaries
            n_records = int(np.exp(rng.uniform(np.log(base["n_lo"]), np.log(base["n_hi"]))))
            n_records = max(64, n_records)
            jitter = lambda x, lo=0.0, hi=1.0: float(np.clip(x + rng.normal(0, 0.05), lo, hi))
            specs.append(WorkloadSpec(
                workload_id=f"{family}-{i:03d}",
                family=family,
                n_records=n_records,
                hot_rate=jitter(base["hot_rate"]),
                cold_rate=jitter(base["cold_rate"]),
                write_rate=jitter(base["write_rate"]),
                sequential=jitter(base["sequential"]),
                random_access=jitter(base["random_access"]),
                coaccess_hot_hot=jitter(base["coaccess_hot_hot"]),
                coaccess_hot_cold=jitter(base["coaccess_hot_cold"]),
                iterations=int(base["it"] * rng.uniform(0.7, 1.3)),
                seed=int(rng.integers(0, 2**31 - 1)),
            ))
    return specs


_EVAL_CACHE: Dict[Tuple[str, int, int | None], Dict[str, Dict[str, float]]] = {}


def evaluate_workload(
    spec: WorkloadSpec, n_samples: int = 96, rng_seed: int | None = None
) -> Dict[str, Dict[str, float]]:
    """Simulate all layouts for one workload; returns metrics per layout."""
    cache_key = (spec.workload_id, n_samples, rng_seed)
    cached = _EVAL_CACHE.get(cache_key)
    if cached is not None:
        return cached
    rng = np.random.default_rng(spec.seed if rng_seed is None else rng_seed)
    out: Dict[str, Dict[str, float]] = {}
    for layout in LAYOUTS:
        samples = simulate_latencies(spec, layout, rng, n_samples=n_samples)
        out[layout] = {
            "mean_ns": float(np.mean(samples)),
            "p50_ns": float(np.quantile(samples, 0.50)),
            "p95_ns": float(np.quantile(samples, 0.95)),
            "p99_ns": float(np.quantile(samples, 0.99)),
        }
    _EVAL_CACHE[cache_key] = out
    return out


def build_dataset(
    specs: Sequence[WorkloadSpec], n_samples: int = 96
) -> Tuple[List[Dict[str, object]], List[Dict[str, object]]]:
    """Return (rows, workload_summaries).

    rows: one per (workload, layout) with features + target metrics.
    workload_summaries: one per workload with oracle + per-layout means.
    """
    rows: List[Dict[str, object]] = []
    summaries: List[Dict[str, object]] = []
    for spec in specs:
        metrics = evaluate_workload(spec, n_samples=n_samples)
        means = {layout: metrics[layout]["mean_ns"] for layout in LAYOUTS}
        oracle_layout = min(LAYOUTS, key=lambda l: means[l])
        oracle_mean = means[oracle_layout]
        summaries.append({
            "workload_id": spec.workload_id,
            "family": spec.family,
            "oracle_layout": oracle_layout,
            "oracle_mean_ns": oracle_mean,
            "means": means,
            "p95s": {layout: metrics[layout]["p95_ns"] for layout in LAYOUTS},
        })
        wfeat = spec.as_features()
        for layout in LAYOUTS:
            row: Dict[str, object] = {
                "workload_id": spec.workload_id,
                "family": spec.family,
                "layout": layout,
                "target_mean_ns": means[layout],
                "target_p95_ns": metrics[layout]["p95_ns"],
                "oracle_layout": oracle_layout,
                "oracle_mean_ns": oracle_mean,
                "regret_ns": means[layout] - oracle_mean,
            }
            row.update(wfeat)
            row.update(layout_features(layout))
            rows.append(row)
    return rows, summaries
