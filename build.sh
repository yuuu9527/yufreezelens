#!/bin/sh
set -eu
cd "$(dirname "$0")"
[ "$#" -le 1 ] && [ "${1:-roothide}" = roothide ] || { echo 'Only Roothide is supported' >&2; exit 2; }
: "${THEOS:?Set THEOS to the Roothide toolchain}"
make clean THEOS_PACKAGE_SCHEME=roothide
make package THEOS_PACKAGE_SCHEME=roothide
# Theos macOS tar can preserve numeric runner ownership. Normalize without altering the signed dylibs.
package="$(cat .theos/last_package)"
stage="$(mktemp -d)"
trap 'rm -rf "$stage"' EXIT
dpkg-deb -R "$package" "$stage/root"
dpkg-deb --root-owner-group -Zxz -b "$stage/root" "$stage/normalized.deb"
cp "$stage/normalized.deb" "$package"
