# GPU AST-like search

A shader demo for **stock LÖVE 11.x**. It does not run under luacomp: the bundled runtime has no shaders or canvas.

    love .

It builds a 1024×1024 grid of fake AST nodes, then a fragment shader checks every node against the selected kind on every frame. That is the shape of work GPUs are good at: one simple predicate over a million independent items, with a tiny result.

Keys `1`–`8` select a node kind; `Esc` quits. The match count is computed once on the CPU while the grid is generated; the per-frame search is entirely on the GPU.

If a compiler stored its AST flat like this and needed the same query across millions of nodes, this is the part that could move to a GPU. Parsing and code generation would still stay on the CPU.
