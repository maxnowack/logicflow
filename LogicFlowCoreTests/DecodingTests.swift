import Foundation
import XCTest
@testable import LogicFlowCore

final class DecodingTests: XCTestCase {
    // MARK: AnnotationIndex

    func testAnnotationIndexMatchesBruteForceFilter() {
        var generator = SystemRandomNumberGenerator()
        let lanes = ["UART RX", "I2C Address/data", "SPI MOSI data"]
        let annotations = (0..<3_000).map { _ -> DecoderAnnotation in
            let start = Int.random(in: 0..<100_000, using: &generator)
            let length = Int.random(in: 0..<(Bool.random(using: &generator) ? 40 : 2_000), using: &generator)
            return DecoderAnnotation(
                id: UUID(), decoderID: "x", title: "t", detail: "d",
                startSample: start, endSample: start + length,
                laneTitle: lanes.randomElement(using: &generator)!
            )
        }
        let index = AnnotationIndex(annotations: annotations)

        var expectedTitles: [String] = []
        for annotation in annotations where !expectedTitles.contains(annotation.laneTitle) {
            expectedTitles.append(annotation.laneTitle)
        }
        XCTAssertEqual(index.laneTitles, expectedTitles)

        for _ in 0..<300 {
            let lower = Int.random(in: -500..<101_000, using: &generator)
            let range = lower..<(lower + Int.random(in: 1..<20_000, using: &generator))
            for (lane, title) in index.laneTitles.enumerated() {
                let expected = annotations
                    .filter { $0.laneTitle == title && $0.endSample >= range.lowerBound && $0.startSample < range.upperBound }
                    .map(\.id)
                let found = index.annotations(inLane: lane, overlapping: range).map(\.id)
                XCTAssertEqual(Set(found), Set(expected), "lane \(title), range \(range)")
                XCTAssertEqual(found.count, expected.count)
            }
        }
    }

    func testAnnotationIndexHandlesEmptyInput() {
        let index = AnnotationIndex(annotations: [])
        XCTAssertTrue(index.isEmpty)
        XCTAssertEqual(index.annotations(inLane: 0, overlapping: 0..<10), [])
    }

    // MARK: Formats

    /// Session files from before libsigrokdecode store only the role-keyed `channelMap`.
    func testLegacyDecoderConfigurationStillDecodes() throws {
        let legacy = DecoderConfiguration(decoderID: "i2c", channelMap: [.scl: 0, .sda: 1])
        let data = try JSONEncoder().encode(legacy)
        let json = String(decoding: data, as: UTF8.self)
        XCTAssertFalse(json.contains("\"channels\""), "a legacy configuration must not write the new field")

        let decoded = try JSONDecoder().decode(DecoderConfiguration.self, from: data)
        XCTAssertEqual(decoded.assignments, ["scl": 0, "sda": 1])
        XCTAssertNil(decoded.options)
        XCTAssertNil(decoded.visibleRows)
    }

    func testAssigningKeepsLegacyMapInStepForKnownRoles() {
        var configuration = DecoderConfiguration(decoderID: "uart", channelMap: [:])
        configuration.assign("rx", to: 3)
        configuration.assign("data0", to: 5)
        XCTAssertEqual(configuration.assignments, ["rx": 3, "data0": 5])
        XCTAssertEqual(configuration.channelMap, [.rx: 3])

        configuration.assign("rx", to: nil)
        XCTAssertEqual(configuration.assignments, ["data0": 5])
        XCTAssertEqual(configuration.channelMap, [:])
    }

    func testOptionValuesRoundTripAsPlainJSON() throws {
        let options: [String: DecoderOptionValue] = ["baudrate": .integer(115_200), "parity": .string("none"), "ratio": .number(0.5)]
        let data = try JSONEncoder().encode(options)
        XCTAssertEqual(try JSONDecoder().decode([String: DecoderOptionValue].self, from: data), options)
        XCTAssertEqual(DecoderOptionValue.parse("9600", like: .integer(115_200)), .integer(9_600))
        XCTAssertNil(DecoderOptionValue.parse("fast", like: .integer(115_200)))
    }

    func testSamplesArePackedLittleEndianPerUnitSize() {
        let samples: [UInt16] = [0x0001, 0x00FF, 0x1234]
        XCTAssertEqual([UInt8](DecodeRequest.packedSamples(samples, unitSize: 1)), [0x01, 0xFF, 0x34])
        XCTAssertEqual([UInt8](DecodeRequest.packedSamples(samples, unitSize: 2)), [0x01, 0x00, 0xFF, 0x00, 0x34, 0x12])
    }

    func testDefaultRowsLeaveOutBitRows() {
        let descriptor = DecoderDescriptor(
            id: "uart", displayName: "UART", requiredChannels: [], optionalChannels: [],
            annotationRows: [
                DecoderAnnotationRow(id: "rx-data", summary: "RX"),
                DecoderAnnotationRow(id: "rx-bits", summary: "RX bits"),
                DecoderAnnotationRow(id: "bits", summary: "Bits")
            ]
        )
        XCTAssertEqual(descriptor.defaultVisibleRows, ["rx-data"])
    }

    // MARK: Demo signal

