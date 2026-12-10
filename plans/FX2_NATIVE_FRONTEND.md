# Native macOS Frontend for FX2LAFW Logic Analyzer

## Status

Largely implemented as of 2026-12-10; hardware validation outstanding. The app shell, state machine, XPC helper with a dynamic libsigrok bridge, waveform workspace, capture with edge trigger, sessions, CSV/RAW export and the UX fixes of `plans/done/UX_REVIEW_MAIN_FLOW.md` are in place (`docs/SPEC.md`). Protocol decoding through `libsigrokdecode` is done (`plans/done/REAL_PROTOCOL_DECODING.md`). Open: validation of detection, firmware upload, trigger and capture accuracy on a real board, a signed release (`docs/RELEASE.md`). Deviations: the minimum macOS is 26.4, not 14; the session format is JSON (ADR 0006). The decisions in §5 are recorded as ADRs 0002–0004. The original blueprint follows unchanged below; it predates the plan format and keeps its own section numbering.

## Implementation Blueprint for Developer Handoff

Version: 1.0  
Target platform: macOS 14+  
Primary audience: Senior macOS engineer shipping a production-quality SwiftUI app  
Primary hardware target: WeAct Logic Analyzer V1 using Cypress/Infineon CY7C68013A (EZ-USB FX2LP) with fx2lafw-compatible workflow

---

## 1. Project summary

Build a **native macOS application** with **SwiftUI** whose only purpose is to deliver a dramatically better user experience than PulseView for a single supported device class: **FX2-based logic analyzers running, or loadable with, fx2lafw**.

The app must use the **sigrok stack as the acquisition and decode engine**, but it must not inherit PulseView’s interaction model, information architecture, or visual complexity. This is a focused single-device product, not a generic sigrok frontend.

The app must feel like a well-designed macOS tool:
- immediate device recognition
- frictionless firmware handling
- clear session state
- fluid waveform navigation
- excellent empty/error states
- fast access to capture controls
- low cognitive load

The target hardware is credible for this flow because the uploaded schematic shows a **CY7C68013A** as the main USB controller and a **CAT24C256 I2C EEPROM**, which means the board can plausibly boot firmware from EEPROM or require runtime firmware upload from the host. The board is labeled **WeAct-LogicAnalyzerV1** in the schematic. fileciteturn0file0L1-L5

---

## 2. Product objective

### Core objective
Deliver the best possible UX for:
1. connecting an FX2 logic analyzer,
2. ensuring it is ready to capture,
3. acquiring logic samples,
4. inspecting and measuring them,
5. optionally decoding common buses,
6. exporting results.

### Product thesis
Use **libsigrok** as the hardware and session engine, because sigrok explicitly supports reusable shared libraries that frontends can build on, and PulseView itself is only one frontend on top of libsigrok and libsigrokdecode. citeturn685301view2turn685301view4turn868534search6

### Success definition
The finished product should make a user say:
- “I plugged in the analyzer and it just worked.”
- “I always know whether I am ready to capture.”
- “Navigating the waveform feels instant.”
- “The app tells me what is happening instead of making me infer it.”
- “I do not need to understand sigrok internals to use it.”

---

## 3. Non-goals

Do **not** spend time on:
- support for additional device families
- Windows or Linux UI targets
- a generic plugin system for arbitrary hardware
- re-implementing libsigrok’s device drivers
- shipping a complete PulseView clone
- advanced protocol decoder authoring tools in v1
- EEPROM reflash tooling in v1
- marketplace/App Store distribution constraints unless explicitly requested later

This project supports **one device family** only: FX2LAFW-compatible logic analyzers.

---

## 4. Hard technical facts the implementation must assume

