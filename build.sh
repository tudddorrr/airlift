#!/bin/bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")" && pwd)"
cd "$ROOT"

APP="$ROOT/Airlift.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp src/Info.plist "$APP/Contents/Info.plist"

if [ ! -x "$ROOT/vendor/cliairplay" ]; then
  "$ROOT/scripts/fetch-engine.sh"
fi
cp vendor/cliairplay "$APP/Contents/Resources/cliairplay"
chmod +x "$APP/Contents/Resources/cliairplay"

ARCH="$(uname -m)"
swiftc -O -swift-version 5 -target "${ARCH}-apple-macos14.4" \
  src/Support.swift \
  src/AirPlayFeatures.swift \
  src/AudioSources.swift \
  src/DeviceCapture.swift \
  src/OutputMute.swift \
  src/WAVRecorder.swift \
  src/AirPlayBrowser.swift \
  src/PCMConverter.swift \
  src/SpeakerResolver.swift \
  src/Streamer.swift \
  src/AppModel.swift \
  src/PopoverView.swift \
  src/AirliftApp.swift \
  src/RecordCLI.swift \
  src/main.swift \
  -o "$APP/Contents/MacOS/Airlift" \
  -framework AppKit -framework SwiftUI -framework CoreAudio -framework AudioToolbox \
  -framework AVFoundation -framework Network -framework UniformTypeIdentifiers -framework Combine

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
echo "  $APP"
