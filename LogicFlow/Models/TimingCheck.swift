import Foundation

/// Measures a decoded bus against its specification, from the samples: the I2C clock
/// against the mode limits, the UART bit time against the configured baud rate, the SPI
/// clock rate, and glitches shorter than half the shortest bit on every mapped line.
/// Findings become annotations of the decoder in a lane of their own.
nonisolated enum TimingCheck {
    /// Annotation classes of findings; LogicFlow's own, so no sigrok class collides with them.
    static let warningClassID = "lf-timing-warning"
    static let infoClassID = "lf-timing-info"
    static let rowID = "lf-timing"

    struct Finding: Equatable {
        let message: String
        let startSample: Int
        let endSample: Int
        /// False for a plain measurement, such as the SPI clock rate.
        var isWarning = true
    }

    /// UART runs on a deviation up to about 2 % per side; past it, bytes start to break.
    static let baudTolerance = 0.025

    static func annotations(for config: DecoderConfiguration, displayName: String, samples: [UInt16],
                            sampleRateHz: Int, channelLabels: [String]) -> [DecoderAnnotation] {
        findings(for: config, samples: samples, sampleRateHz: sampleRateHz, channelLabels: channelLabels).map {
            DecoderAnnotation(id: UUID(), decoderID: config.decoderID, title: $0.message, detail: "",
                              startSample: $0.startSample, endSample: max($0.endSample, $0.startSample + 1),
                              laneTitle: "\(displayName) Timing", rowID: rowID,
                              classID: $0.isWarning ? warningClassID : infoClassID)
        }
    }

    static func findings(for config: DecoderConfiguration, samples: [UInt16], sampleRateHz: Int, channelLabels: [String]) -> [Finding] {
        guard sampleRateHz > 0, samples.count > 16 else { return [] }
        let rate = Double(sampleRateHz)
        let channels = config.assignments
        func line(_ id: String) -> DigitalLine? {
            channels[id].map { DigitalLine(samples: samples, channel: $0, edgeLimit: ProtocolDetector.edgeLimit) }
        }
        func name(_ channel: Int) -> String {
            channelLabels.indices.contains(channel) ? channelLabels[channel] : "D\(channel)"
        }

        var findings: [Finding] = []
        /// The shortest pulse the protocol produces, in samples; glitches are below half of it.
        var shortestPulse: Double?

        switch config.decoderID {
        case "i2c":
            guard let scl = line("scl") else { break }
            let rises = scl.edges(rising: true)
            guard let period = ProtocolDetector.medianInterval(rises, withinBurstsOf: 3) else { break }
            shortestPulse = period / 2
            let frequency = rate / period
            for (limit, mode) in [(1_000_000.0, "Fast-mode Plus"), (400_000.0, "Fast-mode")] where frequency > limit * 1.05 {
                let first = zip(rises, rises.dropFirst()).first { rate / Double($1 - $0) > limit * 1.05 }
                findings.append(Finding(
                    message: "SCL runs at \(ProtocolDetector.formatFrequency(frequency)), faster than \(mode)'s \(ProtocolDetector.formatFrequency(limit)); every part on the bus has to support it",
                    startSample: first?.0 ?? rises[0], endSample: first?.1 ?? rises[0] + Int(period)
                ))
                break
            }
        case "spi":
            guard let clock = line("clk"), clock.edges.count >= 2 else { break }
            let intervals = zip(clock.edges.dropFirst(), clock.edges).map { $0 - $1 }
            guard let half = ProtocolDetector.median(intervals) else { break }
            shortestPulse = half
            let burstEnd = zip(clock.edges, clock.edges.dropFirst()).first { Double($1 - $0) > half * 4 }?.0
            findings.append(Finding(
                message: "SCK \(ProtocolDetector.formatFrequency(rate / (half * 2)))",
                startSample: clock.edges[0], endSample: burstEnd ?? clock.edges.last!, isWarning: false
            ))
        case "uart":
            var configured = 115_200.0
            switch config.options?["baudrate"] {
            case .integer(let value)?: configured = Double(value)
            case .number(let value)?: configured = value
            default: break
            }
            for id in ["rx", "tx"] {
                guard let wire = line(id), let bit = ProtocolDetector.uartBitTime(wire) else { continue }
                shortestPulse = min(shortestPulse ?? bit, bit)
                let measured = rate / bit
                let deviation = (measured - configured) / configured
                guard abs(deviation) > baudTolerance else { continue }
                let start = wire.edges.first ?? 0
                findings.append(Finding(
                    message: "\(id.uppercased()) runs at \(Int((measured / 100).rounded() * 100).formatted()) baud, \(String(format: "%+.1f", deviation * 100)) % off the configured \(Int(configured).formatted()); bytes may decode wrong",
                    startSample: start, endSample: start + Int(bit * 10)
                ))
            }
            if shortestPulse == nil {
                shortestPulse = rate / configured
            }
        default:
            break
        }

        if let shortestPulse {
            let limit = shortestPulse / 2
            for (id, channel) in channels.sorted(by: { $0.value < $1.value }) {
                guard let wire = line(id) else { continue }
                let glitches = zip(wire.edges, wire.edges.dropFirst()).filter { Double($1 - $0) < limit }
                guard let first = glitches.first else { continue }
                let width = Double(first.1 - first.0) / rate
                findings.append(Finding(
                    message: "\(glitches.count.formatted()) glitch\(glitches.count == 1 ? "" : "es") on \(name(channel)), the first \(formatDuration(width)) wide (shorter than half a bit)",
                    startSample: first.0, endSample: first.1
                ))
            }
        }
        return findings
    }

    static func formatDuration(_ seconds: Double) -> String {
        switch seconds {
        case 1...: return String(format: "%.1f s", seconds)
        case 1e-3...: return String(format: "%.1f ms", seconds * 1e3)
        case 1e-6...: return String(format: "%.2f µs", seconds * 1e6)
        default: return String(format: "%.0f ns", seconds * 1e9)
        }
    }
}
