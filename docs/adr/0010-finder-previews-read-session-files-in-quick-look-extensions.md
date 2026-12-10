# 0010 – Finder previews read session files in Quick Look extensions of their own

- Status: accepted
- Date: 2026-12-10

## Context

Finder should show a `.logicflowsession` as what it is: a thumbnail of
the channels and a space-bar preview with title, rate, length and
decoders. macOS asks Quick Look extensions for both; the type has to be
declared by an app (until now the app only recognized the extension) for
Finder to route files to them.

Alternatives considered:

- A preview built into the file: a PNG written next to the JSON on save.
  Every save pays for an image, files from earlier versions have none,
  and the format would change for a Finder feature.
- Extensions that link the app's model: the app target is not a
  framework, and making `LogicFlowCore` one would ship the whole app logic
  twice more for two small readers.
- One extension for both: macOS has separate extension points for
  previews and thumbnails.

## Decision

The app exports the type `de.unsou.logicflow.session` (conforming to
`public.json`) and is its viewer, so Finder opens session files in
LogicFlow. Two app extensions — `LogicFlowQuickLook` (data-based preview)
and `LogicFlowThumbnail` — share `LogicFlowPreview/`, a reader that
decodes only the fields it shows (title, rate, channel names, samples,
decoders) and draws a per-column overview in the waveform's colors. Each
column records first and last level and whether the channel changes
inside it, so a fast signal shows as a band, as in the app
(ADR 0005). Files over 64 MB are not decoded: the preview says how large
the capture is and to open it in LogicFlow, and the thumbnail stays the
document icon.

## Consequences

- A change to the session format must keep those fields readable; it is
  additive anyway (`AGENTS.md` §"Persistence"). `SessionPreviewTests`
  reads a file `SessionDocumentStore` wrote.
- `LogicFlowPreview` is a second SwiftPM target, so the reader is tested
  with `swift test`.
- The release signs two more bundles; both run sandboxed.
- Session files open by double-click; the app handles
  `application(_:open:)`.
