"""Normalize deterministic evidence summaries.

Ground truth is limited to ASan/UBSan, LSan/Valgrind, and growth-check
failures. Raw logs are deliberately not read by the advisor.
"""

from __future__ import annotations

import json
import re
from dataclasses import dataclass, field
from datetime import datetime, timezone
from pathlib import Path
from typing import Any, Dict, List, Optional

from . import EVIDENCE_SCHEMA

ALLOWED_SOURCES = ("asan", "ubsan", "lsan", "valgrind", "growth_check")
SOURCE_STATUSES = ("clean", "findings", "unavailable")
HEX_DIGEST_RE = re.compile(r"^[0-9a-f]{32,64}$")


@dataclass
class Finding:
    """One deterministic finding supplied by an authoritative harness."""

    workload: str
    source: str
    site: Optional[str]
    kind: str
    message: str

    def as_dict(self) -> Dict[str, Any]:
        return {
            "workload": self.workload,
            "source": self.source,
            "site": self.site,
            "kind": self.kind,
            "message": self.message,
        }


@dataclass
class EvidenceRecord:
    """A validated view of one normalized evidence summary."""

    source_path: str
    workload: str
    generated_at: str
    generated_epoch: Optional[float]
    ir_digest: Optional[str]
    compiler_digest: Optional[str]
    runtime_digest: Optional[str]
    source_digest: Optional[str]
    run_status: str
    exit_code: Optional[int]
    truncated: bool
    summary: Dict[str, Dict[str, Any]]
    findings: List[Finding] = field(default_factory=list)
    problems: List[str] = field(default_factory=list)


@dataclass
class EvidenceSet:
    """All normalized evidence joined to one advisor invocation."""

    records: List[EvidenceRecord]
    findings: List[Finding]

    def for_workload(self, workload: str) -> List[EvidenceRecord]:
        return [record for record in self.records if record.workload == workload]


def normalize_digest(value: Any) -> Optional[str]:
    """Accept plain hex or `sha256:`-prefixed digests, case-insensitively."""
    if not isinstance(value, str):
        return None
    text = value.strip().lower()
    if text.startswith("sha256:"):
        text = text[len("sha256:") :]
    if HEX_DIGEST_RE.fullmatch(text) is None:
        return None
    return text


def parse_timestamp(value: Any) -> Optional[float]:
    """Parse an ISO-8601 timestamp and return a UTC epoch value."""
    if not isinstance(value, str) or not value.strip():
        return None
    text = value.strip()
    if text.endswith("Z"):
        text = text[:-1] + "+00:00"
    try:
        parsed = datetime.fromisoformat(text)
    except ValueError:
        return None
    if parsed.tzinfo is None:
        parsed = parsed.replace(tzinfo=timezone.utc)
    return parsed.astimezone(timezone.utc).timestamp()


def _empty_record(source_path: str, workload: str) -> EvidenceRecord:
    return EvidenceRecord(
        source_path=source_path,
        workload=workload,
        generated_at="",
        generated_epoch=None,
        ir_digest=None,
        compiler_digest=None,
        runtime_digest=None,
        source_digest=None,
        run_status="unknown",
        exit_code=None,
        truncated=True,
        summary={},
    )


def _read_json(source_path: Path) -> Any:
    with source_path.open("r", encoding="utf-8-sig") as handle:
        return json.load(handle)


def _normalize_summary(
    record: EvidenceRecord,
    raw_summary: Any,
) -> None:
    if not isinstance(raw_summary, dict):
        record.problems.append("summary must be an object")
        return
    for source_name, raw_entry in raw_summary.items():
        if source_name not in ALLOWED_SOURCES:
            record.problems.append(f"unknown evidence source: {source_name}")
            continue
        if not isinstance(raw_entry, dict):
            record.problems.append(f"{source_name} summary must be an object")
            continue
        status = raw_entry.get("status")
        if status not in SOURCE_STATUSES:
            record.problems.append(f"{source_name} has invalid status: {status!r}")
            continue
        raw_findings = raw_entry.get("findings", [])
        if not isinstance(raw_findings, list):
            record.problems.append(f"{source_name} findings must be an array")
            continue
        if status == "clean" and raw_findings:
            record.problems.append(f"{source_name} is clean but lists findings")
        if status == "findings" and not raw_findings:
            record.problems.append(f"{source_name} has findings status but no findings")
        if status == "unavailable" and raw_findings:
            record.problems.append(f"{source_name} is unavailable but lists findings")
        normalized_findings: List[Finding] = []
        for raw_finding in raw_findings:
            if not isinstance(raw_finding, dict):
                record.problems.append(f"{source_name} finding must be an object")
                continue
            kind = raw_finding.get("kind", "")
            message = raw_finding.get("message", "")
            if not isinstance(kind, str) or not isinstance(message, str):
                record.problems.append(f"{source_name} finding needs string kind and message")
                continue
            site = raw_finding.get("site")
            if site is not None and not isinstance(site, str):
                record.problems.append(f"{source_name} finding site must be a string")
                continue
            normalized_findings.append(Finding(
                workload=record.workload,
                source=source_name,
                site=site,
                kind=kind,
                message=message,
            ))
        record.summary[source_name] = {"status": status, "findings": normalized_findings}
        record.findings.extend(normalized_findings)


def normalize_one(source_path: str) -> EvidenceRecord:
    """Normalize one JSON summary. Structural problems stay on the record."""
    path = Path(source_path)
    if not path.is_file():
        record = _empty_record(source_path, "<missing>")
        record.problems.append("evidence file not found")
        return record

    try:
        payload = _read_json(path)
    except (OSError, ValueError) as error:
        record = _empty_record(source_path, "<malformed>")
        record.problems.append(f"malformed evidence JSON: {error}")
        return record

    if not isinstance(payload, dict):
        record = _empty_record(source_path, "<malformed>")
        record.problems.append("evidence root must be a JSON object")
        return record

    workload = payload.get("workload")
    if not isinstance(workload, str) or not workload.strip():
        workload = "<unknown>"
    record = _empty_record(source_path, workload)
    if payload.get("schema") != EVIDENCE_SCHEMA:
        record.problems.append(f"unsupported evidence schema: {payload.get('schema')!r}")

    record.generated_at = payload.get("generated_at", "")
    record.generated_epoch = parse_timestamp(record.generated_at)
    if record.generated_epoch is None:
        record.problems.append("generated_at is missing or not ISO-8601")

    for field_name in ("ir_digest", "compiler_digest", "runtime_digest", "source_digest"):
        raw_value = payload.get(field_name)
        normalized = normalize_digest(raw_value)
        setattr(record, field_name, normalized)
        if raw_value is not None and normalized is None:
            record.problems.append(f"{field_name} is not a hex digest")

    raw_run = payload.get("run")
    if not isinstance(raw_run, dict):
        record.problems.append("run must be an object")
    else:
        record.run_status = raw_run.get("status", "unknown")
        if record.run_status not in ("completed", "aborted", "timed_out", "unknown"):
            record.problems.append(f"run status is invalid: {record.run_status!r}")
        record.exit_code = raw_run.get("exit_code")
        if not isinstance(record.exit_code, int) or isinstance(record.exit_code, bool):
            record.problems.append("run exit_code must be an integer")
            record.exit_code = None
        record.truncated = bool(raw_run.get("truncated", True))

    _normalize_summary(record, payload.get("summary", {}))
    return record


def load_evidence(paths: List[str]) -> EvidenceSet:
    records = [normalize_one(path) for path in paths]
    findings = [finding for record in records for finding in record.findings]
    return EvidenceSet(records=records, findings=findings)
