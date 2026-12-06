# Lua compatibility status (Phase 1 snapshot)

## Covered by automated tests
- `tests/programs/compat_core.lua` (Lua 5.4): tables/length/indexing, `ipairs`/`pairs`/`table.sort`/`table.concat`, metatables (`__index` function/table, `__newindex`, `__add`/`__eq`/`__lt`/`__le`/`__unm`/`__concat`/`__len`/`__call`/`__tostring`), closures/upvalue mutation, `pcall`/`xpcall`/`error`, coroutines (`create`/`resume`/`yield`/`status`), `collectgarbage`.
- `tests/programs51/compat_core51.lua` (Lua 5.1 mode): core arithmetic/types/metatables/pcall/coroutines/gc.
- Existing suites: `tests/programs` (41) and `tests/programs51` (24) covering closures, coroutines, errors, metatables, gc stress, stdlib, strings, tables, calls, upvalues, and codegen fast paths.

## Known gaps (observed)
- `goto` / labels: parser reports `labels are not supported yet` (Lua 5.2+ syntax; also not a 5.1 feature).
- `__gc` finalizers: not observed to fire on `collectgarbage("collect")` (needs confirmation/implementation work).
- 5.4-only features not audited yet: `<const>`/`<close>` locals, `warn`, integer `//` edge semantics vs Lua 5.4 reference, full `coroutine.close` semantics, weak tables, `__close`.
- 5.1-only/compat edge cases not audited yet: `module`/`setfenv`/`getfenv`, `arg` table behavior parity, `unpack`/`table.unpack` naming differences by mode.

## How to run
- Windows: `powershell -ExecutionPolicy Bypass -File .\tests\run.ps1`
- Linux/macOS: `sh tests/run.sh`
- Benchmarks: `powershell -ExecutionPolicy Bypass -File .\tests\bench.ps1` or `sh tests/bench.sh` (when present) against `tests/bench/*.lua`.
