import XCTest
@testable import LogicFlowCore

final class LiveDecodeTests: XCTestCase {
    private func uartByte(_ byte: UInt8, at start: Int) -> DecoderAnnotation {
        DecoderAnnotation(id: UUID(), decoderID: "uart", title: String(format: "%02X", byte), detail: "", startSample: start,
                          endSample: start + 80, laneTitle: "UART RX", rowID: "rx-data", classID: "rx-data")
    }

    private func condition(_ kind: CaptureStopCondition.Kind, _ value: String, decoder: String = "uart") -> CaptureStopCondition {
        CaptureStopCondition(decoder: DecoderConfiguration(decoderID: decoder, channelMap: [:]), kind: kind, value: value)
    }

    func testTextSplitAcrossPartsMatchesOnceComplete() {
        var monitor = LiveDecodeMonitor(condition: condition(.matches, "Hello"), decoderNames: ["uart": "UART"])
        let bytes = Array("Hello".utf8).enumerated().map { uartByte($1, at: $0 * 100) }
        XCTAssertNil(monitor.add(Array(bytes[0..<3])), "“Hel” is not yet a match")
        XCTAssertEqual(monitor.add(Array(bytes[3...])), 0..<480)
    }

    func testEarlierNonMatchingLinesAreDroppedAndDoNotMatch() {
        var monitor = LiveDecodeMonitor(condition: condition(.matches, "Hi"), decoderNames: [:])
        // "Ho\n" then, after a long pause, "Hi".
        let first = Array("Ho\n".utf8).enumerated().map { uartByte($1, at: $0 * 100) }
        XCTAssertNil(monitor.add(first))
        let second = Array("Hi".utf8).enumerated().map { uartByte($1, at: 10_000 + $0 * 100) }
        XCTAssertEqual(monitor.add(second), 10_000..<10_180)
    }

    func testWriteToAddressIgnoresReadsAndOtherAddresses() {
        func i2c(_ classID: String, _ title: String, at start: Int) -> DecoderAnnotation {
            DecoderAnnotation(id: UUID(), decoderID: "i2c", title: title, detail: "", startSample: start, endSample: start + 10,
                              laneTitle: "I²C", rowID: "addr-data", classID: classID)
        }
        var monitor = LiveDecodeMonitor(condition: condition(.writeToAddress, "0x50", decoder: "i2c"), decoderNames: [:])
        let read = [i2c("start", "Start", at: 0), i2c("address-read", "Address read: 50", at: 10), i2c("data-read", "Data read: 01", at: 20), i2c("stop", "Stop", at: 30)]
        XCTAssertNil(monitor.add(read))
        let other = [i2c("start", "Start", at: 100), i2c("address-write", "Address write: 3C", at: 110), i2c("data-write", "Data write: 00", at: 120), i2c("stop", "Stop", at: 130)]
        XCTAssertNil(monitor.add(other))
        let write = [i2c("start", "Start", at: 200), i2c("address-write", "Address write: 50", at: 210), i2c("data-write", "Data write: 10", at: 220), i2c("stop", "Stop", at: 230)]
        XCTAssertEqual(monitor.add(write), 200..<240)
    }

    func testDecoderWarningMatchesWarningClassesOnly() {
        var monitor = LiveDecodeMonitor(condition: condition(.decoderWarning, ""), decoderNames: [:])
        XCTAssertNil(monitor.add([uartByte(0x41, at: 0)]))
        let warning = DecoderAnnotation(id: UUID(), decoderID: "uart", title: "Frame error", detail: "", startSample: 500, endSample: 590,
                                        laneTitle: "UART RX warnings", rowID: "rx-warnings", classID: "rx-warnings")
        XCTAssertEqual(monitor.add([warning]), 500..<590)
        XCTAssertTrue(CaptureStopCondition.isWarningClass("rx-parity-err"))
        XCTAssertFalse(CaptureStopCondition.isWarningClass("rx-data"))
    }

    func testIncompleteConditionsNeverMatch() {
        XCTAssertFalse(condition(.matches, "  ").isComplete)
        XCTAssertFalse(condition(.writeToAddress, "zz").isComplete)
        XCTAssertEqual(condition(.writeToAddress, "50").address, 0x50)
        var monitor = LiveDecodeMonitor(condition: condition(.matches, ""), decoderNames: [:])
        XCTAssertNil(monitor.add([uartByte(0x41, at: 0)]))
    }

    /// The whole flow on the mock: the capture stops on the match, which ends up selected,
    /// and the live annotations become the capture's decoded data.
    func testCaptureStopsWhenDecodedDataMatches() async throws {
        let service = MockAcquisitionService(initialScenario: .readyDevice)
        let model = await MainActor.run { AppModel(service: service, documentStore: SessionDocumentStore()) }
        await MainActor.run { model.selectedScenario = .readyDevice }
        await model.handleLaunch()
        await MainActor.run {
            // The mock's UART decode delivers "U" then "A" (ending at sample 1,180).
            model.captureStopCondition = CaptureStopCondition(
                decoder: DecoderConfiguration(decoderID: "uart", channelMap: [.rx: 0]), kind: .matches, value: "A"
            )
        }

        await model.startCapture()

        let current = await MainActor.run { model.currentSession }
        let session = try XCTUnwrap(current)
        XCTAssertLessThan(session.samples.count, 80_000, "the capture ended early")
        XCTAssertEqual(session.activeDecoders.map(\.decoderID), ["uart"])
        XCTAssertEqual(session.annotations.filter { $0.decoderID == "uart" }.map(\.title), ["U", "A"])
        XCTAssertEqual(session.selectedRange, 820...1_179)
        let state = await MainActor.run { model.appState }
        XCTAssertEqual(state, .captureComplete)
    }
}
