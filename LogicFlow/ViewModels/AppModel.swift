import AppKit
import Combine
import Foundation
import SwiftUI
import UniformTypeIdentifiers

@MainActor
final class AppModel: ObservableObject {
    @Published private(set) var appState: LogicFlowAppState = .launching
    @Published private(set) var connectedDevice: DeviceSummary?
    @Published private(set) var currentSession: CaptureSession?
    @Published private(set) var helperDiagnostics = HelperDiagnostics(protocolVersion: 1, backendName: "Loading", firmwareSearchPaths: [], buildDescription: "")
    @Published private(set) var diagnostics: [DiagnosticsEntry] = []
    @Published private(set) var recentSessions: [URL] = []
    @Published private(set) var availableDecoders: [DecoderDescriptor] = []
    @Published var selectedDecoderID: String?
    @Published var showsSecondaryPanel = false
    @Published var selectedScenario: MockDeviceScenario = .needsFirmware
    @Published var captureConfiguration: CaptureConfiguration = .default
    @Published var selectedChannelIndex: Int = 0
    @Published var viewportStartSample: Int = 0
    @Published var visibleSampleCount: Int = 2_048
    @Published var verticalScrollOffset: CGFloat = 0
    @Published var waveformTheme: WaveformTheme = .standard
    @Published private(set) var lastError: UserPresentableError?
    @Published private(set) var captureProgress: Double = 0
    @Published private(set) var lastExportResult: ExportResult?

    private let service: AcquisitionServing
    private let documentStore: SessionDocumentStore
    private var currentCaptureSummary: CaptureSessionSummary?

    init(service: AcquisitionServing, documentStore: SessionDocumentStore) {
        self.service = service
        self.documentStore = documentStore
        self.recentSessions = documentStore.recentSessionURLs()
    }

    static func live() -> AppModel {
        AppModel(service: AcquisitionServiceFactory.live(), documentStore: SessionDocumentStore())
    }

    var isDemoModeEnabled: Bool {
        BuildFlags.demoModeEnabled
    }

    var statusPresentation: AppStatusPresentation {
        appState.presentation
    }

    var canStartCapture: Bool {
        appState == .ready || appState == .captureComplete
    }

    var canStopCapture: Bool {
        appState == .capturing || appState == .armingCapture || appState == .processingCapture
    }

    func handleLaunch() async {
        log(category: "state", message: "App launched")
        helperDiagnostics = await service.getAppDiagnostics()
        availableDecoders = await service.listAvailableDecoders()
        selectedDecoderID = availableDecoders.first?.id
        if BuildFlags.demoModeEnabled {
            await service.setScenario(selectedScenario)
        }
        await refreshDevices()
    }

    func refreshDevices() async {
        transition(to: .detectingDevice)

        do {
            let devices = try await service.scanDevices()
            recentSessions = documentStore.recentSessionURLs()

            guard let device = devices.first else {
                connectedDevice = nil
                transition(to: .idleNoDevice)
                return
            }

            connectedDevice = try await service.connect(deviceID: device.id)
            transition(to: .deviceFoundCheckingMode)

            if device.requiresRuntimeFirmware {
                await prepareConnectedDevice()
            } else {
                captureConfiguration.channelCount = device.channelCount
                captureConfiguration.sampleRateMHz = min(captureConfiguration.sampleRateMHz, device.supportedSampleRatesMHz.max() ?? captureConfiguration.sampleRateMHz)
                transition(to: .ready)
            }
        } catch {
            handle(error: error, fatal: false)
        }
    }

    func prepareConnectedDevice() async {
        guard let device = connectedDevice else { return }

        do {
            let stream = try await service.prepareDevice(deviceID: device.id)

            for try await event in stream {
                switch event {
                case .devicePreparing(let message):
                    transition(to: .uploadingFirmware)
                    log(category: "prepare", message: message)
                case .firmwareUploadProgress(let progress):
                    transition(to: .uploadingFirmware)
                    captureProgress = progress
                    log(category: "prepare", message: "Firmware upload progress \(Int(progress * 100))%")
                case .waitingForReenumeration:
                    transition(to: .waitingForReenumeration)
                    log(category: "prepare", message: "Waiting for expected FX2 re-enumeration")
                case .deviceReady(let readyDevice):
                    connectedDevice = readyDevice
                    captureConfiguration.channelCount = readyDevice.channelCount
                    transition(to: .ready)
                }
            }
        } catch {
            handle(error: error, fatal: false)
        }
    }

