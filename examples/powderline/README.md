# Powderline

Powderline is a fixed-timestep route demo built only from LÖVE primitives: no
assets, no downloads, and no binary files. The run goes hub -> strike -> room 2
affix offer -> boss. It exists to exercise Lua 5.1/5.4 hot loops, tables and
metatables, closures, multiple returns, `__gc` churn, coroutines, and static
`require` bundling.

Modules:

- `main.lua` - fixed-step loop, CLI flags, demo bot, and headless self-test
- `ecs.lua` - entity pool with identity-guarded swap-remove and finalizers
- `combat.lua` - deterministic masks, aims, affixes, and replay recording
- `save.lua` - memoized save data and signed-coordinate replay storage
- `ui.lua` - LÖVE HUD and keyboard translation

Build with the other examples:

    examples\build.ps1        # Windows
    sh examples/build.sh      # Linux and macOS

Binary: `examples/bin/powderline.exe` on Windows, `examples/bin/powderline`
elsewhere.

Run normally:

    examples\bin\powderline.exe
    examples/bin/powderline

Controls:

- Z or Space: fire toward the current aim
- X: drop a caltrop
- Arrows or WASD: move and set aim
- Shift: focus
- 1, 2, 3: take the room 2 affix
- R: restart
- Escape: quit

Deterministic demo bot:

    examples\bin\powderline.exe --bot
    POWDERLINE_BOT=1 examples/bin/powderline

Replay the last recorded route:

    examples\bin\powderline.exe --replay
    POWDERLINE_REPLAY=1 examples/bin/powderline

Headless self-check (used by `tests/run.ps1`):

    examples\bin\powderline.exe --selftest
    POWDERLINE_SELFTEST=1 LOVE_FRAMES=1 examples/bin/powderline

It prints `SELFTEST OK` when entity swap-removal, negative-aim replay parsing,
save memoization and single-write completion, and a full replay past the room 2
affix offer to the boss all pass. Set `POWDERLINE_SAVE_PATH` to keep the test
save out of the source tree.
