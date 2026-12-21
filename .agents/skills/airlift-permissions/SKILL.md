---
name: airlift-permissions
description: Reset Airlift's Microphone and Local Network permissions, or build a fresh-bundle test copy to trigger permission prompts. Use when testing permission prompts, resetting TCC, or debugging missing Microphone or Local Network access in Airlift.
---

# Airlift permissions

The app bundle id is `site.tscu.airlift`. It uses Microphone and Local Network permissions. Other TCC permissions do not matter.

## Reset Microphone

Quit the running app before relaunching it.

```sh
pkill -x Airlift 2>/dev/null || true
tccutil reset Microphone site.tscu.airlift
```

`tccutil reset All site.tscu.airlift` also resets Microphone. It prints several success lines.

Opening the popover requests Microphone when the status is undecided. Clicking Start lifting requests it too.

## Local Network does not reset with tccutil

On this macOS, Local Network is not a TCC service. `tccutil reset LocalNetwork` fails.

Turning the Local Network switch off in System Settings stores a denial. macOS does not prompt again after a denial. Toggling the switch does not restore the undecided state.

The decision lives in the root-owned network privacy configuration inside `/Library/Preferences/com.apple.networkextension.plist`. SIP blocks replacing that file even for root. Do not try `sudo`, `osascript` admin prompts, or direct plist edits. They fail with `Operation not permitted`.

## Start fresh with a test copy

Give the test copy a new bundle id. macOS starts Microphone and Local Network fresh for each new bundle id.

Run these commands from the repository or worktree root. Use a new suffix for each attempt. A bundle id that already prompted or was denied will not prompt again.

```sh
pkill -x Airlift 2>/dev/null || true
./scripts/build.sh
rm -rf dist/AirliftTest.app
mkdir -p dist
cp -R Airlift.app dist/AirliftTest.app
python3 - <<'PY'
import plistlib
p = "dist/AirliftTest.app/Contents/Info.plist"
with open(p, "rb") as f:
    data = plistlib.load(f)
data["CFBundleIdentifier"] = "site.tscu.airlift.testN"
data["CFBundleName"] = "Airlift Test N"
data["CFBundleDisplayName"] = "Airlift Test N"
with open(p, "wb") as f:
    plistlib.dump(data, f, fmt=plistlib.FMT_XML)
PY
SIGN_ID="$(security find-identity -v -p codesigning 2>/dev/null | awk -F'"' '$0 ~ "Developer ID Application" {print $2; exit}')"
[ -n "$SIGN_ID" ] || SIGN_ID="-"
codesign --force --options runtime --timestamp=none --sign "$SIGN_ID" --entitlements src/Airlift.entitlements dist/AirliftTest.app
codesign --verify --strict dist/AirliftTest.app
open "$PWD/dist/AirliftTest.app"
```

Replace `testN` with a fresh number, for example `test4`, and update the display name to match.

The new bundle id gets both permission prompts. The Local Network prompt can appear when the speaker browser starts or when `cliairplay` connects on Start lifting. The popover stays open during both prompts.

To reset only Microphone for an existing test copy, run `tccutil reset Microphone site.tscu.airlift.testN`.

## Cleanup

Quit the test app and remove `dist/AirliftTest.app`. System Settings can keep old test entries. A new suffix avoids them.
