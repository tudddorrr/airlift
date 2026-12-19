# Capture and discovery

Airlift captures one Audio MIDI Setup input device and finds AirPlay 2 speakers on the local network. The menu bar popover streams the picked source to the picked speaker. The `--record` CLI writes WAV for capture checks.

## Sources and capture

- Sources are devices from `kAudioHardwarePropertyDevices`, the same list Audio MIDI Setup shows. Input-capable devices sort first and the first input is selected by default. Output-only devices stay listed but Start lifting fails with a no-input error.
- Airlift does not capture apps or system audio through Core Audio process taps. The product is device-first; app capture is a separate product.
- Capture reads the selected device's input IOProc as float32 at its native rate and channel count. Streaming converts it; the CLI keeps the device format.

## Discovery

- Speaker rows come from an `_airplay._tcp` `NWBrowser`. A row survives only when the TXT features bits mark AirPlay 2.
- AirPlay 2 detection uses the same feature bits as cliairplay. A comma-only `features` value parses as zero, and rows without an AirPlay 2 bit stay hidden.
- The current Mac's own AirPlay receiver is hidden. The browser compares the advertised service name with `Host.current().localizedName` so the Mac you are on does not show up as a destination.
- The list shows names only. IP resolution starts when lifting starts and is never shown in the popover.

## Permissions

- Microphone uses `NSMicrophoneUsageDescription`. Local Network uses `NSLocalNetworkUsageDescription` and `NSBonjourServices` with `_airplay._tcp`.
- The app owns the Local Network prompt and its `cliairplay` child inherits the grant. cliairplay cannot get its own prompt, so Local Network must be allowed for the app before the engine starts.
- Opening the popover asks macOS for Microphone permission when it is undecided. A denial, or a blocked Local Network browser, adds rows to the Missing permissions card. Its button opens the matching System Settings pane. Returning to the app retries discovery.
- Denied permissions replace the popover status section instead of showing a capture or stream error. Granted permissions do not appear.

## Mute and CLI

- Mute default output starts on and lives in the settings menu. It mutes the Mac's default output while lifting and restores the prior mute state on stop, toggle off, failure, takeover or quit.
- `Airlift --record out.wav [--source <name>] [--seconds <n>] [--mute]` writes 16-bit PCM WAV at the device input rate and channel count. The built-in microphone records as 1 ch at 48000 Hz. `--help` prints usage.
- The CLI exists for capture checks and as the diagnostic WAV path, not as the product stream. Quit restores output mute and finishes an active CLI WAV.

## Not now

- App capture, process taps, the Devices and Apps switcher, and the Apps tab: the product moved to devices only.
- Ins and outs under devices, speaker models, and IP addresses in the popover: cut from the UI.
- Manual Add speaker by IP: discovery is the only speaker source.
- Elapsed timer: the waveform is the live indicator.
- Recording WAV from the popover: live streaming replaced the save panel. The CLI stays for capture checks.
