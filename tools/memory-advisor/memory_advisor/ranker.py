"""Fixed-weight scoring and deterministic follow-up selection."""

from __future__ import annotations

import math
from dataclasses import dataclass
from typing import Any, Dict, List, Tuple

from . import FOLLOW_UP_DISPOSITION, RANKED_DISPOSITION
from .evidence import Finding
from .features import Candidate


@dataclass
class RankedSite:
    """One advisory ranking result."""

    candidate: Candidate
    score: float
    band: str
    reasons: List[str]
    disposition: str
    next_check: str
    next_check_reason: str
    finding_count: int

    def as_dict(self, rank: int) -> Dict[str, Any]:
        return {
            "rank": rank,
            "id": self.candidate.identifier,
            "workload": self.candidate.workload,
            "source": self.candidate.source_path,
            "function": self.candidate.function_name,
            "site_symbol": self.candidate.site_symbol,
            "site_line": self.candidate.site_line,
            "score": self.score,
            "band": self.band,
            "disposition": self.disposition,
            "features": dict(self.candidate.features),
            "reasons": list(self.reasons),
            "deterministic_finding_count": self.finding_count,
            "next_check": self.next_check,
            "next_check_reason": self.next_check_reason,
        }


def match_findings(candidate: Candidate, findings: List[Finding]) -> List[Finding]:
    """Join normalized findings by workload, then by emitted site symbol."""
    matched: List[Finding] = []
    for finding in findings:
        if finding.workload != candidate.workload:
            continue
        if finding.site is None or finding.site == candidate.site_symbol:
            matched.append(finding)
    return matched


def _contributions(
    candidate: Candidate,
    model: Dict[str, Any],
    finding_count: int,
) -> List[Tuple[str, int, float]]:
    effective = dict(candidate.features)
    effective["deterministic_finding"] = finding_count
    contributions: List[Tuple[str, int, float]] = []
    for feature_name, weight in model["weights"].items():
        raw_value = effective.get(feature_name, 0)
        if not isinstance(raw_value, int) or raw_value < 0:
            continue
        cap = model["caps"].get(feature_name, raw_value)
        capped_value = min(raw_value, cap)
        amount = weight * capped_value
        if amount > 0:
            contributions.append((feature_name, raw_value, amount))
    contributions.sort(key=lambda entry: (-entry[2], entry[0]))
    return contributions


def choose_band(score: float, model: Dict[str, Any]) -> str:
    bands = model["bands"]
    if score >= bands["high"]:
        return "high"
    if score >= bands["medium"]:
        return "medium"
    return "low"


def build_reasons(
    contributions: List[Tuple[str, int, float]],
    model: Dict[str, Any],
) -> List[str]:
    reason_text = model["reason_text"]
    reasons: List[str] = []
    for feature_name, raw_value, _amount in contributions[:6]:
        description = reason_text.get(feature_name, feature_name)
        reasons.append(f"{description} ({raw_value} observed)")
    if not reasons:
        reasons.append("no weighted risk feature observed; ranked for review only")
    return reasons


def choose_next_check(
    candidate: Candidate,
    matched: List[Finding],
    model: Dict[str, Any],
) -> Tuple[str, str]:
    """Select one deterministic harness to run next, never a model verdict."""
    check_text = model.get("check_text", {})
    sources = {finding.source for finding in matched}
    features = candidate.features
    source_order = ("asan", "ubsan", "lsan", "valgrind", "growth_check")
    for source in source_order:
        if source in sources:
            check = "growth-check" if source == "growth_check" else source
            return check, check_text.get(
                check, f"re-run the deterministic {source} check on this workload"
            )
    if features.get("alloc_in_loop", 0) > 0:
        return "growth-check", check_text.get("growth-check", "")
    if features.get("workload_global_retention", 0) >= 2:
        return "growth-check", check_text.get("growth-check", "")
    if any(features.get(name, 0) > 0 for name in (
        "coroutine_create", "coroutine_resume", "coroutine_yield", "coroutine_module"
    )):
        return "asan", check_text.get("asan", "")
    if features.get("mutation_seti", 0) > 0 or features.get("mutation_setindex", 0) > 0:
        return "asan", check_text.get("asan", "")
    return "asan", "no elevated feature; baseline deterministic check for ranked review"


def rank_candidates(
    candidates: List[Candidate],
    findings: List[Finding],
    model: Dict[str, Any],
) -> List[RankedSite]:
    """Score every candidate and attach advisory disposition and follow-up."""
    ranked: List[RankedSite] = []
    for candidate in candidates:
        matched = match_findings(candidate, findings)
        contributions = _contributions(candidate, model, len(matched))
        raw_score = sum(amount for _name, _value, amount in contributions)
        score = round(1.0 - math.exp(-raw_score), 6) if raw_score > 0 else 0.0
        disposition = (
            FOLLOW_UP_DISPOSITION if matched else RANKED_DISPOSITION
        )
        next_check, next_reason = choose_next_check(candidate, matched, model)
        ranked.append(RankedSite(
            candidate=candidate,
            score=score,
            band=choose_band(score, model),
            reasons=build_reasons(contributions, model),
            disposition=disposition,
            next_check=next_check,
            next_check_reason=next_reason,
            finding_count=len(matched),
        ))

    ranked.sort(key=lambda site: (-site.score, site.candidate.identifier))
    return ranked


def build_follow_ups(ranked: List[RankedSite], model: Dict[str, Any]) -> List[Dict[str, Any]]:
    """Group recommended deterministic checks across ranked sites."""
    grouped: Dict[str, Dict[str, Any]] = {}
    for site in ranked:
        entry = grouped.setdefault(site.next_check, {
            "check": site.next_check,
            "reason": site.next_check_reason,
            "site_count": 0,
            "example_sites": [],
        })
        entry["site_count"] += 1
        if len(entry["example_sites"]) < 5:
            entry["example_sites"].append(site.candidate.identifier)
    check_text = model.get("check_text", {})
    follow_ups = []
    for check in sorted(grouped):
        entry = grouped[check]
        entry["reason"] = check_text.get(check, entry["reason"])
        follow_ups.append(entry)
    return follow_ups