    /// The demo carries the bytes `DemoSignalGenerator` documents; checked by minimal
    /// reference decoders, independent of libsigrokdecode.
    func testDemoSignalCarriesUARTText() {
        let rate = 8_000_000
        let samples = DemoSignalGenerator.samples(count: 40_000, channelCount: 8, sampleRateHz: rate)
        let bytes = Self.referenceUART(samples, channel: 0, samplesPerBit: Double(rate) / Double(DemoSignalGenerator.uartBaud))
        XCTAssertGreaterThanOrEqual(bytes.count, DemoSignalGenerator.uartText.count)
        XCTAssertEqual(Array(bytes.prefix(DemoSignalGenerator.uartText.count)), DemoSignalGenerator.uartText)
    }

    func testDemoSignalCarriesSPITransfer() {
        let samples = DemoSignalGenerator.samples(count: 8_192, channelCount: 8, sampleRateHz: 8_000_000)
        let (mosi, miso) = Self.referenceSPI(samples, clk: 3, mosi: 4, miso: 5, cs: 6)
        XCTAssertEqual(Array(mosi.prefix(4)), DemoSignalGenerator.spiMOSI)
        XCTAssertEqual(Array(miso.prefix(4)), DemoSignalGenerator.spiMISO)
    }

    func testDemoSignalCarriesI2CTransactions() {
        let samples = DemoSignalGenerator.samples(count: 60_000, channelCount: 8, sampleRateHz: 8_000_000)
        let bytes = Self.referenceI2C(samples, scl: 1, sda: 2)
        let write = [DemoSignalGenerator.i2cWrite.address << 1] + DemoSignalGenerator.i2cWrite.bytes
        let read = [DemoSignalGenerator.i2cRead.address << 1 | 1] + DemoSignalGenerator.i2cRead.bytes
        XCTAssertEqual(Array(bytes.prefix(write.count + read.count)), write + read)
    }

    func testDemoSignalWorksAtTheLowestSampleRate() {
        let rate = 1_000_000
        let samples = DemoSignalGenerator.samples(count: 20_000, channelCount: 8, sampleRateHz: rate)
        let uart = Self.referenceUART(samples, channel: 0, samplesPerBit: Double(rate) / Double(DemoSignalGenerator.uartBaud))
        XCTAssertEqual(Array(uart.prefix(5)), Array(DemoSignalGenerator.uartText.prefix(5)))
        XCTAssertEqual(Array(Self.referenceSPI(samples, clk: 3, mosi: 4, miso: 5, cs: 6).mosi.prefix(4)), DemoSignalGenerator.spiMOSI)
    }

    // MARK: Reference decoders

    private static func bit(_ sample: UInt16, _ channel: Int) -> Bool {
        (sample >> UInt16(channel)) & 1 == 1
    }

    private static func referenceUART(_ samples: [UInt16], channel: Int, samplesPerBit: Double) -> [UInt8] {
        var bytes: [UInt8] = []
        var index = 1
        while index < samples.count {
            guard bit(samples[index - 1], channel), !bit(samples[index], channel) else {
                index += 1
                continue
            }
            let start = Double(index)
            let end = Int(start + samplesPerBit * 9.5)
            guard end < samples.count else { break }
            var value: UInt8 = 0
            for bitIndex in 0..<8 where bit(samples[Int(start + samplesPerBit * (1.5 + Double(bitIndex)))], channel) {
                value |= 1 << UInt8(bitIndex)
            }
            bytes.append(value)
            index = end
        }
        return bytes
    }

    private static func referenceSPI(_ samples: [UInt16], clk: Int, mosi: Int, miso: Int, cs: Int) -> (mosi: [UInt8], miso: [UInt8]) {
        var outBytes: [UInt8] = []
        var inBytes: [UInt8] = []
        var outValue: UInt8 = 0
        var inValue: UInt8 = 0
        var count = 0
        for index in 1..<samples.count {
            if bit(samples[index], cs) {
                count = 0
                continue
            }
            guard !bit(samples[index - 1], clk), bit(samples[index], clk) else { continue }
            outValue = outValue << 1 | (bit(samples[index], mosi) ? 1 : 0)
            inValue = inValue << 1 | (bit(samples[index], miso) ? 1 : 0)
            count += 1
            if count == 8 {
                outBytes.append(outValue)
                inBytes.append(inValue)
                count = 0
            }
        }
        return (outBytes, inBytes)
    }

    private static func referenceI2C(_ samples: [UInt16], scl: Int, sda: Int) -> [UInt8] {
        var bytes: [UInt8] = []
        var bits: [Bool] = []
        var inTransfer = false
        for index in 1..<samples.count {
            let previous = samples[index - 1]
            let current = samples[index]
            let sclHigh = bit(current, scl) && bit(previous, scl)
            if sclHigh, bit(previous, sda), !bit(current, sda) {
                inTransfer = true
                bits = []
            } else if sclHigh, !bit(previous, sda), bit(current, sda) {
                inTransfer = false
            } else if inTransfer, !bit(previous, scl), bit(current, scl) {
                bits.append(bit(current, sda))
                if bits.count == 9 {
                    bytes.append(bits.prefix(8).reduce(0) { $0 << 1 | ($1 ? 1 : 0) })
                    bits = []
                }
            }
        }
        return bytes
    }
}
