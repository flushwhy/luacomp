# Architecture

luacomp is a small pipeline. Each step hands a simpler form to the next one.

    Lua files -> Lexer -> Parser -> Resolve -> Infer -> table baking -> IR -> clang + runtime -> exe

`require("name")` is handled before parsing. The driver finds `name.lua` or `name/init.lua` beside the main file, parses it too, and bundles it into the program.

## The steps

1. `frontend/lexer.ml` turns text into tokens. A global flag switches between Lua 5.4 and 5.1.
2. `frontend/parser.ml` turns tokens into an AST. It rejects syntax the chosen dialect does not have.
3. `frontend/resolve.ml` decides what each name means: a local, an upvalue, a static local function, or a global. Captured locals are put in boxes.
4. `frontend/infer.ml` guesses which locals only hold numbers. Those locals use raw machine values instead of boxed Lua values.
5. `backend/bake.ml` serializes fully literal table constructors into compact blobs. The runtime rebuilds them with `lr_table_from_data`; anything with a call, function, or other dynamic expression keeps the normal constructor path.
6. `backend/emit.ml` and `backend/gen.ml` write LLVM IR. Most operations call the C runtime. Numeric operations can become plain LLVM instructions. Integer table reads/writes, literal string fields, and `#table` loop limits use guarded IR fast paths that fall back to the runtime whenever a metatable, miss, or non-table value makes the fast path invalid. Assignments shaped like `sum = sum + t[i]` can also keep the arithmetic in IR: both operands are guarded as numbers, the table value comes from the array or hash fast path, and any miss, metatable, or non-number takes the ordinary runtime arithmetic path. Comparisons such as `left.score < right.score` use the same guarded reads and raw integer or float comparisons when both sides are plain numbers.

A small two-argument comparator with a single relational return can also get a native side entry. The compiler emits that entry alongside the normal closure, and `table.sort` finds it through a small side table. It only handles plain numbers and plain table fields; metatables, mixed number kinds, other values, and unusual calls fall back to the ordinary Lua comparator.
7. `backend/codegen.ml` assembles the IR into one module and emits the program entry point. Function definitions are claimed by `(function id, variant)` before emission, so guarded loop bodies can queue the same function twice without producing two LLVM definitions. Conflicting claims are reported as compiler errors instead of being hidden by IR text cleanup.
8. `compiler/build.ml` compiles the runtime, links everything with clang and lld, and caches the results.

## How values work

A Lua value has a tag and a payload. It takes 16 bytes and lives in a stack slot.

A normal function receives a closure, an argument array, and an argument count. It returns the number of results. Results go into a shared array named `lr_R`.

A local function that is never reassigned and captures nothing can be *static*. The compiler calls it directly, with no closure object. If its parameters and results are all numbers, it gets a plain native signature such as `i64 f(i64, i64)`.

Globals live in one table. Each global name also has a small cache, so repeated reads skip a hash lookup.

## Type inference

Inference is deliberately narrow. It only tracks local numbers.

A local that is only ever assigned integers becomes an `i64`. A local that is only ever assigned floats becomes a `double`. Captured locals, parameters of ordinary functions, and values read from tables stay boxed. `Gt` and other comparisons on typed locals become plain LLVM comparisons. Numeric `for` loops become plain counter loops. A static numeric function call whose result is unused skips boxing the result. A loop limit of the form `#table` can use a raw integer length when the object is a plain table at runtime; otherwise the generic loop path preserves `__len`.

`--no-infer` disables all of this. That is the easiest way to compare output or debug a codegen problem.

## Errors

Every operation that can fail stores a small record in `lr_site`. The record holds the line, the file id, and up to two short names, such as `field 'enemies'`. The runtime reads this record when it builds an error message.

## Coroutines and garbage collection

A coroutine has its own C stack. Windows uses fibers. Other systems use `ucontext`. Values passed between coroutines are copied to a small transfer buffer.

The collector is conservative. It scans the C stack, the shared result array, global roots, and the stacks of suspended coroutines. Tables use an array part and an open-addressed hash part.

## Build cache

Runtime C sources are embedded into the compiler at build time. On the first build they are written to a cache folder and compiled once per source, flag set, and clang version. Core files are ThinLTO bitcode. Library files are plain objects. Only the generated program is optimized during the final link.

The final executable is cached by a digest of the generated IR, runtime sources, compiler version, toolchain flags, and dialect flags. On a hit, clang and lld are skipped entirely and the cached executable is copied to the requested output path. Set `LUACOMP_NO_CACHE=1` to disable that step.

If lld is missing, the build falls back to a normal link and prints a warning.

## Native plugins

`--plugin file` extends a build with external C code. A `.c` file is compiled with the same flags as the runtime and the extracted runtime sources on the include path, so it can `#include "lr.h"` for the Value/Table API and `lr_plugin.h` for registration. Object files and libraries (`.o .a .lib .dll .so`) are passed to the linker after the runtime objects.

A plugin registers itself with the `LR_PLUGIN(fn)` macro, which appends a record to a linked list during C static initialization. `main()` calls `lr_plugins_open()` after the standard libraries are open; each callback usually builds a module table and publishes it in `_G`. In LÖVE builds, a plugin may also set the optional `audio_mix` hook (`LR_PLUGIN_WITH_AUDIO(fn, mix_fn)` wires it up), which `lr_plugin_mix()` calls at the end of the software mixer with the final stereo stream. Plugin files are part of the executable cache key, and compiled plugin objects are keyed on the compiler version and runtime digest, so cached `plug-*.o` files rebuild when `lr.h`/`lr_plugin.h` change. `luacomp plugin-stubs` emits LuaLS `---@meta` definition files from plugin sources (doc-comment signatures, or names discovered from the registration calls) for editor autocomplete.

## LÖVE runtime

`runtime/love.c` registers the LÖVE API as native functions. `runtime/love_prelude.lua` adds the Lua-side objects for fonts, images, sounds, and sources. `lr_love_boot()` runs the prelude and `conf.lua`. `lr_love_run()` runs the main loop after the program starts.

The window layer has two backends: Win32 and a headless backend used for scripted tests. On Windows, setting `LOVE_HEADLESS`, `LOVE_FRAMES`, `LOVE_INPUT`, `LOVE_SHOT`, or `LOVE_SHOT_AT` switches the Win32 backend into the same scripted mode, so no window is created. Both paths can write PPM screenshots. Audio decodes WAV and OGG into stereo samples and mixes them in software; in headless mode `LOVE_AUDIO_DUMP` writes the mix to a raw int16 stereo file instead of opening a device.

## Known limits

No goto, `load`, dynamic `require`, file IO, weak tables, `__gc`, real SSA, or stack traces. Error line numbers depend on the stored site records, so code paths without a site report no position. The collector is conservative and can keep dead values alive by mistake.

## Where to add things

- New operator: change `ast.ml`, the operator table in `parser.ml`, `gen.ml`, `value.c`, and the declaration list in `codegen.ml`.
- New library function: add one `NATIVE` function and one `lib_register` call in a `runtime/lib_*.c` file.
- New optimization: extend what `infer.ml` can prove, then use that fact in `gen.ml`.
- New baked literal kind: change `backend/bake.ml` and `bake_value` in `runtime/table.c` together.
- New native plugin: write a `.c` file with an `LR_PLUGIN` callback and pass it with `--plugin`; see `tests/plugin` for a complete example.
- New LÖVE function: expose it from `runtime/love.c` or add a Lua wrapper in `love_prelude.lua`.
