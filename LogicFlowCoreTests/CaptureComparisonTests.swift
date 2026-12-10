import XCTest
@testable import LogicFlowCore

final class CaptureComparisonTests: XCTestCase {
    private func session(_ samples: [UInt16], trigger: Int? = nil, cursor: Int? = nil, channels: Int = 8, rate: Int = 8_000_000) -> CaptureSession {
        var session = CaptureSession.empty()
        session.samples = samples
        session.channelCount = channels
        session.sampleRateHz = rate
        session.triggerSampleIndex = trigger
        session.trigger = trigger == nil ? nil : TriggerConfiguration(kind: .rising, channel: 0)
        session.cursorSamples = cursor.map { [$0] } ?? []
        return session
    }

    /// Every differing sample, one by one, then grouped into runs.
    private func bruteForce(_ a: [UInt16], _ b: [UInt16], shift: Int, mask: UInt16) -> [CaptureComparison.Difference] {
        var runs: [CaptureComparison.Difference] = []
        for index in a.indices where index - shift >= 0 && index - shift < b.count {
            let delta = (a[index] ^ b[index - shift]) & mask
            guard delta != 0 else { continue }
            if var last = runs.last, last.range.upperBound == index {
                last.range = last.range.lowerBound..<(index + 1)
                last.channels |= delta
                runs[runs.count - 1] = last
            } else {
                runs.append(.init(range: index..<(index + 1), channels: delta))
            }
        }
        return runs
    }

    func testOneChangedUARTByteHighlightsExactlyThatSpan() {
        let samples = DemoSignalGenerator.samples(count: 80_000, channelCount: 8, sampleRateHz: 8_000_000)
        var changed = samples
        // Flip D0 (UART) for one bit time inside the capture: one byte decodes differently.
        for index in 40_000..<40_069 { changed[index] ^= 0b1 }

        let comparison = CaptureComparison(current: session(changed), reference: session(samples), alignment: .start)

        XCTAssertEqual(comparison?.differences, [.init(range: 40_000..<40_069, channels: 0b1)])
        XCTAssertEqual(comparison?.differences, bruteForce(changed, samples, shift: 0, mask: 0xFF))
    }

    func testRandomCapturesMatchBruteForceAtEveryAlignment() {
        var generator = SystemRandomNumberGenerator()
        for _ in 0..<20 {
            let a = (0..<Int.random(in: 1...400, using: &generator)).map { _ in UInt16.random(in: 0...3, using: &generator) }
            let b = (0..<Int.random(in: 1...400, using: &generator)).map { _ in UInt16.random(in: 0...3, using: &generator) }
            let ta = Int.random(in: 0..<a.count), tb = Int.random(in: 0..<b.count)
            let comparison = CaptureComparison(current: session(a, trigger: ta, channels: 2), reference: session(b, trigger: tb, channels: 2), alignment: .trigger)
            XCTAssertEqual(comparison?.shift, ta - tb)
            XCTAssertEqual(comparison?.differences, bruteForce(a, b, shift: ta - tb, mask: 0b11))
        }
    }

    func testOnlySharedChannelsAndTheOverlapAreCompared() {
        // The reference has 2 channels: bit 2 of the current capture is ignored.
        let current = session([0b100, 0b100, 0b001, 0], channels: 3)
        let reference = session([0, 0], channels: 2)
        let comparison = CaptureComparison(current: current, reference: reference, alignment: .start)
        XCTAssertEqual(comparison?.differences, [])
        let shifted = CaptureComparison(current: session([0, 0, 1, 1], cursor: 2), reference: session([0, 0], cursor: 0), alignment: .firstCursor)
        XCTAssertEqual(shifted?.differences, [.init(range: 2..<4, channels: 1)])
    }

    func testDifferentRatesOrMissingAnchorsCannotBeCompared() {
        XCTAssertNil(CaptureComparison(current: session([0]), reference: session([0], rate: 4_000_000), alignment: .start))
        XCTAssertNil(CaptureComparison(current: session([0], trigger: 0), reference: session([0]), alignment: .trigger))
        XCTAssertEqual(CaptureComparison.availableAlignments(current: session([0], trigger: 0), reference: session([0])), [.start])
    }

    func testTooManyRunsAreTruncated() {
        let a = (0..<(2 * CaptureComparison.maximumDifferences + 10)).map { UInt16($0 % 2) }
        let b = [UInt16](repeating: 0, count: a.count)
        let comparison = CaptureComparison(current: session(a), reference: session(b), alignment: .start)
        XCTAssertEqual(comparison?.differences.count, CaptureComparison.maximumDifferences)
        XCTAssertEqual(comparison?.truncated, true)
    }

    func testStepsWrapAround() throws {
        let comparison = try XCTUnwrap(CaptureComparison(current: session([1, 0, 1, 0]), reference: session([0, 0, 0, 0]), alignment: .start))
        XCTAssertEqual(comparison.difference(after: 0)?.range, 2..<3)
        XCTAssertEqual(comparison.difference(after: 2)?.range, 0..<1)
        XCTAssertEqual(comparison.difference(before: 0)?.range, 2..<3)
    }
}

/// Dragging cursor C1 while aligned at it realigns once the cursor rests, not per move.
final class ComparisonDragTests: XCTestCase {
    func testCursorDragComputesOnceAfterItRests() async throws {
        let service = MockAcquisitionService(initialScenario: .readyDevice)
        let model = await MainActor.run { AppModel(service: service, documentStore: SessionDocumentStore()) }
        await MainActor.run { model.selectedScenario = .readyDevice }
        await model.handleLaunch()
        let reference = try await model.captureForAutomation(durationMilliseconds: 2)
        _ = try await model.captureForAutomation(durationMilliseconds: 2)
        await MainActor.run {
            model.addCursorAtCenter()
            model.compare(withCaptureID: reference.id)
        }
        try await Task.sleep(for: .milliseconds(300))
        // The reference has no cursor, so only the start alignment exists; give it one.
        await MainActor.run {
            var session = reference
            session.cursorSamples = [100]
            model.comparisonReference = session
            model.setComparisonAlignment(.firstCursor)
        }
        try await Task.sleep(for: .milliseconds(300))
        let before = await MainActor.run { model.comparisonComputations }

        for step in 0..<30 {
            await MainActor.run { model.updateCursor(at: 0, sample: 1_000 + step * 10) }
            try await Task.sleep(for: .milliseconds(16))
        }
        try await Task.sleep(for: .milliseconds(500))

        let after = await MainActor.run { model.comparisonComputations }
        let shift = await MainActor.run { model.comparison?.shift }
        XCTAssertEqual(after - before, 1, "one comparison for the whole drag")
        XCTAssertEqual(shift, 1_290 - 100)
    }
}
