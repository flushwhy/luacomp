#!/bin/sh
set -eu

luacomp=${LUACOMP:-./luacomp}
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT INT TERM

mkdir -p "$tmp/plain" "$tmp/module" "$tmp/love-utils" "$tmp/unparenthesized" "$tmp/syntax-noise"
cat > "$tmp/plain/main.lua" <<'LUA'
print("core-only")
LUA
cat > "$tmp/module/main.lua" <<'LUA'
local feature = require("feature")
print(type(feature))
LUA
cat > "$tmp/module/feature.lua" <<'LUA'
local runtime = love
local graphics = require("love.graphics")
return runtime or graphics
LUA
cat > "$tmp/love-utils/main.lua" <<'LUA'
local helper = require("love_utils")
return helper
LUA
cat > "$tmp/love-utils/love_utils.lua" <<'LUA'
return { name = "ordinary module" }
LUA
cat > "$tmp/unparenthesized/main.lua" <<'LUA'
local feature = require "mod"
return feature
LUA
cat > "$tmp/unparenthesized/mod.lua" <<'LUA'
local graphics = love.graphics
return graphics
LUA
cat > "$tmp/syntax-noise/main.lua" <<'LUA'
local a, love = nil, nil
local field = t.love
obj:love()
return field
LUA

build_and_check() {
  label=$1; cache=$2; file=$3; expected=$4; shift 4
  output="$tmp/$label.exe"
  log="$tmp/$label.log"
  if ! LUACOMP_CACHE="$cache" "$luacomp" build "$file" "$@" -o "$output" >"$log" 2>&1; then
    cat "$log"
    echo "FAIL runtime pack: $label (build)"
    exit 1
  fi
  grep -F "[luacomp] runtime: $expected" "$log" >/dev/null || {
    cat "$log"; echo "FAIL runtime pack: $label (selection)"; exit 1;
  }
  if [ "$expected" = "core" ]; then
    if find "$cache/src" -type f \( -name 'love*' -o -name 'stb_*' -o -name 'minimp3.h' \) | grep . >/dev/null; then
      echo "FAIL runtime pack: $label (LÖVE files extracted in core mode)"
      find "$cache/src" -type f | sort
      exit 1
    fi
    if find "$cache/obj" -type f -name 'love*.o' | grep . >/dev/null; then
      echo "FAIL runtime pack: $label (LÖVE objects compiled in core mode)"
      exit 1
    fi
  else
    find "$cache/src" -type f -name 'love.c' | grep . >/dev/null || {
      echo "FAIL runtime pack: $label (LÖVE sources not extracted)"; exit 1;
    }
    find "$cache/obj" -type f -name 'love*.o' | grep . >/dev/null || {
      echo "FAIL runtime pack: $label (LÖVE objects not compiled)"; exit 1;
    }
  fi
  echo "ok    runtime pack: $label"
}

expect_conflict() {
  label=$1; shift
  if "$luacomp" build "$tmp/plain/main.lua" "$@" -o "$tmp/$label.exe" >"$tmp/$label.log" 2>&1; then
    echo "FAIL runtime pack: $label (conflicting flags accepted)"
    exit 1
  fi
  grep -F "conflicting --runtime" "$tmp/$label.log" >/dev/null || {
    cat "$tmp/$label.log"; echo "FAIL runtime pack: $label (missing conflict diagnostic)"; exit 1;
  }
  echo "ok    runtime pack: $label"
}

build_and_check plain "$tmp/cache-plain" "$tmp/plain/main.lua" core
build_and_check plain-auto "$tmp/cache-plain-auto" "$tmp/plain/main.lua" core --runtime auto
build_and_check module-auto "$tmp/cache-auto" "$tmp/module/main.lua" 'core + love'
build_and_check no-love "$tmp/cache-no-love" "$tmp/module/main.lua" core --no-love
build_and_check runtime-core "$tmp/cache-runtime-core" "$tmp/module/main.lua" core --runtime core
build_and_check legacy-love "$tmp/cache-legacy-love" "$tmp/plain/main.lua" 'core + love' --love
build_and_check runtime-love "$tmp/cache-runtime-love" "$tmp/plain/main.lua" 'core + love' --runtime love
build_and_check love-utils "$tmp/cache-love-utils" "$tmp/love-utils/main.lua" core
build_and_check unparenthesized-require "$tmp/cache-unparenthesized" "$tmp/unparenthesized/main.lua" 'core + love'
build_and_check syntax-noise "$tmp/cache-syntax-noise" "$tmp/syntax-noise/main.lua" core
expect_conflict runtime-core-love --runtime core --love
expect_conflict runtime-love-no-love --runtime love --no-love
