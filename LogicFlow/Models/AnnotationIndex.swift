import Foundation

/// The decoder lanes of a session and, per lane, its annotations sorted by start sample,
/// so the waveform finds the ones overlapping the visible range without scanning all.
///
/// A real decoder produces hundreds of thousands of annotations on a long capture;
/// filtering all of them on every frame is what this index replaces.
nonisolated struct AnnotationIndex: Sendable {
    /// Lane titles in the order the lanes are drawn: first appearance in the session.
    let laneTitles: [String]
    private let lanes: [[DecoderAnnotation]]
    /// Longest annotation per lane, in samples; bounds the binary search.
    private let longestSpan: [Int]

    init(annotations: [DecoderAnnotation]) {
        var titles: [String] = []
        var laneOf: [String: Int] = [:]
        var lanes: [[DecoderAnnotation]] = []
        for annotation in annotations {
            if let lane = laneOf[annotation.laneTitle] {
                lanes[lane].append(annotation)
            } else {
                laneOf[annotation.laneTitle] = titles.count
                titles.append(annotation.laneTitle)
                lanes.append([annotation])
            }
        }
        self.laneTitles = titles
        self.lanes = lanes.map { lane in
            lane.sorted { $0.startSample < $1.startSample }
        }
        self.longestSpan = self.lanes.map { lane in
            lane.reduce(0) { max($0, max($1.endSample, $1.startSample) - $1.startSample) }
        }
    }

    var isEmpty: Bool { laneTitles.isEmpty }

    /// Annotations of `lane` with `endSample >= range.lowerBound` and
    /// `startSample < range.upperBound`, in start order.
    func annotations(inLane lane: Int, overlapping range: Range<Int>) -> [DecoderAnnotation] {
        guard lanes.indices.contains(lane), !range.isEmpty else { return [] }
        let items = lanes[lane]
        // No annotation starting before this can reach the range.
        let earliestStart = range.lowerBound - longestSpan[lane]
        var low = 0
        var high = items.count
        while low < high {
            let mid = (low + high) / 2
            if items[mid].startSample < earliestStart {
                low = mid + 1
            } else {
                high = mid
            }
        }

        var result: [DecoderAnnotation] = []
        var index = low
        while index < items.count, items[index].startSample < range.upperBound {
            if items[index].endSample >= range.lowerBound {
                result.append(items[index])
            }
            index += 1
        }
        return result
    }

    /// The lane `annotation` is drawn in, if any.
    func lane(of annotation: DecoderAnnotation) -> Int? {
        laneTitles.firstIndex(of: annotation.laneTitle)
    }
}
