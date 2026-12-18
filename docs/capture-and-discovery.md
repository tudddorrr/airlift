# Capture and discovery

Airlift's menu bar popover picks an audio device, picks an AirPlay 2 speaker found on the local network, and records the captured audio to a WAV file.

## How it works

- `./build.sh` compiles `src/` into `Airlift.app` and signs it with the first Apple Development or Developer ID identity it finds.
- `Airlift.app/Contents/MacOS/Airlift --record out.wav --source "MacBook Pro Microphone" --seconds 10` resolves the named device, or the first input device when `--source` is absent, and writes 16-bit PCM WAV at the device input rate and channel count. The built-in microphone records as 1 ch at 48000 Hz. The command asks for Microphone permission when needed.
- `open Airlift.app` starts the menu bar app and opens its popover. Its header menu holds Mute default output and Quit. Quit terminates the app after capture stops and the WAV closes.
- The Source list comes from `kAudioHardwarePropertyDevices`, the same devices Audio MIDI Setup shows. Input-capable devices sort first and the first one is selected by default. The Speaker list comes from an `_airplay._tcp` NWBrowser. Rows survive only when the TXT features bits mark AirPlay 2.
- Mute default output starts on. It mutes the Mac's default output while lifting and restores the previous mute state on stop, toggle off, or failure.
- Start lifting opens a save panel, asks for Microphone permission, and starts the device input and WAV recording. Stop lifting stops the input, closes the file, and reports a write failure instead of claiming success.
- Picking a different source while lifting rebuilds the input capture and keeps the same recording file running.
- Opening the popover asks macOS for Microphone permission when it is undecided. A denial, or a permission already denied in System Settings, adds the Microphone row to the Missing permissions card. Its button opens the Microphone pane. Reopening the popover after granting returns to Idle.
- A blocked Local Network browser adds the Local Network row to the Missing permissions card. Its button opens the Local Network pane. Returning to the app restarts discovery.
- `./tests/check.sh` builds the app, runs the feature-bit checks, records 3 seconds from the default input device, and checks the WAV with `afinfo`.

## Rules

- Both the CLI and the popover record 16-bit PCM WAV at the device input rate and channel count. The WAV client format converts float input to Int16.
- AirPlay 2 detection uses the same feature bits as cliairplay. A comma-only `features` value parses as zero.
- Mute default output defaults on. It mutes the default output device while capturing and restores the prior mute state. Quit in the menu terminates the app through the app delegate, which stops capture, restores output mute, and finishes the WAV.
- `LSUIElement` keeps the app out of the Dock. The binary runs the record CLI for `--record` and `--help` and starts the menu bar app otherwise.

## Not now

- Device capture works for input channels. Output-only devices such as MacBook Pro Speakers and Turntable list but raise a no-input error on Start lifting.
- App capture, the Devices and Apps switcher, and the Apps tab left when the product moved to devices only.
- Ins and outs under devices, speaker models, and IP addresses all left the canvas at the user's request.
- Manual IP entry. The user cut Add speaker by IP, so discovery is the only speaker source.
- Elapsed timer. The user asked for a waveform instead.
- Lifting bar plane travel is fixed at 60 percent for now. The wave amplitude reacts to level.
- Dark mode on canvas covers the Lifting state. The app follows the system appearance for every state.
