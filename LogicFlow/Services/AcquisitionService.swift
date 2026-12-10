import Foundation

protocol AcquisitionServing: Sendable {
    var protocolVersion: Int { get }

    func getAppDiagnostics() async -> HelperDiagnostics
    func scanDevices() async throws -> [DeviceSummary]
    func connect(deviceID: String) async throws -> DeviceSummary
    func prepareDevice(deviceID: String) async throws -> AsyncThrowingStream<DevicePreparationEvent, Error>
    func disconnect(deviceID: String) async
    func startCapture(config: CaptureConfiguration) async throws -> CaptureSessionSummary
    func subscribeToCaptureStream(sessionID: UUID) async throws -> AsyncThrowingStream<CaptureEvent, Error>
    func stopCapture(sessionID: UUID) async throws
    func cancelCapture(sessionID: UUID) async
    func listAvailableDecoders() async -> [DecoderDescriptor]
    /// Decodes `session` with libsigrokdecode in the helper.
    func decode(session: CaptureSession, request: DecodeRequest) async throws -> DecodeResult
    func exportCapture(session: CaptureSession, exportConfig: ExportConfiguration, destinationURL: URL) async throws -> ExportResult
    func loadDemoCapture() async throws -> CaptureSession
    func setScenario(_ scenario: MockDeviceScenario) async
}

