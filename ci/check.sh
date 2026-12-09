#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
# Execute the production parser/bit protocol, not a rewritten model.
clang -fobjc-arc -Wall -Werror -ISources -framework Foundation -framework CoreGraphics Sources/YuFreezeLensCommand.m ci/test-command.m -o "$work/test-command"
"$work/test-command"
sdk="$THEOS/sdks/iPhoneOS16.5.sdk"
for arch in arm64 arm64e; do
  for source in Sources/YuFreezeLensCommand.m Sources/YuFreezeLensBroker.m Sources/YuFreezeLensViewController.m; do
    xcrun clang -target "$arch-apple-ios15.0" -isysroot "$sdk" -fobjc-arc -fmodules -Wall -Werror -fsyntax-only -ISources "$source"
  done
  for source in Hooks/YuFreezeLensMain.xm Hooks/YuFreezeLensURL.xm; do
    generated="$work/$(basename "$source").mm"
    "$THEOS/bin/logos.pl" "$source" > "$generated"
    xcrun clang -target "$arch-apple-ios15.0" -isysroot "$sdk" -fobjc-arc -fmodules -Wall -Werror -fsyntax-only -I"$THEOS/include" -I"$THEOS/vendor/include" -F"$THEOS/lib" -F"$THEOS/vendor/lib" -F"$THEOS/lib/iphone" -F"$THEOS/vendor/lib/iphone" -F"$THEOS/vendor/lib/iphone/roothide" -ISources "$generated"
  done
done
echo 'Both iOS architectures and production command tests passed'
