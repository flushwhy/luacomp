"""Command-line entry point for the offline memory-risk advisor."""

from __future__ import annotations

import argparse
import hashlib
import json
import os
import sys
from pathlib import Path
from typing import Any, Dict, List, Optional

from . import MODEL_SCHEMA
from .checks import CheckResult, evaluate_strict
from .evidence import load_evidence, parse_timestamp
from .features import extract_candidates, parse_ir
from .model import ModelError, load_model
from .ranker import rank_candidates
from .report import build_report, language_result

VALID_MODES = ("off", "rank", "strict")
DEFAULT_MODEL = Path(__file__).resolve().parents[1] / "models" / "fixed-weights-v1.json"


def resolve_mode(cli_mode: Optional[str]) -> str:
    """`off` is the default; the compiler never reads this variable."""
    if cli_mode is not None:
        return cli_mode.strip().lower()
    environment_value = os.environ.get("LUACOMP_MEMORY_ADVISOR", "")
    return environment_value.strip().lower() or "off"


def build_parser() -> argparse.ArgumentParser:
    parser = argparse.ArgumentParser(
        prog="memory-advisor.py",
        description=(
            "Offline advisor that ranks emitted IR sites for review. "
            "It is never a correctness authority."
        ),
    )
    subparsers = parser.add_subparsers(dest="command", required=True)

    analyze = subparsers.add_parser("analyze", aliases=["rank"], help="write a JSON ranking report")
    analyze.add_argument("--ir", action="append", required=True, help="emitted LLVM IR text file")
    analyze.add_argument("--workload", action="append", default=[], help="name for one IR file")
    analyze.add_argument("--evidence", action="append", default=[], help="normalized evidence JSON")
    analyze.add_argument("--model", default=str(DEFAULT_MODEL))
    analyze.add_argument("--out", required=True, help="report output path")
    analyze.add_argument("--mode", choices=VALID_MODES, help="override LUACOMP_MEMORY_ADVISOR")
    analyze.add_argument("--compiler-digest")
    analyze.add_argument("--runtime-digest")
    analyze.add_argument("--source-digest")
    analyze.add_argument("--now", help="ISO-8601 reference time for reproducible strict checks")

    validate = subparsers.add_parser("validate-model", help="validate the model artifact")
    validate.add_argument("--model", default=str(DEFAULT_MODEL))
    validate.add_argument("--mode", choices=VALID_MODES)
    return parser


def _workload_names(arguments: argparse.Namespace) -> List[str]:
    names = list(arguments.workload)
    while len(names) < len(arguments.ir):
        names.append(Path(arguments.ir[len(names)]).stem)
    return names[: len(arguments.ir)]


def _warnings(evidence_set: Any, arguments: argparse.Namespace) -> List[str]:
    warnings: List[str] = []
    if not arguments.evidence:
        warnings.append("no normalized evidence supplied; sites are ranked for review only")
    for record in evidence_set.records:
        for problem in record.problems:
            warnings.append(f"{record.source_path}: {problem}")
        if record.run_status != "completed" or record.exit_code not in (0, None) or record.truncated:
            warnings.append(f"{record.source_path}: abnormal run recorded in evidence")
    if evidence_set.findings:
        warnings.append(
            f"{len(evidence_set.findings)} deterministic finding(s) in normalized evidence"
        )
    return warnings


def _write_report(report: Dict[str, Any], output_path: str) -> None:
    destination = Path(output_path)
    destination.parent.mkdir(parents=True, exist_ok=True)
    encoded = json.dumps(report, indent=2, sort_keys=True) + "\n"
    destination.write_text(encoded, encoding="utf-8")


def _command_validate(arguments: argparse.Namespace, mode: str) -> int:
    if mode == "off":
        return 0
    model = load_model(arguments.model)
    summary = {
        "schema": MODEL_SCHEMA,
        "id": model["id"],
        "kind": model["kind"],
        "learned": model["learned"],
        "model_digest": model["digest"],
        "feature_digest": model["feature_digest"],
        "status": "artifact_valid",
    }
    print(json.dumps(summary, sort_keys=True))
    return 0


def _command_analyze(arguments: argparse.Namespace, mode: str) -> int:
    model = load_model(arguments.model)
    workload_names = _workload_names(arguments)
    parsed_irs = []
    for source_path, workload in zip(arguments.ir, workload_names):
        ir_path = Path(source_path)
        if not ir_path.is_file():
            raise ModelError(f"IR file not found: {ir_path}")
        ir_bytes = ir_path.read_bytes()
        text = ir_bytes.decode("utf-8")
        digest = hashlib.sha256(ir_bytes).hexdigest()
        parsed_irs.append(parse_ir(text, workload, str(ir_path), digest))

    evidence_set = load_evidence(arguments.evidence)
    candidates = [
        candidate for parsed in parsed_irs
        for candidate in extract_candidates(parsed, model)
    ]
    ranked = rank_candidates(candidates, evidence_set.findings, model)
    warnings = _warnings(evidence_set, arguments)
    expected_digests = {
        "compiler_digest": arguments.compiler_digest,
        "runtime_digest": arguments.runtime_digest,
        "source_digest": arguments.source_digest,
    }
    now_epoch = parse_timestamp(arguments.now) if arguments.now else None

    checks: List[CheckResult] = []
    if mode == "strict":
        checks = evaluate_strict(
            parsed_irs, evidence_set, ranked, model, expected_digests, now_epoch
        )
        status = (
            "strict_checks_failed" if any(not check.ok for check in checks)
            else "strict_checks_completed"
        )
    else:
        status = "report_written"

    report = build_report(
        mode, model, parsed_irs, evidence_set, ranked, checks, warnings,
        expected_digests, status,
    )
    language_check = language_result(report)
    report["checks"].append(language_check.as_dict())
    if not language_check.ok:
        status = "strict_checks_failed" if mode == "strict" else "report_invalid"
        report["status"] = status
    _write_report(report, arguments.out)

    if mode == "strict" and status == "strict_checks_failed":
        return 1
    return 0


def main(argv: Optional[List[str]] = None) -> int:
    arguments = build_parser().parse_args(argv)
    try:
        mode = resolve_mode(arguments.mode)
        if mode not in VALID_MODES:
            raise ModelError(f"invalid advisor mode: {mode!r}")
        if mode == "off":
            return 0
        if arguments.command == "validate-model":
            return _command_validate(arguments, mode)
        return _command_analyze(arguments, mode)
    except (ModelError, OSError, ValueError) as error:
        print(f"memory-advisor: {error}", file=sys.stderr)
        return 2
