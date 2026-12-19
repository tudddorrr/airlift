# Airlift

A native macOS menu bar app that captures one Audio MIDI Setup input device, discovers AirPlay 2 speakers with NWBrowser, and streams the capture to the picked speaker through bundled `cliairplay` v0.5.30. The `--record` CLI still writes WAV for capture checks.

## Commands

- `./build.sh` builds and signs `Airlift.app`. It runs `./scripts/fetch-engine.sh` when `vendor/cliairplay` is missing, bundles the engine in `Contents/Resources`, and signs both. `build.sh` lists Swift files explicitly.
- `./scripts/fetch-engine.sh` downloads pinned `cliairplay` v0.5.30 for the current architecture, checks its SHA256, and runs `--check`.
- `./tests/check.sh` builds the app, runs the feature-bit, PCM, stream error and toggle checks, records 3 seconds from the default input device, and checks the WAV with `afinfo`. It needs Microphone permission for the terminal host. Set `SKIP_CAPTURE=1` to skip the recording. CI runs with `SKIP_CAPTURE=1`.
- `open Airlift.app` launches the menu bar app. Quit comes from the header menu.

## File map

- `src/AirliftApp.swift` owns the app delegate, status item, popover panel, and the hide/toggle gate.
- `src/AppModel.swift` owns UI state, permissions, capture lifecycle, streaming lifecycle, and output mute.
- `src/DeviceCapture.swift` opens a Core Audio input device IOProc. `src/AudioSources.swift` lists devices from `kAudioHardwarePropertyDevices`.
- `src/PCMConverter.swift` converts device float32 audio to 48 kHz stereo s16le. `src/WAVRecorder.swift` writes 16-bit PCM WAV at the device rate and channels. `src/RecordCLI.swift` drives the record CLI.
- `src/AirPlayBrowser.swift` discovers `_airplay._tcp` speakers. `src/AirPlayFeatures.swift` parses TXT feature bits. `src/SpeakerResolver.swift` resolves a Bonjour service to IPv4.
- `src/Streamer.swift` spawns `cliairplay`, writes PCM to stdin, drives the cmdpipe FIFO, collects status and errors, and appends `~/Library/Logs/Airlift/session.log`.
- `src/PopoverView.swift` holds the SwiftUI popover, `Palette`, `FontRamp`, lifting bar, connecting strip, warning strips, and buttons.
- Other files: `src/main.swift`, `src/OutputMute.swift`, `src/Support.swift`, `src/Info.plist`, `scripts/fetch-engine.sh`.
- `Airlift.app/` and `vendor/` are generated and ignored. Do not edit them.
- Docs: `DESIGN.md` holds tokens, layout, states and copy. `docs/capture-and-discovery.md` covers sources, discovery, permissions, mute and the record CLI. `docs/streaming.md` covers the engine contract, PCM format, routing, states, stop and logs. `PLAN.md` is the original phase plan and is superseded where it disagrees with these.

## Rules for changes

- Keep sources as Audio MIDI Setup devices only. Do not add app or System Audio capture through Core Audio process taps.
- Keep streaming format, engine flags, routing and stop behavior aligned with `docs/streaming.md`. Keep capture and permission behavior aligned with `docs/capture-and-discovery.md`.
- Keep colors and type on `Palette` and `FontRamp` in `src/PopoverView.swift`. Follow system light and dark mode.
- Keep permissions aligned with `src/Info.plist`. The app owns the Local Network grant for its `cliairplay` child.
- Keep `cliairplay` pinned to v0.5.30 and bundled in `Contents/Resources`. Verify `--help` and the cmdpipe contract before changing version or flags. Never read a PATH `cliairplay`.
- Quit and stop must leave no `cliairplay` running and restore output mute. Check `pgrep cliairplay` after quit.
- Update the matching doc when behavior, tokens, permissions or states change. Update `build.sh` and `tests/check.sh` when adding files or checks.

## Testing notes

- Run `--record` checks from the terminal host with Microphone permission. Test app permissions with `open Airlift.app` so macOS attributes the prompt to the app bundle.
- A rebuild resets the app bundle's Local Network grant. Direct binary launches inherit the terminal host's grant and hide permission bugs, so test Local Network from `open Airlift.app`.
- Live speaker streaming needs the HomePod on the same network. Use a silent PCM harness to verify resolution, start, stop and `pgrep cliairplay` without making noise.
