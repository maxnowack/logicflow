import Foundation

extension AppModel {
    /// Detection looks at the start of a capture; enough for any bus to show itself, and
    /// bounded so a long capture does not keep a core busy.
    static let detectionSampleLimit = 4_000_000

    /// Suggestions for the current capture that are not decoded yet.
    var visibleProtocolSuggestions: [ProtocolSuggestion] {
        guard let session = currentSession, !dismissedSuggestionSessionIDs.contains(session.id) else { return [] }
        let active = Set(session.activeDecoders.map(\.decoderID))
        let known = Set(availableDecoders.map(\.id))
        return protocolSuggestions.filter { !active.contains($0.decoderID) && known.contains($0.decoderID) }
    }

    /// Looks for protocols in the current capture, off the main actor.
    func refreshProtocolSuggestions() {
        protocolDetectionTask?.cancel()
        protocolSuggestions = []
        guard let session = currentSession, session.samples.count > 16 else { return }
        let samples = Array(session.samples.prefix(Self.detectionSampleLimit))
        let rate = session.sampleRateHz, channels = session.channelCount, labels = session.channelLabels, id = session.id
        protocolDetectionTask = Task { [weak self] in
            let found = await Task.detached(priority: .utility) {
                ProtocolDetector.suggestions(samples: samples, sampleRateHz: rate, channelCount: channels, channelLabels: labels)
            }.value
            guard let self, !Task.isCancelled, self.currentSession?.id == id else { return }
            self.protocolSuggestions = found
            if !found.isEmpty {
                self.log(category: "decode", message: "Detected \(found.map(\.decoderID).joined(separator: ","))")
            }
        }
    }

    func applySuggestion(_ suggestion: ProtocolSuggestion) async {
        await runDecoder(suggestion.configuration)
    }

    func dismissProtocolSuggestions() {
        guard let id = currentSession?.id else { return }
        dismissedSuggestionSessionIDs.insert(id)
    }

    /// Timing warnings of the current capture, for the inspector.
    var timingWarnings: [DecoderAnnotation] {
        currentSession?.annotations.filter { $0.classID == TimingCheck.warningClassID } ?? []
    }
}
