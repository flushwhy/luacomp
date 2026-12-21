# luacomp

luacomp turns Lua into a native program.

It reads Lua 5.4 or Lua 5.1, writes LLVM IR, and uses clang to build an executable. The runtime is written in C. This is a side project and an early beta, not production software.

## Install

Windows, in PowerShell:

    winget install --id=MartinStorsjo.LLVM-MinGW.UCRT -e
    winget install OCaml.opam
    opam install dune
    build.bat
    tests\run.bat

Open a new terminal after installing so PATH updates. Use the UCRT build of LLVM-MinGW, because its number output matches Lua. If `build.bat` cannot find the Visual Studio libraries, run it from the "x64 Native Tools Command Prompt for VS 2022".

Linux:

    sudo apt install ocaml-nox ocaml-dune clang lld
    make
    make test

## Build a program

    luacomp build game.lua -o game

On Windows the output is `game.exe`. Pick an optimization level with `-O0`, `-O1`, `-O2` (default), or `-O3`.

Other commands:

    luacomp build game.lua --target x86_64-w64-mingw32   # cross-compile from Linux
    luacomp emit-ir game.lua                            # print the LLVM IR
    luacomp build game.lua --keep-ir                    # also save game.ll
    luacomp doctor                                      # check the toolchain
    luacomp clean-cache                                 # delete cached objects

## Native plugins

C SDKs can be linked into the executable and exposed to Lua with `--plugin`:

    luacomp build game.lua --plugin audio_glue.c --plugin phonon.lib -o game

`--plugin` accepts a `.c` file (compiled with the runtime's flags, with `lr.h`
and `lr_plugin.h` available) or a library (`.o`, `.a`, `.lib`, `.dll`, `.so`)
passed to the linker. A plugin registers itself with the `LR_PLUGIN(fn)` macro
from `lr_plugin.h`; `fn` runs once at startup after the standard libraries are
open and usually publishes a module table as a global:

    #include "lr.h"
    #include "lr_plugin.h"

    NATIVE(sa_create) { ... return ret1(NUMI(handle)); }

    static void sa_open(void) {
      Table *t = table_new(0, 4);
      lib_register(t, "create", sa_create);
      Value v = tab_v(t);
      table_setstr(lr_G, str_cstr("steamaudio"), &v);
    }

    LR_PLUGIN(sa_open)

Plugin state lives in the plugin's own C structs and is passed to Lua as
integer handles, the same way `love.audio` sources work. In LÖVE builds a
plugin may also set the optional `audio_mix` hook to receive the final mixed
stereo stream each frame; `LR_PLUGIN_WITH_AUDIO(fn, mix_fn)` registers the
callback and the hook in one line (`LR_PLUGIN(fn)` keeps working). See
`tests/plugin` for a complete buildable example. There is no runtime DLL
loading: plugins are compiled and linked into the executable at build time.

### LuaLS stubs for plugin autocomplete

Generate lua-language-server definition files for a plugin's Lua API:

    luacomp plugin-stubs --plugin audio_glue.c -o .luacomp/stubs

Each `--plugin` C file gets a `---@meta` stub named after the file
(`.luacomp/stubs/audio_glue.lua`) declaring the registered module and its
functions. Doc comments above a `NATIVE` function or its `lib_register` call
add full signatures; unannotated plugins still get name-only stubs:

    /// @field play(handle: number, volume: number): boolean
    NATIVE(ag_play) { ... }

Point lua-language-server at the folder in `.luarc.json` for instant
autocomplete in Neovim or VS Code:

    { "workspace.library": [".luacomp/stubs"] }

Build progress has a plain mode: use `--plain`, set `NO_COLOR=1`, or set `LUACOMP_ASCII=1` if symbols look wrong. Use `--verbose` to see every clang command.

