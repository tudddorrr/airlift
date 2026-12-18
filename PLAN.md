# Airlift

A native macOS menu bar app that sends one chosen audio input device to a chosen AirPlay 2 speaker, built first for a HomePod.

Status: Phase 2 complete. Phase 3 not started. Behavior and limits are in `docs/capture-and-discovery.md`. Visual tokens and states are in `DESIGN.md`.

## Decisions already made

- **Target:** AirPlay 2 only. Skip AirPlay 1. Old speakers are out of scope.
- **Primary receiver:** HomePod. Every protocol choice must work there.
- **Sender engine:** `music-assistant/airplay-cli` (`cliairplay`), pinned to v0.5.30. Spawn it as a subprocess and feed it PCM on stdin.
- **Capture:** Audio MIDI Setup devices from `kAudioHardwarePropertyDevices` through a Core Audio device IOProc. No app or process taps.
- **UI:** AppKit status item hosting an `NSPopover` with a SwiftUI popover. The popover opens on launch and follows the system light or dark mode.
- **Brand:** 08 Bubblegum Berry with the tokens in `DESIGN.md`.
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
- HomePod transient pairing needs no PIN. No pairing screen for the common path.
- `cliairplay` needs `--cmdpipe` for every stream. Audio arrives as raw interleaved PCM on stdin. Default input is s16le, 44100 Hz, stereo. Set `--samplerate`, `--bitdepth`, `--channels` when capture differs, if the binary accepts those flags.
- `cliairplay` does not discover devices. The app passes a resolved host IP and can pass TXT records with `--txt`.
- NTP worked on this network in Phase 1. Use `--timing ntp` to stay off UDP 319 and 320.
- `cliairplay` is GPL-3.0. The app must ship with the same license and include `LICENSE` and `THIRD_PARTY_NOTICES.md`.
- Microphone permission uses `NSMicrophoneUsageDescription`. Local Network permission uses `NSLocalNetworkUsageDescription` and `NSBonjourServices` with `_airplay._tcp`.
- The engine binary and fetch script were removed with `spike/`. Phase 3 must restore a fetch script for v0.5.30 and bundle the binary in `Airlift.app/Contents/Resources`.

## Architecture

```
Airlift.app (LSUIElement)
├── StatusBarController   NSStatusItem, NSPopover, opens on launch
├── PopoverView           source list, speaker list, settings menu, lifting bar
├── AppModel              state, capture lifecycle, mute, permissions
├── AudioSources          Core Audio device list from kAudioHardwarePropertyDevices
├── DeviceCapture         selected device input IOProc, float32 PCM plus peak
├── WAVRecorder           CLI record sink, 16-bit PCM at device rate and channels
├── AirPlayBrowser        NWBrowser for _airplay._tcp, AirPlay 2 TXT filter
└── Streamer (Phase 3)    cliairplay child, stdin PCM, cmdpipe, status, session.log
```

### Streamer in Phase 3

- Bundle `cliairplay` in `Contents/Resources` and spawn it with `--protocol airplay2 --port 7000 --timing ntp --cmdpipe <fifo> <ip>`.
- Make a FIFO for cmdpipe. Open it for writing after spawn. Send `START_UNIX_MS=<ms>` then `ACTION=START` once PCM is buffered. Use `ACTION=FLUSH` when resetting.
- Pipe PCM to stdin. Convert `DeviceCapture` float32 to the format `cliairplay` wants.
- Read stdout and stderr for `[STATUS]` and `[EVENT]` lines. Surface errors in the popover and write every line with a timestamp to `~/Library/Logs/Airlift/session.log`.
- Resolve the picked speaker from its NWBrowser endpoint to an IP. Pass the TXT record with `--txt` so route selection matches Apple's sender.
- Kill the child on stop, source failure and app quit. The app delegate also restores default output mute on quit.

## Phase 2: capture and discovery (done)

Device source list, device input capture, Microphone permission, AirPlay 2 speaker discovery, settings menu with Quit and Mute default output, WAV record CLI, light and dark themes.

Output and check details are in `docs/capture-and-discovery.md`. `./tests/check.sh` records 3 seconds from the default input device and checks the WAV with `afinfo`.

## Phase 3: streaming loop

- Settle the PCM format first. Try passing the device rate and channel count to `cliairplay`. If it needs s16le 44.1 kHz stereo, convert and resample from `DeviceCapture` float32.
- Stream the picked source to the picked speaker through the Streamer.
- Replace the Start lifting save panel and WAV path with live streaming. Keep the CLI `--record` path for capture checks.
- Start and stop with the cmdpipe contract. Parse status and errors.
- Handle audio format changes, source device changes, device removal, and HomePod sleep or takeover.
- Treat `receiver_closed` as another sender taking over. Stop the state and offer Reconnect.
- Write `~/Library/Logs/Airlift/session.log` with every `[STATUS]` and `[EVENT]` line and its timestamp.

Output: the app streams the picked device to the picked HomePod and logs the session.

Check: press start and hear audio within 2 seconds. A 30 minute run has a log with no error lines and a stable `buffered_ms`. Switching source devices mid-stream keeps audio playing. Quitting leaves `pgrep cliairplay` empty.

### Phase 3 questions to settle

- Which PCM format does `cliairplay` accept for 48 kHz mono and other device formats? Verify `--help` on the pinned binary before writing a resampler.
- Does the app pass the device TXT record and `--protocol airplay2`, or rely on auto-selection? Phase 1 showed both native AP2 and auto selection worked on the HomePod.
- How should source switches behave when the new device has a different rate or channel count? Restart `cliairplay` or convert to one fixed format.
- What does the popover show for connecting, reconnecting and takeover? Add those states to `DESIGN.md` and the canvas before coding the UI.

## Phase 4: polish and ship

- App icon, remaining states, and final menu bar polish.
- Bundle both macOS arch binaries or `lipo` them into one universal binary. Sign the embedded engine. Sign and notarize the app.
- Add `LICENSE` (GPL-3.0) and source link.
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

- Does `cliairplay` accept the built-in microphone's 48 kHz mono directly, or does it need resampling?
- What host address does the NWBrowser endpoint give for the HomePod, and how fast does it resolve?
- What HomePod takeover copy and reconnect action should the popover use?
- Will bundling a GPL-3.0 binary inside a notarized app pass signing and updates?

## References

- `music-assistant/airplay-cli` https://github.com/music-assistant/airplay-cli
- `airplay2-sender-cpp` https://github.com/akustikrausch/airplay2-sender-cpp
- `airplay2-rs` https://github.com/lmcgartland/airplay2-rs
- `shairport-sync` https://github.com/mikebrady/shairport-sync
