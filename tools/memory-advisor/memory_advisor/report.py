"""Build the JSON report and enforce its advisory-only language."""

from __future__ import annotations

import re
from typing import Any, Dict, Iterator, List, Optional

from . import (
    ADVISOR_VERSION,
    FORBIDDEN_LANGUAGE,
    REPORT_SCHEMA,
)
from .checks import CheckResult
from .evidence import EvidenceSet, normalize_digest
from .features import ParsedIR
from .ranker import RankedSite, build_follow_ups

WORD_RE_CACHE = {
    word: re.compile(r"\b" + re.escape(word) + r"\b", re.IGNORECASE)
    for word in FORBIDDEN_LANGUAGE
}


def iter_strings(value: Any) -> Iterator[str]:
    """Yield every string in a nested JSON-compatible structure."""
    if isinstance(value, str):
        yield value
    elif isinstance(value, dict):
        for key, entry in value.items():
            yield str(key)
            yield from iter_strings(entry)
    elif isinstance(value, (list, tuple)):
        for entry in value:
            yield from iter_strings(entry)


def forbidden_language(report: Dict[str, Any]) -> List[str]:
    """Return forbidden words found anywhere in the report."""
    found: List[str] = []
    for text in iter_strings(report):
        for word, pattern in WORD_RE_CACHE.items():
            if pattern.search(text) and word not in found:
                found.append(word)
    return found


def language_result(report: Dict[str, Any]) -> CheckResult:
    found = forbidden_language(report)
    return CheckResult(
        name="report_language",
        ok=not found,
        detail=(
            "forbidden language in report: " + ", ".join(sorted(found))
            if found else "report uses only review and follow-up language"
        ),
    )


def build_report(
    mode: str,
    model: Dict[str, Any],
    parsed_irs: List[ParsedIR],
    evidence_set: EvidenceSet,
    ranked: List[RankedSite],
    checks: List[CheckResult],
    warnings: List[str],
    expected_digests: Dict[str, Optional[str]],
    status: str,
) -> Dict[str, Any]:
    """Assemble a deterministic, review-only report object."""
    model_information = {
        "id": model["id"],
        "kind": model["kind"],
        "learned": model["learned"],
        "digest": model["digest"],
        "calibration": model.get("calibration"),
        "training_policy": model.get("training_policy"),
        "description": model.get("description", ""),
    }
    digests = {
        "features": model["feature_digest"],
        "compiler": normalize_digest(expected_digests.get("compiler_digest")),
        "runtime": normalize_digest(expected_digests.get("runtime_digest")),
        "source": normalize_digest(expected_digests.get("source_digest")),
        "ir": {parsed.workload: parsed.digest for parsed in parsed_irs},
    }
    inputs = {
        "ir": [
            {"workload": parsed.workload, "path": parsed.source_path, "digest": parsed.digest}
            for parsed in parsed_irs
        ],
        "evidence": [record.source_path for record in evidence_set.records],
    }
    evidence_information = {
        "record_count": len(evidence_set.records),
        "finding_count": len(evidence_set.findings),
        "findings": [finding.as_dict() for finding in evidence_set.findings],
        "source_status": {
            record.source_path: {
                name: entry["status"] for name, entry in record.summary.items()
            }
            for record in evidence_set.records
        },
    }

    return {
        "version": ADVISOR_VERSION,
        "schema": REPORT_SCHEMA,
        "mode": mode,
        "status": status,
        "model": model_information,
        "digests": digests,
        "inputs": inputs,
        "evidence": evidence_information,
        "feature_names": list(model["weights"]),
        "sites": [site.as_dict(rank) for rank, site in enumerate(ranked, start=1)],
        "follow_ups": build_follow_ups(ranked, model),
        "checks": [check.as_dict() for check in checks],
        "warnings": warnings,
        "note": (
            "Advisory ranking only. Sites are ranked for review. Sites with a "
            "normalized deterministic finding need deterministic follow-up."
        ),
    }
