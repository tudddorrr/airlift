# Airlift design

Airlift is a compact macOS menu bar popover for picking an audio device, picking an AirPlay 2 speaker, and lifting. The surface stays quiet and white or near-black. One accent hue carries brand and live activity. The app follows system light and dark mode.

## Color

The brand colour is Bubblegum Berry. The accent values stay the same in both themes so the wordmark, switch, waveform and primary button keep one hue.

| Token | Light | Dark | Use |
| --- | --- | --- | --- |
| `--color-accent` | `#B83D7A` | `#B83D7A` | Wordmark, mute switch, travelled waveform, plane, button base |
| `--color-accent-bright` | `#BF4A85` | `#BF4A85` | Primary button gradient top |
| `--color-accent-light` | `#CF77A3` | `#CF77A3` | Untravelled waveform ahead of the plane |
| `--color-accent-soft` | `#FAEBF4` | `#3A1D2C` | Warning and error strip background, permission card, hovered and selected rows |
| `--color-accent-text` | `#B83D7A` | `#E58BB0` | Warning titles, warning glyph |
| `--color-ground` | `#FFFFFF` | `#1B1917` | Popover ground, icon tile fill, menu panel |
| `--color-surface` | `#F5F4F1` | `#282522` | Menu hover, pressed trigger, secondary button hover |
| `--color-ink` | `#161514` | `#F5F2EE` | Primary text |
| `--color-ink-muted` | `#6A665F` | `#A8A29A` | Headings, meta, captions |
| `--color-icon` | `#6A665F` | `#B3ACA3` | Row and lifting bar icons, slightly lighter in dark mode |
| `--color-line` | `#E4E1DB` | `#37322E` | Hairlines, dividers, borders |
| `--color-control-line` | `#807B73` | `#8D867D` | Unselected selection dot |
| `--color-on-accent` | `#FFFFFF` | `#FFFFFF` | Text and marks on the accent |

Shadows use `rgba(22,21,20,0.14)` in light and `rgba(0,0,0,0.5)` in dark. Button top highlights use `rgba(255,255,255,0.18)` in light and `rgba(255,255,255,0.14)` in dark.

Rules.

- The brand colour appears in the wordmark, mute switch, lifting waveform, plane, warning glyph and primary button. Do not spread it across neutral surfaces or add a second alert hue.
- Hover and selected rows use `--color-accent-soft`. The selected row icon uses `--color-accent`. The selected dot's inner ring matches the row background.
- Secondary buttons stay white in both themes with `#161514` text, a `#E4E1DB` border and `#F5F4F1` hover.
- White text stays above 4.5:1 on both primary button stops. The light path stays at 3:1 or better on white and on the dark ground.
- `--color-accent-text` reaches 6.2:1 on the dark soft strip. Icons in dark mode use the lighter `--color-icon` value while other muted text keeps `--color-ink-muted`.

## Typography

SF Pro Display carries the wordmark. SF Pro Text carries the interface. The type ramp has three sizes.

| Role | Size | Weight | Use |
| --- | --- | --- | --- |
| Wordmark | 22 px / 20 px | 800 | Lowercase `airlift` in accent. Letters bounce on the baseline by fixed offsets. |
| Body | 13 px / 18 px | 400, 500, 600 | Rows, buttons, settings menu rows, messages, empty states, warning titles |
| Caption | 12 px / 14 px | 400, 500, 600 | Section headings, row meta, warning captions |

Section headings use 12 px semibold with 0.02em tracking. Quit in the settings menu is 13 px medium, not a caption.

## Layout and components

Every spacing, padding, margin and component size sits on a 4 px grid. Font sizes keep the three-step ramp above. Radii keep their own scale.

Popover.

- Width 320 px with 12 px padding.
- Header content is 24 px high with 12 px leading, 8 px trailing and 12 px bottom padding. The wordmark starts at the 12 px inset and the 24 px ellipsis button center aligns with the selection dot center.
- The primary button is 36 px high with an 8 px radius, 16 px horizontal padding, accent gradient, white semibold text, top highlight, hover brightness up, pressed brightness down and 0.985 scale. Disabled uses a flat line fill with muted text.

Sections.

- Section headings sit 12 px from the side and 8 px above the list. Dividers are 1 px lines with 12 px vertical margin and reach both edges.
- List rows are 40 px high. A row with meta is 52 px. Rows use a 24 px icon tile with 5 px radius, line border and 16 px glyph, a 12 px horizontal inset, a 12 px gap, a 4 px text gap and a 6 px row radius. Hover and selected rows use `--color-accent-soft`. Selected dots use ink. Rows remain reachable by keyboard.
- Lists use a 4 px gap and scroll past five rows. Long names truncate with a tail ellipsis at rest. After a 1.2 second delay a truncated name scrolls left at 26 pt/s, waits 1.4 seconds at the end, eases back, waits 0.5 seconds and repeats. Reduce Motion keeps the truncation.

