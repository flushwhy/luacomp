# Architecture

Pipeline:

    .lua (+ required files) -> Lexer -> Parser -> Resolve -> Infer -> Gen (LLVM IR) -> clang+LTO + runtime -> exe

## Files

| Path | Job |
|---|---|
| `frontend/lexer.ml` | text to tokens. `Lexer.lua51` switches dialect |
| `frontend/parser.ml` | tokens to AST. Rejects syntax the dialect lacks |
| `frontend/resolve.ml` | names to locals, upvalues, statics, globals |
| `frontend/infer.ml` | numeric type inference for locals (`TInt`, `TFlt`, `TAny`) |
| `frontend/walk.ml` | finds `require("x")` calls |
| `backend/emit.ml` | low level IR helpers: slots, labels, constants |
| `backend/gen.ml` | AST to IR. Expressions, calls, statements |
| `backend/codegen.ml` | module assembly, function entry |
| `runtime/lr.h` | all runtime types and API |
| `runtime/gc.c` | conservative mark and sweep |
| `runtime/coroutine.c` | coroutines: ucontext (POSIX), fibers (Windows) |
| `runtime/table.c` | array part plus hash part |
| `runtime/value.c` | ops, metamethods, calls, errors |
| `runtime/lib_*.c` | standard library |
| `runtime/love*.c`, `love_prelude.lua` | LÖVE-compatible runtime: software renderer, input, loop, Lua-side objects |
| `runtime/love_audio*.c` | audio: WAV/OGG decoders, mixer, Windows waveOut backend, headless dump backend |
| `compiler/ui.ml`, `compiler/build.ml` | progress display, object cache, parallel compile, ThinLTO link |
| `runtime/love_win.c`, `love_null.c` | window backends: Win32, headless (scripted input, PPM screenshots) |

## Core ideas

- Value = `{tag, payload}`. 16 bytes. Lives in a stack slot.
- Function ABI: `i32 f(Closure *self, Value *args, i32 nargs)`.
  Returns result count. Results sit in `lr_R`.
- Captured locals live in GC boxes. Closure holds box pointers.
- Local function that is never reassigned and captures nothing is **static**:
  direct call, no closure object.
- Globals live in the table `lr_G`.
- Dialect flag `LUA51` is a C macro. Numbers are doubles in 5.1 mode.
- `require("a.b")` with a string literal: the driver finds `a/b.lua`, compiles it into the exe,
  and registers it in `package.preload`. No files are needed at run time.
- Inference: a local that is only ever assigned ints (or only floats) is stored as raw `i64`/`double`.
  Arithmetic, comparisons and `for` loops on such locals become plain LLVM instructions.
  Anything captured, passed as a parameter, or read from a table stays boxed (`TAny`).
  `--no-infer` turns this off, useful to compare or debug.
- Static local functions whose params and returns are all numeric get a typed entry
  (`i64 f(i64, ...)`). Calls become plain native calls. Anything that uses such a function as a
  value turns this off for it.
- Error positions: every fallible op stores a pointer to a constant site record
  `{line+file id, names}` into `lr_site`. The runtime reads it to build messages.
- Build: runtime files are compiled once per (source, flags, clang version) and cached. Core files are ThinLTO bitcode,
  library files are plain objects, so only the generated code is optimized together with the core at link time.
- `pairs`/`ipairs` loops call `lr_forin`, which iterates tables directly without a Lua call per step.
- Globals use a per-name cache (`lr_getglobal_c`). `t[i]` and `t.name` have fast paths.
- Coroutines own a separate C stack. The GC scans suspended stacks too.

## Where to add things

- New operator: `ast.ml`, `parser.ml` (binop table), `gen.ml` (`binop_fn`), `value.c`, `codegen.ml` (declaration list).
- New library function: `lib_*.c`, one `NATIVE`, one `lib_register`.
- New optimization: extend `infer.ml` (what is known) and `gen.ml` (`num`, `cond`, loops).
  Ideas: parameter types from call sites, table shape inference, inline caches for globals.
  A real LIR (SSA) would sit between `Infer` and `Gen`. Not built yet.
- LÖVE bridge: expose `love` as a table of natives in a new `lib_love.c`.

## Known limits

No goto, `load`, dynamic `require`, file io, error line numbers, weak tables, `__gc`.
GC is conservative: it scans the C stack.
