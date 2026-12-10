import AppKit
import Combine
import Foundation
import OSLog
import SwiftUI
import UniformTypeIdentifiers

/// One capture kept in memory so a new capture never silently replaces the previous one.
struct CaptureHistoryEntry: Identifiable, Equatable {
    var session: CaptureSession
    var savedURL: URL?

    var id: UUID { session.id }
}

/// Short-lived confirmation shown in the capture strip, e.g. after an export.
struct StatusMessage: Identifiable, Equatable {
    let id = UUID()
    let text: String
    let revealURL: URL?
}

@MainActor
final class AppModel: ObservableObject {
    @Published private(set) var appState: LogicFlowAppState = .launching {
        didSet {
            if !appState.isError {
                activeProblem = nil
            }
        }
    }
    @Published private(set) var connectedDevice: DeviceSummary?
    @Published private(set) var currentSession: CaptureSession? {
        didSet {
            syncCurrentSessionIntoHistory()
            if oldValue?.id != currentSession?.id {
                refreshProtocolSuggestions()
                endComparison()
            } else if comparison?.alignment == .firstCursor, oldValue?.cursorSamples.first != currentSession?.cursorSamples.first {
                updateComparison(alignment: .firstCursor, revealFirst: false)
            }
        }
    }
    /// The capture drawn under the current one, and where the two differ.
    @Published var comparison: CaptureComparison?
    /// The capture being compared with, kept to line it up again at another anchor.
    var comparisonReference: CaptureSession?
    /// The comparison being computed; replaced when the alignment or cursor changes again.
    var comparisonTask: Task<Void, Never>?
    /// Comparisons computed so far; tests check that a cursor drag computes once.
    var comparisonComputations = 0
    /// Asks the waveform to render itself as a PNG; see `WaveformImageRequest`.
    @Published var waveformImageRequest: WaveformImageRequest?
    /// Decodes the current capture looks like it carries, from `ProtocolDetector`.
    @Published var protocolSuggestions: [ProtocolSuggestion] = []
    /// Record until the user stops (or the stop condition matches), up to the sample budget.
    @Published var recordsUntilStopped = false
    /// Ends the next captures early when their live decode matches.
    @Published var captureStopCondition: CaptureStopCondition?
    /// The match that ended the last capture, revealed once it is complete.
    var matchedStopRange: Range<Int>?
    /// Sessions whose suggestions the user dismissed.
    @Published var dismissedSuggestionSessionIDs: Set<UUID> = []
    var protocolDetectionTask: Task<Void, Never>?
    @Published private(set) var helperDiagnostics = HelperDiagnostics(protocolVersion: 1, backendName: "Loading", firmwareSearchPaths: [], buildDescription: "")
    @Published private(set) var diagnostics: [DiagnosticsEntry] = []
    @Published private(set) var recentSessions: [URL] = []
    @Published private(set) var availableDecoders: [DecoderDescriptor] = []
    @Published var selectedDecoderID: String?
    @Published var showsSecondaryPanel = false
    /// The decoded-data panel under the waveform: transactions, terminal, search.
    @Published var isDataPanelVisible = false
    @Published var dataSearchText = "" {
        didSet { if dataSearchText != oldValue { searchHitPosition = nil } }
    }
    @Published var selectedTransactionID: DecodedTransaction.ID?
    /// Bumped by Find (⌘F) so the panel's search field takes the focus.
    @Published private(set) var searchFocusRequest = 0
    func requestSearchFocus() { searchFocusRequest += 1 }
    /// Bumped when a decoded event is shown, so the waveform scrolls its decoder lanes into view.
    @Published private(set) var decoderLaneRevealRequest = 0
    func revealDecoderLanes() { decoderLaneRevealRequest += 1 }
    /// Which search hit ⌘G last showed.
    @Published var searchHitPosition: Int?
    var transactionCache: (key: TransactionCacheKey, transactions: [DecodedTransaction])?
    var searchCache: (key: TransactionCacheKey, query: String, hits: [Int])?
    @Published var selectedScenario: MockDeviceScenario = .needsFirmware
    @Published var captureConfiguration: CaptureConfiguration = .default
    @Published var selectedChannelIndex: Int = 0
    @Published var viewportStartSample: Int = 0
    @Published var visibleSampleCount: Int = 2_048
    @Published var verticalScrollOffset: CGFloat = 0
    @Published var waveformTheme: WaveformTheme = .standard
    @Published private(set) var lastError: UserPresentableError?
    /// The error that put the app into an error state. Stays until the state recovers,
    /// so the status strip can keep explaining it after the alert is closed.
    @Published private(set) var activeProblem: UserPresentableError?
    @Published private(set) var captureProgress: Double = 0
    @Published private(set) var lastExportResult: ExportResult?
    @Published private(set) var captureHistory: [CaptureHistoryEntry] = []
    @Published private(set) var unsavedSessionIDs: Set<UUID> = []
    @Published private(set) var isWaitingForTrigger = false
    @Published private(set) var statusMessage: StatusMessage?
    /// Channel whose name is being edited in the channel list.
    @Published var renamingChannelIndex: Int?
    @Published var isDecoderSetupPresented = false
    @Published var decoderDraft: DecoderConfiguration?
    /// True while a decoder runs in the helper.
    @Published private(set) var isDecoding = false
    /// Incremented when the capture settings should take keyboard focus.
    @Published private(set) var captureSettingsFocusRequest = 0

