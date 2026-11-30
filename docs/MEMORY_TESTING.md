# Memory and sanitizer testing

This is an opt-in path for checking the luacomp runtime. Normal builds are unchanged:
no sanitizer flags are added unless you set an environment variable or use
`tests/asan.ps1`.

## Toolchain used here (Windows)

Checks were run on this machine with:

- `clang` 19.1.5, target `x86_64-pc-windows-msvc` (from Visual Studio 2022)
- `clang-cl` 19.1.5 and MSVC `cl` 14.29.30133
- `lld-link` / `ld.lld`, `llvm-symbolizer`
- no Valgrind installed

Results:

- `clang -fsanitize=address` works and reports heap errors with symbols.
- `clang -fsanitize=undefined` works and reports runtime UB.
- `cl /fsanitize=address` also reports heap errors, but luacomp uses `clang`.
- LeakSanitizer is **not supported on Windows** by either clang-cl or MSVC ASan.
  `ASAN_OPTIONS=detect_leaks=1` prints `AddressSanitizer: detect_leaks is not
  supported on this platform`. Use Linux for leak detection (below).
- This ASan build sometimes prints `interception_win: unhandled instruction`
  during UCRT calls. It is harmless in these tests; `tests/asan.ps1` filters it.

## Enable sanitizers for one build

Set `LUACOMP_SANITIZE` before invoking `luacomp build`:

```powershell
$env:LUACOMP_SANITIZE = "address"              # ASan
$env:LUACOMP_SANITIZE = "undefined"            # UBSan
$env:LUACOMP_SANITIZE = "address,undefined"    # both
$env:LUACOMP_SANITIZE = "all"                  # both
```

`LUACOMP_ASAN=1` and `LUACOMP_UBSAN=1` are short forms. Unset all three (or use
`LUACOMP_SANITIZE=none`) for a normal build. Sanitized runtime objects and
executables get separate cache keys, so sanitized and normal builds never reuse
each other's outputs. `-g` and `-fno-omit-frame-pointer` are added automatically
when a sanitizer is active.

`luacomp doctor` prints the active setting as `sanitize`.

## What is instrumented

- **Runtime C files:** yes. `gc.c`, `table.c`, `value.c`, `coroutine.c`,
  `lib_base.c`, `lib_string.c`, `lib_misc.c`, and the LÖVE sources are compiled
  with the sanitizer flags.
- **Generated program LLVM IR:** yes. clang receives the emitted `.ll` at link
  time and instruments it too (verified by checking for `__asan` globals).
- **The OCaml compiler executable itself:** no. It is built by dune/ocamlopt and
  is not rebuilt with sanitizer instrumentation. Its small C console stub is not
  part of this path.
- **LÖVE headless runtime:** yes, via `tests/asan/love_headless.lua` with
  `LOVE_FRAMES=3`.

The garbage collector uses conservative stack scanning, which intentionally
reads pointer-sized stack words, including ASan stack redzones. `scan_range` in
`runtime/gc.c` is marked `no_sanitize("address")` for that reason. Sanitizer
builds also pass `-fsanitize-address-use-after-return=never`: ASan's default fake
stack puts the GC probe in a different mapping from the stack base and makes the
probe-to-base scan cross unmapped memory. Do not remove either protection
without replacing the scanner with one that respects ASan's stack layout.

Under Valgrind, `scan_range` marks the scanned range defined with
`VALGRIND_MAKE_MEM_DEFINED` before reading it. Conservative stack words are
uninitialised by design, so this keeps Memcheck focused on real heap errors
instead of reporting the scanner itself.

## Run the suite

