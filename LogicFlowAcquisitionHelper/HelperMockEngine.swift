import Foundation

final class HelperMockEngine {
    func diagnostics() -> HelperDiagnostics {
        HelperDiagnostics(
            protocolVersion: 1,
            backendName: "LogicFlow XPC Helper",
            firmwareSearchPaths: ["Bundled helper-managed firmware assets"],
            buildDescription: "XPC helper mock engine"
        )
    }

    func scanDevices() -> [DeviceSummary] {
        [DeviceSummary(
            id: "weact-fx2-001",
            displayName: DeviceProfile.weActLogicAnalyzerV1.displayName,
            profile: .weActLogicAnalyzerV1,
            status: .found,
            requiresRuntimeFirmware: true,
            channelCount: 8,
            supportedSampleRatesMHz: DeviceProfile.weActLogicAnalyzerV1.supportedSampleRatesMHz
        )]
    }

    func connect(deviceID: String) throws -> DeviceSummary {
        guard !deviceID.isEmpty else {
            throw NSError(domain: "LogicFlowAcquisitionHelper", code: 1, userInfo: [NSLocalizedDescriptionKey: "Missing device identifier"])
        }

        return DeviceSummary(
            id: deviceID,
            displayName: DeviceProfile.weActLogicAnalyzerV1.displayName,
            profile: .weActLogicAnalyzerV1,
            status: .found,
            requiresRuntimeFirmware: true,
            channelCount: 8,
            supportedSampleRatesMHz: DeviceProfile.weActLogicAnalyzerV1.supportedSampleRatesMHz
        )
    }

    func prepareDevice() -> [DevicePreparationEvent] {
        [
            .devicePreparing(message: "Checking runtime firmware"),
            .firmwareUploadProgress(0.25),
            .firmwareUploadProgress(0.75),
            .waitingForReenumeration,
            .deviceReady(DeviceSummary(
                id: "weact-fx2-001",
                displayName: DeviceProfile.weActLogicAnalyzerV1.displayName,
                profile: .weActLogicAnalyzerV1,
                status: .ready,
                requiresRuntimeFirmware: false,
                channelCount: 8,
                supportedSampleRatesMHz: DeviceProfile.weActLogicAnalyzerV1.supportedSampleRatesMHz
            ))
        ]
    }

    func startCapture(config: CaptureConfiguration) -> CaptureSessionSummary {
        CaptureSessionSummary(
            id: UUID(),
            deviceName: DeviceProfile.weActLogicAnalyzerV1.displayName,
            startedAt: Date(),
            configuration: config
        )
    }

    /// The events a demo capture starts with, and the source of its chunks. The chunks are
    /// made on demand: a capture until stopped can ask for 100 million samples.
    func captureEvents(for summary: CaptureSessionSummary) -> (events: [CaptureEvent], chunks: HelperDemoChunkSource) {
        let configuration = summary.configuration
        let source = HelperDemoChunkSource(configuration: configuration, total: Self.sampleCount(for: configuration))
        var events: [CaptureEvent] = [
            .header(channelCount: configuration.channelCount, sampleRateHz: configuration.sampleRateMHz * 1_000_000)
        ]
        if let triggerIndex = Self.firstTriggerMatch(configuration.trigger, in: source.pattern) {
            events.append(.triggerObserved(sampleIndex: triggerIndex))
        }
        return (events, source)
    }

    /// First sample, after the first tenth of the capture, where an edge trigger fires.
    static func firstTriggerMatch(_ trigger: TriggerConfiguration, in samples: [UInt16]) -> Int? {
        guard trigger.kind != .immediate, samples.count > 1 else { return nil }
        let mask = UInt16(1) << UInt16(min(max(trigger.channel, 0), 15))
        var index = max(samples.count / 10, 1)
        while index < samples.count {
            let previous = samples[index - 1] & mask != 0
            let current = samples[index] & mask != 0
            if previous != current, current == (trigger.kind == .rising) {
                return index
            }
            index += 1
        }
        return nil
    }

    func demoCapture() -> CaptureSession {
        let samples = DemoSignalGenerator.samples(count: 8192, channelCount: 8, sampleRateHz: 8_000_000)

        return CaptureSession(
            id: UUID(),
            title: "Demo Capture",
            source: .demo,
            createdAt: Date(),
            sampleRateHz: 8_000_000,
            channelCount: 8,
            channelLabels: DeviceProfile.weActLogicAnalyzerV1.preferredChannelLabels,
            triggerSampleIndex: Self.firstTriggerMatch(TriggerConfiguration(kind: .rising, channel: 3), in: samples),
            trigger: TriggerConfiguration(kind: .rising, channel: 3),
            samples: samples,
            cursorSamples: [2048, 4096],
            selectedRangeLowerBound: nil,
            selectedRangeUpperBound: nil,
            annotations: [],
            activeDecoders: []
        )
    }

    func export(session: CaptureSession, config: ExportConfiguration, destinationPath: String) throws -> ExportResult {
        let url = URL(fileURLWithPath: destinationPath)
        let data: Data

        switch config.format {
        case .raw:
            var bytes = Data()
            for sample in session.samples {
                var value = sample.littleEndian
                bytes.append(Data(bytes: &value, count: MemoryLayout<UInt16>.size))
            }
            data = bytes
        case .csv:
            let header = "sample,time_seconds,value_hex\n"
            let lines = session.samples.enumerated().map { index, value in
                "\(index),\(Double(index) / Double(max(session.sampleRateHz, 1))),0x\(String(value, radix: 16, uppercase: true))"
            }
            data = Data((header + lines.joined(separator: "\n")).utf8)
        }

        try data.write(to: url, options: .atomic)
        return ExportResult(destinationURL: url, byteCount: data.count, format: config.format)
    }

    private static func sampleCount(for configuration: CaptureConfiguration) -> Int {
        switch configuration.captureLimit.mode {
        case .durationMilliseconds:
            return max(configuration.sampleRateMHz * 1_000 * configuration.captureLimit.value, 4_096)
        case .sampleCount:
            return max(configuration.captureLimit.value, 4_096)
        }
    }

}

/// Demo samples chunk by chunk: the signal is generated once up to `patternLength` and
/// repeated, so memory stays bounded however long the capture.
struct HelperDemoChunkSource {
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
