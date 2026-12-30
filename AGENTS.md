# Airlift

A native macOS menu bar app that captures an Audio MIDI Setup input device, an output device, or system audio, discovers AirPlay 2 and Cast speakers on the local network, and streams the capture to the picked AirPlay 2 or Cast speaker. The `--record` CLI writes WAV for capture diagnostics.

## Commands

- `./scripts/build.sh` builds and signs `Airlift.app`.
- `./scripts/fetch-engine.sh` downloads the pinned `cliairplay` for both Mac architectures and verifies it.
- `./scripts/check.sh` builds the app and runs the checks. It needs no Microphone permission.
- `Airlift.app/Contents/MacOS/Airlift --record <out.wav> [--source <name>] [--seconds <n>] [--mute]` writes a 16-bit PCM WAV at the capture rate and channel count for capture diagnostics. `--help` lists the options. It needs Microphone permission for an input device and System Audio Recording permission for a tap, granted to the terminal host.
- `open Airlift.app` launches the menu bar app. If it is already running, it opens the popover.

## Rules for changes

- Keep sources to Audio MIDI Setup input devices, output-only devices, and System audio through Core Audio process taps. Do not add per-app capture.
- Keep streaming behavior aligned with `docs/streaming.md`, because that file holds the engine contract the code matches. Keep capture and permission behavior aligned with `docs/capture-and-discovery.md`.
- Keep colors and type on `Palette` and `FontRamp` in `src/Theme.swift`. Follow system light and dark mode.
- Keep permissions aligned with `src/Info.plist`. The app owns the Local Network grant for its `cliairplay` child.
- Keep `cliairplay` pinned to the version in `scripts/fetch-engine.sh` and bundled in `Contents/Resources`. Verify `--help` and the cmdpipe contract before changing version or flags. Never read a PATH `cliairplay`, because the app only matches the pinned engine's contract.
- Quit and stop must leave no `cliairplay` running and restore output mute and tapped audio.
- Update the matching doc when behavior, tokens, permissions or states change. Docs state current behavior and true limits only, and leave out "Not now" sections, roadmaps and values or internals the code already shows. Update `scripts/build.sh` and `scripts/check.sh` when adding files or checks.

## Testing notes

- A build replaces `Airlift.app` under a running copy, and a new launch exits while an old instance runs. Quit the old instance with `pkill -x Airlift` and relaunch `open Airlift.app` before reporting a UI change.
- The CLI uses the terminal host's Microphone or System Audio Recording permission. Test app permissions with `open Airlift.app` so macOS attributes prompts to the app bundle.
- For audio bugs, isolate capture with `--record`, then read `session.log` for engine behavior.
- Streaming checks need a speaker on the same network. Use a silent PCM harness when you need to test connect and stop without output.
- I run the live streaming and real-device tests myself. Ask me to test instead of streaming to my speakers.
