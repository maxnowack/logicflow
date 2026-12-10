import Foundation
import XCTest
@testable import LogicFlowCore

final class AppModelTests: XCTestCase {
    func testLaunchWithReadyDeviceReachesReadyState() async throws {
        let service = MockAcquisitionService(initialScenario: .readyDevice)
        let model = await MainActor.run { AppModel(service: service, documentStore: SessionDocumentStore()) }
        await MainActor.run { model.selectedScenario = .readyDevice }

        await model.handleLaunch()

        let state = await MainActor.run { model.appState }
        let device = await MainActor.run { model.connectedDevice }

        XCTAssertEqual(state, .ready)
        XCTAssertEqual(device?.status, .found)
    }

    func testDemoCaptureMovesToCaptureComplete() async throws {
        let service = MockAcquisitionService(initialScenario: .noDevice)
        let model = await MainActor.run { AppModel(service: service, documentStore: SessionDocumentStore()) }

        #if LOGICFLOW_DEMO_MODE
        await model.loadDemoCapture()

        let state = await MainActor.run { model.appState }
        let sampleCount = await MainActor.run { model.currentSession?.totalSamples ?? 0 }

        XCTAssertEqual(state, .captureComplete)
        XCTAssertGreaterThan(sampleCount, 0)
        #else
        throw XCTSkip("Demo-mode-only test")
        #endif
    }

    func testDisconnectDuringCaptureEndsInRecoverableErrorWithPartialSamples() async throws {
        let service = MockAcquisitionService(initialScenario: .disconnectDuringCapture)
        let model = await MainActor.run { AppModel(service: service, documentStore: SessionDocumentStore()) }
        await MainActor.run { model.selectedScenario = .disconnectDuringCapture }

        await model.handleLaunch()
        await model.startCapture()

        let state = await MainActor.run { model.appState }
        let errorTitle = await MainActor.run { model.lastError?.title }
        let sampleCount = await MainActor.run { model.currentSession?.totalSamples ?? 0 }

        XCTAssertEqual(state, .errorRecoverable)
        XCTAssertEqual(errorTitle, "Analyzer disconnected during capture")
        XCTAssertGreaterThan(sampleCount, 0)
    }

    func testMalformedCaptureSequenceDoesNotCrashAppModel() async throws {
        let service = ScriptedAcquisitionService(events: [
            .triggerObserved(sampleIndex: 4),
            .logicChunk(LogicChunk(startSampleIndex: 0, sampleCount: 4, unitSize: 1, channelCount: 8, sampleRateHz: 8_000_000, samples: [1, 2, 3, 4])),
            .captureEnded
        ])
        let model = await MainActor.run { AppModel(service: service, documentStore: SessionDocumentStore()) }

        await model.handleLaunch()
        await model.startCapture()

        let state = await MainActor.run { model.appState }
        let samples = await MainActor.run { model.currentSession?.samples ?? [] }
        let trigger = await MainActor.run { model.currentSession?.triggerSampleIndex }

        XCTAssertEqual(state, .captureComplete)
        XCTAssertEqual(samples.count, 4)
        XCTAssertEqual(trigger, 4)
    }

    func testHelperUnavailableMapsToRecoverableError() async throws {
        let model = await MainActor.run { AppModel(service: FailingScanService(), documentStore: SessionDocumentStore()) }

        await model.handleLaunch()

        let state = await MainActor.run { model.appState }
        let error = await MainActor.run { model.lastError }

        XCTAssertEqual(state, .errorRecoverable)
        XCTAssertNotNil(error)
    }

    func testDecoderAutoMappingUsesRenamedChannels() async throws {
        let service = MockAcquisitionService(initialScenario: .readyDevice)
        let model = await MainActor.run { AppModel(service: service, documentStore: SessionDocumentStore()) }

        await model.handleLaunch()
        #if LOGICFLOW_DEMO_MODE
        await model.loadDemoCapture()
        await MainActor.run {
            model.renameChannel(0, to: "SCL")
            model.renameChannel(1, to: "SDA")
            model.selectedDecoderID = "i2c"
        }

        let config = await MainActor.run { model.autoMapSelectedDecoder() }

        XCTAssertEqual(config?.decoderID, "i2c")
        XCTAssertEqual(config?.channelMap[.scl], 0)
        XCTAssertEqual(config?.channelMap[.sda], 1)
        #else
        throw XCTSkip("Demo-mode-only test")
        #endif
    }

    /// libsigrokdecode's UART has only optional lines; the first one still gets a channel.
    func testAutoMappingAssignsFirstChannelOfOptionalOnlyDecoder() async throws {
        let service = MockAcquisitionService(initialScenario: .readyDevice)
        let model = await MainActor.run { AppModel(service: service, documentStore: SessionDocumentStore()) }

        await model.handleLaunch()
        await model.startCapture()
        let config = await MainActor.run { model.autoMap(decoderID: "uart") }

        XCTAssertEqual(config?.assignments, ["rx": 0])
    }