1. **libsigrok** is a C shared library that provides hardware access and I/O format support. citeturn685301view2turn597870search7
2. **PulseView** is a graphical frontend for **libsigrok** and **libsigrokdecode**, not the hardware layer itself. citeturn685301view4turn868534search5
3. **libsigrokdecode** provides streaming protocol decoding. citeturn685301view6
4. Some devices supported by libsigrok require **firmware upload before use**, and sigrok documents platform-specific firmware search paths for macOS and other Unix-like systems. citeturn685301view5
5. The FX2LAFW protocol in libsigrok defines `CMD_GET_FW_VERSION`, `CMD_START`, and `CMD_GET_REVID_VERSION`, expects **major firmware version 1**, sets `MAX_RENUM_DELAY_MS` to **3000 ms**, and exposes sample-rate limits of **24 MHz in 8-bit mode** and **12 MHz in 16-bit mode**. citeturn928212view0turn928212view3turn928212view4
6. libsigrok data arrives to frontends as datafeed packets such as `SR_DF_HEADER`, `SR_DF_END`, `SR_DF_TRIGGER`, and `SR_DF_LOGIC`; `SR_DF_LOGIC` carries `length`, `unitsize`, and a data pointer. citeturn928212view5turn928212view6turn928212view7
7. On Apple platforms, **XPC services** are a first-party pattern for bundling helper processes with an app; the service is launched as a process on demand and is tied to the client lifecycle. citeturn597870search1turn597870search9
8. SwiftUI `Canvas` may improve performance for complex drawing, but Apple explicitly says it does **not** provide per-element interactivity or accessibility, so it is a poor fit as the sole interaction model for a waveform editor-like surface. citeturn597870search0

---

## 5. Recommended architecture

### Decision
Use a **two-process architecture**:
- **Main App**: SwiftUI macOS app for all product UX
- **Acquisition Helper**: bundled XPC service wrapping libsigrok/libsigrokdecode

### Why
This is the cleanest balance of UX quality, technical isolation, and implementation speed:
- SwiftUI remains focused on state, interaction, layout, keyboard control, and polish
- libsigrok, GLib/main-loop concerns, hotplug, firmware upload, and capture streaming are kept out of the UI process
- crashes or hangs in the acquisition layer are less likely to take down the full app
- testing is much easier because the UI can run entirely against a mock helper

### Do not do this
Do not bind SwiftUI views directly to libsigrok callbacks in-process.

### Process boundary
The helper owns:
- libsigrok context lifecycle
- device scanning
- device open/close
- firmware search/upload handling
- capture session start/stop
- streaming raw logic chunks
- optional protocol decode requests
- export logic to on-disk formats if easier in C layer

The app owns:
- all windowing/navigation
- all user-facing state modeling
- settings/presets/session docs
- waveform rendering
- timeline interactions
- inspector panels
- measurements
- user messaging and recovery flows

---

## 6. Tech stack

### App target
- Swift 6 (or project’s current stable Swift toolchain if Swift 6 adoption is blocked)
- SwiftUI for app shell and product UI
- AppKit bridge for the waveform/timeline surface
- Structured concurrency (`async/await`) for service calls and app state updates
- Observation or ObservableObject depending on target SDK constraints

### Helper target
- XPC service bundled inside the app
- C or Objective-C++ wrapper around libsigrok and libsigrokdecode
- Thin Swift interface at the XPC boundary only if it reduces complexity; otherwise keep helper mostly C/ObjC++

### Rendering
- Start with a custom **NSView-backed waveform renderer** embedded into SwiftUI
- Use layer-backed drawing and tile/LOD strategies
- Do **not** make the initial renderer SwiftUI-Canvas-only because the timeline requires hit-testing, hover, contextual menus, cursor manipulation, range selection, and precise scroll/zoom interaction, which Canvas does not naturally model. citeturn597870search0
- If profiling later proves necessary, make the renderer replaceable with Metal, but do not block v1 on Metal

### Dependency policy
Bundle exact known-good versions of:
- libusb dependencies required by libsigrok
- libsigrok
- libsigrokdecode if decoder support is in scope for the release
- fx2lafw firmware assets required for runtime upload

Pin all versions and document them in the repository.

---

## 7. UX principles

These are not optional polish. They are core product requirements.

### 7.1 One primary job per screen
Every major screen must make the next action obvious:
- no dead-start screen
- no generic device matrices
- no unexplained settings dump

### 7.2 Never expose sigrok internals unless needed for debugging
Users should not need to think about:
- drivers
n- backend selection
- firmware path resolution
- transport state
- libsigrok session concepts

Translate engine state into product language.

### 7.3 The app must always answer these questions
At all times, the user should know:
- Is the device detected?
- Is it usable right now?
- Is firmware being loaded?
- Is capture armed, running, or finished?
- Where did the trigger occur?
- What can I do next?

### 7.4 Zero blame UX
Error copy must never read like “open failed”, “USB error -7”, or “driver unavailable” without a friendly explanation.

Bad:
- “Failed to open device.”

Good:
- “The analyzer was found, but it is not ready yet. The app will try to load the runtime firmware and reconnect automatically.”

