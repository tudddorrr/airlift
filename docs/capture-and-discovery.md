# Capture and discovery

Airlift's menu bar popover picks an audio device, picks an AirPlay 2 speaker found on the local network, and records the captured audio to a WAV file. The app build lists Audio MIDI Setup devices and captures the selected device's input.

## How it works

- `./build.sh` compiles `src/` into `Airlift.app` and signs it with the first Apple Development or Developer ID identity it finds.
- `Airlift.app/Contents/MacOS/Airlift --record out.wav --source "MacBook Pro Microphone" --seconds 10` resolves the named device, or the first input device when `--source` is absent, and writes 16-bit PCM WAV at the device input rate and channel count. The built-in microphone records as 1 ch at 48000 Hz. The command asks for Microphone permission when needed.
- `open Airlift.app` starts the menu bar app. The header shows the accent lowercase airlift wordmark and an ellipsis menu button. Clicking the button opens a 196 px settings menu holding Mute default output and Quit. Quit in the menu terminates the app after capture stops and the WAV closes.
- The Source list comes from `kAudioHardwarePropertyDevices`, the same devices Audio MIDI Setup shows. Input-capable devices sort first and the first one is selected by default. The Speaker list comes from an `_airplay._tcp` NWBrowser. Rows survive only when the TXT features bits mark AirPlay 2.
- Mute default output starts on. It mutes the Mac's default output while lifting and restores the previous mute state on stop, toggle off, or failure.
- Start lifting opens a save panel, asks for Microphone permission, and starts the device input and WAV recording. Stop lifting stops the input, closes the file, and reports a write failure instead of claiming success.
- Picking a different source while lifting rebuilds the input capture and keeps the same recording file running.
- The first capture asks macOS for Microphone permission. A denial replaces the live strip with the Missing permissions message and an Open System Settings button that opens the Microphone pane. The button clears the message and puts Start lifting back.
- A blocked Local Network browser shows a Local Network message under Speaker with an Open System Settings link. Returning to the app restarts discovery.
- `./tests/check.sh` builds the app, runs the feature-bit checks, records 3 seconds from the default input device, and checks the WAV with `afinfo`.

## Design

Canvas `ZF2JYNiAZf` named Airlift, page `Capture and discovery` (`1fB_zvNaVt`).

| Frame | Id | Size |
| --- | --- | --- |
| Airlift popover - Idle | `FtPRB8o_3K` | 354 × 416 |
| Airlift popover - Lifting | `xxKr_r8kT4` | 354 × 458 |
| Airlift popover - Settings open | `OkrersmFIR` | 354 × 416 |
| Airlift popover - Settings open, mute off | `Cy-R0zckrO` | 354 × 458 |
| Airlift popover - No speakers | `N0PcYUNf-h` | 354 × 384 |
| Airlift popover - Missing permissions | `c4j0Ex0FB4` | 354 × 462 |
| Airlift popover - Long and many names | `aqDoa18ejb` | 354 × 496 |
| Airlift popover - Lifting dark | `fcN1yIOY7f` | 354 × 458 |

Each frame holds a 320 px popover inside a 16 px backdrop margin. There is no mobile frame because the product is a macOS menu bar popover. The canvas tokens match `Palette` in `src/PopoverView.swift` in both light and dark themes.

The type ramp has three sizes. `--text-title` is 21 px for the wordmark. `--text-body` is 13 px for rows, controls, and messages. `--text-caption` is 11 px for headings, meta, and captions.

### Components

- `Header` is the top bar. It holds the accent lowercase airlift wordmark with letters bouncing on the baseline and a 24 px ellipsis button. No Quit text and no icon on the wordmark. The wordmark starts at the Source label inset of 10 px. The button center aligns with the selection dot center through a 6 px trailing inset.
- The settings menu is a 196 px overlay anchored 40 px from the top and 18 px from the right. It holds a 30 px row for Mute default output with its switch, a hairline, and a 30 px Quit row. It has an 8 px radius, a line border, and a shadow. A click outside or Escape closes it.
- `ListRow` is the picker row. It shows a 22 px icon tile, a 13 px medium title, an optional 11 px muted meta line, and a selection dot. An empty meta hides the line and shrinks the row to 38 px.
- `Switch` is the mute toggle inside the settings menu.
- The lifting bar sits directly on the popover with no card, background, padding, or caption. It holds 24 px source and speaker icon tiles and a waveform arc between them. The travelled waveform behind the plane and the plane use accent berry `#B83D7A`. The untravelled path ahead uses `--color-accent-light` (`#CF77A3`) and a thinner stroke. The paper plane sits at 60 percent along the route and faces the smooth arc tangent.
- `Button` is the 34 px, 8 px radius primary action. It uses the accent gradient, white semibold text, a top highlight, hover brightness, pressed brightness and 0.985 scale, and a flat line fill when disabled.

### States and interactions

