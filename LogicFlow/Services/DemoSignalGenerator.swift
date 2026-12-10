import Foundation

/// Simulated analyzer input with real bus traffic, so the demo shows what real decoders find.
///
/// The helper compiles this same file (a symlink in `LogicFlowAcquisitionHelper/`), so the
/// in-app mock and the helper's demo device produce the same signal.
///
/// - D0: UART TX, 115 200 baud 8N1, a repeating text line
/// - D1/D2: I2C SCL/SDA at 100 kHz, a write to 0x3C, a read from a temperature sensor at 0x48
///   and a write of "LF" to an EEPROM at 0x50
/// - D3–D6: SPI CLK, MOSI, MISO, CS (mode 0, CS active low), a JEDEC ID read
/// - D7: a 10 kHz PWM signal with 30 % duty cycle
///
/// The waveforms are not a contract; tests assert what a decoder makes of them.
nonisolated enum DemoSignalGenerator {
    static let uartBaud = 115_200
    static let uartText = Array("Hello from LogicFlow!\r\n".utf8)
    static let i2cWrite: (address: UInt8, bytes: [UInt8]) = (0x3C, [0x00, 0xAF])
    static let i2cRead: (address: UInt8, bytes: [UInt8]) = (0x48, [0x19, 0x80])
    /// A 24Cxx EEPROM write: memory address 0x10, then "LF"; decodes through eeprom24xx.
    static let i2cEEPROMWrite: (address: UInt8, bytes: [UInt8]) = (0x50, [0x10, 0x4C, 0x46])
    static let spiMOSI: [UInt8] = [0x9F, 0x00, 0x00, 0x00]
    static let spiMISO: [UInt8] = [0xFF, 0xEF, 0x40, 0x18]

    static func samples(count: Int, channelCount: Int, sampleRateHz: Int) -> [UInt16] {
        let count = max(count, 0)
        let rate = Double(max(sampleRateHz, 1))
        var buffer = [UInt16](repeating: 0, count: count)
        let usable = min(max(channelCount, 0), 16)

        writeUART(channel: 0, rate: rate, into: &buffer, usable: usable)
        writeI2C(scl: 1, sda: 2, rate: rate, into: &buffer, usable: usable)
        writeSPI(clk: 3, mosi: 4, miso: 5, cs: 6, rate: rate, into: &buffer, usable: usable)
        writePWM(channel: 7, rate: rate, into: &buffer, usable: usable)
        return buffer
    }

    // MARK: Protocols

    private static func writeUART(channel: Int, rate: Double, into buffer: inout [UInt16], usable: Int) {
        var track = Track(channels: [channel], usable: usable)
        let bit = rate / Double(uartBaud)
        track.emit([true], for: bit * 12, into: &buffer)
        while !track.isFinished(buffer) {
            for byte in uartText {
                track.emit([false], for: bit, into: &buffer)
                for index in 0..<8 {
                    track.emit([(byte >> index) & 1 == 1], for: bit, into: &buffer)
                }
                track.emit([true], for: bit * 3, into: &buffer)
            }
            track.emit([true], for: bit * 30, into: &buffer)
        }
    }

    private static func writeI2C(scl: Int, sda: Int, rate: Double, into buffer: inout [UInt16], usable: Int) {
        var track = Track(channels: [scl, sda], usable: usable)
        let half = max(rate / 200_000, 4)
        let quarter = half / 2

        func start() {
            track.emit([true, true], for: half, into: &buffer)
            track.emit([true, false], for: half, into: &buffer)
            track.emit([false, false], for: quarter, into: &buffer)
        }
        func bit(_ value: Bool) {
            track.emit([false, value], for: quarter, into: &buffer)
            track.emit([true, value], for: half, into: &buffer)
            track.emit([false, value], for: quarter, into: &buffer)
        }
        func byte(_ value: UInt8, acknowledged: Bool) {
            for index in (0..<8).reversed() {
                bit((value >> index) & 1 == 1)
            }
            bit(!acknowledged)
        }
        func stop() {
            track.emit([false, false], for: quarter, into: &buffer)
            track.emit([true, false], for: half, into: &buffer)
            track.emit([true, true], for: half * 6, into: &buffer)
        }

        track.emit([true, true], for: half * 10, into: &buffer)
        while !track.isFinished(buffer) {
            start()
            byte(i2cWrite.address << 1, acknowledged: true)
            for value in i2cWrite.bytes {
                byte(value, acknowledged: true)
            }
            stop()
            start()
            byte(i2cRead.address << 1 | 1, acknowledged: true)
            for (index, value) in i2cRead.bytes.enumerated() {
                byte(value, acknowledged: index < i2cRead.bytes.count - 1)
            }
            stop()
            start()
            byte(i2cEEPROMWrite.address << 1, acknowledged: true)
            for value in i2cEEPROMWrite.bytes {
                byte(value, acknowledged: true)
            }
            stop()
            track.emit([true, true], for: half * 40, into: &buffer)
        }
    }

    private static func writeSPI(clk: Int, mosi: Int, miso: Int, cs: Int, rate: Double, into buffer: inout [UInt16], usable: Int) {
        var track = Track(channels: [clk, mosi, miso, cs], usable: usable)
        let half = max(rate / 2_000_000, 2)
        track.emit([false, false, false, true], for: half * 30, into: &buffer)
        while !track.isFinished(buffer) {
            track.emit([false, false, false, false], for: half, into: &buffer)
            for (out, back) in zip(spiMOSI, spiMISO) {
                for index in (0..<8).reversed() {
                    let o = (out >> index) & 1 == 1
                    let i = (back >> index) & 1 == 1
                    track.emit([false, o, i, false], for: half, into: &buffer)
                    track.emit([true, o, i, false], for: half, into: &buffer)
                }
            }
            track.emit([false, false, false, false], for: half, into: &buffer)
            track.emit([false, false, false, true], for: half * 120, into: &buffer)
        }
    }

    private static func writePWM(channel: Int, rate: Double, into buffer: inout [UInt16], usable: Int) {
        var track = Track(channels: [channel], usable: usable)
        let period = max(rate / 10_000, 4)
        while !track.isFinished(buffer) {
            track.emit([true], for: period * 0.3, into: &buffer)
            track.emit([false], for: period * 0.7, into: &buffer)
        }
    }

    /// Writes the levels of a group of channels over time, in fractional samples.
    private nonisolated struct Track {
        let channels: [Int]
        let usable: Int
        var cursor: Double = 0

        func isFinished(_ buffer: [UInt16]) -> Bool {
            Int(cursor) >= buffer.count
        }

        mutating func emit(_ levels: [Bool], for duration: Double, into buffer: inout [UInt16]) {
            let start = min(Int(cursor.rounded()), buffer.count)
            cursor += duration
            let end = min(Int(cursor.rounded()), buffer.count)
            guard start < end else { return }
            var setMask: UInt16 = 0
            var clearMask: UInt16 = 0
            for (channel, level) in zip(channels, levels) where channel < usable {
                if level {
                    setMask |= 1 << UInt16(channel)
                } else {
                    clearMask |= 1 << UInt16(channel)
                }
            }
            for index in start..<end {
                buffer[index] = (buffer[index] | setMask) & ~clearMask
            }
        }
    }
}
