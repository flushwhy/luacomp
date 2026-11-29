"""Extract explainable memory-risk features from emitted LLVM IR text.

Only textual, deterministic shapes are used. No compiler or LLVM pass is
involved, and the IR itself is never modified.
"""

from __future__ import annotations

import hashlib
import re
from dataclasses import dataclass, field
from pathlib import Path
from typing import Any, Dict, List, Optional, Set, Tuple

LABEL_RE = re.compile(r"^([A-Za-z0-9_.$-]+):\s*$")
DEFINE_RE = re.compile(r"^define\s+[^@]*@([A-Za-z0-9_.$-]+)\s*\(")
CALL_RE = re.compile(r"call\s+[^@\n]*@(lr_[A-Za-z0-9_]+)\s*\(")
SITE_RE = re.compile(r"store\s+ptr\s+@(s\d+)\s*,\s*ptr\s+@lr_site")
STRING_CONST_RE = re.compile(r'^@([A-Za-z0-9_.$-]+)\s*=[^"]*c"((?:[^"\\]|\\.)*)"')
CONST_VALUE_RE = re.compile(r"^@(k\d+)\s*=.*?\bptr\s+@([A-Za-z0-9_.$-]+)")
GLOBAL_REF_RE = re.compile(r"@([A-Za-z0-9_.$-]+)")
GC_SYMBOL_RE = re.compile(r"@(gc\d+)")
VALUE_REF_RE = re.compile(r"%([A-Za-z0-9_.$-]+)")

ALLOC_HELPERS = {
    "lr_box_new": "alloc_box",
    "lr_closure_new": "alloc_closure",
    "lr_table_new": "alloc_table",
    "lr_table_from_data": "alloc_table_from_data",
}
MUTATION_HELPERS = {
    "lr_table_seti": "mutation_seti",
    "lr_table_rawset": "mutation_rawset",
    "lr_setindex": "mutation_setindex",
}
RESULT_HELPERS = {
    "lr_ret_array": "ret_array",
    "lr_ret_spread": "ret_spread",
    "lr_call_ext": "call_ext",
    "lr_va_get": "va_get",
    "lr_result": "result",
}
GLOBAL_HELPERS = {
    "lr_getglobal_c": "global_get",
    "lr_setglobal_c": "global_set",
    "lr_register_module": "module_register",
}
FALLIBLE_HELPERS = {
    "lr_call",
    "lr_call_ext",
    "lr_index",
    "lr_setindex",
    "lr_table_seti",
    "lr_table_rawset",
    "lr_getglobal_c",
    "lr_add",
    "lr_sub",
    "lr_mul",
    "lr_div",
    "lr_idiv",
    "lr_mod",
    "lr_pow",
    "lr_concat",
}
COROUTINE_TEXTS = {
    "create": "coroutine_create",
    "resume": "coroutine_resume",
    "yield": "coroutine_yield",
    "coroutine": "coroutine_module",
}


@dataclass
class BlockInfo:
    """One basic block of emitted IR, located by absolute line numbers."""

    label: str
    start_line: int
    end_line: int
    lines: List[str] = field(default_factory=list)


@dataclass
class FunctionInfo:
    """One emitted function definition."""

    name: str
    start_line: int
    blocks: List[BlockInfo] = field(default_factory=list)

    @property
    def end_line(self) -> int:
        if not self.blocks:
            return self.start_line
        return self.blocks[-1].end_line


@dataclass
class SiteOccurrence:
    """One `store ptr @sN, ptr @lr_site` line."""

    symbol: str
    line: int
    function_index: int


@dataclass
class ParsedIR:
    """Deterministic view of one emitted IR file."""

    workload: str
    source_path: str
    digest: str
    lines: List[str]
    functions: List[FunctionInfo]
    site_occurrences: List[SiteOccurrence]
    loop_lines: Set[int]
    loop_count: int
    constant_symbols: Dict[str, str]
    gc_symbols: Set[str]

    @property
    def allocation_lines(self) -> List[int]:
        found: List[int] = []
        for number, line in enumerate(self.lines, start=1):
            if any(helper in line for helper in ALLOC_HELPERS):
                found.append(number)
        return found


@dataclass
class Candidate:
    """One ranked site. Every score is advisory, never a verdict."""

    identifier: str
    workload: str
    source_path: str
    site_symbol: Optional[str]
    site_line: int
    function_name: str
    features: Dict[str, int]


