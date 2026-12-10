# Make decoded data understandable, comparable and automatable (LogicFlow 1.x)

## Status

Implemented 2026-12-10 and released as LogicFlow 1.1.0 (tag `v1.1.0`):
all seven phases. Open checks are the end-to-end steps listed per phase
below as not driven, and everything on hardware. Started 2026-12-10. The maintainer asked for all
thirteen features proposed after the 1.0.0 release and confirmed this plan
and its order. Decisions (2026-12-10): the cask lives in an own tap
`maxnowack/homebrew-tap`; one release at the end of all phases, not one
per phase; Sparkle's EdDSA key is kept in the login keychain only (no
backup — losing it ends automatic updates for existing installs).

Phase 1 done 2026-12-10: transactions, terminal, search and CSV export,
checked in the demo app for UART, I2C and SPI (grouping, search with
`addr:`, highlighting, jump). Not yet run in the app: the terminal view,
the CSV export and hiding the panel (`e2e/decoded-data.md` steps 6–8);
they run with the end-to-end pass before the release. Deviation: the demo
shows one UART transaction per line (four lines), not one in total.

Phase 2 done 2026-12-10 (unit-tested; checked in the app together with
phase 3): device names for 47 I2C parts and 10 flash manufacturers.
Deviations: the table is Swift source (`DeviceCatalog`), not a JSON
resource — no bundle resource to load in the package and the app alike;
candidates are ranked by default address so wide-range parts (PCA9685)
do not crowd out the typical ones; SPI flash commands are named only on a
bus identified by its JEDEC ID answer.

Phase 3 done 2026-12-10: protocol detection with a suggestion bar and
timing checks in a "Timing" lane, the inspector and the transaction list.
Checked in the demo app: all four suggestions, one-click I2C and SPI
decodes, device names (phase 2). Deviations: the off-spec signals that
raise each timing warning are hand-built in `TimingCheckTests`, not a
demo variant — a demo switch would be product surface for a test; the
warnings' inspector section was therefore not seen in the app, since the
demo signal is on spec. I2C limits are the mode ceilings (400 kHz,
1 MHz): the intended mode is not knowable from the bus.

Phase 4 done 2026-12-10: stacked decoders (*On Top* in the decoder sheet,
`srd_inst_stack`) and decoding while capturing with a stop condition and
"until stopped" (ADR 0009). Checked in the demo app: I2C → 24xx EEPROM
decodes "Page write (addr=10, 2 bytes): 4C 46"; an "until stopped" capture
stopped on "Hello" with the match centered. Not verified on hardware:
stop latency and the stop itself. Deviations: one decoder level is offered
on top (the contract carries a list); the stop condition is "Data matches"
in the Find syntax, "Write to address" and "Any decoder warning"; both
demo engines now generate chunks on demand (a capture until stopped asks
for 100 million samples).

Phase 5 done 2026-12-10: compare captures (history, session file, history
context menu; aligned at start, trigger or cursor C1; exact runs per
channel, capped at 100,000; ⌘' / ⇧⌘') and the waveform as a PNG (pasteboard
⇧⌘C or file, selection or visible range, with lane names). Tested against a
brute-force diff, including one changed UART byte (`CaptureComparisonTests`).
Checked in the demo app: identical captures show no differences; moving
C1 while aligned at it shows 215 runs with tints and the orange reference.
Not checked in the app: the image itself — the automation may not touch
the pasteboard and cannot see the save panel. Deviation: the "chosen
cursor" is C1; the "cursor-bounded section" is the selection.

Phase 6 done 2026-12-10: Quick Look preview and thumbnail extensions with
a shared reader (`LogicFlowPreview/`, ADR 0010), the exported session type
with LogicFlow as its viewer (double-click opens), and the App Intents
Capture, Decode Capture, Export Capture and Open Session with two
Spotlight phrases. Checked: both extensions register with pluginkit; the
Quick Look server renders our thumbnail of a session file; the preview
renderer's output was inspected as an image; the intents are in the
built metadata; capture + CSV export through the automation methods pass
on the mock (`AutomationTests`). Not checked: the space-bar preview inside
Finder (qlmanage's preview path crashes in ExtensionFoundation before the
extension runs) and a shortcut run in the Shortcuts app —
`e2e/mac-integration.md` steps 2 and 4–7. Deviation: files over 64 MB are
not previewed.

Phase 7 done 2026-12-10: Sparkle 2.10 (ADR 0011) with an EdDSA-signed
appcast attached to each release, "Check for Updates…" in Release builds,
the tap `maxnowack/homebrew-tap` with `Casks/logicflow.rb` and
`scripts/update-homebrew-cask.sh`, both steps in `docs/RELEASE.md`. 1.1.0
built, notarized (accepted), stapled and published with its appcast; the
live feed URL serves 1.1.0; the cask passes `brew style`, `brew audit
--online` and `brew fetch` (checksum). Deviations: Homebrew 7 loads a
third-party cask only after `brew trust maxnowack/tap`, now in the README.
Not checked: an installed build offering and installing the update (1.0
has no updater; the first real test is 1.1 → 1.1.1, `e2e/mac-integration.md`
step 8) and a cask install into /Applications (step 9).

## Problem

LogicFlow 1.0.0 captures and decodes, but the user still does the
interpretation: they pick one of 112 protocols by hand, read bytes from a
flat event list, cannot search them, do not learn which chip an address
belongs to, and cannot compare two captures or catch a timing violation.
Capture is a fixed window, so a rare event is caught only by luck. The app
does not update itself, and nothing outside the app (Finder, Shortcuts,
Homebrew) knows about it.

## Goal

