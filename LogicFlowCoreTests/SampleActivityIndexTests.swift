import XCTest
@testable import LogicFlowCore

final class SampleActivityIndexTests: XCTestCase {
    /// Reference implementation: look at every pair.
    private func bruteForceChanges(_ samples: [UInt16], _ range: Range<Int>) -> UInt16 {
        var mask: UInt16 = 0
        var index = range.lowerBound
        while index + 1 < range.upperBound {
            mask |= samples[index] ^ samples[index + 1]
            index += 1
        }
        return mask
    }

    private func makeSamples(count: Int, seed: UInt64) -> [UInt16] {
        var state = seed
        var value: UInt16 = 0
        return (0..<count).map { _ in
            state = state &* 6364136223846793005 &+ 1442695040888963407
            // Rare toggles so that most ranges have no change on most channels.
            if state >> 58 == 0 {
                value ^= UInt16(1) << UInt16((state >> 20) % 8)
            }
            return value
        }
    }

    func testRangeQueriesMatchBruteForce() {
        let samples = makeSamples(count: 300_000, seed: 42)
        let index = SampleActivityIndex(samples: samples)
        var state: UInt64 = 7

        for _ in 0..<2_000 {
            state = state &* 6364136223846793005 &+ 1
            let a = Int(state % UInt64(samples.count))
            state = state &* 6364136223846793005 &+ 1
            let length = Int(state % 70_000)
            let range = a..<min(a + length, samples.count)
            XCTAssertEqual(index.changes(in: range, samples: samples), bruteForceChanges(samples, range), "range \(range)")
        }
    }

    func testIncrementalUpdateMatchesFullBuild() {
        let samples = makeSamples(count: 200_000, seed: 9)
        let incremental = SampleActivityIndex()
        var prefix: [UInt16] = []
        for chunk in stride(from: 0, to: samples.count, by: 17_311) {
            prefix.append(contentsOf: samples[chunk..<min(chunk + 17_311, samples.count)])
            incremental.update(samples: prefix)
        }
        let full = SampleActivityIndex(samples: samples)

        for start in stride(from: 0, to: samples.count, by: 9_973) {
            let range = start..<min(start + 50_000, samples.count)
            XCTAssertEqual(incremental.changes(in: range, samples: samples), full.changes(in: range, samples: samples))
        }
    }

    /// A single short pulse inside a wide zoomed-out bucket must not disappear.
    func testShortPulseIsNotLost() {
        var samples = [UInt16](repeating: 0, count: 100_000)
        samples[50_001] = 0b100
        let index = SampleActivityIndex(samples: samples)
        XCTAssertEqual(index.changes(in: 40_000..<60_000, samples: samples), 0b100)
        XCTAssertEqual(index.changes(in: 0..<40_000, samples: samples), 0)
    }

    func testEdgeStatisticsMeasureFrequencyAndDutyCycle() {
        // 25 % duty cycle, period 8 samples at 8 MHz → 1 MHz.
        let samples: [UInt16] = (0..<800).map { $0 % 8 < 2 ? 1 : 0 }
        let statistics = ChannelEdgeStatistics.measure(samples: samples, channel: 0, range: 0..<800)
        XCTAssertEqual(statistics.frequency(sampleRateHz: 8_000_000) ?? 0, 1_000_000, accuracy: 1)
        XCTAssertEqual(statistics.dutyCycle, 0.25, accuracy: 0.001)
        XCTAssertEqual(ChannelEdgeStatistics.nearestEdge(samples: samples, channel: 0, around: 13, radius: 3), 10)
    }
}
