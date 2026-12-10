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

    func captureEvents(for summary: CaptureSessionSummary, scenario: MockDeviceScenario = .readyDevice) -> [CaptureEvent] {
        let chunks = Self.generateChunks(configuration: summary.configuration)
        var events: [CaptureEvent] = [
            .header(channelCount: summary.configuration.channelCount, sampleRateHz: summary.configuration.sampleRateMHz * 1_000_000)
        ]
        if let triggerIndex = Self.firstTriggerMatch(summary.configuration.trigger, in: chunks.flatMap(\.samples)) {
            events.append(.triggerObserved(sampleIndex: triggerIndex))
        }

        for (index, chunk) in chunks.enumerated() {
            events.append(.logicChunk(chunk))
            events.append(.progress(Double(index + 1) / Double(chunks.count)))
        }

        if scenario != .disconnectDuringCapture {
            events.append(.captureEnded)
        }

        return events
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

    func listAvailableDecoders() -> [DecoderDescriptor] {
        [
            DecoderDescriptor(id: "i2c", displayName: "I2C", requiredChannels: [.scl, .sda], optionalChannels: []),
            DecoderDescriptor(id: "spi", displayName: "SPI", requiredChannels: [.clk, .mosi, .miso], optionalChannels: [.cs]),
            DecoderDescriptor(id: "uart", displayName: "UART", requiredChannels: [.rx], optionalChannels: [.tx])
        ]
    }

    func runDecoder(_ config: DecoderConfiguration) -> [DecoderAnnotation] {
        switch config.decoderID {
        case "i2c":
            return [DecoderAnnotation(id: UUID(), decoderID: "i2c", title: "0x3C", detail: "Address 0x3C", startSample: 320, endSample: 760, laneTitle: "I2C")]
        case "spi":
            return [DecoderAnnotation(id: UUID(), decoderID: "spi", title: "0x9F", detail: "Read JEDEC ID", startSample: 540, endSample: 860, laneTitle: "SPI")]
        case "uart":
            return [DecoderAnnotation(id: UUID(), decoderID: "uart", title: "U", detail: "0x55 @ 115200", startSample: 420, endSample: 780, laneTitle: "UART")]
        default:
            return []
        }
    }

    func demoCapture() -> CaptureSession {
        let samples = (0..<8192).map { index in
            UInt16(((index / 16) % 2 == 0 ? 1 : 0) | (((index / 48) % 2 == 0 ? 1 : 0) << 1))
        }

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

    private static func generateChunks(configuration: CaptureConfiguration) -> [LogicChunk] {
        let samples = makeSampleBuffer(sampleCount: sampleCount(for: configuration), channelCount: configuration.channelCount)
        let chunkSize = 512
        let sampleRateHz = configuration.sampleRateMHz * 1_000_000
        var chunks: [LogicChunk] = []
        var index = 0

        while index < samples.count {
            let end = min(index + chunkSize, samples.count)
            let chunkSamples = Array(samples[index..<end])
            chunks.append(LogicChunk(
                startSampleIndex: index,
                sampleCount: chunkSamples.count,
                unitSize: configuration.channelCount > 8 ? 2 : 1,
                channelCount: configuration.channelCount,
                sampleRateHz: sampleRateHz,
                samples: chunkSamples
            ))
            index = end
        }

        return chunks
    }

    private static func sampleCount(for configuration: CaptureConfiguration) -> Int {
        switch configuration.captureLimit.mode {
        case .durationMilliseconds:
            return max(configuration.sampleRateMHz * 1_000 * configuration.captureLimit.value, 4_096)
        case .sampleCount:
            return max(configuration.captureLimit.value, 4_096)
        }
    }

    private static func makeSampleBuffer(sampleCount: Int, channelCount: Int) -> [UInt16] {
        let activeChannelCount = max(channelCount, 1)

        return (0..<sampleCount).map { index in
            var sample: UInt16 = 0
            for channel in 0..<activeChannelCount {
                let period = max((channel + 1) * 16, 16)
                let isHigh = ((index / period) + channel) % 2 == 0
                if isHigh {
                    sample |= UInt16(1 << channel)
                }
            }
            return sample
        }
    }
}
