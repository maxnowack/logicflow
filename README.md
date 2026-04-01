# LogicFlow

LogicFlow is a native macOS frontend for FX2LAFW-compatible logic analyzers, optimized around one device family instead of a generic instrument matrix.

## Current Milestone

- Native SwiftUI shell with three-region layout
- Authoritative app state machine for device, preparation, capture, and failure flows
- Mock acquisition boundary matching the intended helper/XPC contract
- Interactive AppKit-backed waveform surface embedded in SwiftUI
- Demo capture loading, session persistence, RAW/CSV export, diagnostics panel
- Automated non-hardware tests for capture flows, export, persistence, and failure handling

## Architecture

- `LogicFlow/Models`: product-facing state, capture/session/export models, error types
- `LogicFlow/Services`: acquisition service contract, mock helper, demo data factory, export and persistence services
- `LogicFlow/ViewModels`: `AppModel` state machine and orchestration layer
- `LogicFlow/Views`: SwiftUI shell and AppKit waveform renderer
- `LogicFlow/Resources/Firmware`: bundled placeholder firmware asset used to validate resource embedding and path resolution in non-hardware testing

The UI never talks to a device driver directly. Everything goes through `AcquisitionServing`, which is the seam intended for a future bundled XPC helper backed by `libsigrok` and `libsigrokdecode`.

## Non-Hardware Verification

Run these commands from the repository root:

```bash
xcodebuild -project "LogicFlow.xcodeproj" -scheme "LogicFlow" -destination "platform=macOS" build
xcodebuild -project "LogicFlow.xcodeproj" -scheme "LogicFlow" -configuration Release -destination "platform=macOS" build
swift test
```

## Mock Scenarios In App

Use the sidebar scenario picker to simulate:

- no device attached
- ready analyzer
- firmware preparation required
- firmware upload failure
- re-enumeration timeout
- disconnect during capture

## Files For Review

- `TEST_REPORT.md`
- `QA_CHECKLIST.md`
- `KNOWN_LIMITATIONS.md`
