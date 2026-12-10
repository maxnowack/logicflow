# Decode protocols with libsigrokdecode instead of simulated output

## Status

Implemented 2026-12-10. The helper decodes with libsigrokdecode 0.5.3 and
offers its 112 logic-input decoders; libsigrok, libsigrokdecode, their
dylib closure, a stripped Python 3.15 framework and the decoders are
bundled by `scripts/bundle-helper-runtime.sh`, and the built app loads none
of them from Homebrew (checked with `vmmap` on the running helper). The
demo signal carries UART, I2C, SPI and PWM traffic; UART, I2C and SPI were
decoded in the running demo app with the expected bytes.

Deviations: decoders whose signals are all optional (UART) are offered
too, and auto-mapping assigns their first signal; the fallback mapping
skips channels the user renamed for another signal. Descoped by the
maintainer's choice of scope for this plan: stacked decoders (a decoder on
another one's output) stay out (`docs/SPEC.md` §"Known limitations").
Not verified on hardware.

## Problem

Decoding is simulated. `HelperMockEngine.runDecoder` returns one hard-coded
annotation per protocol (`LogicFlowAcquisitionHelper/HelperMockEngine.swift`),
whatever the signal holds, and the app offers only I2C, SPI and UART. The
helper never receives the samples it is asked to decode: `runDecoder` gets a
session ID, and a session loaded from a file never existed in the helper.

Two further defects block a release:

- The build phase that bundles the sigrok libraries rewrites install names
  against fixed Homebrew Cellar versions (`glib/2.86.4`, installed: 2.90.2).
  The rewrites silently miss, so the bundled libraries still load from
  `/opt/homebrew` and the app only works on a Mac with the same Homebrew
  setup. libsigrokdecode and Python are not bundled at all.
- The demo signal is plain square waves, so a real decoder finds nothing in
  it.

## Goal

- Every libsigrokdecode decoder that reads logic samples directly (inputs
  `logic`) is offered, with its channels, optional channels and options
  taken from the decoder itself.
- Decoding a capture yields the decoder's real annotations, one lane per
  annotation row, from captured, demo and loaded sessions alike.
- The app bundle contains libsigrokdecode, its decoders and a Python
  runtime, and no bundled binary references `/opt/homebrew`; the build fails
  if one does.
- Session files saved by earlier versions still open, including their
  decoder configurations.
- The demo signal carries real UART, I2C and SPI traffic.

## Approach

**Decoding runs in the helper.** The helper already isolates libsigrok; a
Python fault or a decoder exception must not take the UI down either
(ADR 0003). The app sends the samples with the request: a new XPC method
`decode(requestData:reply:)` carries decoder ID, channel assignment,
options, sample rate and the samples as packed bytes (one byte per sample up
to 8 channels). The old `runDecoder` stays for a stale helper.

**Throughput.** Measured with the installed libsigrokdecode 0.5.3 on
synthetic dense traffic, 10 M samples at 8 MHz: UART 19.8 MS/s, I2C
30.9 MS/s. A 100 M-sample capture decodes in roughly 3–5 s, so the whole
capture is decoded, off the main thread, without a range limit.

**Annotation volume.** Bit-level rows produce about ten annotations per
byte. The decoder configuration names the rows to keep; by default the rows
whose ID ends in `bits` are left out, and the helper drops them before they
cross XPC, so they are neither sent, drawn nor saved. A decode is capped at
500 000 annotations; above that the user is told the decode stopped early.
The waveform looks annotations up per lane by binary search instead of
filtering all of them per frame; the sidebar lists the first 1 000 events.

**Formats stay additive** (`AGENTS.md` §"Persistence", §"The app–helper
contract"):

- `DecoderDescriptor` gains optional `longName`, `summary`, `channels`,
  `options` and `annotationRows`; the enum-based `requiredChannels` and
  `optionalChannels` stay, filled with the roles the enum knows.
- `DecoderConfiguration` gains optional `channels` (sigrok channel ID →
  channel index), `options` and `visibleRows`. The legacy `channelMap` is
  still read; its role names are the sigrok channel IDs of the i2c, spi and
  uart decoders, so it maps one to one.
- `DecoderAnnotation` gains optional `rowID` and `alternateTitles` (the
  decoder's shorter texts, for narrow boxes).

**Bundling** moves out of the project file into
`scripts/bundle-helper-runtime.sh`: it resolves the dependency closure of
libsigrok and libsigrokdecode with `otool -L`, copies every non-system
library, rewrites all references to `@rpath`, copies the Python framework
(without tests, tkinter, idle, ensurepip and caches) and the decoders, and
fails if any bundled Mach-O still references `/opt/homebrew`. The helper
sets `PYTHONHOME` to the bundled framework and isolates Python from the
user's environment before `srd_init`.

**Stacked decoders** (for example EEPROM on top of I2C) are left for a
later plan: they need a decoder-tree UI. This plan's model carries no
stacking yet.

Rejected: decoding in the app process (a decoder crash would take the UI
down); writing own Swift decoders (three protocols instead of 100+; the
licensing reason for them disappeared with ADR 0007); linking libsigrokdecode
at build time (the helper loads all sigrok libraries with `dlopen`, ADR 0003).

## Phases

### Phase 1 — Models and contract

DoD: the new optional fields exist in both copies of the models and the XPC
protocol; a session file with a legacy `channelMap` decodes and maps to
channel IDs (test); `swift test` passes.

### Phase 2 — Bridge and helper

DoD: the helper lists the logic-input decoders from libsigrokdecode and
decodes a request into annotations; a UART and an I2C signal with known
bytes decode to exactly those bytes (tests against the decoder output in
the demo build); every `srd_session` is destroyed on every path.

### Phase 3 — Bundling

DoD: the built app's helper contains libsigrokdecode, the decoders and
Python; `otool -L` over every bundled Mach-O shows no `/opt/homebrew`; the
helper decodes with Homebrew's Python temporarily hidden from the loader
path check (the bundled framework is the one loaded, per
`dyld` image list).

### Phase 4 — App and UI

DoD: the decoder sheet lists all decoders searchable by name, maps channels
and sets options from the descriptor; lanes per row; the demo signal decodes
to its known UART, I2C and SPI bytes in the running demo app; the
annotation cap and the per-lane lookup are in place.

### Phase 5 — Documents

DoD: `docs/SPEC.md`, `docs/ARCHITECTURE.md`, `e2e/decoding.md`, README and
the release document describe real decoding; ADR 0003 consequences mention
the bundled Python runtime.

## Risks

- Python inside a hardened-runtime, notarized helper: the embedded
  framework and its extension modules must be signed; checked in the
  release.
- Decoders that raise on unusual input: the helper reports the decoder's
  error as a user-presentable message instead of an empty result.
- Bundle size grows by the Python runtime (about 40–60 MB after stripping).

## Open questions

None.
