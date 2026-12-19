# Streaming

Airlift streams the picked source to the picked AirPlay 2 speaker through a bundled `cliairplay` v0.5.30 child.

## Engine and PCM format

- cliairplay is pinned to v0.5.30, fetched by `scripts/fetch-engine.sh`, SHA256-checked, and bundled and signed in `Contents/Resources`. The app never reads a PATH install, so the cmdpipe contract cannot drift.
- The engine is `music-assistant/airplay-cli`. It is the active AirPlay 2 sender with HomePod testing for control discovery, sync drift, remote commands and latency. AirPlay 1 speakers are out of scope.
- The engine reads raw interleaved PCM on stdin. Airlift sends fixed 48 kHz stereo s16le with `--samplerate 48000 --bitdepth 16 --channels 2`.
- cliairplay's AirPlay 2 wire formats are only 44100 or 48000 and stereo. Following each device's native rate would force an engine restart on source switches. One fixed format lets the engine keep playing when the source changes.
- `PCMConverter` converts the device float32 stream: mono copies to both channels, more than two channels keep the first two, and other rates resample to 48 kHz with `AudioConverter`.

## Routing and start

- cliairplay does not discover devices. Airlift resolves the picked Bonjour service to IPv4 with `NetService` and passes the numeric IP. Passing only the `.local` hostname is rejected because cliairplay fetches `/info` and can choose a different route than Apple's sender.
- The engine gets `--protocol airplay2 --port 7000 --timing ntp --client-name Airlift --txt <records> <ip>`. NTP works on the target network and stays off UDP 319/320. With `--timing auto`, a receiver that advertises PTP chooses PTP and binds those ports. TXT records are passed so `features`, `flags`, `model`, `osvers` and `srcvers` match Apple's sender.
- PCM feeds stdin as soon as capture starts. When cliairplay prints `[STATUS] audio buffered_ms=`, Airlift sends `START_UNIX_MS=<now + 500 ms>` followed by `ACTION=START`. The start instant is scheduled, not immediate.
- HomePod adds about 630 ms of fixed buffering and end-to-end latency is 1 to 2 seconds. Do not describe the stream as lip-synced for video.

## States and errors

- Start lifting shows `Connecting…` until cliairplay prints `[STATUS] playing`, then the live waveform and Stop lifting. Stop lifting ends the stream. There is no save panel.
- Picking another source while streaming swaps the capture and converter without restarting the engine. A format change on the selected device rebuilds capture and converter. Device removal stops the stream and shows `Failed to stream audio` with `<name> disconnected.`, then selects the first input.
- Picking another speaker restarts the stream on that speaker.
- `[STATUS] receiver_closed` means another sender took the speaker. Airlift stops capture, restores mute, and shows `Connection lost` with `Reconnect to take the speaker back.` and Reconnect. It never reconnects automatically because that fights the other sender and loops while that user keeps the speaker.
- A `[STATUS] error` line stops capture and shows `Failed to stream audio`. `connect_failed` maps to `Check that <speaker> is on the same network.` Other errors show the engine detail text. A blocked Local Network browser falls through to the Missing permissions card. Start lifting retries.

## Volume

- Airlift owns one speaker level. It stores the last slider value in `UserDefaults` under `speakerVolume`, defaults it to 60, and sends `VOLUME=<0-100>` to the engine when it reports `[STATUS] connected` and on every change while a run is active.
- The engine maps 0 to mute at -144 dB and 100 to 0 dB on a linear-in-dB curve. The engine does not report the receiver's current volume, so the slider shows Airlift's stored value and sets the speaker to it when the stream connects.
- The volume row sits at the top of the Speaker section and shows whenever a speaker is selected and permissions are granted. Changes made while idle take effect when the next stream connects.

## Stop, quit and log

- Stop sends `ACTION=STOP`, closes stdin, waits 2 seconds, then sends SIGTERM. After 2 more seconds it sends SIGKILL. Quit kills the engine immediately and waits, so `pgrep cliairplay` is empty after quit. Replacing an engine during a speaker switch terminates the old child off the main thread.
- Every cliairplay stdout and stderr line is appended with a timestamp to `~/Library/Logs/Airlift/session.log`, along with engine spawn, exit and command lines. The log is append-only with no rotation: long runs need history, and a personal tool can delete it.

## Not now

- Separate Stream button, stream-plus-WAV recording, or keeping the save panel: one start path only.
- Auto-reconnect on `receiver_closed`: fights the other sender.
- Locking the source list while lifting or restarting the engine on every source change: switching should keep audio playing.
- Following device rate and channels: AirPlay 2 wire formats are 44100 or 48000 stereo.
- Hostname-only routing or protocol auto: IP plus TXT with forced AP2/NTP avoids route surprises and PTP ports.
- Overwriting or rotating `session.log`: append-only is enough for diagnosis.
- Committing the engine binary or reading it from PATH: the SHA-checked fetch keeps the repo small and the engine version fixed.
- Immediate SIGTERM on stop, never force-killing, or leaving cleanup to the OS on quit: each leaves the speaker or child in the wrong state.