- Source lists Audio MIDI Setup devices only. The rows show the device name and nothing else. The canvas uses MacBook Pro Microphone, MacBook Pro Speakers, and Turntable. The live list also includes any other current device such as a monitor.
- Speaker rows show the name only. No model line and no IP address. The icon comes from the name and the TXT model: HomePod mini, HomePod, MacBook, Apple TV, or the generic speaker glyph.
- Source rows show the device name only. The icon follows the transport and name: HDMI, DisplayPort, and remote screen use the display glyph. Names pick mic, speaker, optical disc for Turntable, headphones, HomePod, MacBook, or display. Other output-only devices use the speaker glyph, and the rest fall back to waveform. Devices with no input channels still list, and Start lifting reports they have no audio input.
- Section headings stay small muted semibold `Source` and `Speaker` with an 8 px gap before the list and 12 px around dividers.
- The header ellipsis button opens the settings menu. The menu overlays the Source heading and first row and starts above the list.
- Idle shows Start lifting disabled until a source and a speaker are selected.
- Lifting shows the borderless lifting bar. A paper plane sits at 60 percent along the waveform arc, facing the arc tangent. The waveform behind the plane is berry accent and the remaining path to the speaker is light berry with a thinner stroke. Wave amplitude follows the live capture level. Stop lifting closes the file.
- Lifting dark shows the same state with dark tokens and lighter icons (`#B3ACA3`).
- The settings menu holds Mute default output in place of an inline body row. It starts on. Settings open shows the menu over Idle with the switch on. Settings open, mute off shows the menu over Lifting with the switch off. Toggling mute while lifting mutes or restores the default output and the waveform and file continue.
- No speakers shows `Looking for speakers…` during the first 1.2 seconds. After that it shows only `Make sure your AirPlay 2 speakers are on the same network.` Start lifting stays disabled.
- Missing permissions replaces the status section with a warning strip. An accent-text triangle glyph sits before `Allow Airlift to capture audio in System Settings`. No title and no dot, and the primary button becomes Open System Settings.
- Local Network blocked shows a dot-free error strip under Speaker and an Open System Settings link.
- Other capture errors show `Can't capture audio` with the specific message. Start lifting retries.
- Long names ellipsize at rest. After a 1.2 second delay the name scrolls left at 26 pt/s to reveal the full text, waits 1.4 seconds at the end, eases back, waits 0.5 seconds, and repeats. Reduce Motion keeps the truncated name. Meta lines stay ellipsized.
- Rows show a surface background on hover. The selected row keeps that surface and fills its selection dot. Rows are buttons so keyboard focus reaches them. Lists scroll past five rows.

## Rules

- Three font sizes across the popover: 21 px wordmark, 13 px body, 11 px captions. Section headings use 11 px semibold.
- Both the CLI and the popover record 16-bit PCM WAV at the device input rate and channel count. The WAV client format converts float input to Int16.
- Device icons follow the device transport and name. HDMI, DisplayPort, and remote screen transports get the display glyph. Names then match microphone, speaker, Turntable, headphones, HomePod, MacBook, or display. Other output-only devices get the speaker glyph. Anything else falls back to waveform. AirPlay speaker icons follow the speaker name and TXT model. HomePod mini, AudioAccessory5, and AudioAccessorySingle5 get `homepod.mini`. HomePod or other AudioAccessory models get `homepod`. MacBook, iMac, Mac mini, Mac Studio, and Mac ids get `laptopcomputer`. Apple TV gets `tv`. Others get `hifispeaker`.
- AirPlay 2 detection uses the same feature bits as cliairplay. A comma-only `features` value parses as zero.
- Mute default output defaults on. It mutes the default output device while capturing and restores the prior mute state. Quit in the settings menu terminates the app through the app delegate, which stops capture, restores output mute, and finishes the WAV.
- Brand colour is 08 Bubblegum Berry. `--color-accent` is `#B83D7A`, the button top is `#BF4A85`, the light path is `#CF77A3`, and the soft strip is `#FDF2F9`.
- Dark mode uses `#1B1917` ground, `#282522` surface, `#F5F2EE` ink, `#A8A29A` muted text, `#E58BB0` accent text, `#3A1D2C` soft strip, and `#B3ACA3` icons.
- The brand colour appears in the wordmark, mute switch, lifting waveform, plane, error glyph, and primary button. White text stays above 4.5:1 on both button stops.
- `LSUIElement` keeps the app out of the Dock. The binary runs the record CLI for `--record` and `--help` and starts the menu bar app otherwise.

## Not now

- Device capture works for input channels. Output-only devices such as MacBook Pro Speakers and Turntable list but raise a no-input error on Start lifting.
- App capture, the Devices and Apps switcher, and the Apps tab left when the product moved to devices only.
- Ins and outs under devices, speaker models, and IP addresses all left the canvas at the user's request.
- Manual IP entry. The user cut Add speaker by IP, so discovery is the only speaker source.
- Elapsed timer. The user asked for a waveform instead.
- Lifting bar plane travel is fixed at 60 percent for now. The wave amplitude reacts to level.
- Dark mode on canvas covers the Lifting state. The app follows the system appearance for every state.
