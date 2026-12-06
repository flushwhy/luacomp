#!/bin/sh
# Benchmark plain Lua programs with luacomp, stock Lua, and LuaJIT if available.
LUACOMP=${LUACOMP:-./luacomp}
LUA=${LUA:-$(command -v lua54 || command -v lua5.4 || command -v lua || command -v lua5.1 || true)}
LUAJIT=${LUAJIT:-$(command -v luajit || true)}
REPEAT=${1:-3}
tmp=$(mktemp -d)
fail=0

median() {
  awk '{v[NR]=$1} END {n=asort(v); if (n%2) print v[(n+1)/2]; else print (v[n/2]+v[n/2+1])/2}'
}

run_engine() {
  label=$1; shift
  cmd=$1
  if [ -z "$cmd" ]; then printf "  %-10s skipped\n" "$label"; return; fi
  times=""
  i=0
  while [ "$i" -lt "$REPEAT" ]; do
    start=$(python3 - <<'PY'
import time; print(time.perf_counter())
PY
)
    "$cmd" "$@" > "$tmp/out.txt" 2>&1 || { printf "  %-10s runtime error\n" "$label"; fail=1; return; }
    end=$(python3 - <<'PY'
import time; print(time.perf_counter())
PY
)
    ms=$(awk "BEGIN {printf \"%.1f\", ($end-$start)*1000}")
    times=$(printf "%s\n%s" "$times" "$ms")
    i=$((i+1))
  done
  med=$(printf "%s\n" "$times" | sed '/^$/d' | median)
  if diff -q "$tmp/expected.txt" "$tmp/out.txt" >/dev/null 2>&1; then ok=ok; else ok="output mismatch"; fail=1; fi
  printf "  %-10s %9s ms  %s\n" "$label" "$med" "$ok"
}

for f in tests/bench/*.lua; do
  name=$(basename "$f" .lua)
  tr -d '\r' < "${f%.lua}.expected" > "$tmp/expected.txt"
  if ! $LUACOMP build "$f" -o "$tmp/$name" >/dev/null 2>&1; then
    echo "FAIL  $name (compile)"; fail=1; continue
  fi
  exe="$tmp/$name"; [ -f "$exe.exe" ] && exe="$exe.exe"
  echo "$name"
  run_engine luacomp "$exe"
  run_engine lua "$LUA" "$f"
  run_engine luajit "$LUAJIT" "$f"
done
rm -rf "$tmp"
exit $fail