def decode_ir_string(raw: str) -> str:
    """Decode the escape subset used by luacomp string constants."""
    pieces: List[str] = []
    position = 0
    simple_escapes = {"n": "\n", "r": "\r", "t": "\t", "\\": "\\", '"': '"'}
    while position < len(raw):
        character = raw[position]
        if character == "\\" and position + 2 < len(raw):
            digits = raw[position + 1 : position + 3]
            if all(digit in "0123456789abcdefABCDEF" for digit in digits):
                byte_value = int(digits, 16)
                if byte_value == 0:
                    break
                pieces.append(chr(byte_value))
                position += 3
                continue
        if character == "\\" and position + 1 < len(raw):
            marker = raw[position + 1]
            pieces.append(simple_escapes.get(marker, marker))
            position += 2
            continue
        pieces.append(character)
        position += 1
    return "".join(pieces)


def parse_ir(
    text: str,
    workload: str,
    source_path: str,
    digest: Optional[str] = None,
) -> ParsedIR:
    """Parse declarations, functions, blocks, and site stores from IR text."""
    lines = text.splitlines()
    functions: List[FunctionInfo] = []
    site_occurrences: List[SiteOccurrence] = []
    constant_symbols: Dict[str, str] = {}
    string_symbols: Dict[str, str] = {}
    gc_symbols: Set[str] = set()
    current_function: Optional[FunctionInfo] = None
    current_block: Optional[BlockInfo] = None
    function_index = -1

    for number, line in enumerate(lines, start=1):
        string_match = STRING_CONST_RE.match(line)
        if string_match:
            string_symbols[string_match.group(1)] = decode_ir_string(string_match.group(2))
        value_match = CONST_VALUE_RE.match(line)
        if value_match:
            target_text = string_symbols.get(value_match.group(2))
            if target_text is not None:
                constant_symbols[value_match.group(1)] = target_text
        gc_symbols.update(GC_SYMBOL_RE.findall(line))

        definition_match = DEFINE_RE.match(line)
        if definition_match:
            current_function = FunctionInfo(definition_match.group(1), number)
            functions.append(current_function)
            function_index = len(functions) - 1
            current_block = None
            continue
        if current_function is None:
            continue
        if line.startswith("}"):
            current_block = None
            current_function = None
            continue

        label_match = LABEL_RE.match(line)
        if label_match:
            current_block = BlockInfo(label_match.group(1), number, number)
            current_function.blocks.append(current_block)
            continue
        if current_block is None:
            continue

        current_block.lines.append(line)
        current_block.end_line = number
        site_match = SITE_RE.search(line)
        if site_match:
            site_occurrences.append(SiteOccurrence(site_match.group(1), number, function_index))

    loop_lines, loop_count = find_loop_lines(functions)
    if digest is None:
        digest = hashlib.sha256(text.encode("utf-8")).hexdigest()
    return ParsedIR(
        workload=workload,
        source_path=source_path,
        digest=digest,
        lines=lines,
        functions=functions,
        site_occurrences=site_occurrences,
        loop_lines=loop_lines,
        loop_count=loop_count,
        constant_symbols=constant_symbols,
        gc_symbols=gc_symbols,
    )


def find_loop_lines(functions: List[FunctionInfo]) -> Tuple[Set[int], int]:
    """Find textual backedges and mark their blocks as loop bodies.

    LLVM labels are emitted in a stable order, so a branch to an earlier label
    is a backedge. This is a review heuristic, not control-flow proof.
    """
    loop_lines: Set[int] = set()
    loop_count = 0
    for function in functions:
        label_positions = {
            block.label: position for position, block in enumerate(function.blocks)
        }
        for source_position, block in enumerate(function.blocks):
            for line in block.lines:
                if "br " not in line and "switch " not in line:
                    continue
                for label in VALUE_REF_RE.findall(line):
                    target_position = label_positions.get(label)
                    if target_position is None or target_position > source_position:
                        continue
                    loop_count += 1
                    for position in range(target_position, source_position + 1):
                        loop_block = function.blocks[position]
                        for number in range(loop_block.start_line, loop_block.end_line + 1):
                            loop_lines.add(number)
    return loop_lines, loop_count


