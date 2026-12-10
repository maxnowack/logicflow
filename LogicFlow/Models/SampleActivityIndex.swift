import Foundation

/// Answers "which channels change anywhere in this range of samples?" without
/// looking at every sample on every redraw.
///
/// The zoomed-out waveform draws one pixel column per bucket of thousands of
/// samples. Sampling a few points per bucket misses short pulses and turns fast
/// signals into fake slower ones (aliasing). This index stores, for blocks of
/// 64, 4 096, 262 144 … samples, a bit mask of every channel that toggles inside
/// the block. A range query combines a handful of blocks, so it stays exact and cheap.
nonisolated final class SampleActivityIndex {
    private static let blockShift = 6
    private static let blockSize = 1 << blockShift

    private(set) var sampleCount = 0
    /// `levels[k][j]`: OR of `s[i] ^ s[i + 1]` for every pair inside block `j` of size `64^(k+1)`.
    private var levels: [[UInt16]] = []

    init() {}

    init(samples: [UInt16]) {
        update(samples: samples)
    }

    /// Extends the index after samples were appended. A shorter buffer means a different
    /// capture, so the index is rebuilt.
    func update(samples: [UInt16]) {
        let newCount = samples.count
        if newCount < sampleCount {
            levels = []
            sampleCount = 0
        }
        guard newCount != sampleCount else { return }

        let oldCount = sampleCount
        sampleCount = newCount

        var levelIndex = 0
        var size = Self.blockSize
        // First block whose contents changed: the one holding the last old pair.
        var firstDirtyBlock = max(oldCount - 1, 0) / size

        while true {
            let blockCount = (newCount + size - 1) / size
            if levels.count <= levelIndex {
                levels.append([])
            }
            var level = levels[levelIndex]
            if level.count > blockCount {
                level.removeLast(level.count - blockCount)
            }
            if level.count < blockCount {
                level.append(contentsOf: repeatElement(0, count: blockCount - level.count))
            }

            for block in firstDirtyBlock..<blockCount {
                level[block] = levelIndex == 0
                    ? Self.leafMask(samples: samples, block: block)
                    : branchMask(samples: samples, level: levelIndex, block: block, childSize: size >> Self.blockShift)
            }
            levels[levelIndex] = level

            if blockCount <= 1 {
                levels.removeSubrange((levelIndex + 1)...)
                break
            }

            levelIndex += 1
            size <<= Self.blockShift
            firstDirtyBlock >>= Self.blockShift
        }
    }

    /// Bit mask of every channel with at least one transition between two samples in `range`.
    func changes(in range: Range<Int>, samples: [UInt16]) -> UInt16 {
        let end = min(range.upperBound, sampleCount, samples.count)
        var index = max(range.lowerBound, 0)
        var mask: UInt16 = 0

        while index + 1 < end {
            var usedLevel = -1
            var size = 0
            var level = levels.count - 1
            while level >= 0 {
                let candidate = Self.blockSize << (level * Self.blockShift)
                if index % candidate == 0, index + candidate <= end {
                    usedLevel = level
                    size = candidate
                    break
                }
                level -= 1
            }

            if usedLevel < 0 {
                mask |= samples[index] ^ samples[index + 1]
                index += 1
                continue
            }

            mask |= levels[usedLevel][index / size]
            index += size
            if index < end {
                mask |= samples[index - 1] ^ samples[index]
            }
            if mask == UInt16.max {
                break
            }
        }

        return mask
    }

    private static func leafMask(samples: [UInt16], block: Int) -> UInt16 {
        let start = block * blockSize
        let end = min(start + blockSize, samples.count)
        var mask: UInt16 = 0
        var index = start
        while index + 1 < end {
            mask |= samples[index] ^ samples[index + 1]
            index += 1
        }
        return mask
    }

    private func branchMask(samples: [UInt16], level: Int, block: Int, childSize: Int) -> UInt16 {
        let children = levels[level - 1]
        let firstChild = block << Self.blockShift
        let lastChild = min(firstChild + Self.blockSize, children.count)
        var mask: UInt16 = 0
        for child in firstChild..<lastChild {
            mask |= children[child]
            // Pair that straddles the boundary to the next child block.
            let boundary = (child + 1) * childSize
            if child + 1 < lastChild, boundary < samples.count {
                mask |= samples[boundary - 1] ^ samples[boundary]
            }
        }
        return mask
    }
}

/// Edge statistics for one channel over a range of samples.
nonisolated struct ChannelEdgeStatistics: Equatable, Sendable {
    let risingEdges: Int
    let fallingEdges: Int
    let highSamples: Int
    let totalSamples: Int
    let firstRisingEdge: Int?
    let lastRisingEdge: Int?

    var dutyCycle: Double {
        totalSamples > 0 ? Double(highSamples) / Double(totalSamples) : 0
    }

    /// Average frequency between the first and last rising edge, in Hz.
    func frequency(sampleRateHz: Int) -> Double? {
        guard risingEdges >= 2, let first = firstRisingEdge, let last = lastRisingEdge, last > first else { return nil }
        let periodSamples = Double(last - first) / Double(risingEdges - 1)
        return Double(sampleRateHz) / periodSamples
    }

    static func measure(samples: [UInt16], channel: Int, range: Range<Int>) -> ChannelEdgeStatistics {
        let lower = max(range.lowerBound, 0)
        let upper = min(range.upperBound, samples.count)
        guard upper > lower else {
            return ChannelEdgeStatistics(risingEdges: 0, fallingEdges: 0, highSamples: 0, totalSamples: 0, firstRisingEdge: nil, lastRisingEdge: nil)
        }

        let mask = UInt16(1) << UInt16(min(max(channel, 0), 15))
        var rising = 0
        var falling = 0
        var high = 0
        var firstRise: Int?
        var lastRise: Int?
        var previous = samples[lower] & mask != 0

        for index in lower..<upper {
            let value = samples[index] & mask != 0
            if value { high += 1 }
            if index > lower, value != previous {
                if value {
                    rising += 1
                    if firstRise == nil { firstRise = index }
                    lastRise = index
                } else {
                    falling += 1
                }
            }
            previous = value
        }

        return ChannelEdgeStatistics(risingEdges: rising, fallingEdges: falling, highSamples: high, totalSamples: upper - lower, firstRisingEdge: firstRise, lastRisingEdge: lastRise)
    }

    /// Nearest sample index at which `channel` changes, within `radius` samples of `sample`.
    static func nearestEdge(samples: [UInt16], channel: Int, around sample: Int, radius: Int) -> Int? {
        guard samples.count > 1, radius > 0 else { return nil }
        let mask = UInt16(1) << UInt16(min(max(channel, 0), 15))
        for distance in 0...radius {
            for candidate in [sample - distance, sample + distance] where candidate > 0 && candidate < samples.count {
                if (samples[candidate] ^ samples[candidate - 1]) & mask != 0 {
                    return candidate
                }
            }
        }
        return nil
    }
}
