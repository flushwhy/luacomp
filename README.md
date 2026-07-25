# luacomp

Lua 5.4 → native executable. OCaml compiler, LLVM IR, C runtime. Early beta (v0).

## Setup: Windows (PowerShell)

    winget install --id=MartinStorsjo.LLVM-MinGW.UCRT -e    # clang + lld, no Visual Studio
    winget install OCaml.opam                               # if you have no OCaml yet
    opam install dune
    build.bat            # makes luacomp.exe (bypasses the PowerShell signing block)
    tests\run.bat        # runs tests, no Lua install needed

Open a new terminal after installing so PATH updates.
The 32-bit clang that comes with Visual Studio is fine: luacomp switches it to 64-bit itself.
Use the UCRT build of LLVM-MinGW (number output matches Lua).
Official `LLVM.LLVM` also works, but needs Visual Studio Build Tools.
MSYS2 shell: `make` and `make test` work too.

## Setup: Linux

    sudo apt install ocaml-nox ocaml-dune clang lld
    make && make test

## Use

    luacomp build game.lua -o game       # -O0 -O1 -O2 (default) -O3
                                         # Windows: makes game.exe
    luacomp build game.lua --target x86_64-w64-mingw32   # cross-compile (from Linux)
    luacomp emit-ir game.lua           # print LLVM IR
    luacomp build game.lua --keep-ir   # also writes game.ll

## How it works

    .lua -> lexer -> parser -> resolver -> LLVM IR -> clang -flto + C runtime -> exe

See `docs/ARCHITECTURE.md`.

## Build speed and progress

`luacomp build` shows live stages (parse, analyze, codegen, runtime, link) with a spinner and timings.
Compiled runtime objects are cached, and linking uses ThinLTO with its own cache:

| Build | Time (1 core) |
|---|---|
| First build ever | ~7s |
| Rebuild, nothing changed | 0.2s |
| Rebuild after editing Lua | ~1.6s |

Options: `--plain` (no colors or animation), `--verbose` (print every clang command).
`NO_COLOR=1` also disables colors. Set `LUACOMP_ASCII=1` if your terminal shows broken symbols.
Cache location: `%LOCALAPPDATA%\luacomp` on Windows, `~/.cache/luacomp` elsewhere (`LUACOMP_CACHE` overrides).

    luacomp doctor         # shows clang, target, lld and cache size
    luacomp clean-cache    # deletes the cache

## Speed

Native vs plain Lua 5.4, same machine:

| Test | Native | Lua 5.4 |
|---|---|---|
| `fib(32)` (recursive, numeric) | 0.011s | 0.175s |
| Int loop, 300 million steps | 0.31s | 2.9s |
| Float loop, 50 million steps | 0.24s | 0.94s |
| Table fill + sum, 3M x 10 | 0.32s | 0.54s |
| 20M global function calls | 0.33s | 0.60s |
| 5M method calls on objects | 0.44s | 0.38s |
| 3M-step `ipairs`/`pairs` loops | 0.12s | 0.20s |

Numeric locals, loops, and local functions that only see numbers are compiled to raw machine code.
Use `--no-infer` to compare.

## LÖVE games

    luacomp build examples\starfall\main.lua -o starfall        # Windows: starfall.exe
    luacomp build game\main.lua --gui -o game                   # no console window

If the source mentions `love.`, luacomp links the built-in LÖVE-compatible runtime
(software renderer, no extra DLLs) and compiles as Lua 5.1 (LuaJIT rules) unless you pass `--lua 5.4`.
`conf.lua` next to `main.lua` is used. Other files are found by `require`.
The same code also runs under real LÖVE 11.x.

Supported: `love.load/update/draw/keypressed/keyreleased/mousepressed/mousereleased/mousemoved/wheelmoved/textinput/quit`,
`love.graphics` (rectangle, circle, ellipse, line, polygon, points, print, printf, setColor, clear, push/pop/translate/rotate/scale,
fonts incl. .ttf files, images via `newImage` + `newQuad` + `draw`, `setBlendMode("alpha"|"add")`),
`love.keyboard`, `love.mouse`, `love.timer`, `love.window`, `love.event.quit`, `love.math.random`, `love.filesystem.read/exists`.
Sound: `love.audio.newSource(file or soundData)` with `play/pause/stop/seek/setVolume/setPitch/setLooping/clone`,
`love.sound.newSoundData(samples, rate)` + `setSample`, `love.audio.setVolume`. Plays `.wav` and `.ogg`
(mp3 is not supported). Windows output uses the system mixer API, no extra DLLs. Headless: `LOVE_AUDIO_DUMP=out.raw`.
Not supported: canvases, shaders, scissor, joysticks, custom `love.run`, rotated text, 3D audio positions.

Headless testing (Linux): `LOVE_FRAMES=600 LOVE_INPUT="space:10-200;left:50-90" LOVE_SHOT=out.ppm ./game`.

## Dialects

    luacomp build game.lua --lua 5.4    # default
    luacomp build game.lua --lua 5.1    # doubles only, unpack, table.getn, math.pow, bit.*

Syntax and library of the other dialect is rejected or absent.

## Supported

Everything in the core language except goto:
tables, metatables (`__index __newindex __call __add ... __eq __lt __le __concat __len __tostring`),
closures, varargs, multiple returns, methods, generic `for`, `pcall`, `error`,
coroutines, and `require` of files next to the main script (bundled at compile time).
Libraries: base, `coroutine`, `package`, `string` (patterns, format), `table`, `math`, `os` (basic), `io.write/read`, `bit` (5.1).
Garbage collector included.

## Error messages

Errors carry position and names like real Lua: `main.lua:12: attempt to index a nil value (field 'enemies')`.

## Not yet

goto, `load`, `require` with a non-literal name, file io, weak tables, `__gc`,
canvases and shaders, mp3, a real LIR (SSA) layer, stack traces.

## Layout

    frontend/   lexer, parser, resolver, AST
    backend/    IR emit and gen
    compiler/   CLI driver
    runtime/    C runtime
    docs/       architecture notes
    tests/      programs + .expected files (run with make test)

## Windows troubleshooting

- `Cannot find file "uuid.lib"` or `"ws2_32.lib"`: OCaml cannot see the Visual Studio libraries.
  `build.ps1` tries to load them. If it still fails, run `build.bat` from the
  "x64 Native Tools Command Prompt for VS 2022" (Start menu).
- `not digitally signed`: use `build.bat` and `tests\run.bat`.
