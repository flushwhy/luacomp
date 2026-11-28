# Lumen Vault

A turn-based isometric light-routing puzzle for the luacomp LÖVE runtime. You carry no lamp: each chamber has a sun source, a set of rotatable mirrors, and one or more sunstones. Click a mirror to flip it, route the beam into every sunstone, then walk through the opened gate to the exit.

Everything is drawn procedurally with polygons, circles and lines. There are no image or audio files.

## Run it

From this folder:

    luacomp build main.lua -o lumen --gui
    lumen.exe

Or with real LÖVE 11.x:

    love .

## Controls

- `WASD` / arrow keys: move one tile. The mapping is isometric: `D` is down-right, `S` is down-left, and so on.
- Click a mirror: turn it 90 degrees. Mirrors can be turned from anywhere.
- `Space`: turn the mirror directly in front of you.
- `Z`: undo. `R`: restart the chamber. `N`: next chamber after a win. `Escape`: quit.

## What is on the board

| Tile | Meaning |
| --- | --- |
| `.` | floor |
| `#` | wall: blocks movement and light |
| `o` | pillar: blocks movement and light |
| `~` | chasm: blocks movement, light passes over it |
| `/` `\` | mirror, two orientations |
| `*` | prism: the beam continues straight and also turns right |
| `=` | sunstone: lights when a beam reaches it |
| `>` `<` `^` `v` | sun source, emitting east, west, north, south |
| `G` | gate: opens when every sunstone is lit |
| `X` | exit: step here after the gate opens |
| `@` | player start |

## The chambers

1. **First Light** teaches mirror rotation.
2. **Double Bend** needs two mirrors in sequence.
3. **Prism** introduces the splitter and two sunstones.
4. **The Loop** starts with a closed beam circuit; the tracer's visited-state guard stops it, and the player has to break it.
5. **Chasm** makes the beam cross a gap the player has to walk around.
6. **The Vault** combines two prisms, three sunstones, a chasm and an alcove gate.

## Why this is a compiler test

- **Deep tables.** The board, mirrors, receivers and sources are plain Lua tables. Cloning and walking them exercises array and hash parts, `ipairs`, and `pairs`.
- **Closures and sorting.** Every frame builds a mixed drawable list and sorts it with a comparator closure.
- **Loops and recursion-free search.** The beam tracer is a work queue with a visited set; the self-test solver is a breadth-first search over mirror bits and player positions.
- **Multiple returns and coordinate math.** Projection, inverse picking and the iso depth keys are all numeric.
- **Coroutines.** The win sequence is a coroutine that yields between receiver flashes.
- **Metatables.** `world` uses `__index` for its methods.
- **Mouse input.** Picking runs every frame, so the inverse iso transform is exercised continuously.
- **Determinism.** The rules core does not depend on `dt`, so the whole game can be solved and replayed headlessly.

## Self-test

The game ships with a headless mode that checks the reflection table, proves the loop guard fires, solves all six chambers with BFS, replays each solution and confirms the win state:

    set LUMEN_SELFTEST=1
    lumen.exe

Expected output ends with `SELFTEST OK`. This is a good smoke test after changing the compiler or the runtime.

There is also a frame cap for render smoke tests, plus a start-level selector and a solver-driven demo that plays the current chamber and then shows the win screen:

    set LUMEN_FRAMES=120
    lumen.exe

    set LUMEN_LEVEL=4
    lumen.exe

    set LUMEN_DEMO=1
    lumen.exe

Any key or click cancels the demo. These switches work in the real LÖVE build too.

## Files

    main.lua      input, turn flow, HUD, win sequence
    iso.lua       projection, inverse picking, diamond corners
    beam.lua      ray tracing, mirrors, prisms, loop guard
    world.lua     board state, movement, rotation, undo, cloning
    levels.lua    six chamber definitions
    render.lua    depth-sorted procedural iso renderer
    solver.lua    BFS solver used by the self-test
    selftest.lua  headless checks and replay
    sound.lua     synthesised turn, step, chime and gate sounds
    conf.lua      window title and size
