# End-to-end test plans

One plan per flow. Each is executed against the **LogicFlow Demo** build
(`AGENTS.md` §"End-to-end test plans") by driving the app through its
accessibility elements; items marked *hardware* need a real FX2 analyzer
and the **LogicFlow** build. Rules for plans:
`docs/ARCHITECTURE_PRINCIPLES.md` §"End-to-end test plans".

## Coverage index

| Plan | Feature (`docs/SPEC.md`) | Demo | Hardware |
| --- | --- | --- | --- |
| [analyzer-states.md](analyzer-states.md) | Analyzer connection and preparation, Diagnostics | yes | blocked: detection, firmware upload, re-enumeration, hotplug |
| [capture.md](capture.md) | Capture | yes | blocked: edge trigger through libsigrok, accuracy, throughput |
| [waveform.md](waveform.md) | Waveform | yes | — |
| [decoding.md](decoding.md) | Decoding | yes | not blocked |
| [decoded-data.md](decoded-data.md) | Decoded data | yes | — |
| [mac-integration.md](mac-integration.md) | Mac integration | yes | — |
| [sessions-and-export.md](sessions-and-export.md) | Capture history, saving and quitting (compare); Export (image) | yes | — |

## Last execution

| Date | Build | Plans | Result |
| --- | --- | --- | --- |
| 2026-12-10 | Demo, `05fe834` | decoded-data 1–5, decoding (suggestions, stacking, stopping on decoded data 1–2), sessions-and-export 8–9, mac-integration 1 (via the Quick Look server) | pass; not driven: decoded-data 6–8, sessions-and-export 10 (the automation may not touch the pasteboard or see save panels), mac-integration 2–9 (Finder space bar, Shortcuts app, Spotlight, update and cask install) |
| 2026-12-10 | Demo, `c063533` | capture, decoding, sessions-and-export (quit confirmation, history), analyzer-states (ready, Help menu) | pass; context menu, cursor drag and undo not driven (no background right-click or drag) |
