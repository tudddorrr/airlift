# Airlift

Airlift sends one audio input device from Audio MIDI Setup to an AirPlay 2 speaker. It runs as a menu bar app on macOS and bundles the `cliairplay` engine.

## Install

1. Download the latest `Airlift.zip` from [Releases](https://github.com/tudddorrr/airlift/releases).
2. Unzip the archive and drag `Airlift.app` to Applications.
3. Open Airlift. The popover opens on launch.
4. Allow Microphone access when macOS asks. Allow Local Network access so Airlift can find speakers.
5. Pick a Source row and a Speaker row. Press Start lifting.

## Build from source

You need macOS 14.4 or later with the Xcode command line tools.

```sh
./scripts/build.sh
open Airlift.app
```

Run the checks with:

```sh
./scripts/check.sh
```

## Diagnostics

Airlift appends engine activity, commands and errors to `~/Library/Logs/Airlift/session.log`. The log has no rotation; delete it if it gets large.

To write a device capture to a WAV file without streaming:

```sh
Airlift.app/Contents/MacOS/Airlift --record out.wav --source "Device Name" --seconds 5
```

`--help` lists the options. macOS asks for Microphone access for Terminal if it is not granted.

## License

Airlift is licensed under GPL-3.0. See [LICENSE](LICENSE) and [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md). The bundled `cliairplay` comes from [music-assistant/airplay-cli](https://github.com/music-assistant/airplay-cli).
