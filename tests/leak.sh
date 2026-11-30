#!/bin/sh
# Linux leak regression harness. Works from any folder.
# This catches gross or regressed leaks. It cannot prove zero leaks.

script_dir=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
root=$(dirname "$script_dir")
luacomp=${LUACOMP:-$root/luacomp}
use_valgrind=0

for argument in "$@"; do
  case "$argument" in
    --valgrind) use_valgrind=1 ;;
    -h|--help)
      echo "usage: sh tests/leak.sh [--valgrind]"
      echo "  --valgrind  also run a non-ASan build under Valgrind if installed"
      exit 0
      ;;
    *)
      echo "unknown option: $argument" >&2
      exit 2
      ;;
  esac
done

if [ ! -x "$luacomp" ]; then
  echo "luacomp not found. Run make first, or set LUACOMP." >&2
  exit 1
fi

valgrind_bin=$(command -v valgrind 2>/dev/null || true)
if [ "$use_valgrind" -eq 1 ] && [ -z "$valgrind_bin" ]; then
  echo "valgrind is not installed; skipping the Valgrind pass"
  use_valgrind=0
fi

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT INT TERM
cache_dir="$tmp/cache"
mkdir -p "$cache_dir"

echo "Leak regression check: gross leaks only, not a proof of zero leaks."
echo "Linux LeakSanitizer is active for each program."
if [ "$use_valgrind" -eq 1 ]; then
  echo "Valgrind pass is active."
fi

pass=0
fail=0

normalize_output() {
  sed -e 's/kb=[0-9][0-9]*/kb=<n>/' \
      -e '/^==[0-9][0-9]*==/d' \
      -e '/^[[:space:]]*$/d' "$1" > "$2"
}

find_leak_lines() {
  grep -E \
    -e 'ERROR: LeakSanitizer' \
    -e 'detected memory leaks' \
    -e 'Direct leak|Indirect leak' \
    -e 'SUMMARY: AddressSanitizer: .*leak' \
    "$1" 2>/dev/null || true
}

find_sanitizer_lines() {
  grep -E 'ERROR: AddressSanitizer|SUMMARY: AddressSanitizer|runtime error:' \
    "$1" 2>/dev/null || true
}

for source in "$script_dir"/leak/*.lua; do
  name=$(basename "$source" .lua)
  expected_file="${source%.lua}.expected"

  if [ ! -f "$expected_file" ]; then
    echo "FAIL  $name has no .expected file"
    fail=$((fail + 1))
    continue
  fi

  asan_exe="$tmp/$name-asan"
  if ! env LUACOMP_SANITIZE=address LUACOMP_ASAN=0 LUACOMP_UBSAN=0 \
       LUACOMP_CACHE="$cache_dir" LUACOMP_NO_CACHE=1 \
       "$luacomp" build "$source" -o "$asan_exe" -O0 --plain \
       > "$tmp/$name-build.txt" 2>&1; then
    echo "FAIL  $name (ASan build)"
    cat "$tmp/$name-build.txt"
    fail=$((fail + 1))
    continue
  fi

  asan_run="$tmp/$name-asan-run.txt"
  ASAN_OPTIONS=detect_leaks=1:report_reachable=0 \
    "$asan_exe" > "$asan_run" 2>&1
  asan_code=$?

  asan_leaks=$(find_leak_lines "$asan_run")
  asan_errors=$(find_sanitizer_lines "$asan_run")
  normalize_output "$asan_run" "$tmp/$name-actual.txt"
  if ! diff -u "$expected_file" "$tmp/$name-actual.txt" \
       > "$tmp/$name-diff.txt"; then
    asan_errors="$asan_errors
output mismatch"
  fi

  if [ "$asan_code" -eq 0 ] && [ -z "$asan_leaks" ] && [ -z "$asan_errors" ]; then
    echo "ok    $name (ASan + LSan)"
    pass=$((pass + 1))
  else
    echo "FAIL  $name (ASan + LSan, exit $asan_code)"
    cat "$asan_run"
    if [ -n "$asan_leaks" ]; then
      echo "leak findings:"
      echo "$asan_leaks"
    fi
    if [ -n "$asan_errors" ]; then
      echo "other findings:"
      echo "$asan_errors"
    fi
    fail=$((fail + 1))
  fi

  if [ "$use_valgrind" -eq 0 ]; then
    continue
  fi

  plain_exe="$tmp/$name-plain"
  if ! env LUACOMP_SANITIZE=none LUACOMP_ASAN=0 LUACOMP_UBSAN=0 \
       LUACOMP_CACHE="$cache_dir" LUACOMP_NO_CACHE=1 \
       "$luacomp" build "$source" -o "$plain_exe" -O0 --plain \
       > "$tmp/$name-plain-build.txt" 2>&1; then
    echo "FAIL  $name (Valgrind build)"
    cat "$tmp/$name-plain-build.txt"
    fail=$((fail + 1))
    continue
  fi

  valgrind_run="$tmp/$name-valgrind.txt"
  "$valgrind_bin" \
    --leak-check=full \
    --show-leak-kinds=definite,indirect \
    --errors-for-leak-kinds=definite,indirect \
    --error-exitcode=99 \
    "$plain_exe" > "$valgrind_run" 2>&1
  valgrind_code=$?

  valgrind_findings=$(grep -E \
    -e 'definitely lost: [1-9]' \
    -e 'indirectly lost: [1-9]' \
    -e 'ERROR SUMMARY: [1-9]' \
    "$valgrind_run" 2>/dev/null || true)

  if [ "$valgrind_code" -eq 0 ] && [ -z "$valgrind_findings" ]; then
    echo "ok    $name (Valgrind)"
    pass=$((pass + 1))
  else
    echo "FAIL  $name (Valgrind, exit $valgrind_code)"
    cat "$valgrind_run"
    fail=$((fail + 1))
  fi
done

echo "$pass passed, $fail failed"
[ "$fail" -eq 0 ]