From "I have signals" to "I understand what happened" in as few steps as
possible, and a Mac app that fits into the user's tools. Each phase ships
on its own and leaves the app releasable.

## Approach

Thirteen features in seven phases, ordered so later ones build on earlier
ones. Most phases touch `AppModel`, the inspector and `WaveformSurface`,
so they run one after another, not in parallel sessions; only phase 7
(distribution) is independent of the others.

Every phase follows the area rules: additive formats, both copies of the
app–helper contract, tests against a brute-force reference for anything
that reads samples, an e2e plan per user-visible flow, and "not verified on
hardware" where a real analyzer is needed.

## Phases

### Phase 1 — Transactions, terminal and search

- **Transaction view:** the inspector's event list becomes a table of
  transactions grouped per protocol — I2C from start to stop (address,
  R/W, bytes, ACK/NACK), SPI per CS# frame (MOSI/MISO bytes), UART per line
  or idle gap; other decoders fall back to one row per event. CSV export of
  the table.
- **Serial terminal:** UART data as text (ASCII with escapes for control
  bytes), hex toggle.
- **Search:** a search field over decoded text and bytes (`3C`, `"ERROR"`,
  `addr:0x48`), results highlighted in the lanes, ⌘G / ⇧⌘G to step.

DoD: the demo capture's I2C, SPI and UART traffic shows as 2 + 1 + 1
transactions with the expected bytes; searching "Hello" and "3C" finds and
steps through the hits; unit tests for grouping and search; `e2e/` plan.

### Phase 2 — Device names

A curated, bundled database (JSON, our own text, GPL-compatible) of I2C
addresses (common sensors, displays, EEPROMs, RTCs) and SPI flash JEDEC IDs,
with register names where they are well known. Transactions show "0x3C ·
SSD1306 OLED?" (a question mark where an address is ambiguous) and SPI
`9F` → "Read JEDEC ID → Winbond W25Q128".

DoD: the demo's 0x3C, 0x48 and JEDEC ID are named; ambiguous addresses
list their candidates; the database has a schema test.

### Phase 3 — Automatic protocol detection and timing checks

- **Detection:** after a capture, classify each channel from the transition
  index (idle, clock, PWM, UART-like) and look for I2C start conditions and
  SPI framing; estimate UART baud rates and snap them to standard values.
  A banner offers "Looks like I2C on D1/D2 at 100 kHz — Decode" with one
  click per suggestion.
- **Timing checks:** per decoded protocol, measured from samples — I2C clock
  above the mode's limit, UART baud deviation, SPI clock rate, glitches
  shorter than the shortest bit — shown as warnings in their lane and the
  inspector.

DoD: on the demo capture, detection suggests UART@115200 on D0, I2C on
D1/D2, SPI on D3–D6 and PWM on D7, and nothing on unused channels; tests
against hand-built signals (brute-force reference) including negatives;
a deliberately off-spec demo variant raises each timing warning.

### Phase 4 — Stacked decoders and live decoding

- **Stacking:** list decoders whose input is another decoder's output
  (EEPROM on I2C, SD card on SPI, …); "Add decoder on top" in the decoder
  sheet; the helper stacks them with `srd_inst_stack`.
- **Live decoding and protocol triggers:** decode chunk by chunk while
  capturing, in one open libsigrokdecode session in the helper, and stop
  the capture when a condition matches (text in UART, a write to an
  address, any decoder warning). This adds a continuous capture mode
  ("until stopped / until trigger") with a sample budget.

DoD: an EEPROM write in a demo variant decodes through I2C → eeprom24xx;
in the demo a continuous capture stops on "Hello" with the match centered;
contract change additive in both copies; ADR for the streaming decode
contract. Trigger and continuous capture not verified on hardware.

### Phase 5 — Compare captures and copy as image

- **Compare:** pick a second capture from the history (or a session file);
  it is drawn under the first, aligned at the trigger or a chosen cursor,
  with the differing spans highlighted and a "next difference" command.
- **Copy as image:** the visible range or a cursor-bounded section,
  channels and decoder lanes, as PNG to the pasteboard or a file, in the
  current appearance.

DoD: comparing two demo captures with one changed byte highlights exactly
that span (test against a brute-force sample diff); the copied image
contains the visible lanes at the window's scale.

### Phase 6 — Mac integration

- **Quick Look:** a preview and thumbnail extension for
  `.logicflowsession` (waveform overview, channel names, decoders) — a new
  app extension target; ADR.
- **Shortcuts:** App Intents "Capture", "Decode", "Export CSV/RAW", "Open
  Session", usable in Shortcuts and Spotlight.

DoD: Finder shows a thumbnail and space-bar preview of a demo session;
a shortcut captures in demo mode and exports CSV.

### Phase 7 — Distribution

- **Sparkle:** automatic updates from an EdDSA-signed appcast attached to
  the GitHub release; `scripts/release.sh` generates and signs the appcast
  entry; "Check for Updates…" in the app menu. New dependency (MIT) and ADR.
- **Homebrew cask:** `brew install --cask maxnowack/tap/logicflow` from a
  tap repository, updated by the release procedure.

DoD: a 1.0.x test build offers the newer version and installs it; the cask
installs the notarized DMG; `docs/RELEASE.md` lists both steps.

## Risks

- Phase 4 changes the capture loop; its trigger behavior can only be shown
  in demo mode until someone tests on a real analyzer.
- Detection gives false positives on noisy signals; it only suggests, never
  decodes on its own, and every suggestion is one click to dismiss.
- The device database is only as good as its curation; an unknown address
  shows no name rather than a guess.
- Sparkle's update key is a new long-lived secret: losing it means users
  cannot update automatically.

## Open questions

None; the decisions are recorded in the status section.