    weak var undoManager: UndoManager?

    let service: AcquisitionServing
    let documentStore: SessionDocumentStore
    private var currentCaptureSummary: CaptureSessionSummary?
    private var statusMessageTask: Task<Void, Never>?
    private let logger = Logger(subsystem: "de.unsou.LogicFlow", category: "AppModel")

    /// Captures kept in memory, newest first.
    static let historyLimit = 8
    /// Total samples kept across the history (~100 MB).
    static let historySampleBudget = 50_000_000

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

    var isBusyCapturing: Bool {
        switch appState {
        case .armingCapture, .capturing, .stoppingCapture, .processingCapture:
            return true
        default:
            return false
        }
    }

    var isPreparingAnalyzer: Bool {
        switch appState {
        case .launching, .detectingDevice, .deviceFoundCheckingMode, .uploadingFirmware, .waitingForReenumeration:
            return true
        default:
            return false
        }
    }

    var currentSessionIsUnsaved: Bool {
        guard let id = currentSession?.id else { return false }
        return unsavedSessionIDs.contains(id)
    }

    var hasUnsavedCaptures: Bool {
        !unsavedSessionIDs.isEmpty
    }

    var currentSessionSavedURL: URL? {
        guard let id = currentSession?.id else { return nil }
        return captureHistory.first(where: { $0.id == id })?.savedURL
    }

    var channelLabels: [String] {
        if let labels = currentSession?.channelLabels, !labels.isEmpty {
            return labels
        }
        return Array(DeviceProfile.weActLogicAnalyzerV1.preferredChannelLabels.prefix(captureConfiguration.channelCount))
    }

    // MARK: Status text

    /// One-line title for the capture strip.
    var statusTitle: String {
        if appState.isError, let activeProblem {
            return activeProblem.title
        }
        if isWaitingForTrigger {
            return "Waiting for trigger"
        }
        return statusPresentation.title
    }

    /// Second line of the capture strip: information the title does not already say.
    var statusDetail: String {
        switch appState {
        case .ready:
            return configurationSummary
        case .capturing:
            if isWaitingForTrigger {
                return "\(captureConfiguration.trigger.kind.title) on \(channelName(captureConfiguration.trigger.channel))"
            }
            let remaining = Double(captureConfiguration.expectedSampleCount) * (1 - captureProgress) / Double(max(captureConfiguration.sampleRateHz, 1))
            return remaining > 0.5 ? "About \(Self.durationText(seconds: remaining)) left" : statusPresentation.body
        case .captureComplete:
            if let session = currentSession {
                return "\(Self.groupedNumber(session.totalSamples)) samples · \(Self.durationText(seconds: session.durationSeconds))"
            }
            return configurationSummary
        case .errorRecoverable, .errorFatal:
            return statusPresentation.body
        default:
            return statusPresentation.body
        }
    }

    var configurationSummary: String {
        let config = captureConfiguration
        let length: String
        switch config.captureLimit.mode {
        case .durationMilliseconds:
            length = "\(Self.groupedNumber(config.captureLimit.value)) ms"
        case .sampleCount:
            length = "\(Self.groupedNumber(config.captureLimit.value)) samples"
        }
        var parts = ["\(config.sampleRateMHz) MHz", length, "\(config.channelCount) channels"]
        if config.trigger.isEdgeTrigger {
            parts.append("\(config.trigger.kind.title.lowercased()) on \(channelName(config.trigger.channel))")
        }
        return parts.joined(separator: " · ")
    }

    func channelName(_ index: Int) -> String {
        let labels = channelLabels
        return labels.indices.contains(index) ? labels[index] : "D\(index)"
    }

