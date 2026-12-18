# Airlift

A native macOS menu bar app that captures audio from an Audio MIDI Setup input device, discovers AirPlay 2 speakers with NWBrowser, and records the capture to WAV. Streaming to the speaker is Phase 3.

## Commands

- `./build.sh` builds and signs `Airlift.app` with the first Apple Development or Developer ID identity it finds.
- `./tests/check.sh` builds the app, runs the AirPlay feature-bit checks, records 3 seconds from the default input device, and checks the WAV with `afinfo`. It needs Microphone permission for the terminal host. Set `SKIP_CAPTURE=1` to skip the recording on machines with no audio input device.
- `.github/workflows/ci.yml` runs `./tests/check.sh` on macOS with `SKIP_CAPTURE=1` for pushes and pull requests.
- `open Airlift.app` launches the menu bar app. Quit comes from the header menu.

## Layout

- `src/main.swift` dispatches `--record` and `--help` to `RecordCLI.runRecordCLI`, otherwise starts `NSApplication` with `AppDelegate`.
- `src/AirliftApp.swift` owns the app delegate, status item, popover, and the launch-open behavior.
- `src/AppModel.swift` owns UI state, permission checks, capture lifecycle, and output mute.
- `src/DeviceCapture.swift` opens a Core Audio input device IOProc. `src/AudioSources.swift` lists devices from `kAudioHardwarePropertyDevices`.
- `src/WAVRecorder.swift` writes 16-bit PCM WAV at the device rate and channel count. `src/RecordCLI.swift` drives the CLI.
- `src/AirPlayBrowser.swift` discovers `_airplay._tcp` speakers. `src/AirPlayFeatures.swift` holds the TXT feature-bit parser.
- `src/PopoverView.swift` holds the SwiftUI popover, palette, type ramp, and lifting bar.
- `src/Info.plist` carries the bundle and permission descriptions.
- `build.sh` lists source files explicitly. Update it when adding or removing a Swift file.

## Rules for changes

- Sources are audio devices from Audio MIDI Setup only. Do not reintroduce app or System Audio capture with Core Audio process taps.
- Capture uses the selected device's input. Output-only devices list but fail Start lifting with a no-input error.
- Capture is 16-bit WAV at the input device rate and channel count. The built-in microphone is 1 ch at 48000 Hz.
- Keep colors and type on `Palette` and `FontRamp` in `src/PopoverView.swift`. The app follows system light and dark appearance.
- Keep permissions aligned with `src/Info.plist`. Microphone uses `NSMicrophoneUsageDescription`. Local Network uses `NSLocalNetworkUsageDescription` and `NSBonjourServices` with `_airplay._tcp`.
- Quit must stop capture, restore the default output mute state, and finish the WAV.
- Visual direction, tokens, components and state specs live in `DESIGN.md`. Behavior, checks and limits live in `docs/capture-and-discovery.md`. `PLAN.md` is the original phase plan and is partly superseded by those two files.
- Update the relevant doc when behavior, tokens, permissions or states change.
