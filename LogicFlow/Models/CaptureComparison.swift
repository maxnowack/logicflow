import Foundation

/// A second capture drawn under the current one, and the spans where the two differ.
///
/// Sample `i` of the current capture lines up with sample `i - shift` of the reference.
/// Differences are exact: every sample of the overlap is compared on every shared channel.
nonisolated struct CaptureComparison: Equatable, Sendable {
    enum Alignment: String, CaseIterable, Identifiable, Sendable {
        case start
        case trigger
        case firstCursor

        var id: String { rawValue }

        var title: String {
            switch self {
            case .start: "Start"
            case .trigger: "Trigger"
            case .firstCursor: "Cursor C1"
            }
        }
    }

    /// One run of consecutive differing samples, in current-capture sample numbers.
    struct Difference: Equatable, Sendable {
        var range: Range<Int>
        /// Bit per channel that differs somewhere in the run.
        var channels: UInt16
    }

    /// At most this many runs are kept; a capture compared with an unrelated one would
    /// otherwise store a run per edge.
    static let maximumDifferences = 100_000

    let referenceID: UUID
    let referenceTitle: String
    let reference: [UInt16]
    let alignment: Alignment
    let shift: Int
    let channelMask: UInt16
    let differences: [Difference]
    /// More runs differ than `maximumDifferences`; the rest are not marked.
    let truncated: Bool

    /// The alignments both captures support.
    static func availableAlignments(current: CaptureSession, reference: CaptureSession) -> [Alignment] {
        Alignment.allCases.filter { anchor($0, in: current) != nil && anchor($0, in: reference) != nil }
    }

    static func anchor(_ alignment: Alignment, in session: CaptureSession) -> Int? {
        switch alignment {
        case .start: 0
        case .trigger: session.displayedTriggerSampleIndex
        case .firstCursor: session.cursorSamples.first
        }
    }

    /// Compares two captures, or nil when they cannot be lined up sample for sample.
    init?(current: CaptureSession, reference: CaptureSession, alignment: Alignment) {
        guard current.sampleRateHz == reference.sampleRateHz,
              let currentAnchor = Self.anchor(alignment, in: current),
              let referenceAnchor = Self.anchor(alignment, in: reference) else { return nil }
        let channels = min(current.channelCount, reference.channelCount, 16)
        let mask = channels >= 16 ? UInt16.max : UInt16((1 << channels) - 1)
        let shift = currentAnchor - referenceAnchor
        let result = Self.differences(current: current.samples, reference: reference.samples, shift: shift, mask: mask)
        referenceID = reference.id
        referenceTitle = reference.title
        self.reference = reference.samples
        self.alignment = alignment
        self.shift = shift
        channelMask = mask
        differences = result.differences
        truncated = result.truncated
    }

    /// The span of current samples that has a reference sample beside it.
    static func overlap(currentCount: Int, referenceCount: Int, shift: Int) -> Range<Int> {
        let lower = max(0, shift)
        let upper = min(currentCount, referenceCount + shift)
        return lower..<max(lower, upper)
    }

    static func differences(current: [UInt16], reference: [UInt16], shift: Int, mask: UInt16) -> (differences: [Difference], truncated: Bool) {
        let span = overlap(currentCount: current.count, referenceCount: reference.count, shift: shift)
        var runs: [Difference] = []
        var runStart: Int?
        var runChannels: UInt16 = 0
        var truncated = false
        current.withUnsafeBufferPointer { a in
            reference.withUnsafeBufferPointer { b in
                for index in span {
                    let delta = (a[index] ^ b[index - shift]) & mask
                    if delta != 0 {
                        if runStart == nil { runStart = index }
                        runChannels |= delta
                    } else if let start = runStart {
                        guard runs.count < maximumDifferences else { truncated = true; return }
                        runs.append(Difference(range: start..<index, channels: runChannels))
                        runStart = nil
                        runChannels = 0
                    }
                }
            }
        }
        if !truncated, let start = runStart {
            if runs.count < maximumDifferences {
                runs.append(Difference(range: start..<span.upperBound, channels: runChannels))
            } else {
                truncated = true
            }
        }
        return (runs, truncated)
    }

    /// The first run that starts after `sample`, wrapping around to the first.
    func difference(after sample: Int) -> Difference? {
        differences.first { $0.range.lowerBound > sample } ?? differences.first
    }

    /// The last run that starts before `sample`, wrapping around to the last.
    func difference(before sample: Int) -> Difference? {
        differences.last { $0.range.lowerBound < sample } ?? differences.last
    }
}