From the repository root:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\build.ps1
powershell -NoProfile -ExecutionPolicy Bypass -File .\tests\asan.ps1
powershell -NoProfile -ExecutionPolicy Bypass -File .\tests\asan.ps1 -Sanitizer address,undefined
powershell -NoProfile -ExecutionPolicy Bypass -File .\tests\asan.ps1 -Sanitizer undefined -Optimization O2 -SkipLove
```

`tests/asan.ps1`:

- imports the Visual Studio environment if needed;
- forces a private `LUACOMP_CACHE` in `%TEMP%` and disables the executable cache;
- builds and runs the programs in `tests/asan/`;
- compares output with the `.expected` files;
- fails on nonzero exit, output mismatch, or any `AddressSanitizer` /
  `UndefinedBehaviorSanitizer` finding.

These programs are deterministic and use no external assets: allocation churn,
closure/upvalue churn, tables/metatables/strings, `pcall`/`error` cycles,
coroutines plus `require`, and a headless LÖVE frame loop.

## Automated leak regression checks

Two harnesses run the programs in `tests/leak/`. Each program prints
`CHECKPOINT <program> <label> kb=<n>` after a forced `collectgarbage("collect")`.
The `.expected` files replace the live number with `kb=<n>`, so only labels and
deterministic checksums are fixed.

These are regression checks for gross leaks, not a proof that leaks are
impossible. Windows LeakSanitizer is unsupported; the Windows harness uses
process counters instead.

### Windows (`tests/leak.ps1`)

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\tests\leak.ps1
powershell -NoProfile -ExecutionPolicy Bypass -File .\tests\leak.ps1 -Lua 5.1 -Repeat 5
powershell -NoProfile -ExecutionPolicy Bypass -File .\tests\leak.ps1 -GrowthKiB 512 -SlopeBytesPerSecond 524288
```

`tests/leak.ps1`:

- builds each program with `luacomp build ... --plain` into a private temp
  folder, then runs one warm-up process and `-Repeat` measured processes
  (default 3);
- fails on nonzero exit, output mismatch, or missing checkpoints;
- checks two in-process signals after forced collections:
  - `final - warmup > -GrowthKiB` (default 1024 KiB), and
  - every checkpoint step rises by more than `-NoiseKiB` (default 64 KiB) while
    the total rise exceeds `-MonotonicKiB` (default 512 KiB);
- samples `Process.PrivateMemorySize64` and `Process.WorkingSet64` about every
  40 ms. It fails only when all of these hold: private-bytes slope above
  `-SlopeBytesPerSecond` (default 1 MiB/s), net rise above `-SlopeTotalBytes`
  (default 32 MiB), and lower-envelope rise above `-SlopeBaselineBytes`
  (default 16 MiB);
- reports the working-set slope for context but does not fail on it, because
  paging makes that counter noisy.

The lower-envelope condition matters: the CRT heap commits and decommit during
churn, so a raw private-bytes slope is often positive with no live leak. A
sustained leak raises the minimum as well as the peak.

### Linux (`tests/leak.sh`)

LeakSanitizer is available with clang on Linux:

```sh
sudo apt install clang lld
make
LUACOMP_SANITIZE=address ./luacomp build tests/leak/draw_call_churn.lua -o /tmp/draw_call -O0 --plain
ASAN_OPTIONS=detect_leaks=1 /tmp/draw_call
```

The harness runs the same steps for every program:

```sh
sh tests/leak.sh
sh tests/leak.sh --valgrind
LUACOMP=/path/to/luacomp sh tests/leak.sh
```

`tests/leak.sh` builds each program with `LUACOMP_SANITIZE=address`, runs it
with `ASAN_OPTIONS=detect_leaks=1:report_reachable=0`, compares normalized
output, and fails on any LSan/ASan finding or nonzero exit. Sanitizer and
Valgrind diagnostic lines (`==pid== ...`) are removed before comparison.
`--valgrind` adds a second pass over a plain (non-ASan) build with
`--leak-check=full --show-leak-kinds=definite,indirect`; it prints a skip
message when Valgrind is not installed.

### Programs

- `table_string_closure_churn.lua`: rows, formatted strings, and upvalue
  closures.
- `meta_coroutine_churn.lua`: fresh metatables with closures plus a resumed
  coroutine.
- `pcall_error_churn.lua`: caught error messages and successful `pcall` calls.
- `draw_call_churn.lua`: no-op vararg draw calls and corner tables, no renderer.

All are plain Lua 5.1/5.4 compatible and use no assets or runtime extensions.

### Interpreting LSan reports

With `detect_leaks=1`, LSan reports definitely lost blocks. Runtime globals
that live until process exit can still appear when `report_reachable=1`: the
GC mark set and mark stack in `runtime/gc.c`, the string pool, and
`package.loaded`. Those are "still reachable", not definite leaks. The harness
sets `report_reachable=0` so they do not fail the run. If you enable it to
inspect them, compare their sizes across repeated runs and check the
checkpoint trend. Steady globals are expected; growth across runs is not.

For a Windows debug-CRT fallback, build the runtime with `/MDd` and enable
`_CrtSetDbgFlag(_CRTDBG_ALLOC_MEM_DF | _CRTDBG_LEAK_CHECK_DF)`. The current
release/UCRT build does not use that path.