actor MockAcquisitionService: AcquisitionServing {
    private struct CapturePlan {
        let scenario: MockDeviceScenario
        let configuration: CaptureConfiguration
    }

    nonisolated let protocolVersion = 1
    private var scenario: MockDeviceScenario
    private var capturePlans: [UUID: CapturePlan] = [:]
    private var stoppedSessionIDs: Set<UUID> = []

    init(initialScenario: MockDeviceScenario = .needsFirmware) {
        self.scenario = initialScenario
    }

    func setScenario(_ scenario: MockDeviceScenario) async {
        self.scenario = scenario
    }

    func getAppDiagnostics() async -> HelperDiagnostics {
        HelperDiagnostics(
            protocolVersion: protocolVersion,
            backendName: "Mock FX2 Helper",
            firmwareSearchPaths: [
                Bundle.main.resourceURL?.appendingPathComponent("Firmware").path ?? "<missing bundle resource>",
                "~/Library/Application Support/LogicFlow/Firmware"
            ],
            buildDescription: "Mock acquisition service for non-hardware validation"
        )
    }

    func scanDevices() async throws -> [DeviceSummary] {
        try await Task.sleep(for: .milliseconds(160))

        switch scenario {
        case .noDevice:
            return []
        case .readyDevice, .disconnectDuringCapture:
            return [Self.readyDeviceSummary(requiresRuntimeFirmware: false)]
        case .needsFirmware, .firmwareUploadFailure, .reenumerationTimeout:
            return [Self.readyDeviceSummary(requiresRuntimeFirmware: true, status: .found)]
        }
    }

    func connect(deviceID: String) async throws -> DeviceSummary {
        guard !deviceID.isEmpty else {
            throw Self.recoverableError(
                title: "No analyzer selected",
                body: "Choose the detected analyzer before continuing.",
                diagnostics: "connect() called with empty device identifier"
            )
        }

        try await Task.sleep(for: .milliseconds(90))
        return Self.readyDeviceSummary(requiresRuntimeFirmware: scenario == .needsFirmware || scenario == .firmwareUploadFailure || scenario == .reenumerationTimeout, status: .found)
    }

    func prepareDevice(deviceID: String) async throws -> AsyncThrowingStream<DevicePreparationEvent, Error> {
        guard !deviceID.isEmpty else {
            throw Self.recoverableError(
                title: "Analyzer needs preparation",
                body: "The analyzer was found, but the selected device identifier was invalid.",
                diagnostics: "prepareDevice() received empty device identifier"
            )
        }

        let currentScenario = scenario
        return AsyncThrowingStream { continuation in
            Task {
                continuation.yield(.devicePreparing(message: "Checking runtime firmware"))
                try? await Task.sleep(for: .milliseconds(200))

                switch currentScenario {
                case .readyDevice, .disconnectDuringCapture:
                    continuation.yield(.deviceReady(Self.readyDeviceSummary(requiresRuntimeFirmware: false)))
                    continuation.finish()
                case .needsFirmware:
                    for step in 1...4 {
                        continuation.yield(.firmwareUploadProgress(Double(step) / 4.0))
                        try? await Task.sleep(for: .milliseconds(180))
                    }
                    continuation.yield(.waitingForReenumeration)
                    try? await Task.sleep(for: .milliseconds(420))
                    continuation.yield(.deviceReady(Self.readyDeviceSummary(requiresRuntimeFirmware: false)))
                    continuation.finish()
                case .firmwareUploadFailure:
                    continuation.yield(.firmwareUploadProgress(0.35))
                    try? await Task.sleep(for: .milliseconds(220))
                    continuation.finish(throwing: Self.recoverableError(
                        title: "Firmware upload failed",
                        body: "The analyzer was found, but the runtime firmware could not be loaded. Check the bundled firmware asset and reconnect.",
                        diagnostics: "Mock helper injected firmware upload failure"
                    ))
                case .reenumerationTimeout:
                    for step in 1...4 {
                        continuation.yield(.firmwareUploadProgress(Double(step) / 4.0))
                        try? await Task.sleep(for: .milliseconds(160))
                    }
                    continuation.yield(.waitingForReenumeration)
                    try? await Task.sleep(for: .seconds(3))
                    continuation.finish(throwing: Self.recoverableError(
                        title: "Analyzer did not reconnect in time",
                        body: "The analyzer restarted, but it did not reappear within the expected FX2LAFW window. Try reconnecting the USB cable and run preparation again.",
                        diagnostics: "Mock helper injected MAX_RENUM_DELAY timeout"
                    ))
                case .noDevice:
                    continuation.finish(throwing: Self.recoverableError(
                        title: "No analyzer connected",
                        body: "Connect a supported FX2 analyzer before preparing it.",
                        diagnostics: "prepareDevice() called while scenario is noDevice"
                    ))
                }
            }
        }
    }

    func disconnect(deviceID: String) async {
        _ = deviceID
    }

    func startCapture(config: CaptureConfiguration) async throws -> CaptureSessionSummary {
        guard config.channelCount == 8 || config.channelCount == 16 else {
            throw Self.recoverableError(
                title: "Unsupported channel count",
                body: "LogicFlow currently validates 8-channel capture only for this device profile.",
                diagnostics: "Invalid channel count: \(config.channelCount)"
            )
        }

        if config.channelCount > 8 && config.sampleRateMHz > 12 {
            throw Self.recoverableError(
                title: "Invalid sample rate",
                body: "16-channel mode cannot exceed 12 MHz on FX2LAFW-compatible hardware.",
                diagnostics: "Rejected configuration: 16-bit mode at \(config.sampleRateMHz) MHz"
            )
        }

        if config.channelCount == 8 && config.sampleRateMHz > 24 {
            throw Self.recoverableError(
                title: "Invalid sample rate",
                body: "8-channel mode cannot exceed 24 MHz on FX2LAFW-compatible hardware.",
                diagnostics: "Rejected configuration: 8-bit mode at \(config.sampleRateMHz) MHz"
            )
        }

        try await Task.sleep(for: .milliseconds(120))
        let summary = CaptureSessionSummary(
            id: UUID(),
            deviceName: DeviceProfile.weActLogicAnalyzerV1.displayName,
            startedAt: Date(),
            configuration: config
        )
        capturePlans[summary.id] = CapturePlan(scenario: scenario, configuration: config)
        stoppedSessionIDs.remove(summary.id)
        return summary
    }

    func subscribeToCaptureStream(sessionID: UUID) async throws -> AsyncThrowingStream<CaptureEvent, Error> {
        guard let plan = capturePlans[sessionID] else {
            throw Self.recoverableError(
                title: "Capture not found",
                body: "The requested capture session could not be resumed.",
                diagnostics: "No capture plan for session \(sessionID)"
            )
        }

        let chunks = Self.generateChunks(configuration: plan.configuration)
        return AsyncThrowingStream { continuation in
            Task {
                continuation.yield(.header(channelCount: plan.configuration.channelCount, sampleRateHz: plan.configuration.sampleRateMHz * 1_000_000))
                try? await Task.sleep(for: .milliseconds(70))
                let allSamples = chunks.flatMap(\.samples)
                if let triggerIndex = plan.configuration.trigger.firstMatch(in: allSamples, startingAt: max(allSamples.count / 10, 1)) {
                    continuation.yield(.triggerObserved(sampleIndex: triggerIndex))
                }

                for (index, chunk) in chunks.enumerated() {
                    if stoppedSessionIDs.contains(sessionID) {
                        continuation.yield(.captureEnded)
                        continuation.finish()
                        return
                    }

                    continuation.yield(.logicChunk(chunk))
                    continuation.yield(.progress(Double(index + 1) / Double(chunks.count)))
                    try? await Task.sleep(for: .milliseconds(85))

                    if plan.scenario == .disconnectDuringCapture && index == 1 {
                        continuation.finish(throwing: Self.recoverableError(
                            title: "Analyzer disconnected during capture",
                            body: "Streaming stopped unexpectedly. LogicFlow kept the samples received so far so you can inspect or export them.",
                            diagnostics: "Mock helper injected disconnect during capture"
                        ))
                        return
                    }
                }

                continuation.yield(.captureEnded)
                continuation.finish()
            }
        }
    }

    func stopCapture(sessionID: UUID) async throws {
        stoppedSessionIDs.insert(sessionID)
    }

    func cancelCapture(sessionID: UUID) async {
        stoppedSessionIDs.insert(sessionID)
        capturePlans.removeValue(forKey: sessionID)
    }

    func listAvailableDecoders() async -> [DecoderDescriptor] {
        [
            DecoderDescriptor(id: "i2c", displayName: "I2C", requiredChannels: [.scl, .sda], optionalChannels: []),
            DecoderDescriptor(id: "spi", displayName: "SPI", requiredChannels: [.clk, .mosi, .miso], optionalChannels: [.cs]),
            // As libsigrokdecode describes it: both UART lines are optional.
            DecoderDescriptor(
                id: "uart", displayName: "UART", requiredChannels: [], optionalChannels: [.rx, .tx],
                channels: [
                    DecoderChannelSpec(id: "rx", name: "RX", summary: "UART receive line", isRequired: false),
                    DecoderChannelSpec(id: "tx", name: "TX", summary: "UART transmit line", isRequired: false)
                ]
            )
        ]
    }

    func decode(session: CaptureSession, request: DecodeRequest) async throws -> DecodeResult {
        // Test double: fixed annotations, not a decode of `session`.
        DecodeResult(annotations: Self.mockAnnotations(forDecoderID: request.decoderID), truncated: false)
    }

    func exportCapture(session: CaptureSession, exportConfig: ExportConfiguration, destinationURL: URL) async throws -> ExportResult {
        try ExportService.init().export(session: session, configuration: exportConfig, to: destinationURL)
    }

    func loadDemoCapture() async throws -> CaptureSession {
        DemoCaptureFactory.makeDemoSession()
    }

    nonisolated private static func readyDeviceSummary(requiresRuntimeFirmware: Bool, status: DeviceOperationalState = .ready) -> DeviceSummary {
        DeviceSummary(
            id: "weact-fx2-001",
            displayName: DeviceProfile.weActLogicAnalyzerV1.displayName,
            profile: .weActLogicAnalyzerV1,
            status: status,
            requiresRuntimeFirmware: requiresRuntimeFirmware,
            channelCount: DeviceProfile.weActLogicAnalyzerV1.expectedChannelCount,
            supportedSampleRatesMHz: DeviceProfile.weActLogicAnalyzerV1.supportedSampleRatesMHz
        )
    }

    nonisolated private static func recoverableError(title: String, body: String, diagnostics: String) -> UserPresentableError {
        UserPresentableError(title: title, body: body, primaryAction: "Retry", secondaryAction: "Show Details", diagnostics: diagnostics)
    }

    nonisolated private static func generateChunks(configuration: CaptureConfiguration) -> [LogicChunk] {
        let samples = DemoSignalGenerator.samples(count: sampleCount(for: configuration), channelCount: configuration.channelCount, sampleRateHz: configuration.sampleRateMHz * 1_000_000)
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

    nonisolated private static func sampleCount(for configuration: CaptureConfiguration) -> Int {
        switch configuration.captureLimit.mode {
        case .durationMilliseconds:
            return max((configuration.sampleRateMHz * 1_000 * configuration.captureLimit.value), 4_096)
        case .sampleCount:
            return max(configuration.captureLimit.value, 4_096)
        }
    }

    nonisolated private static func mockAnnotations(forDecoderID decoderID: String) -> [DecoderAnnotation] {
        switch decoderID {
        case "i2c":
            return [
                DecoderAnnotation(id: UUID(), decoderID: "i2c", title: "START", detail: "I2C START", startSample: 320, endSample: 360, laneTitle: "I2C"),
                DecoderAnnotation(id: UUID(), decoderID: "i2c", title: "0x3C", detail: "Address 0x3C Write", startSample: 360, endSample: 760, laneTitle: "I2C"),
                DecoderAnnotation(id: UUID(), decoderID: "i2c", title: "0xA5", detail: "Data 0xA5 ACK", startSample: 760, endSample: 1180, laneTitle: "I2C")
            ]
        case "spi":
            return [
                DecoderAnnotation(id: UUID(), decoderID: "spi", title: "0x9F", detail: "Command: Read JEDEC ID", startSample: 540, endSample: 860, laneTitle: "SPI"),
                DecoderAnnotation(id: UUID(), decoderID: "spi", title: "0xEF", detail: "MISO byte 0xEF", startSample: 860, endSample: 1100, laneTitle: "SPI"),
                DecoderAnnotation(id: UUID(), decoderID: "spi", title: "0x40", detail: "MISO byte 0x40", startSample: 1100, endSample: 1340, laneTitle: "SPI")
            ]
        case "uart":
            return [
                DecoderAnnotation(id: UUID(), decoderID: "uart", title: "U", detail: "0x55 @ 115200 8N1", startSample: 420, endSample: 780, laneTitle: "UART"),
                DecoderAnnotation(id: UUID(), decoderID: "uart", title: "A", detail: "0x41 @ 115200 8N1", startSample: 820, endSample: 1180, laneTitle: "UART")
            ]
        default:
            return []
        }
    }
}

enum AcquisitionServiceFactory {
    static func live() -> AcquisitionServing {
        #if canImport(XPC) && canImport(AppKit) && !SWIFT_PACKAGE
        if BuildFlags.demoModeEnabled {
            return CompositeAcquisitionService(
                primary: XPCAcquisitionService(),
                fallback: MockAcquisitionService(initialScenario: .needsFirmware)
            )
        }

        return XPCAcquisitionService()
        #else
        return MockAcquisitionService(initialScenario: .needsFirmware)
        #endif
    }
}

final actor CompositeAcquisitionService: AcquisitionServing {
    nonisolated let protocolVersion = 1

    private let primary: AcquisitionServing
    private let fallback: AcquisitionServing
    private var fallbackSessionMap: [UUID: UUID] = [:]

    init(primary: AcquisitionServing, fallback: AcquisitionServing) {
        self.primary = primary
        self.fallback = fallback
    }

    func getAppDiagnostics() async -> HelperDiagnostics {
        let primaryDiagnostics = await primary.getAppDiagnostics()
        if primaryDiagnostics.backendName == "XPC helper unavailable" {
            return await fallback.getAppDiagnostics()
        }
        return primaryDiagnostics
    }

    func scanDevices() async throws -> [DeviceSummary] {
        do {
            return try await primary.scanDevices()
        } catch {
            return try await fallback.scanDevices()
        }
    }

    func connect(deviceID: String) async throws -> DeviceSummary {
        do {
            return try await primary.connect(deviceID: deviceID)
        } catch {
            return try await fallback.connect(deviceID: deviceID)
        }
    }

    func prepareDevice(deviceID: String) async throws -> AsyncThrowingStream<DevicePreparationEvent, Error> {
        do {
            return try await primary.prepareDevice(deviceID: deviceID)
        } catch {
            return try await fallback.prepareDevice(deviceID: deviceID)
        }
    }

    func disconnect(deviceID: String) async {
        await primary.disconnect(deviceID: deviceID)
        await fallback.disconnect(deviceID: deviceID)
    }

    func startCapture(config: CaptureConfiguration) async throws -> CaptureSessionSummary {
        do {
            let primarySummary = try await primary.startCapture(config: config)

            // The XPC helper can already validate and start real-device setup,
            // but live packet streaming still falls back to the mock service.
            let fallbackSummary = try await fallback.startCapture(config: config)
            fallbackSessionMap[primarySummary.id] = fallbackSummary.id
            return primarySummary
        } catch {
            return try await fallback.startCapture(config: config)
        }
    }

    func subscribeToCaptureStream(sessionID: UUID) async throws -> AsyncThrowingStream<CaptureEvent, Error> {
        do {
            return try await primary.subscribeToCaptureStream(sessionID: sessionID)
        } catch {
            let fallbackSessionID = fallbackSessionMap[sessionID] ?? sessionID
            return try await fallback.subscribeToCaptureStream(sessionID: fallbackSessionID)
        }
    }

    func stopCapture(sessionID: UUID) async throws {
        do {
            try await primary.stopCapture(sessionID: sessionID)
        } catch {
            let fallbackSessionID = fallbackSessionMap[sessionID] ?? sessionID
            try await fallback.stopCapture(sessionID: fallbackSessionID)
        }
    }

    func cancelCapture(sessionID: UUID) async {
        await primary.cancelCapture(sessionID: sessionID)
        let fallbackSessionID = fallbackSessionMap.removeValue(forKey: sessionID) ?? sessionID
        await fallback.cancelCapture(sessionID: fallbackSessionID)
    }

    // Decoding never falls back to the mock: a failed real decode must not show invented bytes.
    func listAvailableDecoders() async -> [DecoderDescriptor] {
        await primary.listAvailableDecoders()
    }

    func decode(session: CaptureSession, request: DecodeRequest) async throws -> DecodeResult {
        try await primary.decode(session: session, request: request)
    }

    func exportCapture(session: CaptureSession, exportConfig: ExportConfiguration, destinationURL: URL) async throws -> ExportResult {
        do {
            return try await primary.exportCapture(session: session, exportConfig: exportConfig, destinationURL: destinationURL)
        } catch {
            return try await fallback.exportCapture(session: session, exportConfig: exportConfig, destinationURL: destinationURL)
        }
    }

    func loadDemoCapture() async throws -> CaptureSession {
        do {
            return try await primary.loadDemoCapture()
        } catch {
            return try await fallback.loadDemoCapture()
        }
    }

    func setScenario(_ scenario: MockDeviceScenario) async {
        await primary.setScenario(scenario)
        await fallback.setScenario(scenario)
    }
}
