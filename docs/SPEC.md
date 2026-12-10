# Specification

This document owns what the product does: its features, rules, flows and
acceptance criteria. It describes behaviour the user can observe; how that
behaviour is built lives in `docs/ARCHITECTURE.md`, and why it was decided
lives in `docs/adr/`.

LogicFlow is a native macOS app for 24 MHz / 8-channel logic analyzers
based on the Cypress CY7C68013A (FX2) running fx2lafw. It covers one job:
plug the analyzer in, capture, read the signal, decode the bus — without
exposing sigrok's internals (ADR 0004).

## Vocabulary

- **Analyzer** — the USB logic analyzer. Not "device", "instance" or "driver" in the UI.
- **Capture** — one recording of all channels, started by the user. Not "session" in the UI.
- **Session file** — a capture saved to disk (`.logicflowsession`).
- **Channel** — one digital input, D0–D7; the user can rename it.
- **Sample rate** — samples per second, 1–24 MHz.
- **Duration** — how long a capture records, in milliseconds.
- **Trigger** — the condition that starts recording: immediately, or a rising or falling edge on one channel.
- **Cursor** — a vertical marker the user places at a time.
- **Selection** — a time range dragged in the waveform.
- **Decoder** — turns channels into protocol events (I2C, SPI, UART); its result is a **decoder lane** of **events**.
- **Inspector** — the right-hand panel with analyzer, capture and history details.
- **Demo mode** — the `LogicFlow Demo` build that simulates analyzer states and signals.

## Features

### Analyzer connection and preparation

- On launch and on *Reconnect* (⌘R) the app looks for an analyzer. A board
  in bare FX2 state gets fx2lafw uploaded and is waited for while it
  re-enumerates (up to a timeout).
- The status always says what is happening and what the user can do:
  *Looking for analyzer*, *Analyzer restarting*, *Ready to capture*,
  *No analyzer connected*, *Analyzer needs attention*.
- **Acceptance:** with no analyzer the empty state offers Reconnect and
  Open Session; a firmware failure or re-enumeration timeout ends in a
  recoverable error whose primary button reconnects.
- Verified by: `e2e/analyzer-states.md` (hardware path: hardware-blocked).

### Capture

- Settings in the capture strip: sample rate, duration in ms (with the
  resulting sample count and memory shown), start trigger and its channel.
- The duration is clamped to at most 100 million samples; the hint shows
  the maximum for the chosen rate.
- *Capture* (⌘K) starts, *Stop* (⌘.) ends early and keeps what was
  recorded. With an edge trigger the status shows *Waiting for trigger*
  until it fires; 10 % of the capture is before the trigger.
- A capture is named `Capture yyyy-MM-dd HH.mm.ss`; channel names carry
  over from the previous capture.
- A disconnect during capture keeps the partial samples and reports a
  recoverable error.
- **Acceptance:** an immediate capture shows no trigger marker; an edge
  capture shows the TRG marker on a real edge of the trigger channel.
- Verified by: `e2e/capture.md`.

### Waveform

- Pan, zoom, zoom to fit (⌘0), zoom to selection (⇧⌘0).
- Zoomed out, every transition in a pixel column is drawn; no glitch is
  hidden and no edge is invented.
- Selected channel: frequency and duty cycle over the visible range, or
  *Zoom in to measure* when the range is too large.
- Cursors (⌥⌘C or context menu) snap to edges of the selected channel
  (⌥ places them freely); labels show Δt and 1/Δt. A selection shows its
  Δt and frequency.
- Context menu: add/remove cursor, zoom to selection, clear selection,
  zoom to fit, rename channel. Cursor, rename and decode are undoable.
- **Acceptance:** zoomed-out rendering matches a brute-force reference
  (`SampleActivityIndexTests`).
- Verified by: `e2e/waveform.md`.

### Decoding

- *Decode…* (⇧⌘D) opens a sheet with every protocol libsigrokdecode can
  run on logic samples (about 100), searchable by name. For the selected
  protocol it shows one channel picker per signal (optional signals can
  be "Not used"), its options with their defaults, and its lanes; bit
  lanes are off by default.
