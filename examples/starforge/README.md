# Starforge

Starforge replaces Infinite Barrage. It is an endless space-wave game built only
from LÖVE primitives: no assets, no fixed level count, and no external files. A
block-built spacewalker fights scrap drones, ring shooters, and weavers. Every
fifth wave is a core with a health bar and rotating attacks. Difficulty rises for
40 waves and then holds.

Kills feed a forge meter instead of paying coins. Walk to the forge on the left
and press `E` to spend scrap on weapon and sentry recipes:

- Plasma Coil: fire faster
- Split Nozzle: wider spread
- Core Plate: +1 damage
- Sentry Core: craft a sentry

Sentries are dropped near the player with `T` and auto-fire at nearby enemies.
Up to four stay active at once.

Controls:

- Arrows or WASD: move
- Z or Space: fire
- Shift: focus for precise movement and a tight shot
- T: drop a sentry where you stand
- E: open the forge when standing by its door on the left
- 1-4: craft the highlighted recipe
- P: pause
- R: restart after a hull loss
- Escape: quit or leave the forge

Build it with the other examples:

    examples\build.ps1        # Windows
    sh examples/build.sh      # Linux and macOS

Binary: `examples/bin/starforge.exe` on Windows, `examples/bin/starforge`
elsewhere.

Headless self-check:

    STARFORGE_SELFTEST=1 LOVE_FRAMES=1 examples/bin/starforge

It prints `SELFTEST OK` when wave generation, forge rewards, crafting, sentry
firing, high-wave bounds, and restart memory checks pass.
