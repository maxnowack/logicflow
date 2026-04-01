import Foundation
import XCTest
@testable import LogicFlowCore

final class DemoAndPersistenceTests: XCTestCase {
    func testDemoSessionContainsExpectedShape() throws {
        let session = DemoCaptureFactory.makeDemoSession(sampleCount: 4096, channelCount: 8)

        XCTAssertEqual(session.totalSamples, 4096)
        XCTAssertEqual(session.channelCount, 8)
        XCTAssertEqual(session.channelLabels, DeviceProfile.weActLogicAnalyzerV1.preferredChannelLabels)
        XCTAssertNotNil(session.triggerSampleIndex)
        XCTAssertEqual(session.cursorSamples.count, 2)
        XCTAssertGreaterThan(session.durationSeconds, 0)
    }

    func testSessionStoreRoundTripsAndTracksRecentSessions() throws {
        let suiteName = "LogicFlowTests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        let store = SessionDocumentStore(defaults: defaults)
        let session = DemoCaptureFactory.makeDemoSession(sampleCount: 1024)
        let temporaryDirectory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: temporaryDirectory, withIntermediateDirectories: true)
        let url = temporaryDirectory.appendingPathComponent("capture.logicflowsession")

        try store.save(session: session, to: url)
        let restored = try store.load(from: url)

        XCTAssertEqual(restored.id, session.id)
        XCTAssertEqual(restored.title, session.title)
        XCTAssertEqual(restored.source, session.source)
        XCTAssertEqual(restored.sampleRateHz, session.sampleRateHz)
        XCTAssertEqual(restored.channelCount, session.channelCount)
        XCTAssertEqual(restored.channelLabels, session.channelLabels)
        XCTAssertEqual(restored.triggerSampleIndex, session.triggerSampleIndex)
        XCTAssertEqual(restored.samples, session.samples)
        XCTAssertEqual(restored.cursorSamples, session.cursorSamples)
        XCTAssertEqual(restored.selectedRangeLowerBound, session.selectedRangeLowerBound)
        XCTAssertEqual(restored.selectedRangeUpperBound, session.selectedRangeUpperBound)
        XCTAssertEqual(store.recentSessionURLs().first, url)
    }
}
