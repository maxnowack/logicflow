# Manual QA Checklist

Date executed: 2026-04-01

## Pass

- App builds in Debug configuration
- App builds in Release configuration
- Firmware placeholder asset bundles into the app resources
- Empty state shows a clear next action when no device is present
- Inspector demo scenario picker changes device-state simulation without restarting the app (only for the in-app mock; the XPC helper ignores it, see `docs/ux-review-hauptflow-2026-12-10.md`)
- Ready-device scenario reaches `ready`
- Needs-firmware scenario moves through upload and re-enumeration states to `ready`
- Firmware upload failure scenario surfaces friendly recoverable error copy
- Re-enumeration timeout scenario surfaces friendly recoverable error copy
- Demo capture loads and opens waveform workspace
- Waveform supports pan/zoom, channel selection, cursors, selection drag, and zoom-to-fit
- Capture flow produces waveform data through the mock helper
- Disconnect-during-capture scenario preserves partial samples
- Session save/load path exists
- CSV and RAW export path exists
- Automated non-hardware package tests pass (`swift test`)
- Help ▸ Copy Diagnostics copies state timeline, helper info and firmware search paths

## Hardware Blocked

- Real analyzer detection over USB
- Real firmware transfer to FX2 device
- Real capture accuracy and throughput validation
- Hotplug recovery with an actual device
- Edge trigger (rising/falling, 10 % pre-trigger) armed through libsigrok on a real FX2 analyzer

## Deferred

- Screen-recording artifacts for review
- Accessibility audit with VoiceOver
