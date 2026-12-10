import AppKit
import Foundation
import UniformTypeIdentifiers

/// Where a rendered waveform image goes.
nonisolated struct WaveformImageRequest: Equatable, Identifiable, Sendable {
    enum Destination: Equatable, Sendable {
        case pasteboard
        case file(URL)
    }

    let id = UUID()
    let destination: Destination
    /// The samples to render; the visible range when nil.
    let range: Range<Int>?
}

extension AppModel {
    // MARK: Compare captures

    /// Captures of the history that can be compared with the current one.
    var comparisonCandidates: [CaptureHistoryEntry] {
        guard let current = currentSession else { return [] }
        return captureHistory.filter { $0.id != current.id && !$0.session.samples.isEmpty }
    }

    var canCompare: Bool {
        !isBusyCapturing && currentSession?.samples.isEmpty == false
    }

    func compare(withCaptureID id: UUID) {
        guard let entry = captureHistory.first(where: { $0.id == id }) else { return }
        beginComparison(with: entry.session)
    }

    func compareWithSessionFile() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.logicFlowSession, .json]
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.message = "Choose a capture to compare with the current one."
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            beginComparison(with: try documentStore.load(from: url))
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

    /// Lines the reference up at the trigger when both captures have one, otherwise at the start.
    func beginComparison(with reference: CaptureSession) {
        guard let current = currentSession, canCompare else { return }
        guard current.sampleRateHz == reference.sampleRateHz else {
            showStatusMessage("Captures at different sample rates cannot be compared. Capture again at \(current.sampleRateHz / 1_000_000) MHz.")
            return
        }
        comparisonReference = reference
        let alignments = CaptureComparison.availableAlignments(current: current, reference: reference)
        setComparisonAlignment(alignments.contains(.trigger) ? .trigger : .start)
    }

    var comparisonAlignments: [CaptureComparison.Alignment] {
        guard let current = currentSession, let reference = comparisonReference else { return [] }
        return CaptureComparison.availableAlignments(current: current, reference: reference)
    }

    func setComparisonAlignment(_ alignment: CaptureComparison.Alignment) {
        updateComparison(alignment: alignment, revealFirst: true)
    }

    /// Compares off the main actor: a capture can hold 100 million samples.
    func updateComparison(alignment: CaptureComparison.Alignment, revealFirst: Bool) {
        guard let current = currentSession, let reference = comparisonReference else { return }
        comparisonTask?.cancel()
        comparisonTask = Task { [weak self] in
            let comparison = await Task.detached(priority: .userInitiated) {
                CaptureComparison(current: current, reference: reference, alignment: alignment)
            }.value
            guard let self, !Task.isCancelled, self.currentSession?.id == current.id, self.comparisonReference?.id == reference.id else { return }
            self.comparison = comparison
            guard revealFirst, let comparison else {
                // A message about the earlier alignment would contradict the bar.
                self.dismissStatusMessage()
                return
            }
            if comparison.differences.isEmpty {
                self.showStatusMessage("No differences on the shared channels where the captures overlap.")
            } else {
                self.showNextDifference()
            }
        }
    }

    func endComparison() {
        guard comparison != nil || comparisonReference != nil else { return }
        comparisonTask?.cancel()
        comparisonTask = nil
        comparison = nil
        comparisonReference = nil
    }

    var canStepDifferences: Bool {
        comparison?.differences.isEmpty == false
    }

    func showNextDifference() {
        reveal(comparison?.difference(after: currentSession?.selectedRange?.lowerBound ?? -1))
    }

    func showPreviousDifference() {
        reveal(comparison?.difference(before: currentSession?.selectedRange?.lowerBound ?? Int.max))
    }

    private func reveal(_ difference: CaptureComparison.Difference?) {
        guard let difference, let comparison else { return }
        show(range: difference.range)
        updateSelection(range: difference.range.lowerBound...max(difference.range.upperBound - 1, difference.range.lowerBound))
        let number = (comparison.differences.firstIndex(of: difference) ?? 0) + 1
        let total = comparison.truncated ? "more than \(AppModel.groupedNumber(comparison.differences.count))" : AppModel.groupedNumber(comparison.differences.count)
        showStatusMessage("Difference \(AppModel.groupedNumber(number)) of \(total), on \(channelNames(comparison: difference.channels))")
    }

    private func channelNames(comparison channels: UInt16) -> String {
        let labels = currentSession?.channelLabels ?? []
        let names = (0..<16).filter { channels & (1 << $0) != 0 }.map { $0 < labels.count ? labels[$0] : "D\($0)" }
        return names.joined(separator: ", ")
    }

    // MARK: Waveform image

    var canRenderWaveformImage: Bool {
        currentSession?.samples.isEmpty == false
    }

    func copyWaveformImage() {
        guard canRenderWaveformImage else { return }
        waveformImageRequest = WaveformImageRequest(destination: .pasteboard, range: imageRange)
    }

    func saveWaveformImage() {
        guard canRenderWaveformImage else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.png]
        panel.nameFieldStringValue = "\(currentSession?.title ?? "Capture").png"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        waveformImageRequest = WaveformImageRequest(destination: .file(url), range: imageRange)
    }

    /// The selection when there is one, so an image can show a section the user marked.
    private var imageRange: Range<Int>? {
        guard let selection = currentSession?.selectedRange, selection.count > 1 else { return nil }
        return selection.lowerBound..<(selection.upperBound + 1)
    }

    /// Called by the waveform once it rendered the image of `request`.
    func waveformImageDelivered(_ request: WaveformImageRequest, error: Error?) {
        guard waveformImageRequest?.id == request.id else { return }
        waveformImageRequest = nil
        if let error {
            handle(error: UserPresentableError(
                title: "Could not save the image",
                body: "Choose another folder and try again.",
                primaryAction: "OK",
                diagnostics: String(describing: error),
                recoveryAction: .dismiss
            ), fatal: false)
            return
        }
        let what = request.range == nil ? "Visible waveform" : "Selection"
        switch request.destination {
        case .pasteboard:
            showStatusMessage("\(what) copied as an image")
        case .file(let url):
            showStatusMessage("\(what) saved as \(url.lastPathComponent)", revealURL: url)
        }
    }
}
