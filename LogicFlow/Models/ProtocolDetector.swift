import Foundation

/// One channel as its level changes: the level at the start and the samples where it flips.
nonisolated struct DigitalLine: Sendable {
    let channel: Int
    let initial: Bool
    /// Sample indices where the line takes a new level, ascending.
    let edges: [Int]
    let length: Int

    init(samples: [UInt16], channel: Int, edgeLimit: Int = .max) {
        self.channel = channel
        length = samples.count
        let mask = UInt16(1) << UInt16(channel)
        initial = (samples.first ?? 0) & mask != 0
        var edges: [Int] = []
        var previous = initial
        for index in samples.indices.dropFirst() {
            let level = samples[index] & mask != 0
            if level != previous {
                edges.append(index)
                if edges.count >= edgeLimit { break }
                previous = level
            }
        }
        self.edges = edges
    }

    var isConstant: Bool { edges.isEmpty }
    var finalLevel: Bool { initial != (edges.count % 2 == 1) }

    /// The level at a sample: the initial level, flipped once per edge up to it.
    func level(at sample: Int) -> Bool {
        initial != (Self.count(of: edges, atOrBefore: sample) % 2 == 1)
    }

    /// Edges where the line rises (true) or falls (false).
    func edges(rising: Bool) -> [Int] {
        // The first edge flips away from `initial`.
        let firstRises = !initial
        return edges.enumerated().compactMap { index, edge in
            ((index % 2 == 0) == firstRises) == rising ? edge : nil
        }
    }

    /// Lengths of the stretches between edges, with the level they held.
    var pulses: [(level: Bool, width: Int)] {
        guard edges.count >= 2 else { return [] }
        return (1..<edges.count).map { index in
            (level(at: edges[index - 1]), edges[index] - edges[index - 1])
        }
    }

    static func count(of edges: [Int], atOrBefore sample: Int) -> Int {
        var low = 0, high = edges.count
        while low < high {
            let mid = (low + high) / 2
            if edges[mid] <= sample { low = mid + 1 } else { high = mid }
        }
        return low
    }
}

/// A decode LogicFlow offers after a capture because the signals look like that protocol.
nonisolated struct ProtocolSuggestion: Identifiable, Equatable, Sendable {
    let decoderID: String
    let title: String
    let channels: [String: Int]
    let options: [String: DecoderOptionValue]

    var id: String {
        decoderID + ":" + channels.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }.joined(separator: ",")
    }

    var configuration: DecoderConfiguration {
        DecoderConfiguration(decoderID: decoderID, channelMap: [:], channels: channels, options: options)
    }
}

