import XCTest
@testable import LogicFlowCore

final class StackingTests: XCTestCase {
    private let i2c = DecoderDescriptor(id: "i2c", displayName: "I²C", requiredChannels: [], optionalChannels: [],
                                        inputs: ["logic"], outputs: ["i2c"])
    private let spi = DecoderDescriptor(id: "spi", displayName: "SPI", requiredChannels: [], optionalChannels: [],
                                        inputs: ["logic"], outputs: ["spi"])
    private let eeprom = DecoderDescriptor(id: "eeprom24xx", displayName: "24xx EEPROM", requiredChannels: [], optionalChannels: [],
                                           inputs: ["i2c"], outputs: [])

    func testOnlyMatchingDecodersStack() {
        XCTAssertTrue(eeprom.canStack(on: i2c))
        XCTAssertFalse(eeprom.canStack(on: spi))
        XCTAssertFalse(i2c.canStack(on: i2c), "a channel decoder never stacks")
        XCTAssertFalse(eeprom.readsChannels)
        // A helper older than 1.1 reports no inputs: everything reads channels, nothing stacks.
        let legacy = DecoderDescriptor(id: "i2c", displayName: "I²C", requiredChannels: [], optionalChannels: [])
        XCTAssertTrue(legacy.readsChannels)
        XCTAssertFalse(eeprom.canStack(on: legacy))
    }

    func testRequestCarriesTheStackWithNamesAndOptions() throws {
        let session = CaptureSession.empty()
        let config = DecoderConfiguration(decoderID: "i2c", channelMap: [:], channels: ["scl": 1, "sda": 2],
                                          stack: [StackedDecoder(decoderID: "eeprom24xx", options: ["chip": .string("generic")])])
        XCTAssertEqual(config.decoderIDs, ["i2c", "eeprom24xx"])
        let request = DecodeRequest(session: session, configuration: config, descriptor: i2c, catalog: [i2c, eeprom])
        XCTAssertEqual(request.stack, [StackedDecodeRequest(decoderID: "eeprom24xx", displayName: "24xx EEPROM", options: ["chip": .string("generic")])])

        // Without a stack the field stays out of the payload, as a 1.0 helper expects.
        let plain = DecodeRequest(session: session, configuration: DecoderConfiguration(decoderID: "i2c", channelMap: [:]), descriptor: i2c)
        let json = String(decoding: try JSONEncoder().encode(plain), as: UTF8.self)
        XCTAssertFalse(json.contains("stack"))
    }

    func testConfigurationsSavedBy10StillDecode() throws {
        let json = #"{"decoderID":"i2c","channelMap":[],"channels":{"scl":1}}"#
        let config = try JSONDecoder().decode(DecoderConfiguration.self, from: Data(json.utf8))
        XCTAssertNil(config.stack)
        XCTAssertEqual(config.decoderIDs, ["i2c"])
    }
}