The first build takes a few seconds. Later builds are faster because runtime objects and final executables are cached; an unchanged rebuild only parses the Lua and copies the cached program. Static literal tables are also baked into compact data before IR generation, which greatly reduces clang and lld work. The cache lives in `%LOCALAPPDATA%\luacomp` on Windows and `~/.cache/luacomp` elsewhere. Set `LUACOMP_CACHE` to move it, or `LUACOMP_NO_CACHE=1` to bypass the executable cache.

An opt-in profile can guide optional fast paths. Build a training binary with `LUACOMP_PROFILE=profile.txt`, run a representative workload, then build with `LUACOMP_ADVISOR=auto LUACOMP_PROFILE=profile.txt`. Profiles carry a version and source digest; stale or malformed files warn and fall back to today's emission. `LUACOMP_ADVISOR=conservative` disables optional shortcuts without a profile. None of this changes Lua semantics: every decision keeps the canonical runtime helpers and their guards. Normal builds do not pay for counters.

Offline advisor models can also be exported as `luacomp.advisor_model/v1` JSON with `python tools/advisors/export_artifact.py ridge-model.json advisor-model.json`. The input is a `ridge_linear` model with ordered `feature_names`, matching `weights`, `bias`, `task`, and optional `labels`/`min_confidence`. The exporter writes a canonical SHA-256 digest; model artifacts never contain a source digest. The OCaml compiler validates the schema, task, feature order, and digest without a JSON or crypto dependency. For guard-outcome decisions, use `LUACOMP_ADVISOR=rank` or `strict` with `LUACOMP_PROFILE=profile.txt` and `LUACOMP_ADVISOR_MODEL=advisor-model.json`. Only `keep`/`skip` candidates permitted by the compiler are scored; invalid, missing, or low-confidence artifacts warn once and retain the deterministic profile heuristic. `off` remains the default and `auto`/`conservative` retain their existing behavior.

## Cross-compiling (macOS/Linux -> Windows / Linux)