/// Recognizes I2C, SPI, UART and PWM from the samples alone. Bus lines are claimed first so
/// their data lines are not mistaken for UART; a suggestion is only offered, never decoded
/// on its own.
nonisolated enum ProtocolDetector {
    /// Enough edges per channel to recognize a protocol without walking every edge of a
    /// long, fast capture.
    static let edgeLimit = 200_000

    static let standardBaudRates = [
        300, 600, 1_200, 2_400, 4_800, 9_600, 14_400, 19_200, 28_800, 31_250, 38_400, 57_600, 74_880,
        76_800, 115_200, 128_000, 230_400, 250_000, 256_000, 460_800, 500_000, 921_600, 1_000_000,
        1_500_000, 2_000_000, 3_000_000
    ]

    static func suggestions(samples: [UInt16], sampleRateHz: Int, channelCount: Int, channelLabels: [String] = []) -> [ProtocolSuggestion] {
        guard sampleRateHz > 0, samples.count > 16 else { return [] }
        let lines = (0..<channelCount).map { DigitalLine(samples: samples, channel: $0, edgeLimit: edgeLimit) }
        let rate = Double(sampleRateHz)
        func name(_ channel: Int) -> String {
            channelLabels.indices.contains(channel) ? channelLabels[channel] : "D\(channel)"
        }

        var claimed = Set(lines.filter(\.isConstant).map(\.channel))
        var result: [ProtocolSuggestion] = []

        // I2C: a pair idle high whose data changes while the clock is low, with starts.
        for scl in lines where !claimed.contains(scl.channel) {
            for sda in lines where sda.channel != scl.channel && !claimed.contains(sda.channel) && !claimed.contains(scl.channel) {
                guard let frequency = i2cFrequency(scl: scl, sda: sda, rate: rate) else { continue }
                claimed.formUnion([scl.channel, sda.channel])
                result.append(ProtocolSuggestion(
                    decoderID: "i2c",
                    title: "I²C \(formatFrequency(frequency)) on \(name(scl.channel))/\(name(sda.channel))",
                    channels: ["scl": scl.channel, "sda": sda.channel],
                    options: [:]
                ))
            }
        }

        // SPI: a clock in bursts, data lines that change inside them, and a chip select
        // that holds one level through every burst.
        for clock in lines where !claimed.contains(clock.channel) {
            guard let spi = spi(clock: clock, lines: lines.filter { !claimed.contains($0.channel) && $0.channel != clock.channel }, rate: rate) else { continue }
            var channels = ["clk": clock.channel]
            let data = spi.data.sorted()
            if let first = data.first { channels["mosi"] = first }
            if data.count > 1 { channels["miso"] = data[1] }
            if let cs = spi.chipSelect { channels["cs"] = cs.channel }
            claimed.formUnion(channels.values)
            let used = channels.values.sorted()
            let span = used.count > 2 && used.last! - used.first! == used.count - 1
                ? "\(name(used.first!))–\(name(used.last!))"
                : used.map(name).joined(separator: "/")
            var options: [String: DecoderOptionValue] = ["cpol": .integer(spi.cpol), "cpha": .integer(spi.cpha)]
            if let cs = spi.chipSelect { options["cs_polarity"] = .string(cs.activeLow ? "active-low" : "active-high") }
            result.append(ProtocolSuggestion(
                decoderID: "spi",
                title: "SPI \(formatFrequency(spi.frequency)) mode \(spi.cpol * 2 + spi.cpha) on \(span)",
                channels: channels,
                options: options
            ))
        }

        // UART: idle high, pulses in whole bit times, pauses between frames.
        for line in lines where !claimed.contains(line.channel) {
            guard let baud = uartBaudRate(line, rate: rate) else { continue }
            claimed.insert(line.channel)
            result.append(ProtocolSuggestion(
                decoderID: "uart",
                title: "UART \(baud.formatted()) baud on \(name(line.channel))",
                channels: ["rx": line.channel],
                options: ["baudrate": .integer(baud)]
            ))
        }

        // PWM: a steady period with a steady duty cycle.
        for line in lines where !claimed.contains(line.channel) {
            guard let pwm = pwm(line, rate: rate) else { continue }
            claimed.insert(line.channel)
            result.append(ProtocolSuggestion(
                decoderID: "pwm",
                title: "PWM \(formatFrequency(pwm.frequency)), \(Int((pwm.duty * 100).rounded())) % on \(name(line.channel))",
                channels: ["data": line.channel],
                options: [:]
            ))
        }

        return result.sorted { ($0.channels.values.min() ?? 0) < ($1.channels.values.min() ?? 0) }
    }

    // MARK: I2C

    static func i2cFrequency(scl: DigitalLine, sda: DigitalLine, rate: Double) -> Double? {
        // A capture can end mid-transfer, so only the start has to be idle.
        guard scl.initial, sda.initial, scl.edges.count >= 18, sda.edges.count >= 2 else { return nil }
        var starts = 0, whileHigh = 0, whileLow = 0
        for (index, edge) in sda.edges.enumerated() {
            // The clock's level just before the data edge; edges on the same sample count as low.
            let clockHigh = scl.level(at: edge - 1) && scl.level(at: edge)
            if clockHigh {
                whileHigh += 1
                let falls = (index % 2 == 0) == sda.initial
                if falls { starts += 1 }
            } else {
                whileLow += 1
            }
        }
        guard starts >= 1, whileLow > whileHigh else { return nil }
        // Every byte is nine clocks; a transfer has at least one.
        let rises = scl.edges(rising: true)
        guard rises.count >= starts * 9 else { return nil }
        guard let period = medianInterval(rises, withinBurstsOf: 3) else { return nil }
        return rate / period
    }

    // MARK: SPI

    struct SPIFinding {
        let frequency: Double
        let cpol: Int
        let cpha: Int
        let chipSelect: (channel: Int, activeLow: Bool)?
        let data: [Int]
    }

    static func spi(clock: DigitalLine, lines: [DigitalLine], rate: Double) -> SPIFinding? {
        guard clock.edges.count >= 16 else { return nil }
        let intervals = zip(clock.edges.dropFirst(), clock.edges).map { $0 - $1 }
        guard let half = median(intervals), half >= 1 else { return nil }
        // Inside its bursts a clock is strictly periodic; a UART line has runs of 2, 3 … bits.
        let inBursts = intervals.filter { Double($0) <= half * 4 }
        let regular = inBursts.filter { Double($0) >= half * 0.75 && Double($0) <= half * 1.34 }.count
        let gaps = intervals.count - inBursts.count
        // A clock that never pauses is a PWM, not a bus clock.
        guard gaps >= 1, Double(regular) >= Double(inBursts.count) * 0.95 else { return nil }

        // Bursts: runs of clock edges without a pause.
        var bursts: [ClosedRange<Int>] = []
        var burstStart = clock.edges[0]
        for (previous, edge) in zip(clock.edges, clock.edges.dropFirst()) where Double(edge - previous) > half * 4 {
            bursts.append(burstStart...previous)
            burstStart = edge
        }
        bursts.append(burstStart...clock.edges.last!)

        // Chip select: changes only outside bursts and holds one level through all of them.
        var chipSelect: (channel: Int, activeLow: Bool)?
        for line in lines where line.edges.count >= 2 {
            let active = !line.initial
            let holds = bursts.allSatisfy { line.level(at: $0.lowerBound) == active && line.level(at: $0.upperBound) == active }
            let outside = line.edges.allSatisfy { edge in !bursts.contains { $0.contains(edge) && edge != $0.lowerBound && edge != $0.upperBound } }
            if holds && outside {
                chipSelect = (line.channel, active == false)
                break
            }
        }

        // Data: edges inside bursts (or at their start, once CS# is active), close to a clock edge.
        let margin = Int(half.rounded(.up))
        let leadingRises = !clock.initial
        var changesOnTrailing = 0, changesOnLeading = 0
        var data: [Int] = []
        for line in lines where line.channel != chipSelect?.channel && line.edges.count >= 2 {
            var inside = 0
            for edge in line.edges {
                guard bursts.contains(where: { edge >= $0.lowerBound - margin * 2 && edge <= $0.upperBound + margin }) else { continue }
                inside += 1
                let index = DigitalLine.count(of: clock.edges, atOrBefore: edge + margin / 2)
                guard index > 0 else { continue }
                let nearest = clock.edges[index - 1]
                guard abs(edge - nearest) <= margin / 2 + 1 else { continue }
                let rises = (index - 1) % 2 == 0 ? !clock.initial : clock.initial
                if rises == leadingRises { changesOnLeading += 1 } else { changesOnTrailing += 1 }
            }
            if Double(inside) >= Double(line.edges.count) * 0.8 { data.append(line.channel) }
        }
        guard !data.isEmpty || chipSelect != nil else { return nil }
        return SPIFinding(
            frequency: rate / (half * 2),
            cpol: clock.initial ? 1 : 0,
            cpha: changesOnLeading > changesOnTrailing ? 1 : 0,
            chipSelect: chipSelect,
            data: data
        )
    }

    // MARK: UART

    /// The bit time of an idle-high line whose pulses are whole bits, as a standard baud rate
    /// where one is within 4 %.
    static func uartBaudRate(_ line: DigitalLine, rate: Double) -> Int? {
        // A capture can end mid-frame, so only the start has to be idle.
        guard line.initial, line.edges.count >= 4, let bit = uartBitTime(line) else { return nil }
        let pulses = line.pulses
        let framed = pulses.filter { Double($0.width) <= bit * 10.5 }
        guard !framed.isEmpty else { return nil }
        let whole = framed.filter { pulse in
            let ratio = Double(pulse.width) / bit
            return abs(ratio - ratio.rounded()) <= 0.2
        }
        // Frames are separated by idle time; a line that never pauses is a clock.
        let pauses = pulses.filter { $0.level && Double($0.width) > bit * 10.5 }.count
        let idleEnds = Double(line.edges.first ?? 0) > bit * 10.5 || Double(line.length - (line.edges.last ?? 0)) > bit * 10.5
        guard Double(whole.count) >= Double(framed.count) * 0.9, pauses >= 1 || idleEnds else { return nil }
        let measured = rate / bit
        if let standard = standardBaudRates.min(by: { abs(Double($0) - measured) < abs(Double($1) - measured) }),
           abs(Double(standard) - measured) <= Double(standard) * 0.04 {
            return standard
        }
        return Int((measured / 100).rounded() * 100)
    }

    /// The shortest pulse width that recurs, averaged over the pulses near it.
    static func uartBitTime(_ line: DigitalLine) -> Double? {
        let widths = line.pulses.map(\.width).filter { $0 >= 2 }.sorted()
        guard widths.count >= 3 else { return nil }
        let shortest = Double(widths[widths.count / 20])
        let near = widths.filter { Double($0) <= shortest * 1.3 }
        guard !near.isEmpty else { return nil }
        let bit = Double(near.reduce(0, +)) / Double(near.count)
        return bit >= 3 ? bit : nil
    }

    // MARK: PWM

    static func pwm(_ line: DigitalLine, rate: Double) -> (frequency: Double, duty: Double)? {
        let rises = line.edges(rising: true)
        guard rises.count >= 4 else { return nil }
        let periods = zip(rises.dropFirst(), rises).map { $0 - $1 }
        guard let period = median(periods), period >= 2 else { return nil }
        let steady = periods.filter { abs(Double($0) - period) <= max(period * 0.05, 1) }.count
        guard Double(steady) >= Double(periods.count) * 0.9 else { return nil }
        let highs = line.pulses.filter(\.level).map(\.width)
        guard let high = median(highs) else { return nil }
        return (rate / period, min(max(high / period, 0), 1))
    }

    // MARK: Helpers

    static func median(_ values: [Int]) -> Double? {
        guard !values.isEmpty else { return nil }
        let sorted = values.sorted()
        return Double(sorted[sorted.count / 2])
    }

    /// The median spacing of events that follow each other within `factor` times the
    /// shortest typical spacing; pauses between bursts are left out.
    static func medianInterval(_ events: [Int], withinBurstsOf factor: Double) -> Double? {
        let intervals = zip(events.dropFirst(), events).map { $0 - $1 }
        guard let typical = median(intervals.sorted().prefix(max(intervals.count / 2, 1)).map { $0 }) else { return nil }
        return median(intervals.filter { Double($0) <= typical * factor })
    }

    static func formatFrequency(_ hertz: Double) -> String {
        switch hertz {
        case 1_000_000...: return "\(trimmed(hertz / 1_000_000)) MHz"
        case 1_000...: return "\(trimmed(hertz / 1_000)) kHz"
        default: return "\(trimmed(hertz)) Hz"
        }
    }

    private static func trimmed(_ value: Double) -> String {
        let rounded = (value * 10).rounded() / 10
        return rounded == rounded.rounded() ? String(Int(rounded)) : String(format: "%.1f", rounded)
    }
}
