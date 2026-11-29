# Infinite Barrage

An endless bullet-hell example built only from LÖVE primitives. Every round is
generated from its number, so there are no assets, no fixed level count, and no
external files to load. Every fifth round is a boss; other rounds mix aiming
drones, spinning ring shooters, and weaving spread shooters. Difficulty rises
for 40 rounds and then holds, keeping late rounds playable instead of
impossible. The player is a small block-built runner with a walk cycle; movement
stays free and smooth rather than snapping to a grid. Kills pay coins, and the
shop on the left sells weapon upgrades and turret stocks. Turrets are dropped
near the player and auto-fire at nearby enemies.

Controls:

- Arrows or WASD: move
- Z or Space: fire
- Shift: focus for precise movement and a tight shot
- T: drop a turret where you stand
- E: enter the shop when standing by its door on the left
- 1-4: buy the highlighted shop item
- P: pause
- R: restart after a game over
- Escape: quit or leave the shop

Build it with the other examples:

    examples\build.ps1        # Windows
    sh examples/build.sh      # Linux and macOS

Binary: `examples/bin/bullethell.exe` on Windows, `examples/bin/bullethell`
elsewhere.

Headless self-check:

    BULLETHELL_SELFTEST=1 LOVE_FRAMES=1 examples/bin/bullethell

It prints `SELFTEST OK` when deterministic spawning, high-round bounds, and
restart memory checks pass.
