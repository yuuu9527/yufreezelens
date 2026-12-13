#!/bin/bash
set -euo pipefail
: "${THEOS:?Theos must be outside the project}"
THEOS_REF=958fea4f779943505b15b93c88bb4db8d97b346d
SDK_REF=0222fd5413cf4b9af096f37b4621afa2688572f7
export PATH="$(brew --prefix)/bin:$PATH"
# Avoid upgrading the runner's existing tools or building the Intel dependency tree.
# Each required formula has an arm64_sequoia bottle on the official macos-15 runner.
missing=()
for pair in ldid:ldid dpkg-deb:dpkg xz:xz rg:ripgrep; do
  command="${pair%%:*}"
  command -v "$command" >/dev/null 2>&1 || missing+=("${pair#*:}")
done
if (( ${#missing[@]} )); then
  brew install --force-bottle "${missing[@]}"
fi
for command in ldid dpkg-deb xz rg; do
  command -v "$command" >/dev/null || { echo "Required tool missing: $command" >&2; exit 1; }
done
[[ ! -e "$THEOS" ]]
git init "$THEOS"
git -C "$THEOS" remote add origin https://github.com/roothide/theos.git
git -C "$THEOS" fetch --depth 1 origin "$THEOS_REF"
git -C "$THEOS" checkout --detach FETCH_HEAD
git -C "$THEOS" submodule update --init --recursive --depth 1
[[ "$(git -C "$THEOS" rev-parse HEAD)" == "$THEOS_REF" ]]
sdk_stage="$(mktemp -d)"
trap 'rm -rf "$sdk_stage"' EXIT
git init "$sdk_stage/repo"
git -C "$sdk_stage/repo" remote add origin https://github.com/theos/sdks.git
git -C "$sdk_stage/repo" sparse-checkout init --cone
git -C "$sdk_stage/repo" sparse-checkout set iPhoneOS16.5.sdk
git -C "$sdk_stage/repo" fetch --depth 1 --filter=blob:none origin "$SDK_REF"
git -C "$sdk_stage/repo" checkout --detach FETCH_HEAD
[[ "$(git -C "$sdk_stage/repo" rev-parse HEAD)" == "$SDK_REF" ]]
mkdir -p "$THEOS/sdks"
cp -R "$sdk_stage/repo/iPhoneOS16.5.sdk" "$THEOS/sdks/"
test -f "$THEOS/sdks/iPhoneOS16.5.sdk/SDKSettings.plist"
test -d "$THEOS/vendor/mod/roothide"
clang="$(xcrun --sdk iphoneos --find clang)"
xcode_toolchain="$(dirname "$(dirname "$(dirname "$clang")")")"
mkdir -p "$THEOS/toolchain"
ln -s "$xcode_toolchain" "$THEOS/toolchain/Xcode.xctoolchain"
printf '%s\n' "$THEOS/bin" "$(brew --prefix)/bin" >> "$GITHUB_PATH"
xcodebuild -version
