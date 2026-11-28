# AST Stress Dungeon

A small dungeon crawler with a generated world table big enough to make the compiler work. The default world has 2,000 rooms: about 2,250 lines, 6.6 MB of LLVM IR, a 33-second link, and a 1.8 MB executable.

    luacomp build main.lua -o aststress
    aststress.exe

Move with WASD or the arrow keys, `space` to attack the nearest enemy, `enter` to clear a room, and `g` to use the floor gate.

`gen_world.py` regenerates `world.lua`. Change its `count` and run `python gen_world.py` to go bigger. At 20,000 rooms the compiler emits 65.9 MB of IR and ThinLTO linking takes about 42 minutes; that executable then crashes with a stack overflow at startup. Parse stayed at 0.64s and analyze at 0.01s, so the AST work was never the slow part.
