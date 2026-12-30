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

swiftc -O -swift-version 5 src/AirPlayFeatures.swift tests/TestSupport.swift tests/feature-check.swift -o /tmp/airlift-feature-check
/tmp/airlift-feature-check

swiftc -O -swift-version 5 src/HiddenDevices.swift tests/TestSupport.swift tests/hidden-check.swift -o /tmp/airlift-hidden-check
/tmp/airlift-hidden-check

swiftc -O -swift-version 5 src/AudioSources.swift tests/TestSupport.swift tests/source-check.swift -o /tmp/airlift-source-check -framework CoreAudio
/tmp/airlift-source-check

swiftc -O -swift-version 5 src/Support.swift src/PCMConverter.swift tests/TestSupport.swift tests/pcm-check.swift -o /tmp/airlift-pcm-check -framework AudioToolbox
/tmp/airlift-pcm-check

swiftc -O -swift-version 5 src/Support.swift src/StreamOutput.swift src/Streamer.swift tests/TestSupport.swift tests/stream-check.swift -o /tmp/airlift-stream-check
/tmp/airlift-stream-check

swiftc -O -swift-version 5 src/Support.swift src/AirPlayFeatures.swift src/SpeakerBrowser.swift tests/TestSupport.swift tests/speaker-check.swift -o /tmp/airlift-speaker-check -framework Network
/tmp/airlift-speaker-check

swiftc -O -swift-version 5 src/Support.swift src/CastProtocol.swift src/WAVStream.swift tests/TestSupport.swift tests/cast-check.swift -o /tmp/airlift-cast-check -framework Network
/tmp/airlift-cast-check

swiftc -O -swift-version 5 src/Support.swift tests/TestSupport.swift tests/toggle-check.swift -o /tmp/airlift-toggle-check
/tmp/airlift-toggle-check

swiftc -O -swift-version 5 src/Support.swift tests/TestSupport.swift tests/rotation-check.swift -o /tmp/airlift-rotation-check
/tmp/airlift-rotation-check


swiftc -O -swift-version 5 src/Support.swift src/PlaneShape.swift src/MenuBarIcon.swift tests/TestSupport.swift tests/menubar-check.swift -o /tmp/airlift-menubar-check -framework AppKit -framework SwiftUI
/tmp/airlift-menubar-check

swiftc -O -swift-version 5 src/Support.swift src/Theme.swift src/PlaneShape.swift src/LiftRouteView.swift tests/TestSupport.swift tests/lift-route-check.swift -o /tmp/airlift-lift-route-check -framework AppKit -framework SwiftUI
/tmp/airlift-lift-route-check
