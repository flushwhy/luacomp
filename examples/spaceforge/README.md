# Spaceforge: Rust Run

A small sidescroller for the luacomp LÖVE runtime. You cross three alien zones, collect ore, dodge creatures and acid pools, and reach each zone's old gate. A drone follows you and fires on its own.

It uses real PNG images and sprite sheets. The four frames of the creature and six frames of the explorer are selected with `love.graphics.newQuad`, so this doubles as a sprite-sheet example. Multiple `require` modules, nested tables, and numeric loops also give the compiler a decent workout.

## Run it

From this folder:

    luacomp build main.lua -o rust-run --gui
    rust-run.exe

Or with real LÖVE 11.x:

    love .

The loader checks `assets/...`, `assets/spaceforge/...`, `examples/bin/assets/spaceforge/...`, and `examples/spaceforge/assets/...`, so it works from the source folder, `examples/bin`, or the repo root. `examples/build.ps1` and `examples/build.sh` copy the PNGs into `examples/bin/assets/spaceforge`.

## Controls

- Left / right, or A / D: move
- Space / up: jump
- R: restart

## Files

    main.lua       game loop, physics, collisions, drawing
    levels.lua     three zone definitions
    drone.lua      follower, bolts, particles
    sprites.lua    loads images and builds quads
    conf.lua       window title and size
    assets/        backdrop and three sprite sheets

The art is deliberately simple pixel art: rust-orange gear, teal moss, glowing ore, and ancient ruins, in the survival/crafting spirit of Spaceforge.