### 7.5 Progressive disclosure
The first-run user should see very little complexity.
The advanced user should still be able to reach:
- sample rate
- duration/sample count
- channel labels
- trigger source/edge
- decoder config
- export options

### 7.6 Latency is UX
- device detection must feel immediate
- capture start/stop feedback must be instant
- zooming and panning must feel continuous
- waveform navigation must not lock up the whole UI

---

## 8. Required user journeys

### Journey A: First launch, no device attached
User opens app.
Expected experience:
- tasteful empty state
- illustration or simple diagram is acceptable
- concise “Connect your analyzer to begin” copy
- secondary affordance for opening a sample session/demo file

### Journey B: Device attached, firmware already running
Expected experience:
- app detects supported device automatically
- status becomes Ready
- controls unlock
- no firmware UI shown

### Journey C: Device attached, generic FX2 state, firmware required
Expected experience:
- app detects likely FX2 target
- app automatically uploads firmware if available
- app shows transitional state: “Preparing analyzer”
- app waits for re-enumeration
- app reconnects automatically
- final state becomes Ready

This flow is realistic because sigrok documents firmware upload needs for some devices, and the FX2LAFW protocol in libsigrok explicitly allows for a re-enumeration delay window. citeturn685301view5turn928212view4

### Journey D: Capture logic data
Expected experience:
- user sets sample rate, duration or sample count, and trigger
- taps a single obvious capture action
- app clearly moves through Armed / Capturing / Processing / Complete
- waveform opens in inspection mode automatically

### Journey E: Capture fails mid-flow
Expected experience:
- visible state transition
- already captured data preserved if possible
- actionable next step shown
- retry affordance present

### Journey F: Inspect waveform
Expected experience:
- fast zoom/pan
- stable scroll position
- channel labels left-locked
- cursor and delta measurement easy
- trigger marker obvious
- no modal dialog required for common analysis

### Journey G: Decode common bus
Expected experience:
- select channels
- select decoder type
- view decoded overlays on timeline
- inspect values in a side panel / event list

---

## 9. Information architecture

Use a three-region desktop layout.

### Left sidebar: Device + Sessions
Sections:
- Connected Analyzer
- Recent Sessions
- Saved Presets
- Sample Data / Demo Session

### Center: Timeline workspace
Primary surface:
- digital channels
- waveform lanes
- time ruler
- trigger marker
- range selection
- cursors
- decoder overlays

### Right inspector
Tabs or segmented control:
- Capture
- Trigger
- Decode
- Export
- Session Info

### Top toolbar
Must include only the highest-value actions:
- Connect / Reconnect (if needed)
- Capture
- Stop
- Zoom to Fit
- Add Cursor
- Export

Do not clutter the toolbar with every advanced setting.

---

## 10. App state model

Implement a single authoritative app state machine.

### Top-level states
- `launching`
- `idleNoDevice`
- `detectingDevice`
- `deviceFoundCheckingMode`
- `uploadingFirmware`
- `waitingForReenumeration`
- `ready`
- `armingCapture`
- `capturing`
- `stoppingCapture`
- `processingCapture`
- `captureComplete`
- `errorRecoverable`
- `errorFatal`

### Rules
- UI copy, enabled controls, and empty states must derive from this state machine
- no view may invent its own incompatible idea of session state
- every asynchronous transition must be cancel-safe
- every transition must be logged for diagnostics in development builds

### Re-enumeration behavior
Because the FX2LAFW path can require a device restart after firmware upload, the app must treat disconnect/reconnect during firmware preparation as an expected state transition, not as a hard failure. The libsigrok FX2LAFW protocol defines `MAX_RENUM_DELAY_MS` as 3000 ms, so the reconnect UX should reflect a short expected waiting phase before escalating to recovery messaging. citeturn928212view4

---

## 11. Capture configuration requirements

### Supported in v1
- digital logic capture
- 8 channels minimum
- 16-channel path only if confirmed by the device profile and engine behavior
- selectable sample rate within supported limits
- capture by duration or sample count
- simple trigger support

### Present sample-rate choices as productized presets
Avoid dumping raw arbitrary numeric entry first.
Start with curated presets such as:
- 1 MHz
- 2 MHz
- 4 MHz
- 8 MHz
- 12 MHz
- 16 MHz
- 24 MHz

Only expose expert custom entry in an advanced popover.

