<img src="plans/done/app-icon/app-icon.png" alt="LogicFlow app icon: a loupe over a serial signal, decoding it into the bytes DE AD" width="128" align="right">

# LogicFlow – Native sigrok Alternative for macOS

**LogicFlow is a native macOS alternative to sigrok's PulseView for affordable USB logic analyzers.** It uses the same proven [libsigrok](https://sigrok.org/wiki/Libsigrok) driver under the hood, but wraps it in a real Mac app instead of a cross-platform Qt interface. No Homebrew builds of PulseView, no XQuartz, no sigrok-cli command lines.

Plug in a 24 MHz, 8-channel fx2lafw-compatible analyzer (Cypress CY7C68013A / FX2 based boards like the WeAct Logic Analyzer, often sold as generic "USB logic analyzer" clones). LogicFlow lets you capture digital signals, inspect them in a smooth waveform view, measure timing and frequency, and decode I2C, SPI and UART.

![LogicFlow, a native sigrok and PulseView alternative, capturing an 8-channel logic signal on macOS](plans/done/ux-review-2026-12-10/after-02-capture-complete.jpg)

> **Status: early development.** Capture, the waveform viewer, measurements, sessions and export work today. Protocol decoding currently shows demo output while the real `libsigrokdecode` engine is being wired in. The edge trigger has not yet been verified on real hardware. See [Known limitations](docs/SPEC.md#known-limitations).

## What LogicFlow does

A logic analyzer records the digital signals on a circuit's pins (high or low) many millions of times per second. With LogicFlow you see what your microcontroller, sensor or bus is *actually* doing. Use it to debug firmware, check a protocol or find a timing bug.

- **One-click capture.** Pick a sample rate (1–24 MHz) and a duration in milliseconds, then press Capture (⌘K). LogicFlow shows in advance how many samples and how much memory a capture will use, and caps it before it can run your Mac out of memory.
- **Trigger on an edge.** Start recording immediately or on a rising or falling edge of any channel, with a short pre-trigger window so you see what happened just before.
- **Accurate waveform view.** Zoom from the whole capture down to single samples. Even fully zoomed out, every glitch and short pulse stays visible; LogicFlow never hides or invents edges through sampling artifacts.
- **Measure without mental math.** See frequency and duty cycle of the selected channel, Δt and 1/Δt between cursors and over a selection. Cursors snap to signal edges (hold ⌥ to place them freely).
- **Decode I2C, SPI and UART.** Choose a protocol, map its signals (SCL, SDA, MOSI, TX …) to channels, and read the decoded bytes in their own lane under the waveform. Click an event to jump to it.
- **Never lose a capture.** Recent captures stay available (⌘[ / ⌘]), unsaved ones are marked, and LogicFlow asks before you quit with unsaved work.
- **Save and export.** Save sessions as `.logicflowsession` files and reopen them later, or export raw samples as **CSV** or **RAW binary** for Python, MATLAB, Excel or your own scripts.
- **Built for the Mac.** Native menus and keyboard shortcuts, an inspector sidebar, undo for cursors, channel names and decodes, a right-click context menu, VoiceOver support, Increase Contrast, light and dark mode.
- **Clear errors.** If the analyzer is unplugged or needs its firmware, LogicFlow tells you what to do and offers a one-click fix (Reconnect ⌘R) instead of a cryptic error code.

## Why a sigrok alternative for macOS?

[sigrok](https://sigrok.org) is the best open-source stack for cheap logic analyzers, but on a Mac its frontends are hard to use. PulseView often has to be built from source or installed through Homebrew, it does not feel like a Mac app, and sigrok-cli needs the terminal. LogicFlow keeps sigrok's hardware support and replaces the frontend:

| | sigrok PulseView / sigrok-cli on macOS | LogicFlow |
|---|---|---|
| Hardware driver | libsigrok | libsigrok (same driver, same fx2lafw firmware) |
| Interface | Qt cross-platform UI / command line | Native SwiftUI and AppKit |
| Installation | Build from source, Homebrew or unofficial bundles | One Mac app with libsigrok bundled inside |
| Apple Silicon | Depends on the build | Native |
| Device scope | Hundreds of devices, generic settings | One device family, tuned defaults |
| Crash isolation | Driver runs inside the app | Driver runs in a separate XPC helper |
| Mac conventions | Partial | Menus, shortcuts, undo, VoiceOver, dark mode |

If you need one of the hundreds of other devices sigrok supports, PulseView is still the right tool. If you own an FX2-based analyzer and work on a Mac, LogicFlow is built for you.

## Supported hardware

LogicFlow is optimized for **one device family** instead of a generic instrument matrix:

| | |
|---|---|
| Chip | Cypress / Infineon **CY7C68013A (EZ-USB FX2LP)** |
| Firmware | **fx2lafw** (open source, loaded automatically on connect) |
| Channels | 8 digital channels |
| Sample rates | 1, 2, 4, 8, 12, 16 and 24 MHz |
| Typical boards | WeAct Logic Analyzer V1 and other 24 MHz / 8 ch "USB logic analyzer" boards |

Device access is handled by [libsigrok](https://sigrok.org/wiki/Libsigrok), the open-source library behind sigrok and PulseView. It runs in a separate background helper, so a USB problem can never freeze or crash the app.

## Requirements

- macOS 26.4 or later
- Apple Silicon Mac (Intel is not tested)
- An fx2lafw-compatible USB logic analyzer, or no hardware at all to try the **demo mode**

## Getting started

There is no prebuilt download yet; build LogicFlow from source:

1. Install Xcode and the sigrok libraries, which are bundled into the app at build time:

   ```bash
   brew install libsigrok libsigrokdecode
   ```

2. Clone the repository and open the project:

   ```bash
   git clone https://github.com/maxnowack/logicflow.git
   ```

   ```bash
   open logicflow/LogicFlow.xcodeproj
   ```

3. Run the **LogicFlow** scheme to use a real analyzer, or **LogicFlow Demo** to explore the app with simulated signals and device states (no hardware needed).

4. Connect your analyzer, wait for **Ready to capture**, set rate and duration, and press **Capture** (⌘K).

## Keyboard shortcuts

| Action | Shortcut |
|---|---|
| Start capture | ⌘K |
| Stop capture | ⌘. |
| Reconnect analyzer | ⌘R |
| Previous / next capture | ⌘[ / ⌘] |
| Decode protocol | ⇧⌘D |
| Add cursor | ⌥⌘C |
| Zoom to fit / to selection | ⌘0 / ⇧⌘0 |
| Show or hide inspector | ⌥⌘I |
| Open / Save / Save As | ⌘O / ⌘S / ⇧⌘S |
| Export CSV or RAW | ⇧⌘E |

## FAQ

**Is LogicFlow a sigrok alternative for macOS?**
Yes. LogicFlow replaces sigrok's frontends (PulseView and sigrok-cli) with a native Mac app, while still using libsigrok to talk to the hardware. You keep sigrok's reliable fx2lafw support and get a real macOS interface.

**Is LogicFlow a PulseView alternative for Mac?**
Yes, for FX2-based analyzers. It covers the everyday PulseView workflow (capture, trigger, inspect, measure, decode, export) with a focus on speed and Mac conventions. For other sigrok devices, keep using PulseView.

**Do I have to install sigrok or PulseView first?**
No. The libsigrok libraries are bundled into the app when it is built. You don't need PulseView or sigrok-cli.

**Does LogicFlow run on Apple Silicon?**
Yes, it is a native Apple Silicon app.

**Does it work with Saleae Logic analyzers?**
LogicFlow does not support original Saleae hardware. It works with the many low-cost CY7C68013A boards that run the open-source fx2lafw firmware.

**Which protocols can it decode?**
I2C, SPI and UART. Decoding is currently demo output; the real libsigrokdecode engine is in progress.

**Can I analyze captures in other tools?**
Yes. Export to CSV (sample index, time and the channel bits per row) or RAW binary samples.

**Is LogicFlow free and open source?**
Yes. LogicFlow is GPL-3.0-or-later. Because it bundles the GPL-licensed sigrok libraries, it will be distributed as a signed and notarized download rather than through the Mac App Store.

**Do I need an analyzer to try it?**
No. The *LogicFlow Demo* scheme simulates a connected analyzer, firmware upload, disconnects and captures.

## For developers

LogicFlow is a SwiftUI app with an AppKit waveform renderer. Device access runs out of process in an XPC helper that loads libsigrok at runtime.

### Repository layout

| Path | What it is |
| --- | --- |
| `LogicFlow/` | The app: models, services, `AppModel`, SwiftUI views and the AppKit waveform surface |
| `LogicFlowAcquisitionHelper/` | The XPC helper and its libsigrok bridge (`Bridge/SigrokBridge.mm`) |
| `LogicFlowCoreTests/`, `Package.swift` | The `LogicFlowCore` package and its tests (`swift test`) |
| `e2e/` | End-to-end test plans and their coverage index |
| `docs/` | Living documents: [specification](docs/SPEC.md), [architecture](docs/ARCHITECTURE.md), [design](docs/DESIGN.md), [release](docs/RELEASE.md), and the working rules they follow |
| `docs/adr/` | [Architecture decisions](docs/adr/README.md) |
| `plans/` | [Open and done plans](plans/README.md) |
| `AGENTS.md` | Working rules for people and coding agents |

### Build and test without hardware

```bash
xcodebuild -project LogicFlow.xcodeproj -scheme "LogicFlow Demo" -destination "platform=macOS" build
```

```bash
swift test
```

## License

LogicFlow is free software under the [GNU General Public License v3.0 or later](LICENSE). It builds on [libsigrok](https://sigrok.org/wiki/Libsigrok) and [libsigrokdecode](https://sigrok.org/wiki/Libsigrokdecode), which are GPL-licensed as well.

## Contributing

Bug reports, hardware test results and pull requests are welcome on [GitHub](https://github.com/maxnowack/logicflow/issues). Reports from people with real FX2 analyzers are especially useful while hardware support is being validated.
