import Foundation

struct ExportService: Sendable {
    nonisolated init() {}

    nonisolated func export(session: CaptureSession, configuration: ExportConfiguration, to destinationURL: URL) throws -> ExportResult {
        let data: Data

        switch configuration.format {
        case .raw:
            var bytes = Data(capacity: session.samples.count * MemoryLayout<UInt16>.size)
            for sample in session.samples {
                var littleEndian = sample.littleEndian
                bytes.append(Data(bytes: &littleEndian, count: MemoryLayout<UInt16>.size))
            }
            data = bytes
        case .csv:
            var rows = ["sample,time_seconds,value_hex"]
            rows.reserveCapacity(session.samples.count + 1)

            for (index, value) in session.samples.enumerated() {
                let time = Double(index) / Double(max(session.sampleRateHz, 1))
                rows.append("\(index),\(time),0x\(String(value, radix: 16, uppercase: true))")
            }

            data = Data(rows.joined(separator: "\n").utf8)
        }

        try data.write(to: destinationURL, options: .atomic)
        return ExportResult(destinationURL: destinationURL, byteCount: data.count, format: configuration.format)
    }
}
