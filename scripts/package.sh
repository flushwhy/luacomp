#!/bin/sh
# Build release archives from an existing compiler build and staged examples.
# Usage: sh scripts/package.sh <output-dir> <platform>
set -eu

script_dir=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
root=$(dirname "$script_dir")
out_dir=$1
platform=$2

mkdir -p "$out_dir"
out_dir=$(CDPATH= cd -- "$out_dir" && pwd)
if ! command -v zip >/dev/null 2>&1; then
  echo "zip not found" >&2
  exit 1
fi

new_package() {
  name=$1
  with_compiler=$2
  with_examples=$3
  with_zig=$4
  stage=$(mktemp -d)
  trap 'rm -rf "$stage"' EXIT

  cp "$root/LICENSE" "$stage/"
  cp "$root/README.md" "$stage/"

  if [ "$with_compiler" -eq 1 ]; then
    if [ -f "$root/luacomp" ]; then
      cp "$root/luacomp" "$stage/"
    elif [ -f "$root/luacomp.exe" ]; then
      cp "$root/luacomp.exe" "$stage/"
    else
      echo "compiler not found; run make first" >&2
      exit 1
    fi
    mkdir -p "$stage/docs"
    cp -R "$root/docs/." "$stage/docs/"
  fi

  if [ "$with_zig" -eq 1 ]; then
    zig="$root/toolchain/zig/zig"
    [ -f "$zig" ] || zig="$root/toolchain/zig/zig.exe"
    if [ ! -f "$zig" ]; then
      echo "bundled Zig not found; prepare toolchain/zig before making -full archives" >&2
      exit 1
    fi
    mkdir -p "$stage/toolchain/zig"
    cp "$zig" "$stage/toolchain/zig/$(basename "$zig")"
    if [ -f "$root/toolchain/zig/LICENSE" ]; then cp "$root/toolchain/zig/LICENSE" "$stage/toolchain/zig/"; fi
  fi

  if [ "$with_examples" -eq 1 ]; then
    mkdir -p "$stage/examples"
    cp -R "$root/examples/." "$stage/examples/"
  fi

  archive="$out_dir/$name-$platform.zip"
  rm -f "$archive"
  (cd "$stage" && zip -qr "$archive" .)
  echo "packaged $archive"
  rm -rf "$stage"
  trap - EXIT
}

new_package luacomp 1 0 0
new_package luacomp-full 1 0 1
new_package luacomp-examples 1 1 0
new_package examples 0 1 0

[executed on device: mac.local (effa804b-2506-43be-be11-e66a5653a621)]