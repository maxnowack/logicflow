import XCTest
@testable import LogicFlowCore

final class ProtocolDetectorTests: XCTestCase {
    /// The demo signal carries UART, I2C, SPI and PWM on known channels at known rates.
    func testDetectsEveryProtocolOfTheDemoSignal() {
        for rate in [8_000_000, 24_000_000] {
            let samples = DemoSignalGenerator.samples(count: rate / 100, channelCount: 8, sampleRateHz: rate)
            let suggestions = ProtocolDetector.suggestions(samples: samples, sampleRateHz: rate, channelCount: 8)
            let byID = Dictionary(uniqueKeysWithValues: suggestions.map { ($0.decoderID, $0) })

            XCTAssertEqual(Set(byID.keys), ["uart", "i2c", "spi", "pwm"], "at \(rate) Hz: \(suggestions.map(\.title))")
            XCTAssertEqual(byID["uart"]?.channels, ["rx": 0])
            XCTAssertEqual(byID["uart"]?.options["baudrate"], .integer(115_200))
            XCTAssertEqual(byID["i2c"]?.channels, ["scl": 1, "sda": 2])
            XCTAssertEqual(byID["i2c"]?.title, "I²C 100 kHz on D1/D2")
            XCTAssertEqual(byID["spi"]?.channels, ["clk": 3, "mosi": 4, "miso": 5, "cs": 6])
            XCTAssertEqual(byID["spi"]?.options["cpol"], .integer(0))
            XCTAssertEqual(byID["spi"]?.options["cpha"], .integer(0))
            XCTAssertEqual(byID["spi"]?.options["cs_polarity"], .string("active-low"))
            XCTAssertEqual(byID["pwm"]?.channels, ["data": 7])
            XCTAssertEqual(byID["pwm"]?.title, "PWM 10 kHz, 30 % on D7")
        }
    }

    func testQuietAndUnusedChannelsSuggestNothing() {
        let quiet = [UInt16](repeating: 0b1010, count: 10_000)
        XCTAssertTrue(ProtocolDetector.suggestions(samples: quiet, sampleRateHz: 1_000_000, channelCount: 8).isEmpty)

        // Random noise is no protocol.
        var generator = SystemRandomNumberGenerator()
        let noise = (0..<20_000).map { _ in UInt16.random(in: 0...255, using: &generator) }
        let found = ProtocolDetector.suggestions(samples: noise, sampleRateHz: 1_000_000, channelCount: 8)
        XCTAssertTrue(found.isEmpty, "\(found.map(\.title))")
    }

    func testUARTBaudRateSnapsToStandardRatesAndOtherwiseRounds() {
        for baud in [9_600, 57_600, 115_200, 1_000_000] {
            let rate = 16_000_000
            let line = DigitalLine(samples: uart("Hi!", baud: Double(baud), rate: Double(rate)), channel: 0)
            XCTAssertEqual(ProtocolDetector.uartBaudRate(line, rate: Double(rate)), baud)
        }
        let odd = DigitalLine(samples: uart("Hi!", baud: 83_333, rate: 8_000_000), channel: 0)
        XCTAssertEqual(ProtocolDetector.uartBaudRate(odd, rate: 8_000_000), 83_300)
    }

    func testBrokenI2CIsNotSuggested() {
        // Data changing while the clock is high everywhere is no I2C.
        var samples: [UInt16] = []
        for index in 0..<400 { samples += Array(repeating: UInt16(index % 2 == 0 ? 0b11 : 0b00), count: 10) }
        samples += Array(repeating: 0b11, count: 100)
        XCTAssertFalse(ProtocolDetector.suggestions(samples: samples, sampleRateHz: 1_000_000, channelCount: 2).contains { $0.decoderID == "i2c" })
    }

    /// 8N1 frames of `text` on bit 0, idle high, one byte time of pause between frames.
    func uart(_ text: String, baud: Double, rate: Double) -> [UInt16] {
        var levels: [Bool] = Array(repeating: true, count: Int(rate / baud * 20))
        for byte in text.utf8 {
            let bits = [false] + (0..<8).map { byte >> $0 & 1 == 1 } + [true] + Array(repeating: true, count: 10)
            for bit in bits { levels += Array(repeating: bit, count: 0) }
            var position = Double(levels.count)
            for bit in bits {
                let end = position + rate / baud
                levels += Array(repeating: bit, count: Int(end.rounded()) - Int(position.rounded()))
                position = end
            }
        }
        levels += Array(repeating: true, count: Int(rate / baud * 20))
        return levels.map { $0 ? 1 : 0 }
    }
}
