---
name: Airlift
description: A compact macOS menu bar app that streams one audio input device to an AirPlay 2 speaker.

colors:
  primary: "#B83D7A"
  primary-bright: "#BF4A85"
  on-primary: "#FFFFFF"
  accent-soft-light: "#FAEBF4"
  accent-soft-dark: "#3A1D2C"
  accent-text-light: "#B83D7A"
  accent-text-dark: "#E58BB0"
  ground-light: "#FFFFFF"
  ground-dark: "#1B1917"
  surface-light: "#F5F4F1"
  surface-dark: "#282522"
  ink-light: "#161514"
  ink-dark: "#F5F2EE"
  ink-muted-light: "#6A665F"
  ink-muted-dark: "#A8A29A"
  icon-light: "#6A665F"
  icon-dark: "#B3ACA3"
  line-light: "#E4E1DB"
  line-dark: "#37322E"
  control-line-light: "#807B73"
  control-line-dark: "#8D867D"
  secondary-ground: "#FFFFFF"
  secondary-hover: "#F5F4F1"
  secondary-ink: "#161514"
  secondary-line: "#E4E1DB"

typography:
  wordmark:
    fontFamily: SF Pro Display
    fontSize: 22px
    fontWeight: 800
  body:
    fontFamily: SF Pro Text
    fontSize: 13px
    fontWeight: 400
  body-medium:
    fontFamily: SF Pro Text
    fontSize: 13px
    fontWeight: 500
  body-semibold:
    fontFamily: SF Pro Text
    fontSize: 13px
    fontWeight: 600
  caption:
    fontFamily: SF Pro Text
    fontSize: 12px
    fontWeight: 400
  caption-semibold:
    fontFamily: SF Pro Text
    fontSize: 12px
    fontWeight: 600

rounded:
  sm: 5px
  md: 6px
  lg: 8px
  xl: 12px

spacing:
  xs: 4px
  sm: 8px
  md: 12px
  lg: 16px
  xl: 24px
---

## Overview

Airlift is a quiet, compact utility that lives in the macOS menu bar. The interface should feel native, focused and calm, with one accent colour reserved for brand and live activity.

The visual system follows a few principles:

- Keep the surface quiet. Neutral grounds, hairline borders and readable type carry most of the interface.
- Use one accent hue. Bubblegum Berry marks brand, live audio and primary action. Warnings share the hue through a readable text tone.
- Stay compact without crowding. Use the spacing scale and consistent control shapes so dense controls remain clear.
- Follow the system. Support light and dark appearance, keyboard access and Reduce Motion.
- Show state through more than colour. Pair colour with labels, icons, selection dots and motion.

Exact colours and type values live in `Palette` and `FontRamp` in `src/Theme.swift`.

## Colors

The palette pairs light and dark tokens by role.

- **Primary:** Bubblegum Berry carries the wordmark, live waveform, plane, primary button and switch on state. `primary-bright` tops the primary button gradient. Do not spread the accent across neutral surfaces or introduce a second brand hue.
- **Accent soft and accent text:** Soft accent fills warning strips, permission cards, hovered and selected rows, and untravelled waveform bars. Accent text carries warning titles and glyphs. Do not use accent text for ordinary body copy.
- **Ground and surface:** Ground fills popovers, menus and icon tiles. Surface handles menu hover and pressed header controls. Keep these roles separate.
- **Ink and ink muted:** Ink carries primary text and selected status dots. Ink muted carries section headings, metadata and empty states.
- **Line and control line:** Lines draw dividers, hairlines, borders and slider tracks. Control line draws unselected selection dots.
- **Icon:** Icon tones row, node and volume glyphs. In dark mode icons stay slightly lighter than muted text.
- **Secondary controls:** Secondary buttons stay white in both themes with fixed dark ink, border and hover tokens. Do not swap them to dark fills in dark mode.
- **On primary:** Text and marks on accent use white. Switch knobs stay white in both themes.

Warning surfaces pair `accent-soft-*` backgrounds with `accent-text-*` foregrounds and ink captions. Keep readable contrast in both themes whenever a token changes.

## Typography

The type ramp has three roles: wordmark, body and caption.

- **Wordmark:** Lowercase `airlift` in primary with a slight baseline bounce. Use the wordmark token only for the wordmark.
- **Body:** Rows, buttons, settings rows, messages, empty states and warning titles. Use regular for copy and labels, medium for row titles and icon glyphs, and semibold for buttons and warning titles.
- **Caption:** Section headings, metadata, warning captions and permission reasons. Section headings use caption semibold with slight tracking.

Keep to the listed sizes and weights. Do not add intermediate sizes, use the wordmark size elsewhere, or set body copy in semibold. About Airlift and Quit use regular body style to match switch labels.

## Layout

Spacing uses a compact scale: `xs` for tight pairs, `sm` for related controls, `md` for standard insets and icon-to-text gaps, `lg` for card padding and larger groups, and `xl` for large separations.

- Use spacing tokens for padding, gaps and margins. Do not invent one-off values between steps.
- Use stack spacing and padding for rhythm instead of empty spacer views.
- Keep controls compact but preserve clear hit areas and keyboard reachability.
- Lists scroll within their section instead of stretching the popover beyond the window.
- Truncate long names with a tail ellipsis. A truncated name may scroll to reveal the rest, pause, ease back and repeat. Reduce Motion keeps the truncation.
- Keep radii and control sizes with their components; do not reuse spacing tokens for them.

