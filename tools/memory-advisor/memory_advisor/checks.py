"""Extra deterministic checks used only by strict mode.

These checks validate evidence and features. Passing them is not model
approval and never declares the program safe.
"""

from __future__ import annotations

import time
from dataclasses import dataclass
from pathlib import Path
from typing import Any, Dict, List, Optional, Sequence

from .evidence import EvidenceSet, normalize_digest
from .features import ParsedIR
from .ranker import RankedSite


@dataclass
class CheckResult:
    """One fail-closed strict check."""

    name: str
    ok: bool
    detail: str

    def as_dict(self) -> Dict[str, Any]:
        return {"name": self.name, "ok": self.ok, "detail": self.detail}


def _digest_matches(left: Optional[str], right: Optional[str]) -> bool:
    left_text = normalize_digest(left)
    right_text = normalize_digest(right)
    return left_text is not None and left_text == right_text


def _detail(items: Sequence[str], limit: int = 6) -> str:
    shown = list(items[:limit])
    if len(items) > limit:
        shown.append(f"and {len(items) - limit} more")
    return "; ".join(shown)


def evaluate_strict(
    parsed_irs: List[ParsedIR],
    evidence_set: EvidenceSet,
    ranked: List[RankedSite],
    model: Dict[str, Any],
    expected_digests: Dict[str, Optional[str]],
    now_epoch: Optional[float] = None,
) -> List[CheckResult]:
    """Run each deterministic check and keep all failures visible."""
    strict_settings = model.get("strict", {})
    tolerance = float(strict_settings.get("timestamp_tolerance_seconds", 120))
    max_age_seconds = float(strict_settings.get("max_evidence_age_days", 30)) * 86400.0
    reference_time = time.time() if now_epoch is None else now_epoch
    known_workloads = {parsed.workload for parsed in parsed_irs}
    parsed_by_workload = {parsed.workload: parsed for parsed in parsed_irs}
    results: List[CheckResult] = []

    missing_workloads: List[str] = []
    for workload in sorted(known_workloads):
        if not evidence_set.for_workload(workload):
            missing_workloads.append(workload)
    results.append(CheckResult(
        name="evidence_present",
        ok=not missing_workloads,
        detail=(
            "missing evidence for: " + _detail(missing_workloads)
            if missing_workloads else "evidence present for every workload"
        ),
    ))

    unknown_workloads = sorted({
        record.workload for record in evidence_set.records
        if record.workload not in known_workloads
    })
    results.append(CheckResult(
        name="evidence_joined",
        ok=not unknown_workloads,
        detail=(
            "unknown workload in evidence: " + _detail(unknown_workloads)
            if unknown_workloads else "every evidence record joins a workload"
        ),
    ))

    structural_problems = [
        f"{record.source_path}: {problem}"
        for record in evidence_set.records for problem in record.problems
    ]
    results.append(CheckResult(
        name="evidence_schema",
        ok=not structural_problems,
        detail=(
            _detail(structural_problems)
            if structural_problems else "all evidence summaries are well formed"
        ),
    ))

    freshness_problems: List[str] = []
    for record in evidence_set.records:
        parsed = parsed_by_workload.get(record.workload)
        if parsed is None:
            continue
        if record.generated_epoch is None:
            freshness_problems.append(f"{record.source_path}: missing timestamp")
            continue
        if reference_time - record.generated_epoch > max_age_seconds:
            freshness_problems.append(f"{record.source_path}: evidence exceeds the allowed age")
        if record.generated_epoch > reference_time + tolerance:
            freshness_problems.append(f"{record.source_path}: evidence timestamp is in the future")
        if not _digest_matches(record.ir_digest, parsed.digest):
            freshness_problems.append(f"{record.source_path}: IR digest mismatch")
        source_path = Path(parsed.source_path)
        if source_path.is_file():
            source_mtime = source_path.stat().st_mtime
            if record.generated_epoch + tolerance < source_mtime:
                freshness_problems.append(f"{record.source_path}: evidence predates the IR file")
    results.append(CheckResult(
        name="evidence_fresh",
        ok=not freshness_problems,
        detail=(
            _detail(freshness_problems)
            if freshness_problems else "evidence is fresh and IR digests match"
        ),
    ))

    digest_problems: List[str] = []
    for record in evidence_set.records:
        for field_name in ("compiler_digest", "runtime_digest", "source_digest"):
            expected = expected_digests.get(field_name)
            if expected is None:
                continue
            actual = getattr(record, field_name)
            if not _digest_matches(actual, expected):
                digest_problems.append(f"{record.source_path}: {field_name} mismatch")
    results.append(CheckResult(
        name="digests_consistent",
        ok=not digest_problems,
        detail=(
            _detail(digest_problems)
            if digest_problems else "supplied compiler, runtime, and source digests agree"
        ),
    ))

    run_problems: List[str] = []
    for record in evidence_set.records:
        if record.run_status != "completed":
            run_problems.append(f"{record.source_path}: run status {record.run_status}")
        if record.exit_code != 0:
            run_problems.append(f"{record.source_path}: exit code {record.exit_code}")
        if record.truncated:
            run_problems.append(f"{record.source_path}: truncated summary")
    results.append(CheckResult(
        name="run_normal",
        ok=not run_problems,
        detail=(
            _detail(run_problems)
            if run_problems else "all recorded runs completed normally"
        ),
    ))

    range_problems: List[str] = []
    limits = model.get("limits", {})
    for site in ranked:
        observed = dict(site.candidate.features)
        observed["deterministic_finding"] = site.finding_count
        for feature_name, value in observed.items():
            limit = limits.get(feature_name)
            if not isinstance(value, int) or value < 0:
                range_problems.append(f"{site.candidate.identifier}: {feature_name} is invalid")
            elif limit is not None and value > limit:
                range_problems.append(
                    f"{site.candidate.identifier}: {feature_name} is {value} above limit {limit}"
                )
    results.append(CheckResult(
        name="features_in_range",
        ok=not range_problems,
        detail=(
            _detail(range_problems)
            if range_problems else "all features are within the artifact ranges"
        ),
    ))

    finding_details = [
        f"{finding.workload}/{finding.source}: {finding.kind}"
        for finding in evidence_set.findings
    ]
    results.append(CheckResult(
        name="deterministic_findings_absent",
        ok=not finding_details,
        detail=(
            "deterministic findings still fail regardless of score: " + _detail(finding_details)
            if finding_details else "no normalized deterministic findings in evidence"
        ),
    ))

    return results
