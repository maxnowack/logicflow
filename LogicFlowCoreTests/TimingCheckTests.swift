import XCTest
@testable import LogicFlowCore

final class TimingCheckTests: XCTestCase {
    private func config(_ id: String, _ channels: [String: Int], _ options: [String: DecoderOptionValue] = [:]) -> DecoderConfiguration {
        DecoderConfiguration(decoderID: id, channelMap: [:], channels: channels, options: options)
    }

    private func findings(_ config: DecoderConfiguration, _ samples: [UInt16], rate: Int) -> [TimingCheck.Finding] {
        TimingCheck.findings(for: config, samples: samples, sampleRateHz: rate, channelLabels: [])
    }

    /// Nine-clock bursts on bit 0 (idle high), SDA on bit 1 held high.
    private func i2cClock(half: Int, bursts: Int = 4) -> [UInt16] {
        var samples = [UInt16](repeating: 0b11, count: half * 20)
        for _ in 0..<bursts {
            for _ in 0..<9 {
                samples += [UInt16](repeating: 0b10, count: half)
                samples += [UInt16](repeating: 0b11, count: half)
            }
            samples += [UInt16](repeating: 0b11, count: half * 20)
        }
        return samples
    }

    /// 8N1 frames on bit 0, idle high, at `baud`.
    private func uart(_ text: String, baud: Double, rate: Double) -> [UInt16] {
        var levels = [Bool](repeating: true, count: Int(rate / baud * 20))
        for byte in text.utf8 {
            var position = Double(levels.count)
            for bit in [false] + (0..<8).map({ byte >> $0 & 1 == 1 }) + [Bool](repeating: true, count: 4) {
                let end = position + rate / baud
                levels += [Bool](repeating: bit, count: Int(end.rounded()) - Int(position.rounded()))
                position = end
            }
        }
        levels += [Bool](repeating: true, count: Int(rate / baud * 20))
        return levels.map { $0 ? 1 : 0 }
    }

    func testI2CClockAboveFastModeWarns() {
        // 10 MHz sampling, 10-sample half period: 500 kHz.
        let fast = findings(config("i2c", ["scl": 0, "sda": 1]), i2cClock(half: 10), rate: 10_000_000)
        XCTAssertEqual(fast.count, 1)
        XCTAssertTrue(fast[0].message.contains("500 kHz, faster than Fast-mode's 400 kHz"), fast[0].message)
        // 1.2 MHz is past Fast-mode Plus too; only that limit is named.
        let faster = findings(config("i2c", ["scl": 0, "sda": 1]), i2cClock(half: 5), rate: 12_000_000)
        XCTAssertTrue(faster[0].message.contains("Fast-mode Plus"), faster[0].message)
        // 100 kHz is within every mode.
        XCTAssertTrue(findings(config("i2c", ["scl": 0, "sda": 1]), i2cClock(half: 50), rate: 10_000_000).isEmpty)
    }

    func testUARTBaudDeviationWarnsPastTolerance() {
        let rate = 16_000_000.0
        let off = findings(config("uart", ["rx": 0], ["baudrate": .integer(115_200)]), uart("Hello", baud: 120_000, rate: rate), rate: Int(rate))
        XCTAssertEqual(off.count, 1)
        // 120,000 against 115,200 is +4.2 %; the bit time is measured in whole samples.
        XCTAssertTrue(off[0].message.hasPrefix("RX runs at"), off[0].message)
        XCTAssertTrue(off[0].message.contains("+4.2 %") || off[0].message.contains("+4.3 %"), off[0].message)
        let onSpec = findings(config("uart", ["rx": 0], ["baudrate": .integer(115_200)]), uart("Hello", baud: 116_000, rate: rate), rate: Int(rate))
        XCTAssertTrue(onSpec.isEmpty, "\(onSpec)")
    }

    func testGlitchesShorterThanHalfABitAreCounted() {
        var samples = uart("Hi", baud: 115_200, rate: 16_000_000)
        // Two one-sample spikes in the idle time before the first frame.
        samples[100] = 0
        samples[300] = 0
        let found = findings(config("uart", ["rx": 0], ["baudrate": .integer(115_200)]), samples, rate: 16_000_000)
        XCTAssertEqual(found.count, 1)
        XCTAssertTrue(found[0].message.hasPrefix("2 glitches on D0"), found[0].message)
        XCTAssertEqual(found[0].startSample, 100)
    }

    /// The demo signal is on spec: no warnings, only the SPI clock rate as information.
    func testDemoSignalRaisesNoWarnings() {
        let rate = 8_000_000
        let samples = DemoSignalGenerator.samples(count: rate / 100, channelCount: 8, sampleRateHz: rate)
        let all = [
            config("uart", ["rx": 0], ["baudrate": .integer(115_200)]),
            config("i2c", ["scl": 1, "sda": 2]),
            config("spi", ["clk": 3, "mosi": 4, "miso": 5, "cs": 6])
        ].flatMap { findings($0, samples, rate: rate) }
        XCTAssertEqual(all.filter(\.isWarning), [], "\(all.map(\.message))")
        XCTAssertEqual(all.filter { !$0.isWarning }.map(\.message), ["SCK 1 MHz"])
    }

    /// Warnings are listed as transactions; measurements stay in the lane.
    func testOnlyWarningsBecomeTransactions() {
        func annotation(_ classID: String) -> DecoderAnnotation {
            DecoderAnnotation(id: UUID(), decoderID: "spi", title: classID, detail: "", startSample: 0, endSample: 1,
                              laneTitle: "SPI Timing", rowID: TimingCheck.rowID, classID: classID)
        }
        let listed = TransactionBuilder.transactions(from: [annotation(TimingCheck.infoClassID), annotation(TimingCheck.warningClassID)])
        XCTAssertEqual(listed.map(\.text), [TimingCheck.warningClassID])
    }
}
