# Capture and discovery

Airlift captures an Audio MIDI Setup input device, an output device or system audio, and finds AirPlay 2 and Cast speakers on the local network. The menu bar streams the picked source to the picked speaker. The `--record` CLI writes WAV for capture diagnostics.

## Sources and capture

- Sources are Audio MIDI Setup input devices, output-only devices and System audio. Aggregate devices stay listed even with no input channels connected. Devices with input channels capture their input. Output-only devices tap the audio sent to that output. System audio taps all apps. Sources and speakers are ordered by name, ignoring case. The first source is selected by default.
- Start lifting on a source with no input channels shows the connecting strip and waits. The lift starts when the source gains input channels.
- Selecting a source with no input channels while lifting switches the selection, stops the active capture and waits the same way.
- Losing the selected source's input channels while lifting stops the stream and shows `<name> has no audio input`.
- Airlift does not capture a single app.
- Capture reads the selected device at its native rate and channel count. A tap captures stereo float PCM at the tapped output's clock rate and keeps that format until capture stops. Streaming converts that audio; the CLI preserves the capture rate and channel count.

## Discovery

- Speaker rows come from Bonjour discovery of `_airplay._tcp` and `_googlecast._tcp` services. AirPlay rows without the AirPlay 2 feature bits stay hidden. Cast rows use the device id and friendly name from the TXT record. Cast discovery also sends unicast-response mDNS queries for `_googlecast._tcp`, because some TVs answer only those queries.
- The current Mac's own receiver stays hidden. Other Macs on the network stay listed as speakers.
- Cast groups stay listed as one speaker.
- When a speaker appears as both AirPlay and Cast, the list collapses it into one row with an AirPlay and Cast icon switch. Speakers sort by name, with AirPlay first for the same name. IP resolution starts when lifting starts and is never shown in the popover.
- A paired row remembers the AirPlay or Cast protocol picked for it and keeps it across launches. Clicking the row picks the remembered protocol, and the switch highlights it before the row is selected. AirPlay is the default until one is picked.
- The active speaker stays listed while lifting, even when discovery drops its advertisement. After stopping, the speaker list follows discovery only.

## Hidden devices

- Clicking a device icon tile hides that source or speaker from its list. The tile is the hide and unhide control.
- The selected source and speaker have no hide button. Airlift never selects a hidden row.
- Airlift stores hidden ids across launches.
- Show hidden devices sits in the settings menu and persists across launches. It starts off on first run. While it is on, Airlift lists hidden rows in list order.
- Hiding, unhiding or toggling Show hidden devices fades and collapses or expands rows. The popover height eases with them. Lists clamp at 5 rows and scroll beyond that. With Reduce Motion on, rows and popover height change without animation.
- The `--record` CLI ignores hidden ids.

## Saved selection

- Airlift saves the selected source id and the selected speaker id and AirPlay or Cast kind on every selection change, including while lifting.
- A saved source is selected again on the next launch. When it is missing or hidden, Airlift selects the first available source, when one exists, and saves that pick instead.
- A saved speaker is not listed until discovery finds it. When discovery settles without it, or when it is hidden, Airlift selects the first available speaker, when one exists, and saves that pick instead.
- When discovery settles and the saved speaker's device is missing but the same speaker is discovered under its other protocol, Airlift selects that device instead of the first speaker.

## Permissions

- Airlift uses Microphone, System Audio Recording and Local Network permissions. The app owns the Local Network grant for its `cliairplay` child, which cannot get its own prompt. `Info.plist` declares `_airplay._tcp` and `_googlecast._tcp` for Bonjour browsing and the Cast connection, and `NSAudioCaptureUsageDescription` for tap capture.
- Opening the popover asks for Microphone access when undecided. Start lifting on a tap source asks for System Audio Recording access when undecided. A denial, or a blocked Local Network browse, adds rows to the Missing permissions card. The System Audio Recording row shows only while the picked source is a tap. Each row's button opens the matching System Settings pane and keeps the popover open. Returning to the app retries discovery when the Local Network browser was blocked. While blocked, the empty speaker list waits for Local Network permission.
- Missing permissions replace the status section instead of showing a capture or stream error. Granted permissions do not appear.

## About

- About Airlift closes the popover and opens the dialog with the version, author and source link. Closing the dialog brings the popover back.

## Login and CLI

- The settings menu lists Show hidden devices, Start at login, About Airlift and Quit.
- Start at login starts off. Clicking a switch label flips its switch. A failed change returns the switch to the saved state and shows an alert.
- Show hidden devices toggles with ⇧⌘H while the popover is open. ⌘Q quits.
- A setting shortcut shows a header label in place of the menu dots. The label names the change and the shortcut, clears on its own or when the settings menu opens, and fades and slides in and out from the trailing edge. Clicking the label opens the settings menu. While the menu is open, the shortcut changes the switch without the label. A new shortcut replaces the label text in place without animation and resets the hold. With Reduce Motion on, the label stays in place and fades.
- The `--record` CLI in [README](../README.md#diagnostics) captures to WAV as a separate process, not the product stream. `--source` accepts an input device, an output device or `System audio`. `--source` on an aggregate with no input channels reports that it has no audio input and exits 1. Once an input connects, recording uses it unchanged. The CLI needs Microphone access for an input device and System Audio Recording access for a tap, granted to the terminal host. The CLI restores output mute, destroys any tap and finishes the WAV on stop, SIGINT or SIGTERM.
