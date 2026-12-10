# 0003 – Device access runs in an embedded XPC helper that loads libsigrok at runtime

- Status: accepted
- Date: 2026-12-10 (recorded retroactively)

## Context

The app needs USB access, firmware upload and a capture engine for FX2
analyzers. libsigrok's `fx2lafw` driver already does this reliably and is
open source. A driver fault — a USB error, a hang in libusb, a crash in a C
library — must not take down the UI or lose the user's captures.

Alternatives considered:

- **libsigrok in the app process** — rejected: a crash in the driver ends
  the app and loses unsaved captures.
- **Own FX2 driver in Swift** — rejected: re-implements firmware upload,
  sample streaming and triggers that libsigrok has proven over years.
- **Link libsigrok at build time** — rejected for now: the app could not
  start at all without the libraries; loading with `dlopen` lets the
  helper report "library missing" and fall back to the mock engine.
- **sigrok-cli as a subprocess** — rejected: parsing CLI output is a
  fragile contract and streaming large captures through pipes is slow.

## Decision

We embed an XPC service, `LogicFlowAcquisitionHelper`, in the app bundle.
It alone talks to the device. It loads `libsigrok` and `libsigrokdecode`
with `dlopen` (bundled copies first, Homebrew paths as fallback) through
an Objective-C++ bridge. The app talks to it only through
`AcquisitionServing`; payloads are `Codable` models encoded as JSON, with
the protocol and models kept as identical copies on both sides.

## Consequences

- A helper crash becomes a recoverable error; the app keeps its state.
- The protocol and models exist twice and must change together
  (`AGENTS.md` §"The app–helper contract"); JSON drops unknown fields
  silently, so changes are additive.
- The build bundles the Homebrew libsigrok and libsigrokdecode dylibs
  with their whole closure, a stripped Python framework (libsigrokdecode
  runs its decoders in embedded Python) and the decoders, and rewrites
  every install name (`scripts/bundle-helper-runtime.sh`); a release must
  sign all of them with the hardened runtime (`docs/RELEASE.md`). The
  helper grows by about 40 MB, most of it Python.
- Decoding runs in the helper, so the app sends the samples with each
  decode request; a decoder crash in Python cannot take the UI down.
- The bridge declares libsigrok's C types and constants itself and must
  match the bundled version (`AGENTS.md` §"The libsigrok bridge").
