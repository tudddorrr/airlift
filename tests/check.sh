#!/bin/bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

./build.sh

swiftc -O -swift-version 5 src/AirPlayFeatures.swift tests/feature-check.swift -o /tmp/airlift-feature-check
/tmp/airlift-feature-check

TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

if [ "${SKIP_CAPTURE:-0}" = "1" ]; then
  echo "capture check skipped"
  exit 0
fi

Airlift.app/Contents/MacOS/Airlift --record "$TMP/out.wav" --seconds 3

INFO="$(afinfo "$TMP/out.wav")"
echo "$INFO"
echo "$INFO" | grep -Eq "Data format:.*[0-9]+ ch,.*Hz,.*(Int16|16-bit)"
echo "$INFO" | grep -Eq "estimated duration: (2|3)\.[0-9]+ sec"
echo "capture check passed"
