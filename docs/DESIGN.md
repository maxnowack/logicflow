# Design

This document owns the visual appearance of the product: the tokens, the
component vocabulary built on them, and the states every component renders.
It is fixed before the first screen and extended in the same change set
that adds a token or a component (`docs/ARCHITECTURE_PRINCIPLES.md`
§"Design system"). What the product *does* lives in `docs/SPEC.md`; how it
is built lives in `docs/ARCHITECTURE.md`.

> The app's screens existed before this document; it records the style they
> use. Where a view still uses a literal instead of a named token, that is
> the backlog this document makes visible, not the rule.

## Principles

1. **It is an instrument.** A drawn signal, a measurement or a trigger
   marker is either exact or absent, never approximated into something
   plausible.
2. **The Mac way first.** System controls, menus, keyboard shortcuts,
   the inspector, sheets, undo, light and dark mode; no custom chrome
   where AppKit or SwiftUI has a control.
3. **Every state says what to do next.** No empty screen without an
   action, no error without a fix, no helper or sigrok vocabulary in the UI
   (`docs/SPEC.md` §"Vocabulary"). Copy is US English.
4. **The waveform is dark.** The signal area keeps its dark palette in
   both appearances, like a scope screen, so that edges have maximum
   contrast; the chrome around it follows the system appearance.

## Tokens

### Colour

Chrome uses semantic system colours (`.primary`, `.secondary`,
`.accentColor`, `.red` for errors, `.green` for ready). The waveform uses
`WaveformPalette`, with a high-contrast variant chosen automatically when
*Increase Contrast* is on.

| Token | Standard | High contrast |
| --- | --- | --- |
| `background` | #1D1E22 | black |
| `rulerBackground` | #25272B | #141414 |
| `rulerText` | white 92 % | white |
| `grid` | white 8 % | #4D4D4D |
| `waveform` | mint #7EDCC8 | white |
| `trigger` | system orange, 20 % lighter | system red |
| `cursorA` / `cursorB` | system pink / system teal, lightened | system yellow / system cyan |
| `selection` | selected-control colour 12 % | white 18 % |
| `decoderLaneBackground` | #23212B | #0F0F0F |
| `annotationFill` / `annotationStroke` | violet #6B5CC7 55 % / #B3A3FF | system purple / white |

### Typography

System text styles only: `.headline` for the status title, `.callout` and
`.caption` for settings and hints, `.caption2` for secondary hints,
`.title3` for empty-state headings. The waveform uses the monospaced system
font for times, values and annotations. The text scales with the system's
text-size setting; nothing uses a fixed point size except the empty-state
symbols (46 pt).

### Spacing

Capture strip: 18 pt horizontal, 10 pt vertical padding. Empty state: 40 pt.
Otherwise the SwiftUI defaults of `Form`, `List` and the inspector.

### Shape

System control shapes. Decoder events are drawn as hexagonal boxes (the
convention of logic-analyzer software) so that byte boundaries are visible.

### Elevation

None beyond the system's window, sheet, popover and alert elevation.

### Motion

No custom animation. Zoom and pan follow the input directly.

## Components

- **Capture strip** — status (icon, title, one-line detail), rate picker,
  duration field with its sample/memory hint, start trigger picker and
  channel, *Decode…*. States: ready, capturing (controls disabled),
  waiting for trigger, error. Fixed height; nothing moves when content
  changes. Accessibility: every control has a label; the duration field is
  "Capture duration in milliseconds".
- **Empty workspace** — one state per app state: preparing, ready (large
  Capture button), capturing (progress and Stop), no analyzer, error
  (Reconnect, Copy Diagnostics). Lists recent session files.
- **Channel list** — one row per channel and per decoder lane; the
  selected row is bold with an accent bar (not colour alone). Context menu:
  Rename, Use as Trigger. Accessibility: "Channel <name>", action Rename.
- **Waveform surface** — ruler, lanes, decoder lanes, cursors, selection,
  trigger marker, measurements. Accessibility children per channel (with
  frequency or level), cursor and decoder event.
- **Inspector** — sections Analyzer, This Capture (with save state), Captures,
  Decoded Data (count, show/hide), Timing Warnings (warning symbol and text,
  click to show), Last Export, Demo scenario (demo build only).
- **Capture end popover** — *Ends…* button in the capture strip (filled
  stop symbol while anything but "after the duration" is set; accessibility
  label "When the capture ends", value the summary): Record radio group
  (For the duration / Until stopped, with the budget), toggle "Stop early
  on decoded data", then Protocol, When (Data matches / Write to address /
  Any decoder warning) and the value field.
- **Comparison bar** — under the suggestion bar while comparing: orange
  swatch (the reference trace's color), "Comparing with <title>", the
  difference count, *Align at* pop-up (only when more than one anchor
  fits), previous/next segmented control (labels "Previous difference" /
  "Next difference"), × "Stop comparing". The reference trace is
  `systemOrange` at 75 %, 1.5 pt under the 2 pt waveform; differences are
  `systemRed` at 28 % across the lane.
- **Protocol suggestion bar** — under the capture strip: "Looks like", one
  small bordered button per suggestion (play symbol and title, accessibility
  label "Decode <title>"), × to hide; disabled while decoding.
- **Decoded data panel** — under the waveform in a split view: segmented
  Transactions / Terminal, Hex toggle, search field with "n of m" and
  previous/next, export, close. Table columns Time, Protocol, Operation,
  Address, Data (search hits bold in the accent color), Device, Status.
- **Decoder setup sheet** — protocol picker, one channel picker per role,
  options, *On Top* (decoder picker, "None" first, and the chosen
  decoder's options), lanes, Decode / Cancel.
- **Error alert** — title, explanation, primary recovery action, *Not Now*,
  *Copy Details*.
- **Status message** — transient line in the capture strip (8 s), with an
  optional action such as *Show in Finder*.

## Screens

- **Main window** — toolbar, capture strip, then either empty workspace or
  channel list + waveform surface; inspector on the right.
- **Decoder setup** — decoder setup sheet over the main window.
- **Quit confirmation** — system alert listing the number of unsaved
  captures.
