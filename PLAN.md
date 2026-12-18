# Airlift

A native macOS menu bar app that sends one chosen audio source to a chosen AirPlay 2 speaker, built first for a HomePod.

Status: research complete, no code written.

## Decisions already made

- **Target:** AirPlay 2 only. Skip AirPlay 1. Old speakers are out of scope.
- **Primary receiver:** HomePod. Every protocol choice must work there.
- **Sender engine:** `music-assistant/airplay-cli` (`cliairplay`), pinned to v0.5.30. Spawn it as a subprocess and feed it PCM on stdin.
- **Capture:** Core Audio process taps (`CATapDescription`, macOS 14.4+).
- **UI:** SwiftUI menu bar app.
- **License:** GPL-3.0, matching `cliairplay`.
- **Distribution:** personal open-source tool. Signed GitHub release or Homebrew cask. Not the App Store.

## Why this engine

`cliairplay` is the most actively maintained AirPlay 2 sender (releases weekly, 73 commits in the last quarter of 2026). Its issue tracker shows extensive real HomePod testing, including fixed HomePod control discovery, sync drift, remote commands, and latency measurements on HomePod OS 27.

Rejected:

- `akustikrausch/airplay2-sender-cpp` (Apache-2.0): clean embeddable C++ library, good fallback if `cliairplay` breaks on the user's HomePod. Sparse commits and realtime-only.
- `lmcgartland/airplay2-rs` (GPL-3.0): alpha, unstable API.
- `Antoinenz/OpenAir` (GPL-3.0): Windows only.
- `shairport-sync`: receiver, wrong direction. Useful as protocol reference only.

## Hard constraints

- HomePod adds about 630 ms of fixed buffering to realtime audio. Expect 1-2 seconds end to end. Do not market it as lip-synced for video.
- HomePod transient pairing needs no PIN. No pairing screen for the common path.
- `cliairplay` needs `--cmdpipe` for every stream. Audio arrives as raw interleaved PCM on stdin.
- Default input format is s16le, 44100 Hz, stereo. Set `--samplerate`, `--bitdepth`, `--channels` if capture differs.
- PTP timing binds UDP 319 and 320 and may need privilege. It falls back to NTP. Test HomePod with NTP before shipping a helper.
- `cliairplay` is GPL-3.0. The app must ship with the same license and include `LICENSE` and `THIRD_PARTY_NOTICES.md`.
- Capture permission is "System Audio Recording Only" (`kTCCServiceAudioCapture`), not Screen Recording.
- The app bundle needs `NSAudioCaptureUsageDescription`. Local Network permission must also be granted for the spawned process.

## Architecture

```
SwiftUI app (Airlift.app)
├── SourcePicker        lists apps currently producing audio
├── TapCapture          CATapDescription -> private aggregate device -> IOProc PCM
├── DestinationBrowser  NWBrowser for _airplay._tcp, filters to AirPlay 2 devices
├── Streamer            spawns cliairplay, writes PCM to stdin, writes commands to cmdpipe, parses stdout
└── Permissions         requests audio capture, local network, shows errors
```

### SourcePicker

Enumerate running audio processes with Core Audio (`kAudioHardwarePropertyProcessObjectList` and process properties). Show app name and icon, plus one "System Audio" entry.

### TapCapture

Create one `CATapDescription` for the selected process, or one global tap for System Audio. Set the mute behavior to silence that app for the user while streaming. Create a private aggregate device with the tap as a subtap and drift compensation on. Run an IOProc on the aggregate device and push PCM to the Streamer. Teardown destroys the aggregate device, tap, and IOProc.

Gotchas confirmed in research:

- Missing `NSAudioCaptureUsageDescription` makes permission silently fail with `kAudioHardwareNotPermittedError` (`nope`).
- Ad-hoc signing makes macOS forget the TCC grant on each rebuild. Use a real Development certificate during development.
- A tap-only aggregate device without a clock-driving subdevice had IOProc callbacks never firing for one developer. Test this early. Fallback is adding the current output device as a subdevice or capturing with ScreenCaptureKit, which uses Screen Recording instead.

### DestinationBrowser

Use `NWBrowser` for `_airplay._tcp`. Parse the TXT record and keep devices with AirPlay 2 feature bits, then hand the TXT data to `cliairplay` via `--txt` so its route auto-selection matches Apple's sender. For the user's HomePod, prefer `--protocol airplay2` unless auto-detection proves reliable. The app can also allow entering a host/IP as a manual fallback.

### Streamer

Spawn the bundled binary:

```
cliairplay-macos-<arch> --protocol airplay2 --port 7000 --cmdpipe <fifo> <ip>
```

- Pipe PCM to stdin. Default is s16le 44.1 kHz stereo.
- Write commands to the cmdpipe path. Send `START_UNIX_MS=<ms>` then `ACTION=START` to begin. Use `ACTION=FLUSH` to reset.
- Read stdout `[STATUS]` lines for `buffered_ms`, `started`, and errors. Surface errors in the UI.
- HomePod remote events (pause, skip) arrive on stdout as `[EVENT]`. Forward them if the UI can use them.
- Kill the process on stop and on app quit.

### Permissions

