import Foundation

/// What Finder shows of a `.logicflowsession` file: its title, rate, length, decoders and a
/// per-column overview of every channel. Read by the Quick Look extensions, which do not link
/// the app; only the fields shown here are decoded.
nonisolated struct SessionPreview: Equatable, Sendable {
    /// One column of the overview: the level at its first and last sample, and whether the
    /// channel changes anywhere inside it. Exact for every sample, like `SampleActivityIndex`,
    /// so a fast signal shows as a band rather than as a slower one.
    struct Column: Equatable, Sendable {
        var first: UInt16
        var last: UInt16
        var changes: UInt16
    }

    /// Files above this size are summarized without decoding: a capture until stopped can be
    /// gigabytes of JSON, and a Quick Look extension has little memory and time.
    static let maximumFileSize = 64 << 20

    var title: String
    var sampleRateHz: Int
    var sampleCount: Int
    var channelNames: [String]
    var decoderNames: [String]
    var columns: [Column]

    init(data: Data, columnCount: Int) throws {
        let file = try JSONDecoder().decode(File.self, from: data)
        title = file.title
        sampleRateHz = file.sampleRateHz
        sampleCount = file.samples.count
        let channels = max(0, min(file.channelCount, 16))
        channelNames = (0..<channels).map { $0 < file.channelLabels.count ? file.channelLabels[$0] : "D\($0)" }
        var names: [String] = []
        for decoder in file.activeDecoders ?? [] {
            let name = Self.decoderName(decoder.decoderID)
            if !names.contains(name) { names.append(name) }
        }
        decoderNames = names
        columns = Self.columns(samples: file.samples, count: columnCount)
    }

    static func columns(samples: [UInt16], count: Int) -> [Column] {
        guard !samples.isEmpty, count > 0 else { return [] }
        let columnCount = min(count, samples.count)
        var result: [Column] = []
        result.reserveCapacity(columnCount)
        samples.withUnsafeBufferPointer { buffer in
            for column in 0..<columnCount {
                let start = column * buffer.count / columnCount
                let end = (column + 1) * buffer.count / columnCount
                var changes: UInt16 = 0
                var index = start + 1
                while index < end {
                    changes |= buffer[index] ^ buffer[index - 1]
                    index += 1
                }
                result.append(Column(first: buffer[start], last: buffer[end - 1], changes: changes))
            }
        }
        return result
    }

    var durationText: String {
        guard sampleRateHz > 0 else { return "" }
        let seconds = Double(sampleCount) / Double(sampleRateHz)
        switch seconds {
        case 1...: return String(format: "%.1f s", seconds)
        case 1e-3...: return String(format: "%.1f ms", seconds * 1e3)
        default: return String(format: "%.0f µs", seconds * 1e6)
        }
    }

    var summary: String {
        var parts = ["\(channelNames.count) channels", "\(sampleRateHz / 1_000_000) MHz", durationText]
        if !decoderNames.isEmpty { parts.append("Decoded: " + decoderNames.joined(separator: ", ")) }
        return parts.filter { !$0.isEmpty }.joined(separator: " · ")
    }

    private static func decoderName(_ id: String) -> String {
        switch id {
        case "i2c": "I²C"
        case "spi": "SPI"
        case "uart": "UART"
        case "eeprom24xx": "24xx EEPROM"
        default: id.uppercased()
        }
    }

    private struct File: Decodable {
        var title: String
        var sampleRateHz: Int
        var channelCount: Int
        var channelLabels: [String]
        var samples: [UInt16]
        var activeDecoders: [Decoder]?

        struct Decoder: Decodable {
            var decoderID: String
        }
    }
}