- Signals are prefilled by channel name, then by convention, skipping
  channels the user already named for another signal.
- Channels still called D0…D7 are renamed to their signal (SCL, SDA, …).
- Events appear in one lane per decoder row under the channels; the view
  jumps to the first event and scrolls the decoder lanes into view. Dense
  events merge into a bar until zoomed in.
- A decode stops after 500,000 events and says so; the user selects a
  shorter capture to decode the rest.
- A decoder that cannot run on the mapping is a usage error: it explains
  the fix and never blocks capturing.
- *Ends…* in the capture strip: record for the duration or **until
  stopped** (at most 100 million samples, the in-memory budget), and
  optionally **stop early on decoded data** — a protocol decoded in an
  earlier capture is decoded while capturing, and the capture stops at the
  first transaction that matches the Find syntax, the first write to an
  I2C address, or the first decoder warning. The match is centered and
  selected, the status line says where, and the live annotations become
  the capture's decoded data. Without a decoded protocol the option is off
  and says why; a helper that cannot decode while capturing leaves the
  capture running as usual and says so. Not verified on hardware.
- Decoders that read another decoder's output instead of channels (an
  EEPROM, an RTC, a sensor on I2C; about 60) are not listed on their own:
  the sheet's *On Top* picker offers those that read the selected
  decoder's output, with their options. Both run in one decode, each with
  its own lanes and transaction rows; re-decoding replaces both. Such a
  decoder interprets all traffic it receives — on a shared bus, it also
  reads other devices' transfers.
- After a capture, a bar under the capture strip suggests decodes the
  signals look like ("UART 115,200 baud on D0", "I²C 100 kHz on D1/D2",
  "SPI 1 MHz mode 0 on D3–D6", "PWM 10 kHz, 30 % on D7"); one click
  decodes with the detected channels and settings (UART baud rate snapped
  to a standard rate within 4 %, SPI mode and CS# polarity). Detection
  reads the first 4 million samples, never decodes on its own, offers
  nothing for quiet channels, and drops a suggestion once that protocol is
  decoded; × hides the bar for this capture.
- Every decode is checked against its timing, measured from the samples:
  an I2C clock faster than Fast-mode (400 kHz) or Fast-mode Plus (1 MHz),
  a UART bit time more than 2.5 % off the configured baud rate, and
  glitches shorter than half a bit on any mapped line are warnings; the
  SPI clock rate is shown as a measurement. Both appear in a "Timing" lane
  of the decoder; warnings are also listed in the inspector (click to
  show) and as rows in the decoded data, and the status line counts them.
- Verified by: `e2e/decoding.md`.

### Decoded data

- After a decode, a panel under the waveform (*View ▸ Show Decoded
  Data*, ⌥⌘D) lists **transactions** of every decoder in time order: I2C
  from start to stop (operation, address, bytes, NACK on a refused address
  or written byte), SPI per CS# frame (MOSI → MISO bytes; without CS#,
  bytes that follow each other closely), UART per line (ends at a newline
  or a pause of three byte widths). Other decoders list one row per event,
  without their bit-level rows. Selecting a row shows it in the waveform.
- **Terminal** shows UART lines as text (control bytes escaped) or hex,
  marked RX or TX.
- **Find** (⌘F) searches the transactions: hex bytes in order (`9F 00`),
  an address (`3C` or `addr:0x48`), or text (`Hello`, or `"3C"` for the
  literal text). ⌘G and ⇧⌘G step through the hits, which are outlined in
  the decoder lanes; the field says "n of m".
- A **Device** column names the chip: an I2C address by the parts whose
  default address it is ("SSD1306 / SH1106 OLED display?" — a question
  mark when several fit; a part that only can be strapped there, like a
  PCA9685, only when nothing more typical fits), with the register a write
  selects when every candidate names it alike; an SPI bus whose "Read
  JEDEC ID" is answered by a known manufacturer counts as flash ("Winbond
  W25Q128"), and only then are its commands named. Unknown addresses stay
  unnamed. Search matches device names too.
- The transactions export as CSV (time in seconds, protocol, operation,
  address, data, response, acknowledged, device).
