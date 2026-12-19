# Chocolatey package

Install with `choco install luacomp`. The Windows compiler invokes `clang` and
LLVM's linker at runtime; install **llvm-mingw** and add its `bin` directory to
`PATH` before compiling Lua programs. The package installs the `luacomp` CLI
and does not bundle that toolchain.
