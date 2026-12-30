#!/bin/bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

./scripts/build.sh

for binary in Airlift.app/Contents/MacOS/Airlift Airlift.app/Contents/Resources/cliairplay; do
  ARCHS="$(lipo -archs "$binary")"
  echo "$ARCHS" | grep -q arm64
  echo "$ARCHS" | grep -q x86_64
done

for asset in AppIcon.icns menubar-idle.png menubar-idle@2x.png menubar-lost.png menubar-lost@2x.png; do
  test -s "Airlift.app/Contents/Resources/$asset"
done

TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

PIDS=()
NAMES=()
MAX_JOBS="$(sysctl -n hw.ncpu)"
build_check() {
  local name="$1"
  shift
  # bash 3.2 has no wait -n, so poll the job table to cap parallel compiles
  while [ "$(jobs -rp | wc -l)" -ge "$MAX_JOBS" ]; do
    sleep 0.1
  done
  swiftc -Onone -swift-version 5 "$@" -o "$TMP/$name" >"$TMP/$name.log" 2>&1 &
  PIDS+=($!)
  NAMES+=("$name")
}

# each tests/*-check.swift lists its product sources and frameworks in its first lines
for test in tests/*-check.swift; do
  name="$(basename "$test" -check.swift)"
  sources=()
  frameworks=()

  while IFS= read -r line; do
    case "$line" in
      "// sources: "*) read -r -a sources <<< "${line#// sources: }" ;;
      "// frameworks: "*) read -r -a frameworks <<< "${line#// frameworks: }" ;;
    esac
  done <"$test"

  args=("${sources[@]}" tests/TestSupport.swift "$test")
  if [ "${#frameworks[@]}" -gt 0 ]; then
    for framework in "${frameworks[@]}"; do
      args+=(-framework "$framework")
    done
  fi
  build_check "$name" "${args[@]}"
done

# collect every build before running binaries, so all failed logs print together
failed=0
for i in "${!PIDS[@]}"; do
  if ! wait "${PIDS[$i]}"; then
    echo "build failed: ${NAMES[$i]}" >&2
    cat "$TMP/${NAMES[$i]}.log" >&2
    failed=1
  fi
done

if [ "$failed" -ne 0 ]; then
  exit 1
fi

for name in "${NAMES[@]}"; do
  "$TMP/$name"
done
