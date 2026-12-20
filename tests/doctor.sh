#!/bin/sh
set -eu

compiler=${LUACOMP:-./luacomp}
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT HUP INT TERM
mkdir -p "$tmp/empty" "$tmp/bin" "$tmp/cache"

cat > "$tmp/bin/clang" <<'TOOL'
#!/bin/sh
case "$1" in
  --version) echo 'clang test 1.0' ;;
  -dumpmachine) echo 'x86_64-test-linux-gnu' ;;
  *) exit 0 ;;
esac
TOOL
cat > "$tmp/bin/zig" <<'TOOL'
#!/bin/sh
[ "$1" = version ] && echo '0.13.0-test'
TOOL
cat > "$tmp/bin/ld.lld" <<'TOOL'
#!/bin/sh
echo 'LLD test 1.0'
TOOL
chmod +x "$tmp/bin/clang" "$tmp/bin/zig" "$tmp/bin/ld.lld"

# With no compiler on PATH, doctor reports the problem and exits non-zero.
status=0
PATH="$tmp/empty" LUACOMP_CC=auto LUACOMP_CACHE="$tmp/cache-missing" "$compiler" doctor >"$tmp/missing.txt" 2>&1 || status=$?
[ "$status" -eq 1 ] || { echo "doctor should fail without a compiler (got $status)"; cat "$tmp/missing.txt"; exit 1; }
grep -q 'active backend' "$tmp/missing.txt"
grep -q 'runtime cache' "$tmp/missing.txt"
grep -q 'bundled zig' "$tmp/missing.txt"
grep -q 'PATH zig' "$tmp/missing.txt"

# When both are present, auto must select clang and report tool paths/versions.
PATH="$tmp/bin:/usr/bin:/bin" LUACOMP_CC=auto LUACOMP_CACHE="$tmp/cache" "$compiler" doctor >"$tmp/available.txt" 2>&1
grep -q 'active backend.*clang' "$tmp/available.txt"
grep -q "$tmp/bin/clang" "$tmp/available.txt"
grep -q "$tmp/bin/ld.lld" "$tmp/available.txt"
grep -q '0.13.0-test' "$tmp/available.txt"
grep -q 'present, writable' "$tmp/available.txt"

# A full archive can use its bundled Zig when clang and PATH Zig are absent.
mkdir -p "$tmp/bundled/toolchain/zig"
cp "$compiler" "$tmp/bundled/luacomp"
cp "$tmp/bin/zig" "$tmp/bundled/toolchain/zig/zig"
PATH="$tmp/empty" LUACOMP_CC=auto LUACOMP_CACHE="$tmp/cache" "$tmp/bundled/luacomp" doctor >"$tmp/bundled.txt" 2>&1
grep -q 'active backend.*zig' "$tmp/bundled.txt"
grep -q "$tmp/bundled/toolchain/zig/zig" "$tmp/bundled.txt"

echo 'doctor ok'

[executed on device: mac.local (effa804b-2506-43be-be11-e66a5653a621)]