# Capture and discovery

Airlift captures one Audio MIDI Setup input device and finds AirPlay 2 speakers on the local network. The menu bar streams the picked source to the picked speaker. The `--record` CLI writes WAV for capture diagnostics.

## Sources and capture

- Sources are input-capable Audio MIDI Setup devices. Output-only devices and devices with no input channels stay hidden. The first input is selected by default.
- Airlift captures devices only. It does not capture apps or system audio through Core Audio process taps.
- Capture reads the selected device at its native rate and channel count. Streaming converts that audio; the CLI preserves the device rate and channel count.

## Discovery

- Speaker rows come from Bonjour discovery of AirPlay 2 services. Rows without the AirPlay 2 feature bits stay hidden.
- The current Mac's own receiver stays hidden. Other Macs on the network stay listed as AirPlay 2 speakers.
- The list shows names only. IP resolution starts when lifting starts and is never shown in the popover.
- The active speaker stays listed while lifting, even when discovery drops its advertisement. After stopping, a selected speaker that discovery has not returned stays listed until another speaker is selected.

## Permissions

- Airlift uses Microphone and Local Network permissions. The app owns the Local Network grant for its `cliairplay` child, which cannot get its own prompt.
- Opening the popover asks for Microphone access when undecided. A denial, or a blocked Local Network browse, adds rows to the Missing permissions card. Each row's button opens the matching System Settings pane. Returning to the app retries discovery when the Local Network browser was blocked.
- Missing permissions replace the status section instead of showing a capture or stream error. Granted permissions do not appear.

## About

- About Airlift closes the popover and opens the dialog with the version, author and source link.

## Mute, login and CLI

- Mute default output starts on and lives in the settings menu. It mutes the Mac's default output while lifting and restores the prior mute state on stop, toggle off, failure, takeover or quit.
- Start at login lives in the settings menu and starts off. Clicking either switch label flips its switch. A failed change returns the switch to the saved state and shows an alert.
- `Airlift --record` writes 16-bit PCM WAV at the capture rate and channel count for capture diagnostics. `--help` prints the options. The CLI is a separate process and is not the product stream. It restores output mute and finishes the WAV on stop, SIGINT or SIGTERM.
