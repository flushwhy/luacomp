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

Build progress has a plain mode: use `--plain`, set `NO_COLOR=1`, or set `LUACOMP_ASCII=1` if symbols look wrong. Use `--verbose` to see every clang command.

The first build takes a few seconds. Later builds are faster because runtime objects and final executables are cached; an unchanged rebuild only parses the Lua and copies the cached program. Static literal tables are also baked into compact data before IR generation, which greatly reduces clang and lld work. The cache lives in `%LOCALAPPDATA%\luacomp` on Windows and `~/.cache/luacomp` elsewhere. Set `LUACOMP_CACHE` to move it, or `LUACOMP_NO_CACHE=1` to bypass the executable cache.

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

To build the configured examples, including the LÖVE games, run `examples\build.bat` or `examples\build.ps1` on Windows, or `sh examples/build.sh` on Linux and macOS. Executables land in `examples/bin/`. The example list and any extra `luacomp` flags live in `examples/build.conf`.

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

## Real LÖVE GPU demo

`demos/gpushader` is a fragment-shader demo for stock LÖVE 11.x. It checks a million fake AST nodes per frame on the GPU. It does not run under luacomp, which has no shaders or canvas.

    love demos/gpushader

## Stress example

`examples/aststress` is a dungeon crawler with a generated 2,000-room world. Its static room tables are baked into one compact blob, so the IR is about 1.3 MB rather than 6.6 MB; see its README before building it.

## What the language supports

Most of core Lua: tables, metatables, closures, varargs, multiple returns, methods, generic `for`, `pcall`, `error`, coroutines, and `require` with a literal file name. Standard libraries: base, `coroutine`, `package`, `string`, `table`, `math`, basic `os`, `io.write`, `io.read`, and `bit` in 5.1 mode. A garbage collector is included.

Runtime errors include the file and line, for example:

    main.lua:12: attempt to index a nil value (field 'enemies')

Not yet supported: goto, `load`, dynamic `require`, file IO, weak tables, `__gc`, canvases, shaders, mp3, a real SSA layer, and stack traces.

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
    examples/   three LÖVE games, five CLI tools, one stress dungeon
    demos/      stock-LÖVE-only demos (GPU shader search)

## Website

A no-build site lives in `site/`. Open `site/index.html` in a browser, or serve that folder with any static file server.

## Tests

Run `tests\run.ps1` on Windows or `make test` on Linux. That runs 28 small programs. On the Windows toolchain used here, `meta` and `typed` crash.

`tests\bench.ps1` runs plain-Lua workloads through luacomp, stock Lua, and LuaJIT when available. Set `LUA` or `LUAJIT` to point at alternate interpreters.

## License

BSD 3-Clause. See `LICENSE`.