### Constraints to enforce in UI
The FX2LAFW protocol defines max rates of **24 MHz (8-bit)** and **12 MHz (16-bit)**. The UI must prevent invalid combinations before they reach the engine. citeturn928212view0turn928212view3

### Trigger support
Start with:
- immediate / no trigger
- single-channel rising edge
- single-channel falling edge

Expose more advanced trigger stages only if the end-to-end UX remains understandable.

---

## 12. Device abstraction

Even though only one device family is supported, still create a small device-profile layer.

### Required profile fields
- display name
- USB identification match rules
- expected channel count
- supported sample rates
- whether runtime firmware may be needed
- firmware asset filename(s)
- preferred channel labels
- whether 16-bit mode is actually exposed and validated

### Concrete starting profile
`WeAct Logic Analyzer V1`
- hardware basis: CY7C68013A FX2LP + CAT24C256 EEPROM from schematic fileciteturn0file0L1-L5
- operational path: fx2lafw via libsigrok
- status: only supported hardware family in v1

This profile layer exists to keep “single supported device” simple without hardcoding assumptions all over the codebase.

---

## 13. Helper/XPC contract

Define a small, explicit API. Avoid leaking libsigrok types over XPC.

### Commands the helper must expose
- `getAppDiagnostics()`
- `scanDevices()`
- `connect(deviceID)`
- `prepareDevice(deviceID)`
- `disconnect(deviceID)`
- `startCapture(config)`
- `stopCapture(sessionID)`
- `cancelCapture(sessionID)`
- `subscribeToCaptureStream(sessionID)`
- `listAvailableDecoders()`
- `runDecoder(sessionID, decoderConfig)`
- `exportCapture(sessionID, exportConfig)`
- `loadDemoCapture(fileURL)`

### Event stream the helper must emit
- `deviceAppeared`
- `deviceDisappeared`
- `devicePreparing`
- `firmwareUploadProgress` (coarse is fine)
- `waitingForReenumeration`
- `deviceReady`
- `captureStarted`
- `captureProgress`
- `logicChunkReceived`
- `triggerObserved`
- `captureEnded`
- `captureFailed`
- `decoderOutputAvailable`

### Payload design
The payloads must be frontend-friendly and typed around product concepts, not sigrok structs.

Example:
- `DeviceSummary`
- `CaptureConfiguration`
- `CaptureSessionSummary`
- `LogicChunk`
- `DecoderAnnotation`
- `ExportResult`
- `UserPresentableError`

---

## 14. Mapping libsigrok into product concepts

### Device lifecycle
The helper should use libsigrok for:
- context init/shutdown
- scanning devices
- opening the supported device
- applying config
- uploading firmware when needed
- starting sessions
- receiving session datafeed callbacks

### Capture data model
Map sigrok packets into a frontend-neutral stream:
- `SR_DF_HEADER` -> capture metadata begins
- `SR_DF_TRIGGER` -> trigger marker event
- `SR_DF_LOGIC` -> raw logic chunk
- `SR_DF_END` -> capture finished

This is a direct and stable way to convert libsigrok session output into timeline-friendly data. citeturn928212view5turn928212view6turn928212view7

### Logic chunk format to expose to UI
Frontend-visible chunk should include:
- sample index start
- sample count
- unitsize
- channel count
- raw bytes
- timing basis / sample rate
- optional trigger-relative offset if known

Do not force the SwiftUI layer to understand libsigrok memory ownership.

---

## 15. Waveform renderer requirements

This is a first-class product component. Treat it like an editor surface, not an afterthought.

### Must-have interactions
- scroll wheel pan and zoom
- pinch zoom if available
- click channel to select
- hover crosshair
- add/remove/move cursors
- range selection drag
- double-click to zoom to region or fit
- keyboard shortcuts for zoom, cursor stepping, next transition
- contextual menus for channel actions

### Must-have visual behaviors
- crisp transitions at all zoom levels
- stable labels while scrolling
- ruler always visible
- selected channel obvious
- cursor labels readable without covering too much waveform
- trigger marker visually distinct
- decoder overlays legible and collapsible

### Rendering strategy
Implement multi-resolution rendering:
- raw transition rendering when zoomed in
- min/max or edge-density summaries when zoomed out
- tile-based cache for large captures
- background raster generation if necessary

### Performance bar
A developer should consider the renderer unacceptable if:
- panning stutters visibly on moderate captures
- zoom causes whole-view relayout pauses
- large sessions freeze the UI process
- cursor movement lags behind input

---

## 16. Session model and persistence

