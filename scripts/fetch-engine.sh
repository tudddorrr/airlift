#!/bin/bash
set -euo pipefail

VERSION=v0.5.30
ARCH="$(uname -m)"
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
OUT_DIR="$ROOT/vendor"
OUT="$OUT_DIR/cliairplay"
BASE="https://github.com/music-assistant/airplay-cli/releases/download/$VERSION"

mkdir -p "$OUT_DIR"

curl -fL --retry 3 -sS -o "$OUT.download" "$BASE/cliairplay-macos-$ARCH"
curl -fL --retry 3 -sS -o "$OUT_DIR/SHA256SUMS" "$BASE/SHA256SUMS"

EXPECTED="$(grep "cliairplay-macos-$ARCH" "$OUT_DIR/SHA256SUMS" | awk '{print $1}')"
ACTUAL="$(shasum -a 256 "$OUT.download" | awk '{print $1}')"

if [ -z "$EXPECTED" ] || [ "$EXPECTED" != "$ACTUAL" ]; then
  rm -f "$OUT.download"
  echo "sha256 mismatch for cliairplay-macos-$ARCH" >&2
  exit 1
fi

mv "$OUT.download" "$OUT"
chmod +x "$OUT"
"$OUT" --check
