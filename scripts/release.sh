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

DMG="$DIST/Airlift-$VERSION.dmg"
STABLE_DMG="$DIST/Airlift.dmg"

SIGN_ID="$SIGN_ID" ./scripts/build.sh

AUTH=(--keychain-profile "${NOTARY_PROFILE:-airlift}")
if [ -n "${NOTARY_APPLE_ID:-}" ] && [ -n "${NOTARY_TEAM_ID:-}" ] && [ -n "${NOTARY_PASSWORD:-}" ]; then
  AUTH=(--apple-id "$NOTARY_APPLE_ID" --team-id "$NOTARY_TEAM_ID" --password "$NOTARY_PASSWORD")
fi

APP_ZIP="$DIST/Airlift-$VERSION-app.zip"
ditto -c -k --keepParent Airlift.app "$APP_ZIP"

xcrun notarytool submit "$APP_ZIP" "${AUTH[@]}" --wait
xcrun stapler staple Airlift.app
spctl -a -vv Airlift.app
codesign --verify --deep --strict --verbose=2 Airlift.app
rm -f "$APP_ZIP"

STAGE="$(mktemp -d)"
cp -R Airlift.app "$STAGE/"
ln -s /Applications "$STAGE/Applications"
hdiutil create -volname "Airlift $VERSION" -srcfolder "$STAGE" -ov -format UDZO "$DMG"
rm -rf "$STAGE"

codesign --sign "$SIGN_ID" --timestamp "$DMG"

xcrun notarytool submit "$DMG" "${AUTH[@]}" --wait
xcrun stapler staple "$DMG"
spctl -a -vv -t open --context context:primary-signature "$DMG"

cp "$DMG" "$STABLE_DMG"

git tag "$TAG"
git push origin "$TAG"
gh release create "$TAG" "$DMG" "$STABLE_DMG" \
  --title "Airlift $VERSION" \
  --notes "Airlift $VERSION for Apple Silicon and Intel Macs. Download the DMG, open it, and drag Airlift.app to Applications. Airlift is licensed under GPL-3.0; see LICENSE and THIRD_PARTY_NOTICES.md in the repository."
