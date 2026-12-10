# Architecture

This document owns the system's components, the communication paths between
them, the API and channel contracts, the data and sync formats, and the auth
model. It describes what *is*; why it is that way lives in `docs/adr/`, and
the rules it must keep to live in `docs/ARCHITECTURE_PRINCIPLES.md`.

## Components

LogicFlow ships as one macOS app bundle with two processes.

### App (`LogicFlow/`)

SwiftUI shell with an AppKit waveform renderer.

- **Owns:** the app state machine (`AppModel`, `LogicFlowAppState`), the
  capture history in memory, session files, the waveform view, user-facing
  copy and error recovery.
- **Must never own:** USB access, libsigrok calls, firmware upload. A
  driver fault must not take the UI down (ADR 0003).
- **Layers:** `Models` (value types: device, capture, trigger, session,
  decoder, export, errors; `SampleActivityIndex` for exact zoomed-out
  rendering), `Services` (`AcquisitionServing` and its implementations,
  `SessionDocumentStore`, `ExportService`, `DemoCaptureFactory`),
  `ViewModels` (`AppModel`), `Views` (window, capture strip, channel list,
  inspector, decoder setup, `WaveformSurface`).
- **Depends on:** the helper, through `AcquisitionServing`.

`AcquisitionServing` has three implementations:

| Implementation | Used by | Purpose |
| --- | --- | --- |
| `XPCAcquisitionService` | `LogicFlow` scheme | Talks to the helper |
| `MockAcquisitionService` | tests, demo | In-process simulation of every device scenario |
| `CompositeAcquisitionService` | `LogicFlow Demo` scheme | XPC first, mock as fallback |

### Acquisition helper (`LogicFlowAcquisitionHelper/`)

An XPC service embedded in the app bundle under `Contents/XPCServices`.

- **Owns:** device discovery, firmware preparation, the libsigrok session,
  the trigger, streaming samples, protocol decoding, export of captured
  data.