def coroutine_feature(line: str, constant_symbols: Dict[str, str]) -> Optional[str]:
    """Recognize coroutine shapes through their emitted string-key constants."""
    for symbol in GLOBAL_REF_RE.findall(line):
        text = constant_symbols.get(symbol)
        if text in COROUTINE_TEXTS:
            return COROUTINE_TEXTS[text]
    return None


def count_window(parsed: ParsedIR, start_line: int, end_line: int) -> Dict[str, int]:
    """Count IR shapes in an inclusive line window."""
    features: Dict[str, int] = {}
    for number in range(start_line, end_line + 1):
        if number > len(parsed.lines):
            break
        line = parsed.lines[number - 1]
        for helper in CALL_RE.findall(line):
            allocation_name = ALLOC_HELPERS.get(helper)
            if allocation_name is not None:
                features[allocation_name] = features.get(allocation_name, 0) + 1
                if number in parsed.loop_lines:
                    features["alloc_in_loop"] = features.get("alloc_in_loop", 0) + 1
                continue
            if helper.startswith("lr_table_append_"):
                features["mutation_append"] = features.get("mutation_append", 0) + 1
                continue
            mutation_name = MUTATION_HELPERS.get(helper)
            if mutation_name is not None:
                features[mutation_name] = features.get(mutation_name, 0) + 1
                continue
            result_name = RESULT_HELPERS.get(helper)
            if result_name is not None:
                features[result_name] = features.get(result_name, 0) + 1
            global_name = GLOBAL_HELPERS.get(helper)
            if global_name is not None:
                features[global_name] = features.get(global_name, 0) + 1
            if helper in FALLIBLE_HELPERS:
                features["fallible_after_site"] = features.get("fallible_after_site", 0) + 1
            if helper == "lr_call_ext":
                features["call_ext_after_site"] = features.get("call_ext_after_site", 0) + 1
        coroutine_name = coroutine_feature(line, parsed.constant_symbols)
        if coroutine_name is not None:
            features[coroutine_name] = features.get(coroutine_name, 0) + 1
    return features


def workload_features(parsed: ParsedIR) -> Dict[str, int]:
    """Summarize workload-wide shapes without using any raw log text."""
    global_count = sum(1 for line in parsed.lines if any(
        helper in line for helper in GLOBAL_HELPERS
    ))
    return {
        "workload_total_allocations": len(parsed.allocation_lines),
        "workload_total_sites": len(parsed.site_occurrences),
        "workload_global_retention": global_count + len(parsed.gc_symbols),
        "workload_loop_count": parsed.loop_count,
    }


def extract_candidates(parsed: ParsedIR, model: Dict[str, Any]) -> List[Candidate]:
    """Build one candidate per emitted error site, with stable identifiers."""
    feature_names = list(model["weights"])
    shared = workload_features(parsed)
    candidates: List[Candidate] = []

    for function_index, function in enumerate(parsed.functions):
        occurrences = sorted(
            (site for site in parsed.site_occurrences if site.function_index == function_index),
            key=lambda site: site.line,
        )
        if occurrences:
            for position, site in enumerate(occurrences):
                next_line = (
                    occurrences[position + 1].line
                    if position + 1 < len(occurrences)
                    else function.end_line
                )
                local = count_window(parsed, site.line, next_line)
                local["error_site_in_loop"] = int(site.line in parsed.loop_lines)
                features = {name: 0 for name in feature_names}
                features.update(local)
                features.update(shared)
                identifier = f"{parsed.workload}::{site.symbol}@{site.line}"
                candidates.append(Candidate(
                    identifier=identifier,
                    workload=parsed.workload,
                    source_path=parsed.source_path,
                    site_symbol=site.symbol,
                    site_line=site.line,
                    function_name=function.name,
                    features=features,
                ))
            continue

        allocation_lines = [
            number for number in parsed.allocation_lines
            if function.start_line <= number <= function.end_line
        ]
        for line in allocation_lines[:8]:
            local = count_window(parsed, line, min(line + 40, function.end_line))
            features = {name: 0 for name in feature_names}
            features.update(local)
            features.update(shared)
            identifier = f"{parsed.workload}::alloc@{line}"
            candidates.append(Candidate(
                identifier=identifier,
                workload=parsed.workload,
                source_path=parsed.source_path,
                site_symbol=None,
                site_line=line,
                function_name=function.name,
                features=features,
            ))

    candidates.sort(key=lambda candidate: candidate.identifier)
    return candidates
