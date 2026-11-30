# Last Block

Last Block is a top-down survival game built only from LÖVE primitives. The
town streets and buildings are generated from a seed, so the map is repeatable
and needs no assets. Zombies arrive in endless waves from the roads; kill them
to survive longer and raise the score.

The blocky spacewalker from the old example is now a ground-level survivor with
a top-down view. Movement stays smooth rather than snapping to a grid, and
buildings block both the player and the zombies. Ammo, health, rapid fire,
spread shot, damage, and piercing-shot pickups replace the old coin shop and
sentries. Zombies drop supplies too. Later waves add fast crawlers, armored
brutes, and spitters that fire ranged shots; a corner minimap tracks the town,
supplies, and threats.

Controls:

- Arrows or WASD: move
- Z or Space: fire in the movement direction
- Mouse: aim with the cursor and hold left click to fire
- Shift: steady movement
- P: pause
- R: restart after the last block falls
- Escape: quit

Set `BULLETHELL_SEED` to a number to try a different town layout. The self-check
uses its own fixed seed.

Build it with the other examples:

    examples\build.ps1        # Windows
    sh examples/build.sh      # Linux and macOS

Binary: `examples/bin/bullethell.exe` on Windows, `examples/bin/bullethell`
elsewhere. The folder and binary keep the old name, but the game is Last Block.

Headless self-check:

    BULLETHELL_SELFTEST=1 LOVE_FRAMES=1 examples/bin/bullethell

It prints `SELFTEST OK` when the seeded town, wave spawns, pickups, piercing
upgrades, spitter shots, collision bounds, list caps, and restart memory checks
pass.
