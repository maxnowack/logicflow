import Foundation

/// Why a Shortcuts action could not run, said so the user knows what to do next.
nonisolated struct AutomationError: LocalizedError, Equatable, Sendable {
    let message: String
    var errorDescription: String? { message }

    static let notReady = AutomationError(message: "LogicFlow is not ready to capture. Connect the analyzer and wait until it is ready, then run the shortcut again.")
    static let noCapture = AutomationError(message: "There is no capture yet. Run “Capture” first.")
    static let noProtocol = AutomationError(message: "No protocol was recognized in the capture. Decode it in LogicFlow and choose the channels.")
}

/// What the Shortcuts actions (App Intents) do; they only call these.
extension AppModel {
    /// Captures with the current settings and returns once the capture is complete.
    func captureForAutomation(durationMilliseconds: Int?) async throws -> CaptureSession {
        guard canStartCapture else { throw AutomationError.notReady }
        if let durationMilliseconds, durationMilliseconds > 0 {
            captureConfiguration.captureLimit = CaptureLimit(mode: .durationMilliseconds, value: durationMilliseconds)
        }
        await startCapture()
        guard appState == .captureComplete, let session = currentSession else {
            throw AutomationError(message: lastError?.title ?? "The capture did not complete.")
        }
        return session
    }

    /// Decodes the protocol `decoderID` (or the first one recognized) and returns the decoded
    /// transactions as CSV, the same columns the Decoded Data panel exports.
    func decodeForAutomation(decoderID: String?) async throws -> String {
        guard let session = currentSession, !session.samples.isEmpty else { throw AutomationError.noCapture }
        await protocolDetectionTask?.value
        let candidates = decoderID.map { id in protocolSuggestions.filter { $0.decoderID == id } } ?? protocolSuggestions
        guard let suggestion = candidates.first else {
            throw decoderID == nil
                ? AutomationError.noProtocol
                : AutomationError(message: "No \(decoderName(decoderID!)) traffic was recognized in the capture. Decode it in LogicFlow and choose the channels.")
        }
        await applySuggestion(suggestion)
        let ids = Set(suggestion.configuration.decoderIDs)
        let transactions = decodedTransactions.filter { ids.contains($0.decoderID) }
        return AppModel.transactionsCSV(transactions, sampleRateHz: currentSession?.sampleRateHz ?? session.sampleRateHz)
    }

    /// Exports the current capture to a temporary file and returns its URL.
    func exportForAutomation(format: ExportFormat) async throws -> URL {
        guard let session = currentSession, !session.samples.isEmpty else { throw AutomationError.noCapture }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let name = session.title.replacingOccurrences(of: ":", with: "-").replacingOccurrences(of: "/", with: "-")
        let url = folder.appendingPathComponent(name).appendingPathExtension(format.rawValue)
        _ = try await service.exportCapture(session: session, exportConfig: ExportConfiguration(format: format), destinationURL: url)
        log(category: "export", message: "Exported \(format.rawValue.uppercased()) for a shortcut")
        return url
    }

    /// Opens a session file the way File ▸ Open does.
    func openForAutomation(url: URL) throws {
        guard !isBusyCapturing else { throw AutomationError(message: "LogicFlow is capturing. Run the shortcut again when the capture is done.") }
        reopenRecentSession(url)
        guard currentSession != nil, lastError == nil || currentSession?.samples.isEmpty == false else {
            throw AutomationError(message: lastError?.body ?? "The file could not be opened.")
        }
    }
}
