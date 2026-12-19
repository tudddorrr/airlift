# Airlift

A native macOS menu bar app that sends one chosen audio input device to a chosen AirPlay 2 speaker, built first for a HomePod.

Status: Phase 3 complete. Phase 4 not started. Capture and discovery behavior lives in `docs/capture-and-discovery.md`. Streaming behavior lives in `docs/streaming.md`. Visual tokens and states live in `DESIGN.md`.

## Decisions already made

- **Target:** AirPlay 2 only. Skip AirPlay 1. Old speakers are out of scope.
- **Primary receiver:** HomePod. Every protocol choice must work there.
- **Sender engine:** `music-assistant/airplay-cli` (`cliairplay`), pinned to v0.5.30. Spawn it as a subprocess and feed it PCM on stdin.
- **Capture:** Audio MIDI Setup devices from `kAudioHardwarePropertyDevices` through a Core Audio device IOProc. No app or process taps.
- **Streaming:** fixed 48 kHz stereo s16le to the bundled engine. Resolve the speaker's Bonjour service to IPv4 and pass TXT records. `--protocol airplay2 --timing ntp` keeps the stream off UDP 319/320.
- **UI:** AppKit status item hosting a borderless `NSPanel` with a SwiftUI popover. The popover opens on launch and follows the system light or dark mode.
- **Brand:** Bubblegum Berry with the tokens in `DESIGN.md`.
- **License:** GPL-3.0, matching `cliairplay`.
- **Distribution:** personal open-source tool. Signed GitHub release or Homebrew cask. Not the App Store.

## Why this engine

`cliairplay` is the most actively maintained AirPlay 2 sender. Its issue tracker shows real HomePod testing for control discovery, sync drift, remote commands and latency on HomePod OS 27.

Rejected engines:

- `akustikrausch/airplay2-sender-cpp` (Apache-2.0). Clean embeddable C++ library and a fallback if `cliairplay` breaks on the HomePod. Sparse commits and realtime-only.
- `lmcgartland/airplay2-rs` (GPL-3.0). Alpha and unstable API.
- `Antoinenz/OpenAir` (GPL-3.0). Windows only.
- `shairport-sync`. Receiver, wrong direction. Useful as a protocol reference only.

## Hard constraints

- HomePod adds about 630 ms of fixed buffering to realtime audio. Expect 1 to 2 seconds end to end. Do not market it as lip-synced for video.
- HomePod transient pairing needs no PIN. There is no pairing screen for the common path.
- `cliairplay` needs `--cmdpipe` for every stream. Audio arrives as raw interleaved PCM on stdin.
- `cliairplay` does not discover devices. The app passes a resolved IPv4 address and TXT records with `--txt`.
- `cliairplay` is GPL-3.0. The app must ship with the same license and include `LICENSE` and `THIRD_PARTY_NOTICES.md`.
- Microphone permission uses `NSMicrophoneUsageDescription`. Local Network permission uses `NSLocalNetworkUsageDescription` and `NSBonjourServices` with `_airplay._tcp`. The app owns the Local Network grant for its child.
- `scripts/fetch-engine.sh` downloads the pinned engine and verifies its SHA256. `build.sh` bundles and signs it in `Airlift.app/Contents/Resources`.

## Architecture

```
Airlift.app (LSUIElement)
├── StatusBarController   NSStatusItem, borderless NSPanel, opens on launch
├── PopoverView           source and speaker lists, settings menu, lifting bar, status strips
├── AppModel              UI state, permissions, capture and stream lifecycle, mute
├── AudioSources          Core Audio device list from kAudioHardwarePropertyDevices
├── DeviceCapture         selected device input IOProc, float32 PCM plus peak
├── PCMConverter          fixed 48 kHz stereo s16le for streaming
├── WAVRecorder           CLI record sink, 16-bit PCM at device rate and channels
├── AirPlayBrowser        NWBrowser for _airplay._tcp, AirPlay 2 TXT filter
├── SpeakerResolver       Bonjour service to IPv4
└── Streamer              cliairplay child, stdin PCM, cmdpipe, status and errors, session.log
```

## Phase 2: capture and discovery (done)

Device source list, device input capture, Microphone and Local Network permissions, AirPlay 2 speaker discovery, settings menu with Quit and Mute default output, WAV record CLI, light and dark themes. Details are in `docs/capture-and-discovery.md` and `DESIGN.md`.

## Phase 3: streaming loop (done)

Live Start lifting replaces the save panel with streaming to the picked speaker. The app drives the engine through the cmdpipe contract, converts device audio to fixed 48 kHz stereo s16le, resolves the speaker IP and passes TXT records, handles source and format changes, marks `receiver_closed` as `Connection lost` with Reconnect, and appends every engine line to `~/Library/Logs/Airlift/session.log`. Details are in `docs/streaming.md` and `DESIGN.md`.

## Phase 4: polish and ship

- App icon, remaining states, and final menu bar polish.
- Add a setting toggle to start Airlift at login.
- Bundle both macOS arch binaries or `lipo` them into one universal binary. Sign and notarize the app.
- Add `LICENSE` (GPL-3.0), `THIRD_PARTY_NOTICES.md` and a source link.
- Write a short README with setup steps.
- Publish a signed release and optionally a Homebrew cask.

Output: a tagged GitHub release with the signed and notarized app archive, plus `LICENSE`, `THIRD_PARTY_NOTICES.md`, and a README with setup steps in the repo.

Check: on a clean Mac or a fresh user account, download the release. `spctl -a -vv Airlift.app` prints `accepted` and `Notarized Developer ID`. `codesign --verify --deep --strict Airlift.app` exits 0. `pgrep cliairplay` is empty after quit. Streaming to the HomePod works on the first launch.

## Acceptance criteria

- User installs the app, grants Microphone and Local Network, picks a device, picks a HomePod, and hears audio within 2 seconds of pressing start.
- Streaming survives 30 minutes with no drop or desync.
- Switching source devices recovers without restarting the app.
- Stopping restores the default output mute state.
- Unplugging a device or changing the default output does not crash the app.
- App quit always kills `cliairplay` and restores output mute.

## Open questions

- Will bundling a GPL-3.0 binary inside a notarized app pass signing and updates?

## References

- `music-assistant/airplay-cli` https://github.com/music-assistant/airplay-cli
- `airplay2-sender-cpp` https://github.com/akustikrausch/airplay2-sender-cpp
- `airplay2-rs` https://github.com/lmcgartland/airplay2-rs
- `shairport-sync` https://github.com/mikebrady/shairport-sync
