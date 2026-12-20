# Capture and discovery

Airlift captures one Audio MIDI Setup input device and finds AirPlay 2 speakers on the local network. The menu bar streams the picked source to the picked speaker. The `--record` CLI writes WAV for capture diagnostics.

## Sources and capture

- Sources are Audio MIDI Setup devices. Aggregate devices stay listed even with no input channels connected. Output-only devices and other devices with no input channels stay hidden. Sources and speakers are ordered by name, ignoring case. The first source is selected by default.
- Start lifting on a source with no input channels shows the connecting strip and waits. The lift starts when the source gains input channels, checked every second.
- Selecting a source with no input channels while lifting switches the selection, stops the active capture and waits the same way.
- Losing the selected source's input channels while lifting stops the stream and shows `<name> has no audio input`.
- Airlift captures devices only. It does not capture apps or system audio through Core Audio process taps.
- Capture reads the selected device at its native rate and channel count. Streaming converts that audio; the CLI preserves the device rate and channel count.

## Discovery

- Speaker rows come from Bonjour discovery of AirPlay 2 services. Rows without the AirPlay 2 feature bits stay hidden.
- The current Mac's own receiver stays hidden. Other Macs on the network stay listed as AirPlay 2 speakers.
- The list shows names only. IP resolution starts when lifting starts and is never shown in the popover.
- The active speaker stays listed while lifting, even when discovery drops its advertisement. After stopping, a selected speaker that discovery has not returned stays listed until another speaker is selected.

## Hidden devices

- Hovering a device icon tile swaps it for the hide button without highlighting the row. Clicking it hides that source or speaker from its list.
- The selected source and speaker have no hide button. Airlift never selects a hidden row.
- Airlift stores hidden ids across launches.
- Show hidden devices sits in the settings menu and persists across launches. It starts off on first run. While it is on, Airlift shows hidden rows in list order with a dimmed name, the radio dot and an unhide button in the icon tile.
- The `--record` CLI ignores hidden ids.

## Permissions

- Airlift uses Microphone and Local Network permissions. The app owns the Local Network grant for its `cliairplay` child, which cannot get its own prompt.
- Opening the popover asks for Microphone access when undecided. A denial, or a blocked Local Network browse, adds rows to the Missing permissions card. Each row's button opens the matching System Settings pane. Returning to the app retries discovery when the Local Network browser was blocked.
- Missing permissions replace the status section instead of showing a capture or stream error. Granted permissions do not appear.

## About

- About Airlift closes the popover and opens the dialog with the version, author and source link. Closing the dialog brings the popover back.

## Mute, login and CLI

- The settings menu lists Mute default output, Show hidden devices, Start at login, About Airlift and Quit.
- Mute default output starts on and persists across launches. It mutes the Mac's default output while lifting and restores the prior mute state on stop, toggle off, failure, takeover or quit. ⇧⌘M toggles it while the popover is open.
- Start at login starts off. Clicking a switch label flips its switch. A failed change returns the switch to the saved state and shows an alert.
- Show hidden devices toggles with ⇧⌘H while the popover is open. ⌘Q quits.
- A setting shortcut shows a header label in place of the menu dots. The label names the change and the shortcut, and clears after about 1.6 seconds or when the settings menu opens. Clicking the label opens the settings menu. While the menu is open, the shortcut changes the switch without the label. A new shortcut starts the current label's exit animation immediately and queues its feedback next.
- `Airlift --record` writes 16-bit PCM WAV at the capture rate and channel count for capture diagnostics. `--source` on an aggregate with no input channels reports that it has no audio input and exits 1. Once an input connects, recording uses it unchanged. `--help` prints the options. The CLI is a separate process and is not the product stream. It restores output mute and finishes the WAV on stop, SIGINT or SIGTERM.