    // MARK: Device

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
        switch appState {
        case .armingCapture, .capturing, .processingCapture, .stoppingCapture:
            log(category: "state", message: "Ignored refresh while capture was active")
            return
        default:
            break
        }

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
                transition(to: readyState)
            }
        } catch {
            handle(error: error, fatal: false)
        }
    }

    /// After the analyzer becomes ready, keep showing a finished capture as finished.
    private var readyState: LogicFlowAppState {
        currentSession.map { !$0.samples.isEmpty } == true ? .captureComplete : .ready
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
                    transition(to: readyState)
                }
            }
        } catch {
            handle(error: error, fatal: false)
        }
    }

    // MARK: Capture

    func startCapture() async {
        guard canStartCapture else { return }
        guard validateConfiguration() else { return }

        let clamped = captureConfiguration.clampedForCapture
        if clamped != captureConfiguration {
            captureConfiguration = clamped
        }
        var config = clamped
        if recordsUntilStopped {
            // The budget: as many samples as one capture may hold in memory.
            config.captureLimit = CaptureLimit(mode: .sampleCount, value: CaptureConfiguration.maximumSampleCount)
        }
        matchedStopRange = nil
        var liveDecode: LiveDecodeRun?

        transition(to: .armingCapture)
        captureProgress = 0

        do {
            let summary = try await service.startCapture(config: config)
            currentCaptureSummary = summary
            let previousLabels = currentSession?.channelLabels
            let labels = previousLabels?.count == summary.configuration.channelCount
                ? previousLabels!
                : Array(DeviceProfile.weActLogicAnalyzerV1.preferredChannelLabels.prefix(summary.configuration.channelCount))
            let session = CaptureSession(
                id: summary.id,
                title: Self.captureTitle(for: summary.startedAt),
                source: .liveCapture,
                createdAt: summary.startedAt,
                sampleRateHz: summary.configuration.sampleRateMHz * 1_000_000,
                channelCount: summary.configuration.channelCount,
                channelLabels: labels,
                triggerSampleIndex: nil,
                trigger: summary.configuration.trigger,
                samples: [],
                cursorSamples: [],
                selectedRangeLowerBound: nil,
                selectedRangeUpperBound: nil,
                annotations: [],
                activeDecoders: []
            )
            addToHistory(session, savedURL: nil)
            unsavedSessionIDs.insert(session.id)
            currentSession = session
            isWaitingForTrigger = summary.configuration.trigger.isEdgeTrigger

            liveDecode = await startLiveDecode(for: session)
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
                    liveDecode?.continuation.yield(chunk.samples)
                case .triggerObserved(let sampleIndex):
                    currentSession?.triggerSampleIndex = sampleIndex
                    isWaitingForTrigger = false
                case .captureEnded:
                    isWaitingForTrigger = false
                    transition(to: .processingCapture)
                }
            }

            await finishLiveDecode(liveDecode)
            finalizeCurrentSession(source: .liveCapture)
            transition(to: .captureComplete)
            revealStopMatch()
        } catch {
            await finishLiveDecode(liveDecode)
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
                body: "This build of LogicFlow works with a connected analyzer only.",
                primaryAction: "OK",
                diagnostics: "loadDemoCapture() called while LOGICFLOW_DEMO_MODE is disabled",
                recoveryAction: .dismiss
            ), fatal: false)
            return
        }

        do {
            var session = try await service.loadDemoCapture()
            session.source = .demo
            addToHistory(session, savedURL: nil)
            currentSession = session
            zoomToFit()
            transition(to: .captureComplete)
            log(category: "session", message: "Loaded bundled demo capture")
        } catch {
            handle(error: error, fatal: false)
        }
    }

    // MARK: Capture history

    func showCapture(_ id: UUID) {
        guard !isBusyCapturing, let entry = captureHistory.first(where: { $0.id == id }) else { return }
        currentSession = entry.session
        zoomToFit()
        if appState == .ready {
            transition(to: .captureComplete)
        }
    }

    func showPreviousCapture() {
        guard let index = currentHistoryIndex, index + 1 < captureHistory.count else { return }
        showCapture(captureHistory[index + 1].id)
    }

    func showNextCapture() {
        guard let index = currentHistoryIndex, index > 0 else { return }
        showCapture(captureHistory[index - 1].id)
    }

    var canShowPreviousCapture: Bool {
        guard !isBusyCapturing, let index = currentHistoryIndex else { return false }
        return index + 1 < captureHistory.count
    }

    var canShowNextCapture: Bool {
        guard !isBusyCapturing, let index = currentHistoryIndex else { return false }
        return index > 0
    }

    private var currentHistoryIndex: Int? {
        guard let id = currentSession?.id else { return nil }
        return captureHistory.firstIndex(where: { $0.id == id })
    }

    private func addToHistory(_ session: CaptureSession, savedURL: URL?) {
        captureHistory.removeAll { $0.id == session.id }
        captureHistory.insert(CaptureHistoryEntry(session: session, savedURL: savedURL), at: 0)
        trimHistory()
    }

    /// Drops the oldest captures once the history is too long or too large.
    /// Saved captures go first because they can be reopened from disk.
    private func trimHistory() {
        func totalSamples() -> Int { captureHistory.reduce(0) { $0 + $1.session.totalSamples } }

        while captureHistory.count > Self.historyLimit || (captureHistory.count > 1 && totalSamples() > Self.historySampleBudget) {
            let currentID = currentSession?.id
            let removable = captureHistory.indices.reversed().filter { captureHistory[$0].id != currentID && captureHistory[$0].id != captureHistory.first?.id }
            guard let victim = removable.first(where: { !unsavedSessionIDs.contains(captureHistory[$0].id) }) ?? removable.first else { break }
            let removed = captureHistory.remove(at: victim)
            if unsavedSessionIDs.remove(removed.id) != nil {
                log(category: "session", message: "Dropped unsaved capture \(removed.session.title) from history (memory budget)")
            }
        }
    }

    private func syncCurrentSessionIntoHistory() {
        guard let session = currentSession, let index = captureHistory.firstIndex(where: { $0.id == session.id }) else { return }
        captureHistory[index].session = session
        if session.totalSamples > 0, isBusyCapturing == false {
            trimHistory()
        }
    }

    private func markDirty() {
        guard let session = currentSession, session.source != .demo else { return }
        unsavedSessionIDs.insert(session.id)
    }

    // MARK: Files

    /// Saves in place when the capture already has a file, otherwise asks where to save it.
    func saveSession() {
        if let url = currentSessionSavedURL {
            save(to: url)
        } else {
            saveSessionAs()
        }
    }

    func saveSessionAs() {
        guard let session = currentSession else { return }

        let panel = NSSavePanel()
        panel.allowedContentTypes = [.logicFlowSession]
        panel.nameFieldStringValue = documentStore.defaultSaveURL(for: session).lastPathComponent

        if panel.runModal() == .OK, let url = panel.url {
            save(to: url)
        }
    }

    @discardableResult
    private func save(to url: URL) -> Bool {
        guard let session = currentSession else { return false }
        do {
            try documentStore.save(session: session, to: url)
            recentSessions = documentStore.recentSessionURLs()
            unsavedSessionIDs.remove(session.id)
            if let index = captureHistory.firstIndex(where: { $0.id == session.id }) {
                captureHistory[index].savedURL = url
            }
            showStatusMessage("Saved \(url.lastPathComponent)", revealURL: url)
            log(category: "session", message: "Saved session to \(url.path)")
            return true
        } catch {
            handle(error: error, fatal: false)
            return false
        }
    }

    func openSession() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.logicFlowSession, .json]
        panel.canChooseFiles = true
        panel.canChooseDirectories = false

        if panel.runModal() == .OK, let url = panel.url {
            reopenRecentSession(url)
        }
    }

    func reopenRecentSession(_ url: URL) {
        guard !isBusyCapturing else { return }
        do {
            let session = try documentStore.load(from: url)
            addToHistory(session, savedURL: url)
            unsavedSessionIDs.remove(session.id)
            currentSession = session
            recentSessions = documentStore.recentSessionURLs()
            zoomToFit()
            if !appState.isError, appState != .idleNoDevice, !isPreparingAnalyzer {
                transition(to: .captureComplete)
            }
            log(category: "session", message: "Opened session from \(url.path)")
        } catch {
            handle(error: UserPresentableError(
                title: "Could not open \(url.lastPathComponent)",
                body: "The file is not a LogicFlow session or is damaged.",
                primaryAction: "OK",
                diagnostics: String(describing: error),
                recoveryAction: .dismiss
            ), fatal: false)
        }
    }

    func exportCurrentSession(format: ExportFormat? = nil) async {
        guard let session = currentSession else { return }

        let panel = NSSavePanel()
        let accessory = ExportFormatAccessory(panel: panel, initialFormat: format ?? .csv)
        panel.accessoryView = accessory.view
        panel.nameFieldStringValue = session.title.replacingOccurrences(of: ":", with: "-")

        let response = panel.runModal()
        guard response == .OK, let url = panel.url else { return }
        let chosenFormat = accessory.selectedFormat

        do {
            lastExportResult = try await service.exportCapture(session: session, exportConfig: ExportConfiguration(format: chosenFormat), destinationURL: url)
            showStatusMessage("Exported \(url.lastPathComponent)", revealURL: url)
            log(category: "export", message: "Exported \(chosenFormat.rawValue.uppercased()) to \(url.path)")
        } catch {
            handle(error: UserPresentableError(
                title: "Export failed",
                body: "LogicFlow could not write \(url.lastPathComponent). Choose another folder and try again.",
                primaryAction: "OK",
                diagnostics: String(describing: error),
                recoveryAction: .dismiss
            ), fatal: false)
        }
    }

    func showStatusMessage(_ text: String, revealURL: URL? = nil) {
        statusMessage = StatusMessage(text: text, revealURL: revealURL)
        statusMessageTask?.cancel()
        statusMessageTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(8))
            guard !Task.isCancelled else { return }
            self?.statusMessage = nil
        }
    }

    func dismissStatusMessage() {
        statusMessageTask?.cancel()
        statusMessage = nil
    }

    func revealInFinder(_ url: URL) {
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    // MARK: Panels and demo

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

    // MARK: Viewport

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

    func zoomToSelection() {
        guard let range = currentSession?.selectedRange else { return }
        show(range: range.lowerBound..<(range.upperBound + 1), margin: 0.05)
    }

    /// Moves the viewport so `range` is visible with some context on both sides.
    func show(range: Range<Int>, margin: Double = 0.25) {
        guard let session = currentSession, session.totalSamples > 0 else { return }
        let length = max(range.count, 16)
        let padding = Int(Double(length) * margin)
        let visible = min(length + padding * 2, session.totalSamples)
        updateViewport(startSample: range.lowerBound - padding, visibleSampleCount: visible)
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

    // MARK: Cursors and selection (undoable)

    func addCursorAtCenter() {
        addCursor(at: viewportStartSample + visibleSampleCount / 2)
    }

    func addCursor(at sample: Int) {
        guard var session = currentSession else { return }
        registerSessionUndo("Add Cursor")
        session.cursorSamples.append(max(min(sample, max(session.totalSamples - 1, 0)), 0))
        session.cursorSamples.sort()
        currentSession = session
        markDirty()
    }

    func removeCursor(at index: Int) {
        guard var session = currentSession, session.cursorSamples.indices.contains(index) else { return }
        registerSessionUndo("Remove Cursor")
        session.cursorSamples.remove(at: index)
        currentSession = session
        markDirty()
    }

    /// Call once when a cursor drag begins so the whole drag undoes in one step.
    func beginCursorDrag() {
        registerSessionUndo("Move Cursor")
    }

    func updateCursor(at index: Int, sample: Int) {
        guard var session = currentSession, session.cursorSamples.indices.contains(index) else { return }
        session.cursorSamples[index] = max(min(sample, max(session.totalSamples - 1, 0)), 0)
        session.cursorSamples.sort()
        currentSession = session
        markDirty()
    }

    /// Draws annotations of a live decode in the waveform while the capture still runs.
    func showLiveAnnotations(_ annotations: [DecoderAnnotation], sessionID: UUID) {
        guard !annotations.isEmpty, var session = currentSession, session.id == sessionID else { return }
        session.annotations.append(contentsOf: annotations)
        currentSession = session
    }

    /// Replaces the decoded data of `config` and the decoders stacked on it.
    func storeDecodedData(_ annotations: [DecoderAnnotation], for config: DecoderConfiguration, sessionID: UUID) {
        guard var session = currentSession, session.id == sessionID else { return }
        let replaced = Set(config.decoderIDs)
        session.annotations.removeAll { replaced.contains($0.decoderID) }
        session.annotations.append(contentsOf: annotations)
        session.annotations.sort { $0.startSample < $1.startSample }
        session.activeDecoders.removeAll { $0.decoderID == config.decoderID }
        session.activeDecoders.append(config)
        currentSession = session
    }

    func updateSelection(range: ClosedRange<Int>?) {
        guard var session = currentSession else { return }
        session.selectedRangeLowerBound = range?.lowerBound
        session.selectedRangeUpperBound = range?.upperBound
        currentSession = session
    }

    private struct SessionEditSnapshot {
        let sessionID: UUID
        let cursorSamples: [Int]
        let channelLabels: [String]
        let annotations: [DecoderAnnotation]
        let activeDecoders: [DecoderConfiguration]
    }

    private func registerSessionUndo(_ actionName: String) {
        guard let undoManager, let session = currentSession else { return }
        let snapshot = SessionEditSnapshot(
            sessionID: session.id,
            cursorSamples: session.cursorSamples,
            channelLabels: session.channelLabels,
            annotations: session.annotations,
            activeDecoders: session.activeDecoders
        )
        undoManager.registerUndo(withTarget: self) { model in
            MainActor.assumeIsolated {
                model.restore(snapshot, actionName: actionName)
            }
        }
        undoManager.setActionName(actionName)
    }

    private func restore(_ snapshot: SessionEditSnapshot, actionName: String) {
        guard var session = currentSession, session.id == snapshot.sessionID else { return }
        registerSessionUndo(actionName)
        session.cursorSamples = snapshot.cursorSamples
        session.channelLabels = snapshot.channelLabels
        session.annotations = snapshot.annotations
        session.activeDecoders = snapshot.activeDecoders
        currentSession = session
        markDirty()
    }

    // MARK: Errors

    func dismissError() {
        lastError = nil
    }

    /// Runs what the error alert's primary button promises.
    func performRecovery(for error: UserPresentableError) async {
        lastError = nil
        switch error.resolvedRecoveryAction {
        case .reconnect:
            await refreshDevices()
        case .reviewDecoderChannels:
            beginDecoderSetup()
        case .adjustCaptureSettings:
            captureSettingsFocusRequest += 1
        case .dismiss:
            break
        }
    }

    func copyErrorDetails(_ error: UserPresentableError) {
        copyToPasteboard("\(error.title)\n\(error.body)\n\n\(error.diagnostics)\n\n\(diagnosticsReport())")
        showStatusMessage("Error details copied")
    }

    // MARK: Channels

    func setSelectedChannel(_ index: Int) {
        selectedChannelIndex = index
    }

    func beginRenamingChannel(_ index: Int) {
        guard currentSession?.channelLabels.indices.contains(index) == true else { return }
        selectedChannelIndex = index
        renamingChannelIndex = index
    }

    func renameChannel(_ index: Int, to name: String) {
        guard var session = currentSession, session.channelLabels.indices.contains(index) else { return }
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let newLabel = trimmed.isEmpty ? "D\(index)" : trimmed
        guard session.channelLabels[index] != newLabel else { return }
        registerSessionUndo("Rename Channel")
        session.channelLabels[index] = newLabel
        currentSession = session
        markDirty()
    }

    // MARK: Decoders

    /// Best guess for which channel carries each decoder role: renamed channels first,
    /// then the conventional order (D0, D1, …) for anything still missing.
    func autoMapSelectedDecoder() -> DecoderConfiguration? {
        guard let decoderID = selectedDecoderID else { return nil }
        return autoMap(decoderID: decoderID)
    }

    func autoMap(decoderID: String) -> DecoderConfiguration? {
        guard let session = currentSession,
              let descriptor = availableDecoders.first(where: { $0.id == decoderID }) else {
            return nil
        }

        var configuration = DecoderConfiguration(decoderID: decoderID, channelMap: [:], channels: [:])
        var used = Set<Int>()
        let labels = session.channelLabels.map { $0.lowercased() }

        for channel in descriptor.allChannels {
            if let index = labels.enumerated().first(where: { offset, label in
                !used.contains(offset) && channel.nameHints.contains { !$0.isEmpty && label.contains($0) }
            })?.offset {
                configuration.assign(channel.id, to: index)
                used.insert(index)
            }
        }

        // Required signals without a matching name take the conventional channel, else the next
        // free one. A decoder whose signals are all optional (UART: RX and TX) gets its first.
        let hasRequired = descriptor.allChannels.contains { $0.isRequired }
        let needsChannel: (DecoderChannelSpec) -> Bool = { channel in
            hasRequired ? channel.isRequired : channel.id == descriptor.allChannels.first?.id
        }
        for channel in descriptor.allChannels where needsChannel(channel) && configuration.assignments[channel.id] == nil && (hasRequired || configuration.assignments.isEmpty) {
            // A channel the user renamed belongs to another signal; take it only when nothing else is free.
            let renamed = Set(labels.indices.filter { labels[$0] != "d\($0)" })
            let conventional = DecoderChannelRole(rawValue: channel.id)?.fallbackChannel
            let candidate = conventional.flatMap { used.contains($0) || renamed.contains($0) ? nil : $0 }
                ?? (0..<session.channelCount).first { !used.contains($0) && !renamed.contains($0) }
                ?? (0..<session.channelCount).first { !used.contains($0) }
            if let candidate, candidate < session.channelCount {
                configuration.assign(channel.id, to: candidate)
                used.insert(candidate)
            }
        }

        return configuration
    }

    /// Opens the decoder setup with the best-guess channel mapping filled in.
    func beginDecoderSetup() {
        guard currentSession != nil else { return }
        let decoderID = selectedDecoderID ?? availableDecoders.first?.id
        guard let decoderID else { return }
        selectedDecoderID = decoderID
        decoderDraft = currentSession?.activeDecoders.first(where: { $0.decoderID == decoderID }) ?? autoMap(decoderID: decoderID)
        isDecoderSetupPresented = true
    }

    func selectDecoderInSetup(_ decoderID: String) {
        selectedDecoderID = decoderID
        decoderDraft = currentSession?.activeDecoders.first(where: { $0.decoderID == decoderID }) ?? autoMap(decoderID: decoderID)
    }

    func runSelectedDecoder() async {
        guard let config = autoMapSelectedDecoder() else { return }
        await runDecoder(config)
    }

    func runDecoder(_ config: DecoderConfiguration) async {
        guard let session = currentSession,
              let descriptor = availableDecoders.first(where: { $0.id == config.decoderID }) else { return }

        let missing = descriptor.allChannels.filter { $0.isRequired && config.assignments[$0.id] == nil }
        guard missing.isEmpty else {
            handle(error: UserPresentableError(
                title: "Choose channels for \(descriptor.displayName)",
                body: "Pick which channel carries \(missing.map(\.name).joined(separator: " and ")).",
                primaryAction: "Choose Channels",
                diagnostics: "Missing channels: \(missing.map(\.id).joined(separator: ","))",
                recoveryAction: .reviewDecoderChannels
            ), fatal: false)
            return
        }

        guard !config.assignments.isEmpty else {
            handle(error: UserPresentableError(
                title: "Choose channels for \(descriptor.displayName)",
                body: "Pick which channel carries at least one of its signals.",
                primaryAction: "Choose Channels",
                diagnostics: "No channel assigned",
                recoveryAction: .reviewDecoderChannels
            ), fatal: false)
            return
        }

        isDecoding = true
        defer { isDecoding = false }
        showStatusMessage("Decoding \(descriptor.displayName)…")

        do {
            let request = DecodeRequest(session: session, configuration: config, descriptor: descriptor, catalog: availableDecoders)
            let result = try await service.decode(session: session, request: request)
            let annotations = result.annotations
            let samples = session.samples, rate = session.sampleRateHz, labels = session.channelLabels
            let timing = await Task.detached(priority: .userInitiated) {
                TimingCheck.annotations(for: config, displayName: descriptor.displayName, samples: samples,
                                        sampleRateHz: rate, channelLabels: labels)
            }.value
            guard var updatedSession = currentSession, updatedSession.id == session.id else { return }
            registerSessionUndo("Decode \(descriptor.displayName)")
            // The previous run of this decoder may have had other decoders stacked on it.
            let replaced = Set(config.decoderIDs + (updatedSession.activeDecoders.first { $0.decoderID == config.decoderID }?.decoderIDs ?? []))
            updatedSession.annotations.removeAll { replaced.contains($0.decoderID) }
            updatedSession.annotations.append(contentsOf: annotations)
            updatedSession.annotations.append(contentsOf: timing)
            updatedSession.annotations.sort { $0.startSample < $1.startSample }
            updatedSession.activeDecoders.removeAll { $0.decoderID == config.decoderID }
            updatedSession.activeDecoders.append(config)

            // Name untouched channels after their signal, so the mapping stays visible.
            let names = Dictionary(uniqueKeysWithValues: descriptor.allChannels.map { ($0.id, $0.name) })
            for (channelID, channel) in config.assignments where updatedSession.channelLabels.indices.contains(channel) {
                if updatedSession.channelLabels[channel] == "D\(channel)" {
                    updatedSession.channelLabels[channel] = (names[channelID] ?? channelID).uppercased()
                }
            }

            currentSession = updatedSession
            markDirty()
            isDecoderSetupPresented = false
            if !annotations.isEmpty { isDataPanelVisible = true }
            if annotations.isEmpty {
                showStatusMessage("\(descriptor.displayName): nothing decoded on the chosen channels")
            } else {
                if let first = annotations.first {
                    focus(on: first)
                }
                let count = annotations.count.formatted()
                let warnings = timing.filter { $0.classID == TimingCheck.warningClassID }.count
                let warningText = warnings == 0 ? "" : ", \(warnings) timing warning\(warnings == 1 ? "" : "s")"
                showStatusMessage(result.truncated
                    ? "\(descriptor.displayName): stopped after \(count) events; select a shorter capture to decode the rest"
                    : "\(descriptor.displayName): \(count) event\(annotations.count == 1 ? "" : "s") decoded\(warningText)")
            }
            log(category: "decode", message: "Ran decoder \(config.decoderID) with \(annotations.count) annotations, truncated=\(result.truncated)")
        } catch {
            handle(error: error, fatal: false)
        }
    }

    /// Scrolls to a decoded event and selects it.
    func focus(on annotation: DecoderAnnotation) {
        revealDecoderLanes()
        updateSelection(range: annotation.startSample...max(annotation.endSample, annotation.startSample))
        show(range: annotation.startSample..<(max(annotation.endSample, annotation.startSample) + 1))
    }

    // MARK: Diagnostics

    func diagnosticsReport() -> String {
        let formatter = ISO8601DateFormatter()
        var lines: [String] = []
        let info = Bundle.main.infoDictionary
        lines.append("LogicFlow \(info?["CFBundleShortVersionString"] as? String ?? "?") (\(info?["CFBundleVersion"] as? String ?? "?"))")
        lines.append("macOS \(ProcessInfo.processInfo.operatingSystemVersionString)")
        lines.append("State: \(appState.rawValue)")
        lines.append("Device: \(connectedDevice.map { "\($0.displayName) [\($0.id)] status=\($0.status.rawValue)" } ?? "none")")
        lines.append("Capture settings: \(configurationSummary)")
        lines.append("Helper: \(helperDiagnostics.backendName), protocol \(helperDiagnostics.protocolVersion), \(helperDiagnostics.buildDescription)")
        lines.append("Firmware search paths:")
        lines.append(contentsOf: helperDiagnostics.firmwareSearchPaths.map { "  \($0)" })
        if let activeProblem {
            lines.append("Active problem: \(activeProblem.title) — \(activeProblem.diagnostics)")
        }
        lines.append("")
        lines.append("Recent events (newest first):")
        lines.append(contentsOf: diagnostics.prefix(80).map { "\(formatter.string(from: $0.timestamp)) [\($0.category)] \($0.message)" })
        return lines.joined(separator: "\n")
    }

    func copyDiagnostics() {
        copyToPasteboard(diagnosticsReport())
        showStatusMessage("Diagnostics copied to the clipboard")
    }

    private func copyToPasteboard(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    // MARK: Private

    private func finalizeCurrentSession(source: SessionSource) {
        currentCaptureSummary = nil
        isWaitingForTrigger = false
        guard var session = currentSession else { return }
        session.source = source
        if session.cursorSamples.isEmpty, session.totalSamples > 0 {
            session.cursorSamples = [session.totalSamples / 4, session.totalSamples / 2]
        }
        currentSession = session
        trimHistory()
        zoomToFit()
        refreshProtocolSuggestions()
    }

    private func validateConfiguration() -> Bool {
        let maxRate = captureConfiguration.channelCount > 8 ? 12 : 24
        guard captureConfiguration.sampleRateMHz <= maxRate else {
            handle(error: UserPresentableError(
                title: "Sample rate too high",
                body: "With \(captureConfiguration.channelCount) channels the analyzer records at most \(maxRate) MHz. Pick \(maxRate) MHz or lower.",
                primaryAction: "Change Rate",
                diagnostics: "UI validation rejected sample rate \(captureConfiguration.sampleRateMHz) MHz",
                recoveryAction: .adjustCaptureSettings
            ), fatal: false)
            return false
        }
        return true
    }

    func handle(error: Error, fatal: Bool) {
        let presentable: UserPresentableError

        if let error = error as? UserPresentableError {
            presentable = error
        } else {
            presentable = UserPresentableError(
                title: fatal ? "Capture service stopped" : "The analyzer did not respond",
                body: fatal ? "Quit and reopen LogicFlow." : "Check the USB cable, then reconnect.",
                primaryAction: "Reconnect",
                secondaryAction: "Copy Details",
                diagnostics: String(describing: error),
                recoveryAction: .reconnect
            )
        }

        lastError = presentable
        log(category: "error", message: "\(presentable.title): \(presentable.diagnostics)")

        // Usage errors (wrong decoder channels, invalid settings) leave the analyzer as it was.
        guard fatal || presentable.resolvedRecoveryAction.affectsAnalyzer else { return }
        transition(to: fatal ? .errorFatal : .errorRecoverable)
        activeProblem = presentable
    }

    private func transition(to state: LogicFlowAppState) {
        appState = state
        log(category: "state", message: "Transitioned to \(state.rawValue)")
    }

    func log(category: String, message: String) {
        diagnostics.insert(DiagnosticsEntry(timestamp: Date(), category: category, message: message), at: 0)
        diagnostics = Array(diagnostics.prefix(200))
        logger.notice("[\(category, privacy: .public)] \(message, privacy: .public)")
    }

    // MARK: Formatting

    static func captureTitle(for date: Date) -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd HH.mm.ss"
        return "Capture \(formatter.string(from: date))"
    }

    static func groupedNumber(_ value: Int) -> String {
        value.formatted(.number.grouping(.automatic))
    }

    static func durationText(seconds: Double) -> String {
        let absolute = abs(seconds)
        if absolute < 0.000_001 { return String(format: "%.0f ns", seconds * 1_000_000_000) }
        if absolute < 0.001 { return String(format: "%.1f µs", seconds * 1_000_000) }
        if absolute < 1 { return String(format: "%.1f ms", seconds * 1_000) }
        return String(format: "%.2f s", seconds)
    }

    static func byteText(_ bytes: Int) -> String {
        ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .memory)
    }

    static func frequencyText(hertz: Double) -> String {
        if hertz >= 1_000_000 { return String(format: "%.2f MHz", hertz / 1_000_000) }
        if hertz >= 1_000 { return String(format: "%.2f kHz", hertz / 1_000) }
        return String(format: "%.1f Hz", hertz)
    }
}