## Elevation & Depth

Airlift uses depth sparingly. The popover relies on the system window shadow. Floating menus and dialogs use a soft neutral shadow and a thin border to separate them from the ground. Icon tiles and strips stay flat.

Do not add decorative drop shadows, glows, glass effects or stacked elevation. If a surface needs separation, reach for line, ground and spacing before adding shadow.

## Shapes

The shape scale runs from small tiles and rows through controls and cards.

- Use `rounded.sm` for icon tiles, `rounded.md` for rows, strips and warning cards, `rounded.lg` for buttons and menus, and `rounded.xl` for the popover and dialog cards.
- Use circles for selection dots, switch knobs and slider thumbs.
- Keep the app icon a squircle with a soft highlight. Do not add a baked shadow to the icon or status marks.
- Stay on the shape scale. Do not mix arbitrary corner radii within one surface.

## Motion & Micro-interaction

Motion explains state and live audio. Use eased, brief transitions and avoid bounce or decorative movement.

- The plane and waveform show live activity. Idle and connecting states use muted marks; accent grows as audio becomes live.
- State changes should morph or fade in place where possible instead of replacing the whole interface.
- The shortcut feedback label fades and slides in from the trailing edge, exits the same way, and replaces its text in place with no motion when another shortcut replaces it.
- Hiding, unhiding or toggling Show hidden devices collapses or expands rows with a fade while the popover height eases with them. Lists clamp at 5 rows and scroll beyond that.
- Stop transitions should resolve into the idle state and never generate new audio-looking movement after capture stops.
- In the menu bar, connecting pulses its three dots center-out, and the lifting mark follows live audio with three pulsing bars and a plane bob so the bars keep moving at a steady level. Idle and lost marks stay still, and Reduce Motion keeps the static connecting and lifting marks.
- Menus, dialogs and popovers open and close without theatrical effects.
- Honour Reduce Motion. Replace travelling or pulsing motion with a static, legible state while keeping labels and selection clear.

Keep timings and motion curves in the SwiftUI views so they stay aligned with interaction code.

## Voice & Content Strategy

Copy is direct, calm and literal. Labels say what the action does: `Start lifting`, `Stop lifting`, `Reconnect`, `Open Microphone Settings`.

- Use sentence case for labels, headings, messages and buttons.
- Keep short reasons, empty states, warnings and errors without a trailing period. Use an ellipsis only for an in-progress state such as looking for speakers.
- Name the device or speaker when guidance depends on it. Do not use vague error language.
- Avoid exclamation marks, slang, anthropomorphism and technical jargon in user-facing copy.
- Keep permission reasons short enough to read on one line. State what the permission enables and offer the matching settings action.
- Keep button labels consistent with the action they trigger. Do not rename Quit, Reconnect or Start lifting into decorative alternatives.

Copy lives in the views and models. Update `DESIGN.md` only when the voice or terminology rules change.

## Components

Components share the tokens above and reuse the existing SwiftUI views instead of restyling controls locally.

- **Popover controls**: `@src/PopoverView.swift`, `@src/Motion.swift` and `@src/MarqueeText.swift` for rows, selection dots, buttons, switches, volume slider, shortcut feedback label and warning strips.
- **Lifting route**: `@src/LiftRouteView.swift` for the waveform and plane.
- **About dialog**: `@src/AboutPanel.swift` for the floating dialog card and close button.
- **Icons**: `@src/AppIcon.svg` for the app icon and `@src/MenuBarIcon.swift` for the menu bar connecting and lifting marks.

Component guidance:

- Rows stay keyboard reachable and keep the selected dot readable.
- Device rows use the icon tile as the hide and unhide control, and the row stays unhighlighted while the pointer is on the tile. Hovering a visible row's tile shows the hide glyph. Hidden rows dim the name and radio dot with SwiftUI's disabled state, show the device glyph in a lighter tone, and swap to the eye glyph on hover. Hide and unhide eye glyphs use the full icon tone.
- Settings menu rows show keyboard shortcuts in caption ink-muted beside the switch or at the trailing edge.
- Shortcut feedback label: accent-soft fill, accent-text for the change and ink-muted caption for the shortcut. It enters and exits with a short fade and slide. It replaces its text in place with no animation, and stays in place under Reduce Motion.
- Use the primary button for the main action and the fixed white secondary button for supporting actions.
- The volume slider uses speaker icons at its ends, an accent fill, a white bordered thumb and no numeric readout.
- Route, status and menu bar marks show state without relying on colour alone. Keep the menu bar mark a template image.

## Do's and Don'ts

Do:

- Start from the tokens, paired light and dark roles and existing SwiftUI controls.
- Preserve keyboard reachability, accessible labels, Reduce Motion and system appearance.
- Keep surfaces flat and compact, with space and lines doing the separation.

Don't:

- Don't add new hues, gradients, glows or heavy shadows.
- Don't use accent as a large fill, for ordinary body text or for non-warning accents.
- Don't swap secondary buttons or switch knobs in dark mode.
- Don't invent sizes, weights, spacing or radii outside the tokens.
- Don't add decorative motion or show state through colour alone.
