#!/bin/sh
# Compiled executable output must match tests/programs/*.expected
# (generated once with reference Lua 5.4: lua5.4 x.lua > x.expected)
LUACOMP=${LUACOMP:-./luacomp}
pass=0; fail=0
tmp=$(mktemp -d)
for f in tests/programs/*.lua tests/programs51/*.lua; do
  flags=""
  case "$f" in tests/programs51/*) flags="--lua 5.1";; esac
  name=$(basename "$f" .lua)
  if ! $LUACOMP build "$f" $flags -o "$tmp/$name"; then
    echo "FAIL  $name (compile)"; fail=$((fail+1)); continue
  fi
  exe="$tmp/$name"; [ -f "$exe.exe" ] && exe="$exe.exe"
  "$exe" 2>&1 | tr -d '\r' > "$tmp/actual.txt"
  if diff "${f%.lua}.expected" "$tmp/actual.txt" > "$tmp/diff.txt"; then
    echo "ok    $name"; pass=$((pass+1))
  else
    echo "FAIL  $name"; cat "$tmp/diff.txt"; fail=$((fail+1))
  fi
done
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
     [ "$(tr -d '\000' < "$tmp/audio.raw" | wc -c)" -gt 100000 ]; then
    echo "ok    love: audio (wav + ogg + generated sound)"; pass=$((pass+1))
  else
    echo "FAIL  love: audio"; cat "$tmp/audio.txt" 2>/dev/null; fail=$((fail+1))
  fi
fi
rm -rf "$tmp"
echo "$pass passed, $fail failed"
[ "$fail" -eq 0 ]
