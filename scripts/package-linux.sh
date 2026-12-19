#!/usr/bin/env bash
set -euo pipefail

version="${1:?Usage: package-linux.sh VERSION}"
rpm_version="${version//-/~}"
root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
dist="$root/dist"
packages="$dist/packages"
mkdir -p "$packages"

for arch in amd64 arm64; do
  binary="$dist/luacomp-linux-$arch"
  test -f "$binary" || { echo "missing binary: $binary" >&2; exit 1; }
  chmod 0755 "$binary"
  case "$arch" in
    amd64) deb_arch=amd64; rpm_arch=x86_64 ;;
    arm64) deb_arch=arm64; rpm_arch=aarch64 ;;
  esac

  stage="$(mktemp -d)"
  trap 'rm -rf "$stage"' EXIT
  mkdir -p "$stage/deb/DEBIAN" "$stage/deb/usr/bin"
  install -m 0755 "$binary" "$stage/deb/usr/bin/luacomp"
  cat > "$stage/deb/DEBIAN/control" <<CONTROL
Package: luacomp
Version: $version
Section: devel
Priority: optional
Architecture: $deb_arch
Maintainer: flushwhy
Depends: clang, lld
Description: Native Lua research compiler
 A native compiler for Lua with LLVM-backed code generation.
CONTROL
  dpkg-deb --root-owner-group --build "$stage/deb" "$packages/luacomp_${version}_${deb_arch}.deb"

  mkdir -p "$stage/rpm"/{BUILD,BUILDROOT,RPMS,SOURCES,SPECS,SRPMS}
  install -m 0755 "$binary" "$stage/rpm/SOURCES/luacomp"
  cat > "$stage/rpm/SPECS/luacomp.spec" <<SPEC
Name: luacomp
Version: $rpm_version
Release: 1
Summary: Native Lua research compiler
License: GPL-3.0-only
Requires: clang, lld

%description
A native compiler for Lua with LLVM-backed code generation.

%install
mkdir -p %{buildroot}/usr/bin
install -m 0755 %{_sourcedir}/luacomp %{buildroot}/usr/bin/luacomp

%files
/usr/bin/luacomp
SPEC
  strip_tool=/usr/bin/strip
  if [[ "$rpm_arch" == aarch64 ]]; then strip_tool=/bin/true; fi
  rpmbuild --target "$rpm_arch" -bb --define "_topdir $stage/rpm" --define "__strip $strip_tool" "$stage/rpm/SPECS/luacomp.spec" >/dev/null
  rpm_file="$(find "$stage/rpm/RPMS" -type f -name '*.rpm' -print -quit)"
  test -n "$rpm_file"
  test "$(rpm -qp --qf '%{ARCH}' "$rpm_file")" = "$rpm_arch"
  cp "$rpm_file" "$packages/luacomp-${version}-${rpm_arch}.rpm"
  rm -rf "$stage"
  trap - EXIT
done
