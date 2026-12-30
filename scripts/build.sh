#!/bin/bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

ARCHS="${ARCHS:-arm64 x86_64}"
while [ "$#" -gt 0 ]; do
  case "$1" in
    --arch)
      if [ "$#" -lt 2 ]; then
        echo "--arch needs a value: arm64 or x86_64" >&2
        exit 1
      fi
      ARCHS="$2"
      shift 2
      ;;
    *)
      echo "unknown option: $1" >&2
      exit 1
      ;;
  esac
done

read -r -a ARCH_LIST <<< "$ARCHS"
if [ "${#ARCH_LIST[@]}" -eq 0 ]; then
  echo "no arch given (use arm64 or x86_64)" >&2
  exit 1
fi
for arch in "${ARCH_LIST[@]}"; do
  case "$arch" in
    arm64|x86_64) ;;
    *)
      echo "unknown arch: $arch (use arm64 or x86_64)" >&2
      exit 1
      ;;
  esac
done

APP="$ROOT/Airlift.app"
RES="$APP/Contents/Resources"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$RES"
cp src/Info.plist "$APP/Contents/Info.plist"

TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

if [ ! -x "$ROOT/vendor/cliairplay" ]; then
  echo "fetching cliairplay engine"
  "$ROOT/scripts/fetch-engine.sh"
fi
if [ "${#ARCH_LIST[@]}" -eq 1 ]; then
  lipo -thin "${ARCH_LIST[0]}" vendor/cliairplay -output "$RES/cliairplay"
else
  cp vendor/cliairplay "$RES/cliairplay"
fi
chmod +x "$RES/cliairplay"

echo "generating app icon and menu bar images"
sips -s format png -z 1024 1024 src/AppIcon.svg --out "$TMP/icon-1024.png" >/dev/null
ICONSET="$TMP/AppIcon.iconset"
mkdir -p "$ICONSET"
sips -z 16 16 "$TMP/icon-1024.png" --out "$ICONSET/icon_16x16.png" >/dev/null
sips -z 32 32 "$TMP/icon-1024.png" --out "$ICONSET/icon_16x16@2x.png" >/dev/null
sips -z 32 32 "$TMP/icon-1024.png" --out "$ICONSET/icon_32x32.png" >/dev/null
sips -z 64 64 "$TMP/icon-1024.png" --out "$ICONSET/icon_32x32@2x.png" >/dev/null
sips -z 128 128 "$TMP/icon-1024.png" --out "$ICONSET/icon_128x128.png" >/dev/null
sips -z 256 256 "$TMP/icon-1024.png" --out "$ICONSET/icon_128x128@2x.png" >/dev/null
sips -z 256 256 "$TMP/icon-1024.png" --out "$ICONSET/icon_256x256.png" >/dev/null
sips -z 512 512 "$TMP/icon-1024.png" --out "$ICONSET/icon_256x256@2x.png" >/dev/null
sips -z 512 512 "$TMP/icon-1024.png" --out "$ICONSET/icon_512x512.png" >/dev/null
cp "$TMP/icon-1024.png" "$ICONSET/icon_512x512@2x.png"
iconutil -c icns "$ICONSET" -o "$RES/AppIcon.icns"

for state in idle lost; do
  sips -s format png -z 18 18 "src/menubar/$state.svg" --out "$RES/menubar-$state.png" >/dev/null
  sips -s format png -z 36 36 "src/menubar/$state.svg" --out "$RES/menubar-$state@2x.png" >/dev/null
done

SOURCES=(src/*.swift)
PIDS=()
BINARIES=()
for arch in "${ARCH_LIST[@]}"; do
  echo "compiling Airlift for $arch"
  out="$TMP/Airlift-$arch"
  swiftc -O -swift-version 5 -target "${arch}-apple-macos14.4" \
    "${SOURCES[@]}" \
    -o "$out" \
    -framework AppKit -framework SwiftUI -framework CoreAudio -framework AudioToolbox \
    -framework AVFoundation -framework Network -framework Security -framework Combine \
    -framework ServiceManagement >"$TMP/Airlift-$arch.log" 2>&1 &
  PIDS+=($!)
  BINARIES+=("$out")
done

failed=0
for i in "${!PIDS[@]}"; do
  if ! wait "${PIDS[$i]}"; then
    echo "compile failed for ${ARCH_LIST[$i]}" >&2
    cat "$TMP/Airlift-${ARCH_LIST[$i]}.log" >&2
    failed=1
  elif [ -s "$TMP/Airlift-${ARCH_LIST[$i]}.log" ]; then
    cat "$TMP/Airlift-${ARCH_LIST[$i]}.log" >&2
  fi
done

if [ "$failed" -ne 0 ]; then
  exit 1
fi

if [ "${#BINARIES[@]}" -eq 1 ]; then
  cp "${BINARIES[0]}" "$APP/Contents/MacOS/Airlift"
else
  lipo -create "${BINARIES[@]}" -output "$APP/Contents/MacOS/Airlift"
fi

find_sign_identity() {
  security find-identity -v -p codesigning 2>/dev/null | awk -F'"' -v kind="$1" '$0 ~ kind {print $2; exit}'
}

SIGN_ID="${SIGN_ID:-}"
if [ -z "$SIGN_ID" ]; then
  SIGN_ID="$(find_sign_identity 'Developer ID Application')"
fi
if [ -z "$SIGN_ID" ]; then
  SIGN_ID="$(find_sign_identity 'Apple Development')"
fi
if [ -z "$SIGN_ID" ]; then
  SIGN_ID="-"
  echo "no signing identity found; signing ad-hoc"
fi

echo "signing with $SIGN_ID"
if [[ "$SIGN_ID" == *"Developer ID Application"* ]]; then
  codesign --force --options runtime --timestamp --sign "$SIGN_ID" "$RES/cliairplay"
  codesign --force --options runtime --timestamp --sign "$SIGN_ID" --entitlements "$ROOT/src/Airlift.entitlements" "$APP"
else
  codesign --force --sign "$SIGN_ID" --timestamp=none "$RES/cliairplay"
  codesign --force --sign "$SIGN_ID" --timestamp=none "$APP"
fi
codesign --verify --strict --verbose=2 "$APP"

echo "built:"
echo "  $APP"
