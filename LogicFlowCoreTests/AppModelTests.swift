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

    func runDecoder(sessionID: UUID, decoderConfig: DecoderConfiguration) async throws -> [DecoderAnnotation] {
        _ = sessionID
        return [DecoderAnnotation(id: UUID(), decoderID: decoderConfig.decoderID, title: "TEST", detail: "Scripted annotation", startSample: 1, endSample: 4, laneTitle: "TEST")]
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

    func runDecoder(sessionID: UUID, decoderConfig: DecoderConfiguration) async throws -> [DecoderAnnotation] {
        _ = sessionID
        _ = decoderConfig
        return []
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
