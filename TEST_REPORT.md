# Test Report

Date: 2026-04-01

## Commands Run

```bash
xcodebuild -project "LogicFlow.xcodeproj" -scheme "LogicFlow" -destination "platform=macOS" build
xcodebuild -project "LogicFlow.xcodeproj" -scheme "LogicFlow" -configuration Release -destination "platform=macOS" build
swift test
```

## Results

- Debug app build: PASS
- Release app build: PASS
- Automated unit/integration tests: PASS (`17` tests)

## Automated Coverage Included

- demo capture generation
- session save/load
- recent-session tracking
- RAW export
- CSV export
- export failure on invalid destination
- mock scan with no device
- firmware preparation stream with re-enumeration
- capture stream with trigger and logic chunks
- disconnect during capture with partial-sample preservation
- `AppModel` launch flow to ready state
- `AppModel` demo flow to capture-complete state
- recoverable error handling when helper scan fails
- malformed capture event ordering without UI crash
- channel rename based decoder auto-mapping
- decoder catalog availability
- decoder run appends annotations to session

## Hardware-Blocked Coverage

- real USB enumeration and re-enumeration with CY7C68013A hardware
- actual firmware upload via `libsigrok`
- real acquisition through `libsigrok` session packets
- real helper/XPC process lifecycle and crash recovery
- hardware-timed trigger accuracy verification

## Deferred Coverage

- snapshot tests for rendered waveform UI
- golden-image rendering tests
- real bundled XPC helper integration tests
- real `libsigrokdecode` bridge execution against bundled decoders
