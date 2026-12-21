#!/bin/sh
# Compiled executable output must match tests/programs/*.expected
# (generated once with reference Lua 5.4: lua5.4 x.lua > x.expected)
LUACOMP=${LUACOMP:-./luacomp}
pass=0; fail=0
tmp=$(mktemp -d)
if command -v python3 >/dev/null 2>&1; then
  if python3 -m unittest discover -s tests/advisor-artifact -v; then
    echo "ok    advisor artifact exporter"
    pass=$((pass+1))
  else
    echo "FAIL  advisor artifact exporter"
    fail=$((fail+1))
  fi
else
  echo "skip  advisor artifact exporter (Python 3 unavailable)"
fi
for f in tests/programs/*.lua tests/programs51/*.lua; do
  flags=""
  case "$f" in tests/programs51/*) flags="--lua 5.1";; esac
  name=$(basename "$f" .lua)
  if ! $LUACOMP build "$f" $flags -o "$tmp/$name"; then
    echo "FAIL  $name (compile)"; fail=$((fail+1)); continue
  fi
  exe="$tmp/$name"; [ -f "$exe.exe" ] && exe="$exe.exe"
  "$exe" 2>&1 | tr -d '\r' > "$tmp/actual.txt"
  tr -d '\r' < "${f%.lua}.expected" > "$tmp/expected.txt"
  if diff "$tmp/expected.txt" "$tmp/actual.txt" > "$tmp/diff.txt"; then
    echo "ok    $name"; pass=$((pass+1))
  else
    echo "FAIL  $name"; cat "$tmp/diff.txt"; fail=$((fail+1))
  fi
done

# Native plugin regression. A C plugin registers a module that the Lua
# program calls; exercises --plugin compile, link, and cache keys.
if [ -f tests/plugin/myplug.c ]; then
  if $LUACOMP build tests/plugin/main.lua --plugin tests/plugin/myplug.c -o "$tmp/plugin"; then
    exe="$tmp/plugin"; [ -f "$exe.exe" ] && exe="$exe.exe"
    "$exe" 2>&1 | tr -d '\r' > "$tmp/plugin-actual.txt"
    tr -d '\r' < tests/plugin/main.lua.expected > "$tmp/plugin-expected.txt"
    if diff "$tmp/plugin-expected.txt" "$tmp/plugin-actual.txt" > "$tmp/plugin-diff.txt"; then
      echo "ok    plugin"; pass=$((pass+1))
    else
      echo "FAIL  plugin"; cat "$tmp/plugin-diff.txt"; fail=$((fail+1))
    fi
  else
    echo "FAIL  plugin (compile)"; fail=$((fail+1))
  fi

  # LuaLS stub generation for plugins: output must start with ---@meta and
  # declare the registered module functions.
  if $LUACOMP plugin-stubs --plugin tests/plugin/myplug.c -o "$tmp/stubs" \
     && [ "$(head -n 1 "$tmp/stubs/myplug.lua")" = "---@meta" ] \
     && grep -q "function testplug.add(x, y) end" "$tmp/stubs/myplug.lua" \
     && grep -q "function testplug.bump() end" "$tmp/stubs/myplug.lua"; then
    echo "ok    plugin-stubs"; pass=$((pass+1))
  else
    echo "FAIL  plugin-stubs"; fail=$((fail+1))
  fi

  # Multiple --plugin flags, the audio hook macro, and a prebuilt object.
  cc=${CC:-clang}
  if $cc -c tests/plugin/prebuilt.c -o "$tmp/prebuilt.o" -I runtime \
     && $LUACOMP build tests/plugin/multi.lua --plugin tests/plugin/myplug.c \
          --plugin tests/plugin/second.c --plugin "$tmp/prebuilt.o" -o "$tmp/multi"; then
    exe="$tmp/multi"; [ -f "$exe.exe" ] && exe="$exe.exe"
    "$exe" 2>&1 | tr -d '\r' > "$tmp/multi-actual.txt"
    tr -d '\r' < tests/plugin/multi.lua.expected > "$tmp/multi-expected.txt"
    if diff "$tmp/multi-expected.txt" "$tmp/multi-actual.txt" > "$tmp/multi-diff.txt"; then
      echo "ok    plugin-multi"; pass=$((pass+1))
    else
      echo "FAIL  plugin-multi"; cat "$tmp/multi-diff.txt"; fail=$((fail+1))
    fi
  else
    echo "FAIL  plugin-multi (compile)"; fail=$((fail+1))
  fi

  # Cache invalidation: editing a plugin .c file must change the program.
  cp tests/plugin/myplug.c "$tmp/myplug2.c"
  if $LUACOMP build tests/plugin/main.lua --plugin "$tmp/myplug2.c" -o "$tmp/plugcache" \
     && [ "$("$tmp/plugcache" 2>/dev/null | tr -d '\r' | sed -n 2p)" = "5" ]; then
    sed 's/x + y/x + y + 1/' "$tmp/myplug2.c" > "$tmp/myplug3.c"
    mv "$tmp/myplug3.c" "$tmp/myplug2.c"
    if $LUACOMP build tests/plugin/main.lua --plugin "$tmp/myplug2.c" -o "$tmp/plugcache" \
       && [ "$("$tmp/plugcache" 2>/dev/null | tr -d '\r' | sed -n 2p)" = "6" ]; then
      echo "ok    plugin-cache"; pass=$((pass+1))
    else
      echo "FAIL  plugin-cache (plugin edit did not invalidate the cache)"; fail=$((fail+1))
    fi
  else
    echo "FAIL  plugin-cache (compile)"; fail=$((fail+1))
  fi
fi

# Runtime pack selection and extraction regressions.
if LUACOMP="$LUACOMP" sh tests/runtime-packs.sh; then
  pass=$((pass+7))
else
  echo "FAIL  runtime packs"; fail=$((fail+1))
fi

# goto/label compile-error regressions: invalid programs must fail with the
# documented message instead of emitting broken code.
if [ -d tests/goto_invalid ]; then
  for f in tests/goto_invalid/*.lua; do
    name=$(basename "$f" .lua)
    expected=$(cat "${f%.lua}.expected")
    if out=$($LUACOMP build "$f" -o "$tmp/bad" 2>&1); then
      echo "FAIL  goto_invalid/$name (compiled unexpectedly)"; fail=$((fail+1))
    elif printf '%s' "$out" | grep -qF "$expected"; then
      echo "ok    goto_invalid/$name"; pass=$((pass+1))
    else
      echo "FAIL  goto_invalid/$name"; fail=$((fail+1))
    fi
  done
fi
if [ -z "$SKIP_LOVE" ] && [ -f examples/starfall/main.lua ]; then
  if $LUACOMP build examples/starfall/main.lua -o "$tmp/starfall" && \
     (cd examples/starfall && LOVE_FRAMES=1500 LOVE_INPUT="space:10-1400;left:100-160;right:260-340" "$tmp/starfall" > "$tmp/love.txt" 2>&1); then
    echo "ok    love: starfall (1500 headless frames)"; pass=$((pass+1))
  else
    echo "FAIL  love: starfall"; cat "$tmp/love.txt"; fail=$((fail+1))
  fi
fi
if [ -z "$SKIP_LOVE" ] && [ -f tests/audio/main.lua ]; then
  if $LUACOMP build tests/audio/main.lua -o "$tmp/audiotest" && \
     (cd tests/audio && LOVE_FRAMES=300 LOVE_AUDIO_DUMP="$tmp/audio.raw" "$tmp/audiotest" > "$tmp/audio.txt" 2>&1) && \
     [ "$(LC_ALL=C tr -d '\000' < "$tmp/audio.raw" | wc -c)" -gt 100000 ]; then
    echo "ok    love: audio (wav + ogg + generated sound)"; pass=$((pass+1))
  else
    echo "FAIL  love: audio"; cat "$tmp/audio.txt" 2>/dev/null; fail=$((fail+1))
  fi
fi
# Canvas self-check. Offscreen RGBA rendering, alpha retention, drawable
# source, and release guards, run headless.
if [ -z "$SKIP_LOVE" ] && [ -f tests/canvas/main.lua ]; then
  if $LUACOMP build tests/canvas/main.lua -o "$tmp/canvastest" && \
     (cd tests/canvas && CANVAS_SELFTEST=1 LOVE_FRAMES=1 "$tmp/canvastest" > "$tmp/canvas.txt" 2>&1) && \
     grep -q 'CANVAS SELFTEST OK' "$tmp/canvas.txt"; then
    echo "ok    canvas selftest"; pass=$((pass+1))
  else
    echo "FAIL  canvas selftest"; cat "$tmp/canvas.txt" 2>/dev/null; fail=$((fail+1))
  fi
fi

# MP3 decode and spatial-audio self-checks, run headless with raw dump checks.
if [ -z "$SKIP_LOVE" ] && [ -f tests/mp3/beep.mp3 ]; then
  if $LUACOMP build tests/mp3/main.lua -o "$tmp/mp3test" && \
     (cd tests/mp3 && MP3_SELFTEST=1 LOVE_FRAMES=60 LOVE_AUDIO_DUMP="$tmp/mp3.raw" "$tmp/mp3test" > "$tmp/mp3.txt" 2>&1) && \
     grep -q 'MP3 SELFTEST OK' "$tmp/mp3.txt" && \
     [ "$(wc -c < "$tmp/mp3.raw")" -gt 10000 ]; then
    echo "ok    mp3 selftest"; pass=$((pass+1))
  else
    echo "FAIL  mp3 selftest"; cat "$tmp/mp3.txt" 2>/dev/null; fail=$((fail+1))
  fi
fi
if [ -z "$SKIP_LOVE" ] && [ -f tests/spatial/main.lua ]; then
  if $LUACOMP build tests/spatial/main.lua -o "$tmp/spatialtest" && \
     (cd tests/spatial && SPATIAL_SELFTEST=1 LOVE_FRAMES=90 LOVE_AUDIO_DUMP="$tmp/spatial.raw" "$tmp/spatialtest" > "$tmp/spatial.txt" 2>&1) && \
     grep -q 'SPATIAL SELFTEST OK' "$tmp/spatial.txt" && \
     python3 tests/spatial/check_dump.py "$tmp/spatial.raw"; then
    echo "ok    spatial selftest"; pass=$((pass+1))
  else
    echo "FAIL  spatial selftest"; cat "$tmp/spatial.txt" 2>/dev/null; fail=$((fail+1))
  fi
fi

# Spaceforge asset regression. The build script must stage PNGs under
# examples/bin/assets/spaceforge, and the loader must find them when the
# executable is started from examples/bin or from the repository root.
if [ -z "$SKIP_LOVE" ] && [ -f examples/spaceforge/main.lua ]; then
  example_bin="$(pwd)/examples/bin"
  staged="$example_bin/assets/spaceforge"
  rm -rf "$staged" "$example_bin/assets"
  examples_ok=0
  if ! examples/build.sh > "$tmp/examples-build.txt" 2>&1; then
    echo "FAIL  examples build"
    cat "$tmp/examples-build.txt"
    fail=$((fail+1))
  elif [ ! -f "$staged/backdrop.png" ]; then
    echo "FAIL  spaceforge asset staging"
    fail=$((fail+1))
  else
    examples_ok=1
    exe="$example_bin/spaceforge"
    [ -f "$exe.exe" ] && exe="$exe.exe"
    root_dir="$(pwd)"
    for entry in "examples/bin:$example_bin" "repo root:$root_dir"; do
      label=${entry%%:*}
      dir=${entry#*:}
      (cd "$dir" && unset LOVE_INPUT LOVE_SHOT LOVE_SHOT_AT LOVE_HEADLESS && \
        LOVE_FRAMES=3 "$exe" > "$tmp/spaceforge.txt" 2>&1)
      code=$?
      if [ "$code" -eq 0 ] && ! grep -q 'Could not find' "$tmp/spaceforge.txt"; then
        echo "ok    spaceforge assets from $label"
        pass=$((pass+1))
      else
        echo "FAIL  spaceforge assets from $label (exit $code)"
        cat "$tmp/spaceforge.txt"
        fail=$((fail+1))
      fi
    done
  fi

  # Last Block self-check. Covers the seeded town, zombie waves, pickups,
  # collision bounds, and restart memory stability in the compiled example.
  if [ "$examples_ok" -eq 1 ]; then
    bullet="$example_bin/bullethell"
    [ -f "$bullet.exe" ] && bullet="$bullet.exe"
    if [ ! -f "$bullet" ]; then
      echo "FAIL  bullethell example missing"
      fail=$((fail+1))
    else
      (cd "$example_bin" && BULLETHELL_SELFTEST=1 LOVE_FRAMES=1 "$bullet" > "$tmp/bullethell.txt" 2>&1)
      code=$?
      if [ "$code" -eq 0 ] && grep -q 'SELFTEST OK' "$tmp/bullethell.txt"; then
        echo "ok    last block selftest"
        pass=$((pass+1))
      else
        echo "FAIL  last block selftest (exit $code)"
        cat "$tmp/bullethell.txt"
        fail=$((fail+1))
      fi
    fi
  fi

  # Starforge self-check. Covers deterministic waves, forge crafting, sentry
  # firing, high-wave bounds, and restart memory stability in the compiled example.
  if [ "$examples_ok" -eq 1 ]; then
    starforge="$example_bin/starforge"
    [ -f "$starforge.exe" ] && starforge="$starforge.exe"
    if [ ! -f "$starforge" ]; then
      echo "FAIL  starforge example missing"
      fail=$((fail+1))
    else
      (cd "$example_bin" && STARFORGE_SELFTEST=1 LOVE_FRAMES=1 "$starforge" > "$tmp/starforge.txt" 2>&1)
      code=$?
      if [ "$code" -eq 0 ] && grep -q 'SELFTEST OK' "$tmp/starforge.txt"; then
        echo "ok    starforge selftest"
        pass=$((pass+1))
      else
        echo "FAIL  starforge selftest (exit $code)"
        cat "$tmp/starforge.txt"
        fail=$((fail+1))
      fi
    fi
  fi
fi

if [ -x tests/doctor.sh ]; then
  if LUACOMP="$LUACOMP" sh tests/doctor.sh; then
    echo "ok    doctor"
    pass=$((pass+1))
  else
    echo "FAIL  doctor"
    fail=$((fail+1))
  fi
fi

rm -rf "$tmp"
echo "$pass passed, $fail failed"
[ "$fail" -eq 0 ]