    /// A channel already renamed for another decoder is not reused as a fallback.
    func testAutoMappingSkipsChannelsRenamedForAnotherSignal() async throws {
        let service = MockAcquisitionService(initialScenario: .readyDevice)
        let model = await MainActor.run { AppModel(service: service, documentStore: SessionDocumentStore()) }

        await model.handleLaunch()
        await model.startCapture()
        let config = await MainActor.run { () -> DecoderConfiguration? in
            model.renameChannel(0, to: "RX")
            return model.autoMap(decoderID: "i2c")
        }

        XCTAssertNotEqual(config?.assignments["scl"], 0)
        XCTAssertNotEqual(config?.assignments["sda"], 0)
        XCTAssertNotEqual(config?.assignments["scl"], config?.assignments["sda"])
    }

    func testRunningDecoderAddsAnnotationsToSession() async throws {
        let service = MockAcquisitionService(initialScenario: .readyDevice)
        let model = await MainActor.run { AppModel(service: service, documentStore: SessionDocumentStore()) }

        await model.handleLaunch()
        await model.startCapture()
        await MainActor.run {
            model.renameChannel(0, to: "RX")
            model.selectedDecoderID = "uart"
        }
        await model.runSelectedDecoder()

        let annotations = await MainActor.run { model.currentSession?.annotations ?? [] }
        XCTAssertFalse(annotations.isEmpty)
        XCTAssertEqual(annotations.first?.decoderID, "uart")
    }

    /// A decoder mistake must not lock the analyzer: capture stays available.
    func testUsageErrorKeepsCaptureAvailable() async throws {
        let service = MockAcquisitionService(initialScenario: .readyDevice)
        let model = await MainActor.run { AppModel(service: service, documentStore: SessionDocumentStore()) }

        await model.handleLaunch()
        await model.startCapture()
        await model.runDecoder(DecoderConfiguration(decoderID: "i2c", channelMap: [:]))

        let state = await MainActor.run { model.appState }
        let error = await MainActor.run { model.lastError }
        let canCapture = await MainActor.run { model.canStartCapture }

        XCTAssertEqual(state, .captureComplete)
        XCTAssertEqual(error?.resolvedRecoveryAction, .reviewDecoderChannels)
        XCTAssertTrue(canCapture)
    }

    /// The alert's primary button reconnects instead of only closing the alert.
    func testRecoveryReconnectsAfterDeviceError() async throws {
        let service = MockAcquisitionService(initialScenario: .disconnectDuringCapture)
        let model = await MainActor.run { AppModel(service: service, documentStore: SessionDocumentStore()) }
        await MainActor.run { model.selectedScenario = .disconnectDuringCapture }

        await model.handleLaunch()
        await model.startCapture()
        let error = try await MainActor.run { try XCTUnwrap(model.lastError) }
        await model.performRecovery(for: error)

        let state = await MainActor.run { model.appState }
        let problem = await MainActor.run { model.activeProblem }
        XCTAssertEqual(state, .captureComplete)
        XCTAssertNil(problem)
    }

    /// A second capture must not throw the first one away.
    func testNewCaptureKeepsPreviousCaptureInHistory() async throws {
        let service = MockAcquisitionService(initialScenario: .readyDevice)
        let model = await MainActor.run { AppModel(service: service, documentStore: SessionDocumentStore()) }

        await model.handleLaunch()
        await model.startCapture()
        let firstID = try await MainActor.run { try XCTUnwrap(model.currentSession?.id) }
        await MainActor.run { model.renameChannel(0, to: "CLK") }
        await model.startCapture()

        let historyIDs = await MainActor.run { model.captureHistory.map(\.id) }
        let unsaved = await MainActor.run { model.unsavedSessionIDs }
        XCTAssertEqual(historyIDs.count, 2)
        XCTAssertTrue(historyIDs.contains(firstID))
        XCTAssertTrue(unsaved.contains(firstID))

        await MainActor.run { model.showCapture(firstID) }
        let label = await MainActor.run { model.currentSession?.channelLabels.first }
        XCTAssertEqual(label, "CLK")
    }