    func startCapture() async {
        guard canStartCapture else { return }
        guard validateConfiguration() else { return }

        transition(to: .armingCapture)
        captureProgress = 0

        do {
            let summary = try await service.startCapture(config: captureConfiguration)
            currentCaptureSummary = summary
            currentSession = CaptureSession(
                id: summary.id,
                title: summary.deviceName,
                source: .liveCapture,
                createdAt: summary.startedAt,
                sampleRateHz: summary.configuration.sampleRateMHz * 1_000_000,
                channelCount: summary.configuration.channelCount,
                channelLabels: DeviceProfile.weActLogicAnalyzerV1.preferredChannelLabels,
                triggerSampleIndex: nil,
                samples: [],
                cursorSamples: [],
                selectedRangeLowerBound: nil,
                selectedRangeUpperBound: nil,
                annotations: [],
                activeDecoders: []
            )

            transition(to: .capturing)

            let stream = try await service.subscribeToCaptureStream(sessionID: summary.id)
            for try await event in stream {
                switch event {
                case .header(let channelCount, let sampleRateHz):
                    currentSession?.channelCount = channelCount
                    currentSession?.sampleRateHz = sampleRateHz
                case .progress(let progress):
                    captureProgress = progress
                case .logicChunk(let chunk):
                    currentSession?.samples.append(contentsOf: chunk.samples)
                case .triggerObserved(let sampleIndex):
                    currentSession?.triggerSampleIndex = sampleIndex
                case .captureEnded:
                    transition(to: .processingCapture)
                }
            }

            finalizeCurrentSession(source: .liveCapture)
            transition(to: .captureComplete)
        } catch {
            finalizeCurrentSession(source: .liveCapture)
            handle(error: error, fatal: false)
        }
    }

    func stopCapture() async {
        guard let sessionID = currentCaptureSummary?.id else { return }
        transition(to: .stoppingCapture)

        do {
            try await service.stopCapture(sessionID: sessionID)
        } catch {
            handle(error: error, fatal: false)
        }
    }

    func loadDemoCapture() async {
        guard BuildFlags.demoModeEnabled else {
            handle(error: UserPresentableError(
                title: "Demo mode unavailable",
                body: "This build of LogicFlow is configured for real hardware use only.",
                primaryAction: "Reconnect",
                secondaryAction: "Show Details",
                diagnostics: "loadDemoCapture() called while LOGICFLOW_DEMO_MODE is disabled"
            ), fatal: false)
            return
        }

        do {
            currentSession = try await service.loadDemoCapture()
            currentSession?.source = .demo
            zoomToFit()
            transition(to: .captureComplete)
            log(category: "session", message: "Loaded bundled demo capture")
        } catch {
            handle(error: error, fatal: false)
        }
    }

    func saveSession() {
        guard let session = currentSession else { return }

        let panel = NSSavePanel()
        panel.allowedContentTypes = [.json]
        panel.nameFieldStringValue = documentStore.defaultSaveURL(for: session).lastPathComponent

        if panel.runModal() == .OK, let url = panel.url {
            do {
                try documentStore.save(session: session, to: url)
                recentSessions = documentStore.recentSessionURLs()
                log(category: "session", message: "Saved session to \(url.path)")
            } catch {
                handle(error: error, fatal: false)
            }
        }
    }

    func openSession() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        panel.canChooseFiles = true
        panel.canChooseDirectories = false

