"""LuaComp Intelligence starter package (external research and training only).

Training stays outside `luacomp build`. Local research schemas
(`luacomp.features/v1`, `luacomp.dataset/v1`) may carry a local SHA-256
`source_digest`; shared telemetry (`luacomp.telemetry/v1`) rejects it.
"""

FEATURES_SCHEMA = "luacomp.features/v1"
DATASET_SCHEMA = "luacomp.dataset/v1"
MODEL_SCHEMA = "luacomp.intelligence.model/v1"
TELEMETRY_SCHEMA = "luacomp.telemetry/v1"

TELEMETRY_EXCLUDED_FIELDS = frozenset(
    {
        "source_digest",
        "file_name",
        "file_path",
        "directory_path",
        "path",
        "username",
        "home_dir",
        "hostname",
        "machine_name",
        "repo_url",
        "project_name",
        "env",
        "env_vars",
        "raw_cli_args",
        "cli_args",
        "argv",
        "secret",
        "credential",
        "access_token",
        "private_key",
        "raw_error_text",
        "error_message",
        "lua_source",
        "source",
        "llvm_ir",
        "binary",
        "program_output",
        "hardware_id",
        "advertising_id",
        "user_id",
        "cross_project_id",
        "consent_id",
    }
)
