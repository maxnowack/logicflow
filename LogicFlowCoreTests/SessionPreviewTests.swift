import XCTest
@testable import LogicFlowCore
@testable import LogicFlowPreview

final class SessionPreviewTests: XCTestCase {
    func testColumnsMatchBruteForce() {
        var generator = SystemRandomNumberGenerator()
        for _ in 0..<20 {
            let samples = (0..<Int.random(in: 1...3_000, using: &generator)).map { _ in UInt16.random(in: 0...0xFF, using: &generator) & (UInt16.random(in: 0...1, using: &generator) == 0 ? 0x0F : 0xFF) }
            let count = Int.random(in: 1...500, using: &generator)
            let columns = SessionPreview.columns(samples: samples, count: count)
            let columnCount = min(count, samples.count)
            XCTAssertEqual(columns.count, columnCount)
            for (index, column) in columns.enumerated() {
                let slice = Array(samples[(index * samples.count / columnCount)..<((index + 1) * samples.count / columnCount)])
                var changes: UInt16 = 0
                for channel in 0..<16 where Set(slice.map { $0 & (1 << channel) }).count > 1 {
                    changes |= 1 << channel
                }
                XCTAssertEqual(column, .init(first: slice.first!, last: slice.last!, changes: changes))
            }
        }
    }

    /// The extensions read what the app writes, without linking it.
    func testReadsASavedSession() throws {
        var session = CaptureSession.empty(title: "Bus check")
        session.samples = DemoSignalGenerator.samples(count: 8_000, channelCount: 8, sampleRateHz: 8_000_000)
        session.channelLabels = ["RX", "SCL", "SDA", "CS", "SCK", "MOSI", "MISO", "PWM"]
        session.activeDecoders = [
            DecoderConfiguration(decoderID: "uart", channelMap: [.rx: 0]),
            DecoderConfiguration(decoderID: "i2c", channelMap: [.scl: 1, .sda: 2])
        ]
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).logicflowsession")
        defer { try? FileManager.default.removeItem(at: url) }
        try SessionDocumentStore(defaults: UserDefaults(suiteName: UUID().uuidString)!).save(session: session, to: url)

        let preview = try SessionPreview(data: Data(contentsOf: url), columnCount: 800)

        XCTAssertEqual(preview.title, "Bus check")
        XCTAssertEqual(preview.channelNames, session.channelLabels)
        XCTAssertEqual(preview.columns.count, 800)
        XCTAssertEqual(preview.summary, "8 channels · 8 MHz · 1.0 ms · Decoded: UART, I²C")
    }
}
