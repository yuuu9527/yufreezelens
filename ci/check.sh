#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
# Execute the production parser/bit protocol, not a rewritten model.
clang -fobjc-arc -Wall -Werror -ISources -framework Foundation -framework CoreGraphics Sources/YuFreezeLensCommand.m ci/test-command.m -o "$work/test-command"
"$work/test-command"
python3 ci/check-appearance.py
python3 ci/check-url-entry.py
python3 ci/test-url-hooks.py "$work/yu-freezelens-urlhooks.mm" --run
python3 ci/test-diagnostics.py "$work/yu-freezelens-diagnostics.mm" --run
python3 ci/check-glass.py "$work/yu-freezelens.metal"
python3 ci/check-glass-color.py
python3 ci/check-glass-material.py
python3 ci/test-snapshot-normalization.py "$work/yu-freezelens-normalization.c" --run
# Compile the exact embedded production shader with the same Metal 2.0 language version.
xcrun --sdk iphoneos metal -std=ios-metal2.0 -mios-version-min=15.0 -c "$work/yu-freezelens.metal" -o "$work/yu-freezelens.air"
xcrun --sdk iphoneos metallib "$work/yu-freezelens.air" -o "$work/yu-freezelens.metallib"
test -s "$work/yu-freezelens.metallib"
echo 'Production Liquid Glass MSL compiled and linked for iOS Metal 2.0'
sdk="$THEOS/sdks/iPhoneOS16.5.sdk"
for arch in arm64 arm64e; do
  for source in Sources/YuFreezeLensCommand.m Sources/YuFreezeLensBroker.m Sources/YuFreezeLensViewController.m Sources/YuFreezeLensGlassView.m URLRegistration/main.m; do
    xcrun clang -target "$arch-apple-ios15.0" -isysroot "$sdk" -fobjc-arc -fmodules -Wall -Werror -fsyntax-only -ISources "$source"
  done
  for source in Hooks/YuFreezeLensMain.xm Hooks/YuFreezeLensURL.xm; do
    generated="$work/$(basename "$source").mm"
    "$THEOS/bin/logos.pl" "$source" > "$generated"
    xcrun clang -target "$arch-apple-ios15.0" -isysroot "$sdk" -fobjc-arc -fmodules -Wall -Werror -fsyntax-only -I"$THEOS/include" -I"$THEOS/vendor/include" -F"$THEOS/lib" -F"$THEOS/vendor/lib" -F"$THEOS/lib/iphone" -F"$THEOS/vendor/lib/iphone" -F"$THEOS/vendor/lib/iphone/roothide" -ISources "$generated"
  done
done
echo 'Both iOS architectures and production command tests passed'
