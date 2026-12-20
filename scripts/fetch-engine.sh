#!/bin/bash
set -euo pipefail

VERSION=v0.5.30
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
OUT_DIR="$ROOT/vendor"
OUT="$OUT_DIR/cliairplay"
BASE="https://github.com/music-assistant/airplay-cli/releases/download/$VERSION"

mkdir -p "$OUT_DIR"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

curl -fL --retry 3 -sS -o "$OUT_DIR/SHA256SUMS" "$BASE/SHA256SUMS"

FILES=()
for arch in arm64 x86_64; do
  file="$TMP/cliairplay-macos-$arch"
  curl -fL --retry 3 -sS -o "$file" "$BASE/cliairplay-macos-$arch"

  EXPECTED="$(grep "cliairplay-macos-$arch" "$OUT_DIR/SHA256SUMS" | awk '{print $1}')"
  ACTUAL="$(shasum -a 256 "$file" | awk '{print $1}')"

  if [ -z "$EXPECTED" ] || [ "$EXPECTED" != "$ACTUAL" ]; then
    echo "sha256 mismatch for cliairplay-macos-$arch" >&2
    exit 1
  fi
  chmod +x "$file"
  FILES+=("$file")
done

lipo -create "${FILES[@]}" -output "$OUT"
chmod +x "$OUT"
"$OUT" --check
