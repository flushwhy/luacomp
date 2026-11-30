#!/bin/sh
# Builds the examples listed in build.conf into examples/bin. Works from any folder.
root=$(cd "$(dirname "$0")/.." && pwd)
examples="$root/examples"
luacomp=${LUACOMP:-"$root/luacomp"}
if [ ! -x "$luacomp" ]; then echo "luacomp not found. Run make build first."; exit 1; fi
out="$examples/bin"
mkdir -p "$out"

# The config holds example names, global flags, and per-example flags.
conf="$examples/build.conf"
targets=""
common=""
per=""
if [ -f "$conf" ]; then
  while IFS= read -r line || [ -n "$line" ]; do
    line=$(printf '%s\n' "$line" | sed 's/^[[:space:]]*//;s/[[:space:]]*$//')
    case "$line" in
      ''|'#'*) continue ;;
      flags=*) common=${line#flags=} ;;
      *.flags=*) per="$per
$line" ;;
      *) targets="$targets
$line" ;;
    esac
  done < "$conf"
fi

if [ -z "$targets" ]; then
  for dir in "$examples"/*/; do
    [ -f "$dir/main.lua" ] || continue
    targets="$targets
$(basename "$dir")"
  done
fi

for name in $targets; do
  main="$examples/$name/main.lua"
  if [ ! -f "$main" ]; then
    printf 'SKIP    %s (no main.lua)\n' "$name"
    continue
  fi
  extra=$(printf '%s\n' "$per" | sed -n "s/^$name\.flags=[[:space:]]*//p")
  printf 'building %s\n' "$name"
  # $common and $extra are flag lists, so they are intentionally unquoted.
  if ! "$luacomp" build "$main" -o "$out/$name" $common $extra; then
    echo "FAILED  $name"
    exit 1
  fi

  # Stage runtime assets in a shared namespace. A per-executable directory
  # would collide with the extensionless Linux binary of the same name.
  src_assets="$examples/$name/assets"
  if [ -d "$src_assets" ]; then
    dest_assets="$out/assets/$name"
    mkdir -p "$dest_assets"
    cp -R "$src_assets"/. "$dest_assets"/
  fi
done
echo "examples built into $out"
