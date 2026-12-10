import Foundation

/// Demo samples chunk by chunk: the signal is generated once up to `patternLength` and
/// repeated, so memory stays bounded however long the capture (a capture until stopped can
/// ask for 100 million samples).
///
/// The helper compiles this same file (a symlink in `LogicFlowAcquisitionHelper/`), so the
/// in-app mock and the helper's demo device stream alike.
nonisolated struct DemoChunkSource {
    static let chunkSize = 512
    /// Samples generated before the demo signal repeats (128 ms at 8 MHz).
    static let patternLength = 1 << 20

    let configuration: CaptureConfiguration
    let total: Int
    let pattern: [UInt16]
    private var next = 0

    init(configuration: CaptureConfiguration, total: Int) {
        self.configuration = configuration
        self.total = total
        pattern = DemoSignalGenerator.samples(count: min(total, Self.patternLength), channelCount: configuration.channelCount,
                                              sampleRateHz: configuration.sampleRateMHz * 1_000_000)
    }

    var isExhausted: Bool { next >= total }

    /// The next chunk and the progress it brings, or nil when every sample was sent.
    mutating func nextChunk() -> (chunk: LogicChunk, progress: Double)? {
        guard next < total, !pattern.isEmpty else { return nil }
        let start = next
        let end = min(start + Self.chunkSize, total)
        next = end
        let chunk = LogicChunk(
            startSampleIndex: start,
            sampleCount: end - start,
            unitSize: configuration.channelCount > 8 ? 2 : 1,
            channelCount: configuration.channelCount,
            sampleRateHz: configuration.sampleRateMHz * 1_000_000,
            samples: (start..<end).map { pattern[$0 % pattern.count] }
        )
        return (chunk, Double(end) / Double(total))
    }
}
