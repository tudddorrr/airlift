# Airlift design

Airlift is a compact macOS menu bar popover for picking an audio device, picking an AirPlay 2 speaker, and lifting. The surface stays quiet and white or near-black. One accent hue carries brand and live activity. The canvas and the app keep these values in both light and dark mode.

## Canvas

Canvas `ZF2JYNiAZf` named Airlift, page `Capture and discovery` (`1fB_zvNaVt`).

| Frame | Id | Size | Theme |
| --- | --- | --- | --- |
| Airlift popover - Idle | `FtPRB8o_3K` | 354 × 416 | Light |
| Airlift popover - Lifting | `xxKr_r8kT4` | 354 × 458 | Light |
| Airlift popover - Settings open | `OkrersmFIR` | 354 × 416 | Light |
| Airlift popover - Settings open, mute off | `Cy-R0zckrO` | 354 × 458 | Light |
| Airlift popover - No speakers | `N0PcYUNf-h` | 354 × 384 | Light |
| Airlift popover - Missing permissions | `c4j0Ex0FB4` | 354 × 462 | Light |
| Airlift popover - Long and many names | `aqDoa18ejb` | 354 × 496 | Light |
| Airlift popover - Lifting dark | `fcN1yIOY7f` | 354 × 458 | Dark |

Each frame holds a 320 px popover inside a 16 px backdrop margin. There is no mobile frame because the product is a macOS menu bar popover. The canvas tokens match `Palette` in `src/PopoverView.swift`.

## Color

The brand colour is option 08, Bubblegum Berry. The same accent values serve both themes so the wordmark, switch, waveform and primary button stay the same hue in light and dark.

| Token | Light | Dark | Use |
| --- | --- | --- | --- |
| `--color-accent` | `#B83D7A` | `#B83D7A` | Wordmark, mute switch, travelled waveform, plane, button base |
| `--color-accent-bright` | `#BF4A85` | `#BF4A85` | Primary button gradient top |
| `--color-accent-light` | `#CF77A3` | `#CF77A3` | Untravelled waveform ahead of the plane |
| `--color-accent-soft` | `#FDF2F9` | `#3A1D2C` | Warning and error strip background |
| `--color-accent-text` | `#B83D7A` | `#E58BB0` | Error titles, warning glyph, Local Network link |
| `--color-ground` | `#FFFFFF` | `#1B1917` | Popover ground, icon tile fill, menu panel |
| `--color-surface` | `#F5F4F1` | `#282522` | Selected and hover rows, menu hover, pressed trigger |
| `--color-ink` | `#161514` | `#F5F2EE` | Primary text |
| `--color-ink-muted` | `#6A665F` | `#A8A29A` | Headings, meta, captions |
| `--color-icon` | `#6A665F` | `#B3ACA3` | Row and lifting bar icons, slightly lighter in dark mode |
| `--color-line` | `#E4E1DB` | `#37322E` | Hairlines, dividers, borders |
| `--color-control-line` | `#807B73` | `#8D867D` | Unselected selection dot |
| `--color-on-accent` | `#FFFFFF` | `#FFFFFF` | Text and marks on the accent |

Shadows use `rgba(22,21,20,0.14)` in light and `rgba(0,0,0,0.5)` in dark. Button top highlights use `rgba(255,255,255,0.18)` in light and `rgba(255,255,255,0.14)` in dark.

Rules.

- The brand colour appears in the wordmark, mute switch, lifting waveform, plane, error glyph and primary button. Do not spread it across neutral surfaces or add a second alert hue.
- White text stays above 4.5:1 on both primary button stops. The light path stays at 3:1 or better on white and on the dark ground.
- Accent text reaches 6.2:1 on the dark soft strip. Icons in dark mode use the lighter `--color-icon` value while other muted text keeps `--color-ink-muted`.

## Typography

SF Pro Display carries the wordmark. SF Pro Text carries the interface. The type ramp has three sizes.

| Role | Size | Weight | Use |
| --- | --- | --- | --- |
| Wordmark | 21 px / 20 px | 800 | Lowercase `airlift` in accent. Letters bounce on the baseline by fixed offsets. |
| Body | 13 px / 18 px | 400, 500, 600 | Rows, buttons, settings menu rows, messages, empty states, error titles |
| Caption | 11 px / 14 px | 400, 500, 600 | Section headings, row meta, warning and error captions |