        if panel.runModal() == .OK, let url = panel.url {
            do {
                currentSession = try documentStore.load(from: url)
                zoomToFit()
                recentSessions = documentStore.recentSessionURLs()
                transition(to: .captureComplete)
                log(category: "session", message: "Opened session from \(url.path)")
            } catch {
                handle(error: error, fatal: false)
            }
        }
    }

    func reopenRecentSession(_ url: URL) {
        do {
            currentSession = try documentStore.load(from: url)
            recentSessions = documentStore.recentSessionURLs()
            zoomToFit()
            transition(to: .captureComplete)
        } catch {
            handle(error: error, fatal: false)
        }
    }

    func exportCurrentSession(format: ExportFormat) async {
        guard let session = currentSession else { return }

        let panel = NSSavePanel()
        panel.allowedContentTypes = format == .csv ? [.commaSeparatedText] : [.data]
        panel.nameFieldStringValue = "\(session.title).\(format.pathExtension)"

        guard panel.runModal() == .OK, let url = panel.url else { return }

        do {
            lastExportResult = try await service.exportCapture(session: session, exportConfig: ExportConfiguration(format: format), destinationURL: url)
            log(category: "export", message: "Exported \(format.rawValue.uppercased()) to \(url.path)")
        } catch {
            handle(error: error, fatal: false)
        }
    }

    func toggleSecondaryPanel() {
        showsSecondaryPanel.toggle()
    }

    func setScenario(_ scenario: MockDeviceScenario) async {
        guard BuildFlags.demoModeEnabled else { return }
        selectedScenario = scenario
        await service.setScenario(scenario)
        log(category: "mock", message: "Switched scenario to \(scenario.title)")
        await refreshDevices()
    }

    func zoomToFit() {
        guard let session = currentSession else { return }
        viewportStartSample = 0
        visibleSampleCount = max(session.totalSamples, 1)
        verticalScrollOffset = 0
    }

    func zoomIn() {
        guard let session = currentSession else { return }
        visibleSampleCount = max(32, visibleSampleCount / 2)
        viewportStartSample = min(viewportStartSample, max(session.totalSamples - visibleSampleCount, 0))
    }

    func zoomOut() {
        guard let session = currentSession else { return }
        visibleSampleCount = min(max(session.totalSamples, visibleSampleCount * 2), max(session.totalSamples, 32))
    }

    func addCursorAtCenter() {
        guard var session = currentSession else { return }
        let center = viewportStartSample + visibleSampleCount / 2
        session.cursorSamples.append(center)
        session.cursorSamples.sort()
        currentSession = session
    }

    func removeCursor(at index: Int) {
        guard var session = currentSession, session.cursorSamples.indices.contains(index) else { return }
        session.cursorSamples.remove(at: index)
        currentSession = session
    }

    func updateCursor(at index: Int, sample: Int) {
        guard var session = currentSession, session.cursorSamples.indices.contains(index) else { return }
        session.cursorSamples[index] = max(min(sample, max(session.totalSamples - 1, 0)), 0)
        session.cursorSamples.sort()
        currentSession = session
    }

    func updateSelection(range: ClosedRange<Int>?) {
        guard var session = currentSession else { return }
        session.selectedRangeLowerBound = range?.lowerBound
        session.selectedRangeUpperBound = range?.upperBound
        currentSession = session
    }

    func updateViewport(startSample: Int, visibleSampleCount: Int) {
        guard let session = currentSession else { return }
        let clampedVisible = max(16, min(visibleSampleCount, max(session.totalSamples, 16)))
        let maxStart = max(session.totalSamples - clampedVisible, 0)
        viewportStartSample = min(max(startSample, 0), maxStart)
        self.visibleSampleCount = clampedVisible
    }

    func updateVerticalScrollOffset(_ offset: CGFloat) {
        verticalScrollOffset = max(offset, 0)
    }

    func setSelectedChannel(_ index: Int) {
        selectedChannelIndex = index
    }

    func renameChannel(_ index: Int, to name: String) {
        guard var session = currentSession, session.channelLabels.indices.contains(index) else { return }
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        session.channelLabels[index] = trimmed.isEmpty ? "D\(index)" : trimmed
        currentSession = session
    }

    func autoMapSelectedDecoder() -> DecoderConfiguration? {
        guard let session = currentSession,
              let decoderID = selectedDecoderID,
              let descriptor = availableDecoders.first(where: { $0.id == decoderID }) else {
            return nil
        }

        var channelMap: [DecoderChannelRole: Int] = [:]
        let labels = session.channelLabels.map { $0.lowercased() }

        for role in descriptor.requiredChannels + descriptor.optionalChannels {
            if let index = labels.enumerated().first(where: { _, label in
                role.channelHints.contains { label.contains($0) }
            })?.offset {
                channelMap[role] = index
            }
        }

        if channelMap.isEmpty {
            switch decoderID {
            case "i2c":
                channelMap[.scl] = 0
                channelMap[.sda] = 1
            case "spi":
                channelMap[.clk] = 0
                channelMap[.mosi] = 1
                channelMap[.miso] = 2
                channelMap[.cs] = 3
            case "uart":
                channelMap[.rx] = 0
                channelMap[.tx] = 1
            default:
                break
            }
        }

        return DecoderConfiguration(decoderID: decoderID, channelMap: channelMap)
    }

    func runSelectedDecoder() async {
        guard let session = currentSession,
              let config = autoMapSelectedDecoder() else { return }

        guard let descriptor = availableDecoders.first(where: { $0.id == config.decoderID }) else { return }
        let missing = descriptor.requiredChannels.filter { config.channelMap[$0] == nil }
        guard missing.isEmpty else {
            handle(error: UserPresentableError(
                title: "Decoder mapping incomplete",
                body: "Rename or assign channels so \(descriptor.displayName) can find \(missing.map(\.title).joined(separator: ", ")).",
                primaryAction: "Review Channels",
                secondaryAction: nil,
                diagnostics: "Missing roles: \(missing.map(\.rawValue).joined(separator: ","))"
            ), fatal: false)
            return
        }

        do {
            let annotations = try await service.runDecoder(sessionID: session.id, decoderConfig: config)
            guard var updatedSession = currentSession else { return }
            updatedSession.annotations.removeAll { $0.decoderID == config.decoderID }
            updatedSession.annotations.append(contentsOf: annotations)
            updatedSession.annotations.sort { $0.startSample < $1.startSample }
            updatedSession.activeDecoders.removeAll { $0.decoderID == config.decoderID }
            updatedSession.activeDecoders.append(config)
            currentSession = updatedSession
            log(category: "decode", message: "Ran decoder \(config.decoderID) with \(annotations.count) annotations")
        } catch {
            handle(error: error, fatal: false)
        }
    }

    private func finalizeCurrentSession(source: SessionSource) {
        currentCaptureSummary = nil
        guard var session = currentSession else { return }
        session.source = source
        if session.cursorSamples.isEmpty, session.totalSamples > 0 {
            session.cursorSamples = [session.totalSamples / 4, session.totalSamples / 2]
        }
        currentSession = session
        zoomToFit()
    }

    private func validateConfiguration() -> Bool {
        let maxRate = captureConfiguration.channelCount > 8 ? 12 : 24
        guard captureConfiguration.sampleRateMHz <= maxRate else {
            handle(error: UserPresentableError(
                title: "Invalid sample rate",
                body: "This FX2LAFW profile supports up to \(maxRate) MHz for the selected channel width.",
                primaryAction: "Adjust Rate",
                secondaryAction: nil,
                diagnostics: "UI validation rejected sample rate \(captureConfiguration.sampleRateMHz) MHz"
            ), fatal: false)
            return false
        }
        return true
    }

    private func handle(error: Error, fatal: Bool) {
        let presentable: UserPresentableError

        if let error = error as? UserPresentableError {
            presentable = error
        } else {
            presentable = UserPresentableError(
                title: fatal ? "Unexpected fatal error" : "Something went wrong",
                body: fatal ? "LogicFlow cannot continue until the helper is restarted." : "The requested action did not finish. You can retry immediately.",
                primaryAction: fatal ? "Reconnect" : "Retry",
                secondaryAction: "Show Details",
                diagnostics: String(describing: error)
            )
        }

        lastError = presentable
        log(category: "error", message: "\(presentable.title): \(presentable.diagnostics)")
        transition(to: fatal ? .errorFatal : .errorRecoverable)
    }

    private func transition(to state: LogicFlowAppState) {
        appState = state
        log(category: "state", message: "Transitioned to \(state.rawValue)")
    }

    private func log(category: String, message: String) {
        diagnostics.insert(DiagnosticsEntry(timestamp: Date(), category: category, message: message), at: 0)
        diagnostics = Array(diagnostics.prefix(200))
    }
}
