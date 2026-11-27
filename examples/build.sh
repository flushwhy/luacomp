#!/bin/sh
# Builds every example into examples/bin. Works from any folder.
root=$(cd "$(dirname "$0")/.." && pwd)
luacomp=${LUACOMP:-"$root/luacomp"}
if [ ! -x "$luacomp" ]; then echo "luacomp not found. Run make build first."; exit 1; fi
out="$root/examples/bin"
mkdir -p "$out"
for dir in "$root"/examples/*/; do
  [ -f "$dir/main.lua" ] || continue
  name=$(basename "$dir")
  printf 'building %s\n' "$name"
  if ! "$luacomp" build "$dir/main.lua" -o "$out/$name"; then
    echo "FAILED  $name"
    exit 1
  fi
done
echo "examples built into $out"