Install [zig](https://ziglang.org) and build for another target with `--cc zig`:

    brew install zig                                    # macOS; or your package manager
    luacomp build game.lua --cc zig --target x86_64-windows-gnu -o game.exe
    luacomp build game.lua --cc zig --target x86_64-linux-gnu    -o game
    luacomp build game.lua --cc zig --target aarch64-linux-gnu  -o game-arm64

`--cc auto|clang|zig` picks the driver; `LUACOMP_CC` sets the same thing and `--cc`
wins. `auto` (the default) keeps system clang/lld for every normal build and only
falls back to zig when clang is missing — first a bundled `toolchain/zig` directory
next to the `luacomp` binary, then `zig` on PATH. Targets map to zig triples:
`*-windows-*` -> `*-windows-gnu`, `*-linux-gnu` -> `*-linux-gnu`, `*-linux-musl` ->
`*-linux-musl`. Cross objects are cached separately from native ones. `luacomp
doctor` reports the active backend, compiler/linker paths and versions, bundled
and PATH Zig availability, and runtime-cache status. Release downloads include
slim archives plus `luacomp-full-*` archives with the pinned Zig 0.13.0 toolchain
under `toolchain/zig/`, so `auto` can fall back to Zig without a separate install.
Notes: musl targets are rejected (zig's bundled musl lacks ucontext, which
coroutines need — use `-gnu`); `--gui`/`--love` cross builds are supported for
Windows targets.

## Two dialects

    luacomp build game.lua --lua 5.4    # default
    luacomp build game.lua --lua 5.1    # doubles, unpack, table.getn, bit.*

Syntax and library functions from the other dialect are rejected. Lua files that mention `love.` are built as Lua 5.1 unless you pass `--lua 5.4`.

## LÖVE games

    luacomp build examples\starfall\main.lua -o starfall
    luacomp build game\main.lua --gui -o game

The second command hides the console window. A `conf.lua` beside `main.lua` is used. Other files are found through `require` and bundled into the executable. The same source also runs in real LÖVE 11.x.

Supported callbacks include `load`, `update`, `draw`, key and mouse events, `textinput`, `quit`, and `wheelmoved`. Supported modules include `graphics`, `keyboard`, `mouse`, `timer`, `window`, `event`, `math`, `filesystem`, `sound`, and `audio`. Graphics are drawn by a small software renderer. Text accepts rotation, scale, and origin arguments. Blend modes include `alpha`, `add`, `subtract`, `multiply`, `screen`, and `replace`. Audio plays WAV and OGG files, with no extra DLLs on Windows.

Not supported: canvases, shaders, scissor, joysticks, custom `love.run`, and mp3.

For headless testing, set the same variables on Linux or Windows. On Windows any of `LOVE_FRAMES`, `LOVE_INPUT`, `LOVE_SHOT`, or `LOVE_SHOT_AT` skips window creation and uses the scripted backend. `LOVE_AUDIO_DUMP=audio.raw` captures the mixed stereo stream without opening an audio device:

    LOVE_FRAMES=600 LOVE_INPUT="space:10-200;left:50-90" LOVE_SHOT=out.ppm ./game

## Command line examples

To build the configured examples, including the LÖVE games, run `examples\build.bat` or `examples\build.ps1` on Windows, or `sh examples/build.sh` on Linux and macOS. Executables land in `examples/bin/`, and any example assets are staged under `examples/bin/assets/<name>/` so they do not collide with extensionless Linux binaries. The example list and any extra `luacomp` flags live in `examples/build.conf`. The LÖVE games are `starfall`, `spaceforge`, `lumen`, `starforge` (endless forge waves), and `bullethell` (Last Block, a seeded top-down town survival game). Both newer games have headless self-checks:

    STARFORGE_SELFTEST=1 LOVE_FRAMES=1 examples/bin/starforge
    BULLETHELL_SELFTEST=1 LOVE_FRAMES=1 examples/bin/bullethell

These read stdin or arguments and print to stdout:

    luacomp build examples\logstats\main.lua -o logstats
    type notes.log | logstats.exe

    luacomp build examples\csvsum\main.lua -o csvsum
    type sales.csv | csvsum.exe

    luacomp build examples\markdown\main.lua -o outline
    type notes.md | outline.exe

    luacomp build examples\algorithms\main.lua -o algorithms
    algorithms.exe

    luacomp build examples\todo\main.lua -o todo
    todo.exe add "buy milk" add "call Sam" done 1 list

`logstats` counts log levels, `csvsum` totals a two-column CSV, `markdown` prints a heading outline, `algorithms` runs a sieve and quicksort with timings, and `todo` keeps a task list for one run. There is no file IO yet, so these tools read stdin or `arg`.

## Release archives

Releases are versioned with Release Please from Conventional Commits. See [docs/RELEASING.md](docs/RELEASING.md) for the release process and required repository secret.

Tagged `v*` builds publish three archives for Linux, macOS, and Windows: `luacomp-<platform>.zip` with the compiler, `luacomp-examples-<platform>.zip` with the compiler and built examples, and `examples-<platform>.zip` with just the built examples. The example archives include the staged `examples/bin/` games and their assets.

## Real LÖVE GPU demo

`demos/gpushader` is a fragment-shader demo for stock LÖVE 11.x. It checks a million fake AST nodes per frame on the GPU. It does not run under luacomp, which has no shaders or canvas.

    love demos/gpushader

## Stress example

`examples/aststress` is a dungeon crawler with a generated 2,000-room world. Its static room tables are baked into one compact blob, so the IR is about 1.3 MB rather than 6.6 MB; see its README before building it.

## What the language supports

Most of core Lua: tables, metatables, closures, varargs, multiple returns, methods, generic `for`, `pcall`, `error`, coroutines, and `require` with a literal file name. Standard libraries: base, `coroutine`, `package`, `string`, `table`, `math`, basic `os`, `io` with `open` and file handles (`read`, `write`, `seek`, `flush`, `lines`, `close`), and `bit` in 5.1 mode. A garbage collector is included. Tables with a `__gc` metamethod are finalized once when collected; finalizer errors print a warning and do not stop collection. Weak tables are not supported.

Runtime errors include the file and line, and uncaught errors print a stack traceback, for example:

    main.lua:12: attempt to index a nil value (field 'enemies')

    stack traceback:
    	main.lua:12: in function 'f3'
    	main.lua:20: in function 'main chunk'

`debug.traceback([msg[, level]])` returns the same information as a string. Tracebacks use a 64-frame shadow call stack per coroutine, so instrumented calls cost only a frame push and pop; native (C) frames and main-chunk call sites that have no site record appear as `[C]`.

Not yet supported: `load`, dynamic `require`, weak tables, shaders, and a real SSA layer.

## Speed

Numeric locals, tight loops, and small local functions that only use numbers become raw machine code. Use `--no-infer` to turn that off when comparing or debugging.

## Where things live

    frontend/   lexer, parser, resolver, type inference, AST
    backend/    LLVM IR helpers and code generation
    compiler/   command line tool and build cache
    runtime/    C runtime and standard library
    docs/       architecture notes
    site/       static documentation site
    tests/      Lua programs and their expected output
    examples/   five LÖVE games, five CLI tools, one stress dungeon
    demos/      stock-LÖVE-only demos (GPU shader search)

Contributors can find the source-style rules in `docs/CODE_STYLE.md`.

## Research direction

LuaComp's longer-term compiler intelligence direction is documented in [`docs/LUACOMP-INTELLIGENCE-ROADMAP.md`](docs/LUACOMP-INTELLIGENCE-ROADMAP.md). The supporting datasets, experiments, model lifecycle, and evaluation setup are covered in [`docs/INTELLIGENCE-RESEARCH-INFRASTRUCTURE.md`](docs/INTELLIGENCE-RESEARCH-INFRASTRUCTURE.md).

## Website

A no-build site lives in `site/`. Open `site/index.html` in a browser, or serve that folder with any static file server.

## Releases and packages

Version tags (`vX.Y.Z`) build native Linux, macOS, and Windows releases with OCaml 5.3. GitHub releases include ZIP bundles, Debian/RPM packages, a Chocolatey `.nupkg`, and `SHA256SUMS`. Debian/RPM packages depend on `clang` and `lld`. The Chocolatey package requires `llvm-mingw` on `PATH` for the Windows C toolchain. Optional publishing uses `CHOCOLATEY_API_KEY` and `HOMEBREW_TAP_TOKEN` repository secrets; Release Please uses `RELEASE_PLEASE_TOKEN` (or the default GitHub token).

## Tests

Run `tests\run.ps1` on Windows or `make test` on Linux. That runs 53 small programs. The long-standing `meta` and `typed` failures are fixed.

For opt-in AddressSanitizer/UndefinedBehaviorSanitizer checks of the runtime, run `tests\asan.ps1` on Windows. Windows ASan does not provide leak detection; see `docs\MEMORY_TESTING.md` for Linux LeakSanitizer commands and coverage details.

`tests\leak.ps1` checks gross retained-memory regressions with forced-GC checkpoints and private-bytes slope sampling. `tests\leak.sh` runs the same workloads with Linux ASan/LSan, with an optional Valgrind pass. These are regression checks, not proof that leaks are impossible.

The offline memory-risk advisor is separate from the compiler and defaults to off. It ranks emitted IR sites for review and suggests deterministic follow-up checks; it does not declare safety or gate builds by itself. See `docs\MEMORY_ADVISOR.md` and `tests\memory-advisor.ps1`.

`tests\bench.ps1` runs plain-Lua workloads through luacomp, stock Lua, and LuaJIT when available. Set `LUA` or `LUAJIT` to point at alternate interpreters.

`tests\stability.ps1` runs the same workloads many times with warm-ups and reports variance and tail latency next to LuaJIT. Use `-Repeat 201` for a long stress run.

`tests\game-stability.ps1` drives the Lumen Vault sources through a shared no-op LÖVE stub under both luacomp and LuaJIT. It compares timing variance and verifies that both engines issue the same number of draw calls. This isolates game Lua from the software renderer.

## License

BSD 3-Clause. See `LICENSE`.

