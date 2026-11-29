"""Offline Stage 8 memory-risk advisor.

The advisor ranks LLVM IR sites for human review. It never declares safety,
suppresses findings, changes emitted IR, or approves a build.
"""

ADVISOR_VERSION = "1.0"
REPORT_SCHEMA = "luacomp.memory-advisor.report/v1"
EVIDENCE_SCHEMA = "luacomp.memory-advisor.evidence/v1"
MODEL_SCHEMA = "luacomp.memory-advisor.model/v1"

RANKED_DISPOSITION = "ranked for review"
FOLLOW_UP_DISPOSITION = "needs deterministic follow-up"

FORBIDDEN_LANGUAGE = ("safe", "safety", "approve", "approved", "approval", "guaranteed")