extension LogicFlowAppState {
    var isError: Bool {
        self == .errorRecoverable || self == .errorFatal
    }
}

/// Format picker shown inside the export save panel. Switching the format
/// updates the file extension the panel enforces.
@MainActor
private final class ExportFormatAccessory: NSObject {
    let view: NSView
    private let popup: NSPopUpButton
    private weak var panel: NSSavePanel?

    init(panel: NSSavePanel, initialFormat: ExportFormat) {
        self.panel = panel
        popup = NSPopUpButton(frame: .zero, pullsDown: false)
        let label = NSTextField(labelWithString: "Format:")
        let stack = NSStackView(views: [label, popup])
        stack.orientation = .horizontal
        stack.spacing = 8
        stack.edgeInsets = NSEdgeInsets(top: 10, left: 20, bottom: 10, right: 20)
        view = stack
        super.init()

        for format in ExportFormat.allCases {
            popup.addItem(withTitle: format.title)
            popup.lastItem?.representedObject = format.rawValue
        }
        popup.selectItem(at: ExportFormat.allCases.firstIndex(of: initialFormat) ?? 0)
        popup.target = self
        popup.action = #selector(formatChanged)
        applyFormat()
    }

    var selectedFormat: ExportFormat {
        (popup.selectedItem?.representedObject as? String).flatMap(ExportFormat.init(rawValue:)) ?? .csv
    }

    @objc private func formatChanged() {
        applyFormat()
    }

    private func applyFormat() {
        let format = selectedFormat
        panel?.allowedContentTypes = [format == .csv ? .commaSeparatedText : (UTType(filenameExtension: "bin") ?? .data)]
        if let panel {
            let base = (panel.nameFieldStringValue as NSString).deletingPathExtension
            panel.nameFieldStringValue = "\(base).\(format.pathExtension)"
        }
    }
}
