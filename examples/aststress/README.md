# AST Stress Dungeon

A small dungeon crawler with a generated world table big enough to make the compiler work. The default world has 2,000 rooms: about 2,250 lines. Static table baking keeps the generated IR around 1.3 MB and the executable around 1.1 MB; linking took under half a second on the test toolchain.

    luacomp build main.lua -o aststress
    aststress.exe

Move with WASD or the arrow keys, `space` to attack the nearest enemy, `enter` to clear a room, and `g` to use the floor gate.

`gen_world.py` regenerates `world.lua`. Change its `count` and run `python gen_world.py` to go bigger. Before table baking, 20,000 rooms emitted 65.9 MB of IR and ThinLTO linking took about 42 minutes; that executable then crashed with a stack overflow at startup. Parse stayed at 0.64s and analyze at 0.01s, so the AST work was never the slow part.