Header and settings.

- The header holds the wordmark and a 24 px ellipsis button. There is no Quit text in the header.
- The settings menu is a 220 px overlay anchored 40 px from the top and 20 px from the right. It has 4 px padding, 8 px radius, a line border and a shadow.
- Menu rows are 32 px high with 8 px horizontal inset and an 8 px gap. Mute default output carries a 40 × 24 px switch with 4 px padding at the right. A hairline with 4 px margin separates it from Quit. A click outside or Escape closes the menu. The open menu overlays the Source heading and first row.

Permissions.

- The Missing permissions card uses 16 px vertical padding, 12 px horizontal padding and 16 px gaps. Each permission row uses a 12 px vertical gap between its one-line reason and the settings button.

Lifting bar.

- The lifting bar sits directly on the popover with no card, background, padding or caption. It holds two 24 px icon tiles around a 32 px high waveform arc with a 12 px gap. A 12 px leading inset and 8 px trailing inset center its icons on the row icon column and selection dot column.
- Connecting keeps the same row and height. The middle holds a 13 px medium `Connecting…` label in muted ink instead of the waveform.
- The travelled waveform behind the plane and the plane use `--color-accent`. The untravelled path ahead uses `--color-accent-light` with a thinner 1.6 px stroke against 2 px behind.
- The plane sits 60 percent along the route and faces the smooth arc tangent. Wave amplitude follows live capture level.

Volume control.

- The volume row sits at the top of the Speaker section, directly after the `Speaker` heading with 8 px below it. It uses two 24 px icon slots around a 4 px slider track with a 12 px gap: low speaker on the left and high speaker on the right, each with a 16 px glyph in `--color-icon`.
- The track uses `--color-line` with an accent fill up to the thumb. The thumb is a 12 px white circle in `--color-on-accent` with a 1.5 px `--color-accent` border and a small shadow. It stays white in both themes and has no numeric label or notches.

Warning strips.

- The `Connection lost` and `Failed to stream audio` strips use 12 px padding, a 6 px radius and `--color-accent-soft` fill.
- The heading row has a 16 px warning triangle glyph and a 13 px semibold title in `--color-accent-text` with an 8 px gap. The 12 px ink caption sits 4 px below.

## States and interactions

- Source rows show Audio MIDI Setup device names only. The icon uses the transport first: HDMI, DisplayPort and remote screen get a display. Names then choose microphone, speaker, turntable, headphones, HomePod, laptop or display icons. Output-only devices get a speaker. Everything else gets a waveform.
- Speaker rows show names only and list other AirPlay 2 speakers, not the current Mac. Icons use the speaker name and model: HomePod mini gets the mini HomePod, HomePod gets the HomePod, Macs get a laptop, Apple TV gets a TV and others get a speaker.
- Idle disables Start lifting until a source and speaker are selected.
- Connecting shows the source tile, `Connecting…` in the route slot, the speaker tile and Stop lifting. It lasts until playback starts.
- Lifting shows the borderless waveform arc and plane. Stop lifting stops the stream and closes the connection.
- Connection lost shows the warning strip with `Connection lost` and `Reconnect to take the speaker back.`, then a Reconnect button. Reconnect starts a new stream to the selected source and speaker.
- Failed to stream audio shows the warning strip with `Failed to stream audio` and a specific caption. A connect failure reads `Check that <speaker> is on the same network.` Start lifting retries.
- The volume control sits inside the Speaker section above the speaker list, shows while a speaker is selected and permissions are granted, and hides for No speakers and Missing permissions. Drag adjusts the level; arrow keys step by 5 while focused.
- Dark mode applies the dark values and lighter icons.
- The menu bar icon toggles the popover.
- Settings open shows the menu over Idle with Mute default output on. Settings open, mute off shows the menu over Lifting with the switch off. The menu closes on an outside click, Escape or when the popover hides.
- No speakers shows `Looking for speakers…` for the first 1.2 seconds. After that it shows only `Make sure your AirPlay 2 speakers are on the same network.` Start lifting stays disabled.
- When Microphone or Local Network access is missing, a Missing permissions card replaces the status section. The card shows a triangle and the title `Missing permissions`, then one row per missing permission. Each row has a one-line reason and a white settings button.
- The Microphone row reads `Airlift needs microphone access to capture audio.` with an `Open Microphone Settings` button. The Local Network row reads `Airlift needs local network access to find speakers.` with an `Open Local Network Settings` button. Granted permissions do not appear. Missing microphone shows only the microphone row. Missing permissions shows both rows.
- Mute default output lives in the settings menu instead of the popover body. It starts on.