    /// Immediate captures carry no trigger, so no TRG marker is drawn.
    func testImmediateCaptureShowsNoTriggerMarker() async throws {
        let service = MockAcquisitionService(initialScenario: .readyDevice)
        let model = await MainActor.run { AppModel(service: service, documentStore: SessionDocumentStore()) }

        await model.handleLaunch()
        await model.startCapture()
        let immediateMarker = await MainActor.run { model.currentSession?.displayedTriggerSampleIndex }
        XCTAssertNil(immediateMarker)

        await MainActor.run { model.captureConfiguration.trigger = TriggerConfiguration(kind: .falling, channel: 1) }
        await model.startCapture()
        let session = try await MainActor.run { try XCTUnwrap(model.currentSession) }
        let marker = try XCTUnwrap(session.displayedTriggerSampleIndex)
        XCTAssertEqual(session.samples[marker - 1] & 0b10, 0b10)
        XCTAssertEqual(session.samples[marker] & 0b10, 0)
    }

    func testCaptureLengthIsClampedToMemoryBudget() async throws {
        var config = CaptureConfiguration.default
        config.sampleRateMHz = 24
        config.captureLimit = CaptureLimit(mode: .durationMilliseconds, value: 60_000)
        let clamped = config.clampedForCapture
        XCTAssertLessThanOrEqual(clamped.expectedSampleCount, CaptureConfiguration.maximumSampleCount)
        XCTAssertEqual(clamped.captureLimit.value, config.maximumDurationMilliseconds)

        config.captureLimit.value = 0
        XCTAssertEqual(config.clampedForCapture.captureLimit.value, 1)
    }
}

private actor ScriptedAcquisitionService: AcquisitionServing {
    let protocolVersion = 1
    private let events: [CaptureEvent]

    init(events: [CaptureEvent]) {
        self.events = events
    }

    func getAppDiagnostics() async -> HelperDiagnostics {
        HelperDiagnostics(protocolVersion: 1, backendName: "Scripted", firmwareSearchPaths: [], buildDescription: "Test double")
    }

    func scanDevices() async throws -> [DeviceSummary] {
        [DeviceSummary(id: "scripted", displayName: "Scripted Device", profile: .weActLogicAnalyzerV1, status: .ready, requiresRuntimeFirmware: false, channelCount: 8, supportedSampleRatesMHz: [8])]
    }

    func connect(deviceID: String) async throws -> DeviceSummary {
        DeviceSummary(id: deviceID, displayName: "Scripted Device", profile: .weActLogicAnalyzerV1, status: .ready, requiresRuntimeFirmware: false, channelCount: 8, supportedSampleRatesMHz: [8])
    }

    func prepareDevice(deviceID: String) async throws -> AsyncThrowingStream<DevicePreparationEvent, any Error> {
        _ = deviceID
        return AsyncThrowingStream<DevicePreparationEvent, Error> { continuation in
            continuation.yield(.deviceReady(DeviceSummary(id: "scripted", displayName: "Scripted Device", profile: .weActLogicAnalyzerV1, status: .ready, requiresRuntimeFirmware: false, channelCount: 8, supportedSampleRatesMHz: [8])))
            continuation.finish()
        }
    }

    func disconnect(deviceID: String) async {
        _ = deviceID
    }

    func startCapture(config: CaptureConfiguration) async throws -> CaptureSessionSummary {
        CaptureSessionSummary(id: UUID(), deviceName: "Scripted Device", startedAt: Date(), configuration: config)
    }

    func subscribeToCaptureStream(sessionID: UUID) async throws -> AsyncThrowingStream<CaptureEvent, any Error> {
        _ = sessionID
        let events = self.events
        return AsyncThrowingStream<CaptureEvent, Error> { continuation in
            for event in events {
                continuation.yield(event)
            }
            continuation.finish()
        }
    }

    func stopCapture(sessionID: UUID) async throws {
        _ = sessionID
    }

    func cancelCapture(sessionID: UUID) async {
        _ = sessionID
    }

    func listAvailableDecoders() async -> [DecoderDescriptor] {
        [DecoderDescriptor(id: "uart", displayName: "UART", requiredChannels: [.rx], optionalChannels: [.tx])]
    }

    func decode(session: CaptureSession, request: DecodeRequest) async throws -> DecodeResult {
        _ = session
        return DecodeResult(annotations: [DecoderAnnotation(id: UUID(), decoderID: request.decoderID, title: "TEST", detail: "Scripted annotation", startSample: 1, endSample: 4, laneTitle: "TEST")], truncated: false)
    }

    func openDecodeStream(request: DecodeRequest) async throws -> String {
        _ = request
        return "stream"
    }

    func feedDecodeStream(id: String, samples: [UInt16], unitSize: Int) async throws -> DecodeResult {
        _ = (id, samples, unitSize)
        return DecodeResult(annotations: [], truncated: false)
    }

    func closeDecodeStream(id: String) async {
        _ = id
    }

    func exportCapture(session: CaptureSession, exportConfig: ExportConfiguration, destinationURL: URL) async throws -> ExportResult {
        try ExportService().export(session: session, configuration: exportConfig, to: destinationURL)
    }

    func loadDemoCapture() async throws -> CaptureSession {
        DemoCaptureFactory.makeDemoSession()
    }

    func setScenario(_ scenario: MockDeviceScenario) async {
        _ = scenario
    }
}

