#!/bin/bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")" && pwd)"
cd "$ROOT"

if [ ! -x bin/cliairplay ]; then
  ./fetch-engine.sh
fi

swiftc -O -swift-version 5 src/Common.swift src/tone/main.swift -o tone \
  -framework Foundation -framework AudioToolbox

swiftc -O -swift-version 5 src/Common.swift src/tap-test/main.swift -o tap-test \
  -framework Foundation -framework AppKit -framework CoreAudio -framework AudioToolbox \
  -Xlinker -sectcreate -Xlinker __TEXT -Xlinker __info_plist -Xlinker "$ROOT/src/tap-test/Info.plist"

APP="$ROOT/spike-app.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp src/spike-app/Info.plist "$APP/Contents/Info.plist"
cp bin/cliairplay "$APP/Contents/Resources/cliairplay"
chmod +x "$APP/Contents/Resources/cliairplay"

swiftc -O -swift-version 5 src/Common.swift src/spike-app/main.swift -o "$APP/Contents/MacOS/spike-app" \
  -framework AppKit -framework Foundation -framework AudioToolbox -framework Network

SIGN_ID="${SIGN_ID:-}"
if [ -z "$SIGN_ID" ]; then
  SIGN_ID="$(security find-identity -v -p codesigning 2>/dev/null | awk -F'"' '/Apple Development|Developer ID Application/ {print $2; exit}')"
fi
if [ -z "$SIGN_ID" ]; then
  SIGN_ID="-"
  echo "no signing identity found; signing ad-hoc"
fi

codesign --force --sign "$SIGN_ID" --timestamp=none "$APP/Contents/Resources/cliairplay"
codesign --force --sign "$SIGN_ID" --timestamp=none "$APP"
codesign --verify --strict --verbose=2 "$APP"

echo "built:"
echo "  $ROOT/tone"
echo "  $ROOT/tap-test"
echo "  $APP"
