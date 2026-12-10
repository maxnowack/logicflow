<div align="center">

<img src="plans/done/app-icon/app-icon.png" alt="LogicFlow app icon: a loupe over a serial signal, decoding it into the bytes DE AD" width="160">

# LogicFlow

### The native sigrok alternative for macOS

Capture, inspect, measure and decode digital signals from low-cost FX2 / fx2lafw USB logic analyzers in a real Mac app.

**[Download LogicFlow for macOS](https://github.com/maxnowack/logicflow/releases/latest)** · macOS 26.4+ · Apple Silicon

[![License: GPL v3+](https://img.shields.io/badge/license-GPL--3.0--or--later-blue)](LICENSE) ![macOS 26.4+](https://img.shields.io/badge/macOS-26.4%2B-black?logo=apple) ![Apple Silicon](https://img.shields.io/badge/Apple%20Silicon-native-black) ![Swift](https://img.shields.io/badge/Swift-SwiftUI%20%2B%20AppKit-F05138?logo=swift&logoColor=white) ![Status: early development](https://img.shields.io/badge/status-early%20development-orange)

[Install](#install) · [Features](#what-logicflow-does) · [Why not PulseView?](#why-a-sigrok-alternative-for-macos) · [Hardware](#supported-hardware) · [FAQ](#faq) · [Contributing](#contributing)

<br>

<img src="plans/done/ux-review-2026-12-10/after-02-capture-complete.jpg" alt="LogicFlow, a native sigrok and PulseView alternative, capturing an 8-channel logic signal on macOS" width="900">

</div>

<br>

## Install

1. **Download** `LogicFlow-<version>.dmg` from the [latest release](https://github.com/maxnowack/logicflow/releases/latest), open it and drag LogicFlow to Applications.
2. **Connect** your analyzer and wait for **Ready to capture**.
3. **Capture:** set rate and duration, then press **Capture** (⌘K).

Nothing else to install: the app is signed and notarized, and libsigrok, the protocol decoders and the analyzer firmware are inside. It updates itself (LogicFlow ▸ Check for Updates…).

<details>
<summary>Install with Homebrew instead</summary>

Homebrew asks you once to trust a tap outside its own repositories:

```bash
brew trust maxnowack/tap
```

```bash
brew install --cask maxnowack/tap/logicflow
```

</details>

Requires macOS 26.4 or later on an Apple Silicon Mac (Intel is not tested) and an fx2lafw-compatible USB logic analyzer ([supported hardware](#supported-hardware)). To build it yourself, or to try it without hardware, see [For developers](#for-developers).

## About LogicFlow

**LogicFlow is a native macOS alternative to sigrok's PulseView for affordable USB logic analyzers.** It uses the same proven [libsigrok](https://sigrok.org/wiki/Libsigrok) driver under the hood, but wraps it in a real Mac app instead of a cross-platform Qt interface: no Homebrew builds of PulseView, no XQuartz, no sigrok-cli command lines.

Plug in a 24 MHz, 8-channel fx2lafw-compatible analyzer (Cypress CY7C68013A / FX2 based boards like the WeAct Logic Analyzer, often sold as generic "USB logic analyzer" clones) and debug I2C, SPI and UART buses, firmware timing and glitches.

> [!NOTE]
> **Early development.** Capture, the waveform viewer, measurements, protocol decoding, sessions and export work today; the edge trigger and capture have not yet been verified on real hardware. See [Known limitations](docs/SPEC.md#known-limitations).

## What LogicFlow does

A logic analyzer records the digital signals on a circuit's pins (high or low) many millions of times per second. With LogicFlow you see what your microcontroller, sensor or bus is *actually* doing. Use it to debug firmware, check a protocol or find a timing bug.

| Feature | What it does |
|---|---|
| ⚡️ **One-click capture** | Pick a sample rate (1–24 MHz) and a duration, press Capture (⌘K). LogicFlow shows samples and memory in advance and caps a capture before it can run your Mac out of memory. |
| 🎯 **Edge trigger** | Start immediately or on a rising or falling edge of any channel, with a short pre-trigger window. |
| 🔍 **Accurate waveforms** | Zoom from the whole capture down to single samples. Even fully zoomed out, every glitch stays visible; no edges are hidden or invented by sampling. |
| 📏 **Measurements** | Frequency and duty cycle, Δt and 1/Δt between cursors and over a selection. Cursors snap to edges (⌥ to place freely). |
| 🧩 **Protocol decoding** | Decode about 100 protocols with libsigrokdecode (I2C, SPI, UART, CAN, 1-Wire …) into lanes under the waveform; click an event to jump to it. Stack decoders on others (an I2C EEPROM on I2C). |
| 🪄 **Protocol detection** | After a capture LogicFlow recognizes UART, I2C, SPI and PWM with their baud rate, clock and mode; one click decodes. Bus timing outside the spec is flagged. |
| 📋 **Decoded data** | Transactions in a table with the chip behind each I2C address or SPI flash, a serial terminal, search (⌘F) and CSV export. |
| 🛑 **Stop on data** | Capture until stopped and stop when the decoded data matches — text on a UART, a write to an I2C address or a decoder warning. |
| 🔀 **Compare captures** | Draw a second capture under the current one and step through every span that differs (⌘'). Copy the waveform as an image (⇧⌘C). |
| 💾 **Sessions and export** | Save `.logicflowsession` files, browse recent captures (⌘[ / ⌘]), export **CSV** or **RAW** for Python, MATLAB or Excel. |
| 🍏 **Built for the Mac** | Native menus and shortcuts, inspector sidebar, undo, context menus, VoiceOver, Increase Contrast, light and dark mode. Session thumbnails and previews in Finder, and Shortcuts actions to capture, decode and export. |
| 🩺 **Clear errors** | Unplugged analyzer or missing firmware? LogicFlow says what to do and offers a one-click fix (Reconnect ⌘R). |

## Why a sigrok alternative for macOS?

[sigrok](https://sigrok.org) is the best open-source stack for cheap logic analyzers, but on a Mac its frontends are hard to use. PulseView often has to be built from source or installed through Homebrew, it does not feel like a Mac app, and sigrok-cli needs the terminal. LogicFlow keeps sigrok's hardware support and replaces the frontend:

| | sigrok PulseView / sigrok-cli on macOS | LogicFlow |
|---|---|---|
| Hardware driver | libsigrok | libsigrok (same driver, same fx2lafw firmware) |
| Interface | Qt cross-platform UI / command line | Native SwiftUI and AppKit |
| Installation | Build from source, Homebrew or unofficial bundles | One signed, notarized Mac app with libsigrok, decoders and firmware inside |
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

## Keyboard shortcuts

| Action | Shortcut |
|---|---|
| Start capture | ⌘K |
| Stop capture | ⌘. |
| Reconnect analyzer | ⌘R |
| Previous / next capture | ⌘[ / ⌘] |
| Next / previous difference when comparing | ⌘' / ⇧⌘' |
| Copy waveform as image | ⇧⌘C |
| Decode protocol | ⇧⌘D |
| Add cursor | ⌥⌘C |
| Zoom to fit / to selection | ⌘0 / ⇧⌘0 |
| Show or hide inspector | ⌥⌘I |
| Show or hide decoded data | ⌥⌘D |
| Find in decoded data / next / previous | ⌘F / ⌘G / ⇧⌘G |
| Open / Save / Save As | ⌘O / ⌘S / ⇧⌘S |
| Export CSV or RAW | ⇧⌘E |

## FAQ

<details>
<summary><b>Is LogicFlow a sigrok alternative for macOS?</b></summary>

Yes. LogicFlow replaces sigrok's frontends (PulseView and sigrok-cli) with a native Mac app, while still using libsigrok to talk to the hardware. You keep sigrok's reliable fx2lafw support and get a real macOS interface.

</details>

<details>
<summary><b>Is LogicFlow a PulseView alternative for Mac?</b></summary>

Yes, for FX2-based analyzers. It covers the everyday PulseView workflow (capture, trigger, inspect, measure, decode, export) with a focus on speed and Mac conventions. For other sigrok devices, keep using PulseView.

</details>

<details>
<summary><b>Do I have to install sigrok or PulseView first?</b></summary>

No. The libsigrok libraries are bundled into the app when it is built. You don't need PulseView or sigrok-cli.

</details>

<details>
<summary><b>Does LogicFlow run on Apple Silicon?</b></summary>

Yes, it is a native Apple Silicon app.

</details>

<details>
<summary><b>Does it work with Saleae Logic analyzers?</b></summary>

LogicFlow does not support original Saleae hardware. It works with the many low-cost CY7C68013A boards that run the open-source fx2lafw firmware.

</details>

<details>
<summary><b>Which protocols can it decode?</b></summary>

Every protocol decoder from libsigrokdecode that reads logic signals — about 100, from I2C, SPI and UART to CAN, 1-Wire, JTAG, USB and WS281x. They ship inside the app; nothing extra to install.

</details>

<details>
<summary><b>Can I analyze captures in other tools?</b></summary>

Yes. Export to CSV (sample index, time and the channel bits per row) or RAW binary samples.

</details>

<details>
<summary><b>Is LogicFlow free and open source?</b></summary>

Yes. LogicFlow is GPL-3.0-or-later. Because it bundles the GPL-licensed sigrok libraries, it will be distributed as a signed and notarized download rather than through the Mac App Store.

</details>

<details>
<summary><b>Do I need an analyzer to try it?</b></summary>

No. The *LogicFlow Demo* scheme simulates a connected analyzer, firmware upload, disconnects and captures.

</details>

## For developers

LogicFlow is a SwiftUI app with an AppKit waveform renderer. Device access runs out of process in an XPC helper that loads libsigrok at runtime.

### Repository layout

| Path | What it is |
| --- | --- |
| `LogicFlow/` | The app: models, services, `AppModel`, SwiftUI views and the AppKit waveform surface |
| `LogicFlowAcquisitionHelper/` | The XPC helper and its libsigrok bridge (`Bridge/SigrokBridge.mm`) |
| `LogicFlowQuickLook/`, `LogicFlowThumbnail/`, `LogicFlowPreview/` | Finder preview and thumbnail extensions and their shared session reader |
| `LogicFlowCoreTests/`, `Package.swift` | The `LogicFlowCore` and `LogicFlowPreview` packages and their tests (`swift test`) |
| `e2e/` | End-to-end test plans and their coverage index |
| `docs/` | Living documents: [specification](docs/SPEC.md), [architecture](docs/ARCHITECTURE.md), [design](docs/DESIGN.md), [release](docs/RELEASE.md), and the working rules they follow |
| `docs/adr/` | [Architecture decisions](docs/adr/README.md) |
| `plans/` | [Open and done plans](plans/README.md) |
| `AGENTS.md` | Working rules for people and coding agents |

### Build from source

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
