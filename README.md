# Airlift

Airlift redirects audio to AirPlay 2 speakers.

https://github.com/user-attachments/assets/3d25cea5-d6d4-4180-9a55-44fc970efc31

## Install

1. Download the latest `Airlift.dmg` from [Releases](https://github.com/tudddorrr/airlift/releases).
2. Open the dmg and drag `Airlift.app` to Applications.
3. Open Airlift, pick a Source + Speaker then start lifting.

## Build from source

You need macOS 14 or later with Xcode command line tools.

```sh
./scripts/build.sh
open Airlift.app
```

Run the checks with:

```sh
./scripts/check.sh
```

## Diagnostics

Airlift appends engine activity, commands and errors to `~/Library/Logs/Airlift/session.log`. The logs currently do not rotate.

To record a device capture to a 16-bit PCM WAV instead of streaming it:

```sh
Airlift.app/Contents/MacOS/Airlift --record out.wav --source "Device Name" --seconds 5
```

`--help` lists the options. Your terminal will request Microphone access.

## License

Airlift is licensed under GPL-3.0. See [LICENSE](LICENSE) and [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md). The bundled `cliairplay` comes from [music-assistant/airplay-cli](https://github.com/music-assistant/airplay-cli).
