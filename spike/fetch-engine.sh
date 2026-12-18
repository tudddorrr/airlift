#!/bin/bash
set -euo pipefail

VERSION=v0.5.30
ARCH="$(uname -m)"
ROOT="$(cd "$(dirname "$0")" && pwd)"
OUT="$ROOT/bin/cliairplay"
BASE="https://github.com/music-assistant/airplay-cli/releases/download/$VERSION"

mkdir -p "$ROOT/bin"

curl -fL --retry 3 -o "$OUT.download" "$BASE/cliairplay-macos-$ARCH"
curl -fL --retry 3 -s -o "$ROOT/bin/SHA256SUMS" "$BASE/SHA256SUMS"

EXPECTED="$(grep "cliairplay-macos-$ARCH" "$ROOT/bin/SHA256SUMS" | awk '{print $1}')"
ACTUAL="$(shasum -a 256 "$OUT.download" | awk '{print $1}')"

if [ -z "$EXPECTED" ] || [ "$EXPECTED" != "$ACTUAL" ]; then
  rm -f "$OUT.download"
  echo "sha256 mismatch for cliairplay-macos-$ARCH" >&2
  exit 1
fi

mv "$OUT.download" "$OUT"
chmod +x "$OUT"
"$OUT" --check