### Session document contents
Persist:
- capture metadata
- sample rate
- channel labels and enabled state
- trigger configuration
- raw or compressed logic payload reference
- cursor positions
- measurements
- decoder configurations
- decoder annotations if cached

### Session behaviors
- reopening a session restores analysis context
- unsaved changes are tracked
- recent sessions appear in sidebar
- export does not mutate original session state

### File format
Pick a simple documented package format.
Options:
- app-specific document package
- or import/export sigrok-compatible files where easy

Do not block v1 on universal interchange perfection.

---

## 17. Decoder support

### v1 recommendation
Ship decoders only if they do not materially compromise capture UX.

### Decoder scope
Start with:
- I2C
- SPI
- UART

These should be overlays, not separate modal workflows.

### UX requirements for decoders
- decoder setup anchored to selected channels
- obvious mapping UI for CLK/MOSI/MISO/SDA/SCL/RX/TX
- annotations appear directly above/below waveform
- clicking annotation reveals detail in inspector
- event list supports search and jump-to-time

### Technical note
libsigrokdecode provides streaming protocol decode functionality and is the natural place to source decoder behavior if included in the release. citeturn685301view6

---

## 18. Error-handling requirements

The app must have carefully designed user-facing recovery for at least these cases:
- no analyzer connected
- unsupported USB state
- firmware asset missing
- firmware upload failed
- device did not re-enumerate in time
- capture start rejected by engine
- device disconnected during capture
- decoder configuration invalid
- export failed

For each case define:
- user-visible title
- explanatory body
- primary action
- optional secondary action
- diagnostics payload for logs

### Example
Title: `Analyzer needs preparation`
Body: `The analyzer was found, but it is not ready for capture yet. The app can load the required runtime firmware and reconnect automatically.`
Primary action: `Prepare Analyzer`
Secondary action: `Show Details`

---

## 19. Accessibility and ergonomics

This app is for long technical sessions. Accessibility is part of UX quality.

Required:
- full keyboard navigation for primary workflows
- VoiceOver labels for controls and inspector UI
- high-contrast waveform mode
- configurable channel colors or themes
- large hit targets for cursors/markers
- user-configurable monospace display for decode values if needed
- reduced motion friendliness for animated state changes

Because SwiftUI Canvas does not provide per-element accessibility, do not rely on it as the only abstraction for interactive timeline elements. citeturn597870search0

---

## 20. Logging and diagnostics

### Required developer diagnostics panel
Include an optional diagnostics panel in debug/dev builds showing:
- device detection timeline
- helper connectivity
- libsigrok version/build info
- firmware path resolution
- re-enumeration attempts and timing
- capture config sent to engine
- packet counts by type
- dropped frame/chunk indicators

### Production behavior
Production logs should be concise and privacy-safe.

---

## 21. Deliverables expected from the developer

The developer must deliver all of the following:

1. A buildable Xcode project
2. A bundled XPC helper wrapping libsigrok
3. A native SwiftUI macOS app shell
4. A functioning waveform/timeline component
5. Device detection + preparation flow
6. Capture flow for FX2LAFW-compatible analyzer
7. Export capability
8. Optional decoder support if included in scope
9. Automated test suite
10. A short architecture README
11. A manual QA checklist with pass/fail status
12. A known-limitations document

---

## 22. Testing requirements

This section is mandatory.

The developer must **not** return with “done”, “working”, “ready for review”, or equivalent language until everything that can be tested **without a physical device** has been tested thoroughly and documented.

### This instruction is explicit and non-negotiable
Before presenting results, the developer must complete and record all tests possible without hardware, including mocks, simulator backends, sample captures, IPC tests, export tests, decode tests, rendering tests, and failure-state tests.

### Minimum non-hardware test matrix

#### Build and packaging
- clean build from clone on a new machine
- release build succeeds
- helper bundles correctly
- firmware assets are embedded and found correctly

#### XPC and process boundary
- helper launches from app
- app reconnects if helper crashes
- malformed helper message is handled safely
- helper unavailable state shows good UX

#### Device-state simulation
Use a mock backend that can simulate:
- no device
- supported device already ready
- generic FX2 needing firmware
- firmware upload success
- firmware upload failure
- re-enumeration timeout
- disconnect during capture
- reconnect after disconnect

#### Capture pipeline tests
Using canned/mock sigrok-like packet streams:
- header -> logic -> end sequence
- trigger packet inserted at valid point
- large logic stream handling
- cancellation mid-stream
- out-of-order or malformed packets handled gracefully