private struct FailingScanService: AcquisitionServing {
    let protocolVersion = 1

    func getAppDiagnostics() async -> HelperDiagnostics {
        HelperDiagnostics(protocolVersion: 1, backendName: "Failing", firmwareSearchPaths: [], buildDescription: "Test double")
    }

    func scanDevices() async throws -> [DeviceSummary] {
        throw NSError(domain: "LogicFlowTests", code: 1)
    }

    func connect(deviceID: String) async throws -> DeviceSummary {
        _ = deviceID
        throw NSError(domain: "LogicFlowTests", code: 2)
    }

    func prepareDevice(deviceID: String) async throws -> AsyncThrowingStream<DevicePreparationEvent, any Error> {
        _ = deviceID
        return AsyncThrowingStream<DevicePreparationEvent, Error> { continuation in
            continuation.finish()
        }
    }

    func disconnect(deviceID: String) async {
        _ = deviceID
    }

    func startCapture(config: CaptureConfiguration) async throws -> CaptureSessionSummary {
        _ = config
        throw NSError(domain: "LogicFlowTests", code: 3)
    }

    func subscribeToCaptureStream(sessionID: UUID) async throws -> AsyncThrowingStream<CaptureEvent, any Error> {
        _ = sessionID
        return AsyncThrowingStream<CaptureEvent, Error> { continuation in
            continuation.finish()
        }
    }

    func stopCapture(sessionID: UUID) async throws {
        _ = sessionID
    }

    func cancelCapture(sessionID: UUID) async {
        _ = sessionID
    }

    func listAvailableDecoders() async -> [DecoderDescriptor] {
        [DecoderDescriptor(id: "uart", displayName: "UART", requiredChannels: [.rx], optionalChannels: [.tx])]
    }

    func decode(session: CaptureSession, request: DecodeRequest) async throws -> DecodeResult {
        _ = (session, request)
        return DecodeResult(annotations: [], truncated: false)
    }

    func openDecodeStream(request: DecodeRequest) async throws -> String {
        _ = request
        return "stream"
    }

    func feedDecodeStream(id: String, samples: [UInt16], unitSize: Int) async throws -> DecodeResult {
        _ = (id, samples, unitSize)
        return DecodeResult(annotations: [], truncated: false)
    }

    func closeDecodeStream(id: String) async {
        _ = id
    }

    func exportCapture(session: CaptureSession, exportConfig: ExportConfiguration, destinationURL: URL) async throws -> ExportResult {
        _ = session
        _ = exportConfig
        _ = destinationURL
        throw NSError(domain: "LogicFlowTests", code: 4)
    }

    func loadDemoCapture() async throws -> CaptureSession {
        DemoCaptureFactory.makeDemoSession()
    }

    func setScenario(_ scenario: MockDeviceScenario) async {
        _ = scenario
    }
}

/// The Shortcuts actions, on the mock: capture, decode, export CSV.
final class AutomationTests: XCTestCase {
    func testCaptureDecodeAndExportCSV() async throws {
        let service = MockAcquisitionService(initialScenario: .readyDevice)
        let model = await MainActor.run { AppModel(service: service, documentStore: SessionDocumentStore()) }
        await MainActor.run { model.selectedScenario = .readyDevice }
        await model.handleLaunch()

        let session = try await model.captureForAutomation(durationMilliseconds: 2)
        XCTAssertEqual(session.samples.count, 16_000)

        let csv = try await model.exportForAutomation(format: .csv)
        defer { try? FileManager.default.removeItem(at: csv.deletingLastPathComponent()) }
        let header = try String(contentsOf: csv, encoding: .utf8).split(separator: "\n").first
        XCTAssertEqual(header, "sample,time_seconds,value_hex")
        XCTAssertEqual(csv.pathExtension, "csv")
    }

    func testActionsSayWhatToDoWhenTheyCannotRun() async throws {
        let service = MockAcquisitionService(initialScenario: .noDevice)
        let model = await MainActor.run { AppModel(service: service, documentStore: SessionDocumentStore()) }
        do {
            _ = try await model.exportForAutomation(format: .csv)
            XCTFail("export without a capture")
        } catch let error as AutomationError {
            XCTAssertEqual(error, .noCapture)
        }
        do {
            _ = try await model.captureForAutomation(durationMilliseconds: nil)
            XCTFail("capture before launch")
        } catch let error as AutomationError {
            XCTAssertEqual(error, .notReady)
        }
    }
}