- **Bridge:** `Bridge/SigrokBridge.mm` loads `libsigrok` and
  `libsigrokdecode` at runtime with `dlopen` (bundled copies in the
  helper's `Contents/Frameworks` first, then Homebrew paths) and exposes an
  Objective-C API to `HelperService`.
- **Mock engine:** `HelperMockEngine` produces the same events without a
  device; the demo build and a missing libsigrok fall back to it.
- **Decoding:** `Bridge/SigrokDecodeBridge.mm` loads `libsigrokdecode`
  with `dlopen`, starts its embedded Python with `PYTHONHOME` set to the
  bundled `Python.framework` and loads the decoders from
  `Resources/sigrokdecode/decoders`. It lists every decoder whose input is
  `logic` and runs one decoder per request on the samples the app sends;
  annotations are collected through the output callback and capped by the
  request's limit. Decodes run one at a time on a serial queue.
- **Bundled runtime:** `scripts/bundle-helper-runtime.sh`, run by the
  app target's "Embed Acquisition Helper" phase, copies libsigrok,
  libsigrokdecode and their whole dylib closure, a stripped Python
  framework, the decoders, the fx2lafw firmware (found through
  `SIGROK_FIRMWARE_DIR`, which the bridge sets) and every license text
  into the helper, rewrites every install name
  to `@rpath`, fails on any leftover `/opt/homebrew` or `/usr/local`
  reference and signs what it copied. The built app needs no Homebrew.

### Quick Look extensions (`LogicFlowQuickLook/`, `LogicFlowThumbnail/`)

Two sandboxed app extensions in `Contents/PlugIns`: the space-bar preview
and the Finder thumbnail of `de.unsou.logicflow.session`, which the app
exports and opens. Both compile `LogicFlowPreview/`, a reader of the
session file's title, rate, channel names, samples and decoders and a
renderer of a per-column overview; they do not link the app. Files over
64 MB are not read (ADR 0010).

### Shortcuts (`LogicFlow/Intents/`)

App Intents *Capture*, *Decode Capture* (returns the transactions as
CSV), *Export Capture* (CSV or RAW file) and *Open Session*. They open the
app and call `AppModel`'s automation methods (`AppModel+Automation.swift`),
which use the same paths as the menus.

### Core package (`Package.swift`)

`LogicFlowCore` compiles `Models`, `Services` (without `Services/XPC`),
`Support` and `ViewModels` as a SwiftPM library, so the logic is tested
with `swift test` without Xcode or a device. `LogicFlowPreview` is the
Quick Look reader. Neither is shipped as a library.

## Communication paths

### App → helper (XPC)

- **Transport:** `NSXPCConnection` to the embedded service; the app opens
  the connection, the helper never calls back.
- **Streaming:** the app polls `pollCaptureEvents(sessionID:)`; the helper
  buffers events (progress, sample chunks, trigger observed, completion,
  failure) between polls.
- **Reconnect:** an interrupted or invalidated connection is reported as a
  recoverable error; the user's *Reconnect* (⌘R) creates a new connection
  and rescans.

### Helper → device (USB)

libsigrok's `fx2lafw` driver over libusb. Firmware is uploaded by the
driver when the board enumerates as a bare FX2; the device re-enumerates
afterwards.

## Contracts

### XPC protocol

`AcquisitionXPCProtocol` (identical copies in app and helper): diagnostics,
`scanDevices`, `connect`, `prepareDevice`, `disconnect`, `startCapture`,
`pollCaptureEvents`, `stopCapture`, `cancelCapture`,
`listAvailableDecoders`, `decode`, `exportCapture`, `loadDemoCapture`,
`getBridgeStatus`. Every payload is a `Codable` model encoded as JSON by
`XPCPayloadCodec`. Fields are added, never renamed or removed; a new field
is optional or has a decoding default (`AGENTS.md` §"The app–helper
contract").

`decode(requestData:samples:)` carries a `DecodeRequest` (decoder ID, the
signal-to-channel map, options, visible rows, sample rate, unit size,
annotation limit) and the samples packed little-endian, `unitSize` bytes
per sample. The app sends the samples because a session opened from a
file never existed in the helper. It answers with a `DecodeResult`
(annotations, `truncated`); each annotation carries its decoder row and,
since 1.1, its annotation class (`classID`, e.g. `address-write`), from
which the app groups transactions (`TransactionBuilder`). Since 1.1 the
request may carry `stack` (decoders run on top of this one, bottom first,
with display name and options; the helper links them with
`srd_inst_stack`), each annotation names the decoder that produced it,
and the catalog lists each decoder's `inputs` and `outputs` — all
optional, so a 1.0 helper or app ignores them. Decoding while capturing
uses `openDecodeStream` / `feedDecodeStream` / `closeDecodeStream`: one
libsigrokdecode session per stream stays open in the helper (at most four)
and each feed answers with the annotations it completed; the app judges
its stop condition on them (`LiveDecodeMonitor`, ADR 0009). The app adds
its own annotations after a decode — timing findings from `TimingCheck`,
class `lf-timing-warning` or `lf-timing-info` — to the same decoder, so
they are saved and replaced with it, while protocol detection
(`ProtocolDetector`) runs in the app and never reaches the helper — or an error in the domain
`LogicFlowAcquisitionHelper.Decode` whose message is shown to the user.
The legacy `runDecoder` stays in the protocol for a stale helper and
answers with an error.

### Capture configuration

`CaptureConfiguration`: sample rate (MHz), channel count, capture limit
(duration in ms or sample count) and `TriggerConfiguration` (immediate,
rising or falling edge on one channel). The app clamps it before sending
(`clampedForCapture`: at most 100 million samples). The helper maps an edge
trigger to `sr_trigger_*` with a 10 % pre-trigger capture ratio.

### Session file

`.logicflowsession` (UTType `de.unsou.logicflow.session`, exported by the
app, conforming to `public.json`): a `CaptureSession` with
title, source, configuration, trigger, trigger sample index, samples
(`[UInt16]`, one bit per channel), channel labels, cursors and decoder
annotations. Written and read only by `SessionDocumentStore`. Changes are
additive (`AGENTS.md` §"Persistence").

### Export

- **CSV:** header `sample,time_seconds,value_hex`, then one row per sample
  with the channel bits as one hex value (bit *n* = channel D*n*).
- **RAW:** the sample bytes, one or two bytes per sample depending on the
  channel count.

## Trust boundaries

### USB device → helper

The device is untrusted hardware. Only the helper talks to it; a crash or
hang there ends the helper process, and the app reports a recoverable
error.

### Files → app

Session files the user opens are decoded with `Codable`; a malformed or
inconsistent file is a user-presentable error, never a crash. The Quick
Look extensions read any session file Finder shows them, sandboxed, with
a 64 MB limit; a file they cannot decode keeps the document icon and the
system's preview.

## Auth

None. The app runs locally for the logged-in user; the helper is reachable
only from its own app bundle. The app has no network entitlement; Release
builds check for updates through Sparkle's downloader service, which
fetches `appcast.xml` from the latest GitHub release and the DMG it names.
An update is installed only if its EdDSA signature matches the public key
in the app and its code signature matches the installed app's (ADR 0011).

## Data

Captured samples, channel names, cursors and annotations — no personal
data. Nothing leaves the machine except files the user saves or exports;
the update check sends only Sparkle's request for the feed.
Logs use `os.Logger` and never contain sample payloads.

## Deployment shape

A single desktop app; one helper process per running app instance. The
bundle also holds the two Quick Look extensions and Sparkle.framework with
its installer and downloader services.
