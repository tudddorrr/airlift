# Airlift Phase 1 spikes

Three runnables prove the risky parts before any app UI exists.

## Build

```
./spike/fetch-engine.sh
./spike/build.sh
```

`fetch-engine.sh` downloads `cliairplay` v0.5.30 for the current architecture, verifies the release SHA256, and runs `--check`. `build.sh` compiles everything and signs `spike-app.app` with the first Apple Development or Developer ID identity it finds. Set `CLIAIRPLAY` to override the engine path used by `tone`.

## tone

Spawns `cliairplay`, writes s16le 44.1 kHz stereo PCM to stdin, and drives the cmdpipe.

```
./spike/tone [--host Study.local] [--seconds 5] [--wav file.wav] [--timing auto|ntp|ptp] [--ap2-native] [--txt records]
```

Prints both child streams with timestamps and exits non-zero when the start ack is missing or an `[ERROR]` line arrives. Pass `--timing ntp` to avoid UDP 319/320.

## spike-app

```
open spike/spike-app.app --args --host Study.local
open spike/spike-app.app --args --autostart --host Study.local
```

Window shows Start, Stop, a Local Network check button, status, and the child logs. The app logs to `~/Library/Logs/Airlift/spike-app.log`. Quit kills the child. `--check-network` starts an `_airplay._tcp` browse on launch.

## tap-test

```
./spike/tap-test [--app Music] [--seconds 4] [--mode both|tap|tap+output]
```

Taps the running app's Core Audio process and prints callbacks, frames, and peak per second for a tap-only aggregate and a tap plus default-output aggregate. Start playback in the target app first so a process object exists.