- Sessions saved by 1.0 have no annotation classes; their events list one
  row each.
- Verified by: `e2e/decoded-data.md`.

### Capture history, saving and quitting

- The last 8 captures stay in memory (budget 50 million samples; saved
  captures are evicted first). Previous/next: ⌘[ / ⌘].
- Unsaved captures are marked *Not saved* in the window subtitle and the
  inspector. ⌘S saves in place once a file exists, ⇧⌘S saves as.
- Quitting with unsaved captures asks: Save…, Cancel, Quit Without Saving.
- Open (⌘O) and Open Recent reopen session files; a missing file is a
  friendly error.
- **Compare:** Capture ▸ Compare With (a capture of the history or a
  session file) or *Compare with Current Capture* in a history row's
  context menu. The other capture is drawn thinner in orange beneath the
  current one, lined up at the trigger when both have one, otherwise at
  the start; the bar above the waveform switches to Cursor C1 (and the
  comparison follows when C1 moves). Every sample of the overlap is
  compared on the channels both captures have; differing runs are tinted
  red in the lanes that differ (at most 100,000 runs, the bar then says
  "over"). Next / previous difference: ⌘' / ⇧⌘', wrapping around; the
  status line names the run and its channels. Captures at different
  sample rates are not compared, and the status line says so. Switching
  to another capture ends the comparison.
- Verified by: `e2e/sessions-and-export.md`.

### Export

- *Export…* (⇧⌘E) with format choice (CSV or RAW) in the save panel; on
  success a status message offers *Show in Finder*.
- Formats: `docs/ARCHITECTURE.md` §"Export".
- **Waveform as image:** Edit ▸ Copy Waveform as Image (⇧⌘C) and File ▸
  Save Waveform as Image… write a PNG of the lanes in view — channels and
  decoder lanes with their names in a column on the left, ruler, cursors
  and comparison — at the window's scale. With a selection, the image
  shows the selected samples instead of the visible ones.
- Verified by: `e2e/sessions-and-export.md`.

### Diagnostics

- Help ▸ Copy Diagnostics and *Copy Details* in every error alert copy
  state timeline, helper and bridge status and firmware search paths.
- Verified by: `e2e/analyzer-states.md`.

### Mac integration

- Finder shows a thumbnail of a session's channels and, on the space bar,
  a preview with title, channels, sample rate, length and decoders. Files
  over 64 MB show their size and "Open it in LogicFlow" instead.
- Double-clicking a session file opens it in LogicFlow.
- Shortcuts actions: *Capture* (optional duration in ms; returns
  "80,000 samples at 8 MHz"), *Decode Capture* (recognized protocol, UART,
  I²C or SPI; returns the transactions as CSV text), *Export Capture* (CSV
  or RAW; returns the file), *Open Session*. Each opens LogicFlow and
  says what to do when it cannot run (no analyzer ready, no capture yet,
  nothing recognized). *Capture with LogicFlow* and *Export the LogicFlow
  capture* work from Spotlight and Siri.
- **Updates:** LogicFlow ▸ Check for Updates… (release builds only).
  Sparkle asks on the second launch whether to check automatically, then
  offers new versions with their notes and installs them on request.
  Homebrew: `brew trust maxnowack/tap`, then `brew install --cask
  maxnowack/tap/logicflow`; the cask leaves updates to the app.
- Verified by: `e2e/mac-integration.md`.

## Known limitations

- Only decoders that read logic samples directly are offered; stacking a
  decoder on another one's output (e.g. an EEPROM on I2C) is not
  supported yet.
- **Not verified on hardware:** analyzer detection, firmware upload,
  edge trigger through libsigrok, capture accuracy and throughput, hotplug
  recovery.
- The fx2lafw firmware ships inside the app (the files Homebrew's
  libsigrok installs); its upload has not been verified on hardware.
- Session files are plain JSON, not a documented package format.
- Export supports CSV and RAW only.
- The demo scenario picker affects the in-app mock only, not the helper.
- The waveform renderer has no snapshot or golden-image tests.
- A full VoiceOver audit has not been done.
