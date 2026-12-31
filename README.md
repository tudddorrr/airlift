# Airlift

https://github.com/user-attachments/assets/3d25cea5-d6d4-4180-9a55-44fc970efc31

Airlift redirects audio input, output devices and system audio to AirPlay 2 and Cast speakers.

## Install

1. Download the latest [`Airlift.dmg`](https://github.com/tudddorrr/airlift/releases)
2. Install Airlift
3. Pick a Source and Speaker

## Build from source

You need macOS 14 or later with Xcode command line tools.

```sh
./scripts/build.sh
open Airlift.app
```

Pass `--arch arm64` or `--arch x86_64` to build for one architecture.

Run the checks with:

```sh
./scripts/check.sh
```

## Doop designs

Airlift was designed in [Doop](https://doop.design). The designs are [available here](https://doop.design/c/ZF2JYNiAZf).

## Diagnostics

Airlift appends streaming activity, commands and errors to `~/Library/Logs/Airlift/session.log`. The log rotates at 2 MB and keeps two old files.

To record a device capture to a 16-bit PCM WAV instead of streaming it:

```sh
Airlift.app/Contents/MacOS/Airlift --record out.wav --source "Device Name" --seconds 5
```

`--help` lists the options. It needs Microphone access to send an audio device to a speaker and System Audio Recording access to send System audio.

## License

Airlift is licensed under GPL-3.0. See [LICENSE](LICENSE) and [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).

The bundled `cliairplay` comes from [music-assistant/airplay-cli](https://github.com/music-assistant/airplay-cli).