Request capture permission on first use and explain the microphone/audio icon in the menu bar. Request Local Network permission before discovery. Show a clear panel with a System Settings deep link when the user denied either.

## Phases

Each phase ends with an artifact you can run or inspect, and a check that fails until the phase is done. The next phase starts once the check passes. No dates.

### Phase 1: prove the risky parts

- Download `cliairplay` v0.5.30 macOS binary. Read `--help`.
- From a terminal, stream a test tone or a WAV to the HomePod. Confirm `--protocol airplay2`, transient pairing, and NTP vs PTP behavior.
- Build a minimal `.app` that spawns `cliairplay`, pipes a test tone to stdin, and plays on the HomePod. Confirm Local Network permission and process cleanup.
- Write a Swift test app that creates a process tap and receives non-zero PCM from a playing Music app. Confirm TCC behavior and IOProc callback delivery.

Output: a `spike/` folder with three runnables (`tone`, `spike-app`, `tap-test`) and `spike/RESULTS.md`. `RESULTS.md` answers every open question in this file that a Phase 1 run can answer, and each answer names the command and the output it came from.

Check: `tone` and `spike-app` make the HomePod play a tone. `tap-test` prints a non-zero peak while Music plays. `RESULTS.md` names the aggregate-device setup that delivered callbacks. Do not build UI before this.

### Phase 2: capture and discovery

- Source picker UI with running audio apps and System Audio.
- Tap lifecycle: start, stop, switch source while streaming.
- Test mute of the original app output.
- `NWBrowser` destination picker with HomePod filtering.
- Manual IP fallback.

Output: `Airlift.app` with the source picker, the destination picker, and a record mode that writes captured PCM to a WAV file (`Airlift.app/Contents/MacOS/Airlift --record out.wav --source Music --seconds 10`). Muting the source app is a toggle in the picker.

Check: run the record command with Music playing. `afinfo out.wav` reports a file with 10 seconds of audio at the capture rate, and `afplay out.wav` plays the song you heard. The destination picker lists your HomePod with its IP and model from the TXT record. Turning mute on silences Music while the capture continues, and turning it off restores it. Stop leaves the Music app at normal output.

### Phase 3: streaming loop

- Wire capture PCM into `cliairplay` stdin.
- Start/stop with the cmdpipe contract.
- Parse status and errors.
- Resample if capture rate differs from 44.1 kHz.
- Handle audio format changes, app quit, source device change, and HomePod sleep/takeover.

Output: the app streams the picked source to the picked HomePod. It writes `~/Library/Logs/Airlift/session.log` with every `[STATUS]` and `[EVENT]` line and their timestamps.

Check: press start and hear audio within 2 seconds. A 30 minute run produces a log with no error lines and `buffered_ms` within the band measured in Phase 1. Switching sources mid-stream keeps audio playing. Quitting the app leaves `pgrep cliairplay` empty. Every acceptance criterion below passes, with the log or observation that shows it.

### Phase 4: polish and ship

- Menu bar UI, app icon, states (idle, connecting, streaming, error, permission needed).
- Bundle both macOS arch binaries or `lipo` them into one universal binary. Sign the embedded binaries. Sign and notarize the app.
- Add `LICENSE` (GPL-3.0) and source link.
- Write a short README with setup steps.
- Publish a signed release and optionally a Homebrew cask.

Output: a tagged GitHub release with the signed and notarized app archive, plus `LICENSE`, `THIRD_PARTY_NOTICES.md`, and a README with setup steps in the repo.

Check: on a clean Mac or a fresh user account, download the release. `spctl -a -vv Airlift.app` prints `accepted` and `Notarized Developer ID`. `codesign --verify --deep --strict Airlift.app` exits 0. `pgrep cliairplay` is empty after quit. Streaming to the HomePod works on the first launch.

## Acceptance criteria

- User installs the app, grants two permissions, picks an app, picks a HomePod, and hears audio within 2 seconds of pressing start.
- Streaming survives 30 minutes with no drop or desync.
- Switching sources recovers without restarting the app.
- Stopping restores the source app's normal output.
- Unplugging headphones or changing default output does not crash the app.
- App quit always kills `cliairplay`.

## Open questions

- Which tap aggregate-device setup reliably delivers IOProc callbacks on macOS 27? Test both tap-only and tap plus output subdevice.
- How does the Local Network permission prompt behave for a binary spawned by a signed app? Verify whether the app or the child owns the prompt.
- Does the HomePod need PTP on the user's network? If NTP works, avoid privileged ports entirely.
- Does `cliairplay` auto-discover devices itself, or must the app always pass IP and TXT?
- Will bundling a GPL-3.0 binary inside a notarized app pass signing and subsequent updates without issue?
- What happens when the HomePod already has an active session from another device? Define the reconnect or takeover UX.

## References

- `music-assistant/airplay-cli` https://github.com/music-assistant/airplay-cli
- `airplay2-sender-cpp` https://github.com/akustikrausch/airplay2-sender-cpp
- `airplay2-rs` https://github.com/lmcgartland/airplay2-rs
- `shairport-sync` (protocol reference) https://github.com/mikebrady/shairport-sync
- Core Audio taps: https://developer.apple.com/documentation/coreaudio/capturing-system-audio-with-core-audio-taps