#### Rendering tests
Using prerecorded or synthetic captures:
- zoom in to single transition
- zoom out to large capture
- cursor placement and movement
- delta measurement correctness
- channel enable/disable redraw
- scrolling at large sample counts
- trigger marker visibility

#### Persistence and export
- save session
- reopen session
- export RAW
- export CSV
- failure on unwritable destination
- export preserves original session state

#### Decoder tests, if decoders ship in the milestone
- I2C decode on canned sample
- SPI decode on canned sample
- UART decode on canned sample
- invalid channel mapping error state
- decoder overlay rendering and event list sync

#### UX/state tests
- every top-level state has designed copy
- every top-level state has a primary next action or an intentionally disabled one with explanation
- empty states contain no dead ends
- keyboard shortcuts work
- first-run flow works without reading docs

#### Regression tooling
Require:
- unit tests
- integration tests for helper boundary
- snapshot tests for key screens
- golden sample tests for waveform rendering if practical
- performance benchmarks for large canned captures

### Required artifacts for review
Before presenting progress as complete, the developer must provide:
- test report with pass/fail per case
- list of intentionally deferred failures/limitations
- screenshots or screen recordings of key flows driven by mocks/sample captures
- exact instructions for reproducing the non-hardware test suite

---

## 23. Definition of done

The milestone is not done unless all of the following are true:
- the app builds from a clean checkout
- mock-driven end-to-end flows work without device access
- the helper contract is stable and documented
- the waveform UI is fluid on realistic canned captures
- all major empty/error states are designed and implemented
- automated tests exist and pass
- a manual QA checklist exists and has been run
- the developer has explicitly listed what remains untested only because real hardware is required

### Specifically not acceptable as “done”
- “UI mostly there, device path untested”
- “capture logic implemented but not exercised with mocks”
- “helper seems to work”
- “export probably fine”
- “rendering will be optimized later” if it already feels poor on canned data

---

## 24. Suggested implementation phases

### Phase 1: Foundation
- create app shell
- add helper process
- define IPC contract
- build mock helper
- implement top-level state machine
- implement first-run empty states

### Phase 2: Capture core
- real helper integration with libsigrok
- scan/connect/prepare/reconnect flow
- capture config model
- packet streaming into session model

### Phase 3: Waveform workspace
- custom timeline renderer
- zoom/pan/cursor mechanics
- trigger marker
- channel list and labels
- measurements

### Phase 4: Persistence and export
- session save/load
- RAW and CSV export
- recents and presets

### Phase 5: Decoder overlays
- libsigrokdecode integration
- I2C/SPI/UART overlays
- event inspector and jump navigation

### Phase 6: Polish
- accessibility pass
- keyboard-first workflows
- visual refinement
- diagnostic panel
- performance tuning

---

## 25. Visual/interaction tone

The UI should feel closer to a modern pro macOS utility than to a cross-platform lab instrument panel.

Keywords for design direction:
- calm
- obvious
- dense but not cluttered
- confident
- technical without intimidation
- fast to scan
- no wasted chrome

Avoid:
- giant preference sheets for core actions
- unlabeled icon overload
- nested modals for common tasks
- exposing raw backend names in user-facing UI

---

## 26. Practical engineering notes

- Use sample/demo captures early so the UI can be built before hardware is present.
- Keep the helper protocol versioned from day one.
- Separate product-facing errors from engine/logging errors.
- Channel labels should be editable and persist with sessions.
- Make waveform interactions deterministic and testable; avoid hidden gesture ambiguity.
- Ensure the app remains useful with no hardware attached by supporting demo sessions and saved captures.

---

## 27. Final instruction to the developer

Build this as a **native, opinionated, UX-first macOS frontend** for a single FX2LAFW analyzer family.

Use **libsigrok** as the engine, but do not mirror PulseView’s UI or interaction patterns. PulseView is only evidence that the engine works; it is not the product benchmark. citeturn685301view4turn685301view2

Do not come back with a result until everything that is testable without a physical device has been fully exercised, documented, and checked off. If some area remains untested because it truly requires the analyzer hardware, isolate that surface explicitly and report it as hardware-blocked rather than implicitly assuming it works.

The bar for success is not “it can talk to the device eventually.” The bar is “it feels excellent every step of the way, including when the device is absent, not ready, reconnecting, or failing.”
