# Airlift

A native macOS menu bar app that captures one Audio MIDI Setup input device, discovers AirPlay 2 speakers on the local network, and streams the capture to the picked speaker through bundled `cliairplay`. The `--record` CLI writes WAV for capture diagnostics.

## Commands

- `./scripts/build.sh` builds and signs `Airlift.app` from every `src/*.swift` file. It fetches the engine when `vendor/cliairplay` is missing, bundles the engine in `Contents/Resources`, and signs both.
- `./scripts/fetch-engine.sh` downloads the pinned `cliairplay` for both Mac architectures, checks its SHA256, and runs `--check`.
- `./scripts/check.sh` builds the app, runs the feature-bit, hidden-device, PCM, stream error, speaker, toggle and menu bar checks, and checks that the universal binaries and bundled assets exist. It needs no Microphone permission.
- `Airlift.app/Contents/MacOS/Airlift --record <out.wav> [--source <name>] [--seconds <n>] [--mute]` writes a 16-bit PCM WAV at the capture rate and channel count for capture diagnostics. `--help` lists the options. It needs Microphone permission for the terminal host.
- `open Airlift.app` launches the menu bar app. If it is already running, it opens the popover. Quit comes from the header menu.

## File map

- `src/AirliftApp.swift` owns the app delegate, status item, popover panel, and the hide/toggle gate.
- `src/AppModel.swift` owns UI state, permissions, capture lifecycle, streaming lifecycle, and output mute. `src/HiddenDevices.swift` stores hidden device ids and filters device lists.
- `src/DeviceCapture.swift` opens a Core Audio input device IOProc. `src/AudioSources.swift` lists Audio MIDI Setup input devices.
- `src/PCMConverter.swift` converts device audio to the engine PCM format. `src/WAVRecorder.swift` writes 16-bit PCM WAV at the capture rate and channel count. `src/RecordCLI.swift` drives the record CLI.
- `src/AirPlayBrowser.swift` discovers AirPlay 2 speakers. `src/AirPlayFeatures.swift` parses TXT feature bits. `src/SpeakerResolver.swift` resolves a Bonjour service to IPv4.
- `src/Streamer.swift` spawns `cliairplay`, writes PCM to stdin, drives the cmdpipe FIFO, collects status and errors, and appends `~/Library/Logs/Airlift/session.log`.
- `src/Theme.swift` holds `Palette` and `FontRamp`. `src/Motion.swift` holds the shortcut feedback label and the motion primitives for the feedback label and collapsing device rows. `src/PopoverView.swift` holds the SwiftUI popover, buttons, warning strips and connecting strip. `src/LiftRouteView.swift` draws the lifting route and plane. `src/PlaneShape.swift` holds the plane path. `src/MenuBarIcon.swift` draws the animated menu bar connecting and lifting marks. `src/MarqueeText.swift` scrolls truncated names.
- `src/AboutPanel.swift` holds the About dialog controller and view.
- `src/StartAtLogin.swift` reads and changes the app's login item.
- `src/AppIcon.svg` is the source for the generated `AppIcon.icns`.
- `src/Airlift.entitlements` carries the audio input entitlement for hardened runtime signing.
- `scripts/release.sh` builds, notarizes, staples, verifies, tags and publishes a release. It needs a Developer ID Application certificate and a notarytool keychain profile or `NOTARY_APPLE_ID`, `NOTARY_TEAM_ID` and `NOTARY_PASSWORD`.
- `Airlift.app/` and `vendor/` are generated and ignored. Do not edit them.
- Docs: `DESIGN.md` holds tokens and design guidance. `docs/capture-and-discovery.md` covers sources, discovery, permissions, mute and the record CLI. `docs/streaming.md` covers the engine contract, routing, states, stop and logs.

## Rules for changes

- Design first: if you have access to the Doop design, make the change there and wait for sign-off before changing Swift views. Keep the design and the Swift views matching on copy, colour, spacing and state.
- When you edit Doop, reuse a component when a piece repeats, and edit the component instead of each frame that uses it. Keep one frame per state, not per copy variation.
- Keep sources as Audio MIDI Setup devices only. Do not add app or System Audio capture through Core Audio process taps.
- Keep streaming behavior aligned with `docs/streaming.md`. Keep capture and permission behavior aligned with `docs/capture-and-discovery.md`.
- Keep colors and type on `Palette` and `FontRamp` in `src/Theme.swift`. Follow system light and dark mode.
- Keep permissions aligned with `src/Info.plist`. The app owns the Local Network grant for its `cliairplay` child.
- Keep `cliairplay` pinned to the version in `scripts/fetch-engine.sh` and bundled in `Contents/Resources`. Verify `--help` and the cmdpipe contract before changing version or flags. Never read a PATH `cliairplay`.
- Quit and stop must leave no `cliairplay` running and restore output mute.
- Update the matching doc when behavior, tokens, permissions or states change. Docs state current behavior and true limits only, and leave out "Not now" sections, roadmaps and values or internals the code already shows. Update `scripts/build.sh` and `scripts/check.sh` when adding files or checks.

## Testing notes

- A build replaces `Airlift.app` under a running copy, and a new launch exits while an old instance runs. Quit the old instance with `pkill -x Airlift` and relaunch `open Airlift.app` before reporting a UI change.
- The CLI uses the terminal host's Microphone permission. Test app permissions with `open Airlift.app` so macOS attributes prompts to the app bundle.
- For audio bugs, isolate capture with `--record`, then read `session.log` for engine behavior.
- Streaming checks need a speaker on the same network. Use a silent PCM harness when you need to test connect and stop without output.
