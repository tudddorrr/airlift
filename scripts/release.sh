#!/bin/bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' src/Info.plist)"
TAG="v$VERSION"
SIGN_ID="${SIGN_ID:-$(security find-identity -v -p codesigning 2>/dev/null | awk -F'"' '/Developer ID Application/ {print $2; exit}')}"

if [ -n "$(git status --porcelain)" ]; then
  echo "Commit or stash changes before releasing." >&2
  exit 1
fi

if [ -z "$SIGN_ID" ] || [[ "$SIGN_ID" != *"Developer ID Application"* ]]; then
  echo "A Developer ID Application certificate is required to release." >&2
  exit 1
fi

if git rev-parse -q --verify "refs/tags/$TAG" >/dev/null; then
  echo "Tag $TAG already exists." >&2
  exit 1
fi

DIST="$ROOT/dist"
mkdir -p "$DIST"

SIGN_ID="$SIGN_ID" ./scripts/build.sh

AUTH=(--keychain-profile "${NOTARY_PROFILE:-airlift}")
if [ -n "${NOTARY_APPLE_ID:-}" ] && [ -n "${NOTARY_TEAM_ID:-}" ] && [ -n "${NOTARY_PASSWORD:-}" ]; then
  AUTH=(--apple-id "$NOTARY_APPLE_ID" --team-id "$NOTARY_TEAM_ID" --password "$NOTARY_PASSWORD")
fi

SUBMIT_ZIP="$DIST/Airlift-$VERSION-submit.zip"
RELEASE_ZIP="$DIST/Airlift-$VERSION.zip"
STABLE_ZIP="$DIST/Airlift.zip"
ditto -c -k --keepParent Airlift.app "$SUBMIT_ZIP"

xcrun notarytool submit "$SUBMIT_ZIP" "${AUTH[@]}" --wait
xcrun stapler staple Airlift.app
spctl -a -vv Airlift.app
codesign --verify --deep --strict --verbose=2 Airlift.app

ditto -c -k --keepParent Airlift.app "$RELEASE_ZIP"
cp "$RELEASE_ZIP" "$STABLE_ZIP"
rm -f "$SUBMIT_ZIP"

git tag "$TAG"
git push origin "$TAG"
gh release create "$TAG" "$RELEASE_ZIP" "$STABLE_ZIP" \
  --title "Airlift $VERSION" \
  --notes "Airlift $VERSION for Apple Silicon and Intel Macs. Download the zip, open it, and drag Airlift.app to Applications. Airlift is licensed under GPL-3.0; see LICENSE and THIRD_PARTY_NOTICES.md in the repository."