Section headings use 11 px semibold with 0.02em tracking. Quit in the settings menu is 13 px medium, not a caption.

## Layout and components

Popover.

- Width 320 px with 12 px padding. Frames add a 16 px backdrop margin.
- The header is 26 px minimum height with padding 0 6 px 10 px 10 px. The wordmark starts at the 10 px inset and the 24 px ellipsis button center aligns with the selection dot center.
- The primary button is 34 px high with an 8 px radius, accent gradient, white semibold text, top highlight, hover brightness up, pressed brightness down and 0.985 scale. Disabled uses a flat line fill with muted text.

Sections.

- Section headings sit 10 px from the side and 8 px above the list. Dividers are 1 px lines with 12 px vertical margin and reach both edges.
- List rows are 38 px high. A row with meta is 49 px. Rows use a 22 px icon tile with 5 px radius, line border and 14 px glyph, a 10 px horizontal inset, a 10 px gap and a 6 px row radius. Hover and selected rows use the surface fill. Selected dots use ink. The skill keeps rows reachable by keyboard.
- Lists scroll past five rows. Long names truncate with a tail ellipsis at rest. After a 1.2 second delay a truncated name scrolls left at 26 pt/s, waits 1.4 seconds at the end, eases back, waits 0.5 seconds and repeats. Reduce Motion keeps the truncation.

Header and settings.

- The header holds the wordmark and a 24 px ellipsis button. There is no Quit text in the header.
- The settings menu is a 220 px overlay anchored 40 px from the top and 18 px from the right. It has 4 px padding, 8 px radius, a line border and a shadow.
- Menu rows are 30 px high with 8 px horizontal inset. Mute default output carries a switch at the right. A hairline with 4 px margin separates it from Quit. A click outside or Escape closes the menu. The open menu overlays the Source heading and first row.

Lifting bar.

- The lifting bar sits directly on the popover with no card, background, padding or caption. It holds two 24 px icon tiles around a waveform arc 30 px high. A 9 px leading inset and 6 px trailing inset center its icons on the row icon column and selection dot column.
- The travelled waveform behind the plane and the plane use `--color-accent`. The untravelled path ahead uses `--color-accent-light` with a thinner 1.6 px stroke against 2 px behind.
- The plane sits 60 percent along the route and faces the smooth arc tangent. Wave amplitude follows live capture level.

## States and interactions

- Source rows show Audio MIDI Setup device names only. The icon uses the transport first. HDMI, DisplayPort and remote screen get `display`. Names then pick `mic`, `hifispeaker`, `opticaldisc` for Turntable, `headphones`, `homepod`, `laptopcomputer` or `display`. Output-only devices get `hifispeaker`, and the rest fall back to `waveform`.
- Speaker rows show names only. Icons use the name and TXT model. HomePod mini, `AudioAccessory5` and `AudioAccessorySingle5` get `homepod.mini`. HomePod or other `AudioAccessory` models get `homepod`. MacBook, iMac, Mac mini, Mac Studio and Mac ids get `laptopcomputer`. Apple TV gets `tv`. Others get `hifispeaker`.
- Idle disables Start lifting until a source and speaker are selected.
- Lifting shows the borderless waveform arc and plane. Stop lifting closes the file. Lifting dark applies the dark tokens and lighter icons.
- Settings open shows the menu over Idle with Mute default output on. Settings open, mute off shows the menu over Lifting with the switch off. The menu closes on an outside click or Escape.
- No speakers shows `Looking for speakers…` for the first 1.2 seconds. After that it shows only `Make sure your AirPlay 2 speakers are on the same network.` Start lifting stays disabled.
- Missing permissions shows a warning strip with an accent-text triangle before `Allow Airlift to capture audio in System Settings`. It has no title and no dot. The primary button becomes Open System Settings.
- Local Network blocked shows a dot-free error strip under Speaker with an Open System Settings link.
- Other capture errors show `Can't capture audio` with the specific message. Start lifting retries.
- Mute default output lives in the settings menu instead of the popover body. It starts on.
