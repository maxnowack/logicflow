import XCTest
@testable import LogicFlowCore

final class DeviceCatalogTests: XCTestCase {
    private func transaction(_ decoder: String, _ direction: DecodedTransaction.Direction, address: Int? = nil,
                             bytes: [UInt8], response: [UInt8] = []) -> DecodedTransaction {
        DecodedTransaction(id: 0, decoderID: decoder, protocolName: decoder, startSample: 0, endSample: 1, direction: direction,
                           address: address, bytes: bytes, responseBytes: response, acknowledged: true, text: nil,
                           firstAnnotationID: UUID())
    }

    func testI2CAddressesNameTheirParts() {
        XCTAssertEqual(DeviceCatalog.i2cLabel(for: 0x3C), "SSD1306 / SH1106 OLED display?")
        XCTAssertEqual(DeviceCatalog.i2cLabel(for: 0x5C), "AM2320 humidity sensor")
        XCTAssertEqual(DeviceCatalog.i2cLabel(for: 0x48), "TMP102 / ADS1115 / LM75?")
        // Only strapped there: named when nothing has the address as its default.
        XCTAssertEqual(DeviceCatalog.i2cLabel(for: 0x7F), "PCA9685 PWM driver")
        XCTAssertNil(DeviceCatalog.i2cLabel(for: 0x03))
    }

    func testRegisterIsNamedOnlyWhenEveryCandidateAgrees() {
        let display = DeviceCatalog.annotate([transaction("i2c", .write, address: 0x3C, bytes: [0x00, 0xAF])])[0]
        XCTAssertEqual(display.device, "SSD1306 / SH1106 OLED display? · Command")
        // 0x48 is a TMP102, an ADS1115 or an LM75; only the TMP102 names register 0.
        let sensor = DeviceCatalog.annotate([transaction("i2c", .write, address: 0x48, bytes: [0x00])])[0]
        XCTAssertEqual(sensor.device, "TMP102 / ADS1115 / LM75?")
    }

    func testJEDECIDDecodesManufacturerAndCapacity() {
        XCTAssertEqual(DeviceCatalog.flash(jedecID: [0xEF, 0x40, 0x18])?.name, "Winbond W25Q128")
        XCTAssertEqual(DeviceCatalog.flash(jedecID: [0xC2, 0x20, 0x17])?.name, "Macronix flash, 64 Mbit")
        XCTAssertNil(DeviceCatalog.flash(jedecID: [0xFF, 0xFF, 0xFF]))
    }

    func testSPICommandsAreNamedOnlyOnAnIdentifiedFlashBus() {
        let id = transaction("spi", .exchange, bytes: [0x9F, 0, 0, 0], response: [0xFF, 0xEF, 0x40, 0x18])
        let read = transaction("spi", .exchange, bytes: [0x03, 0, 0x10, 0], response: [0xFF, 0xFF, 0x12, 0x34])
        let named = DeviceCatalog.annotate([id, read])
        XCTAssertEqual(named[0].device, "Read JEDEC ID → Winbond W25Q128")
        XCTAssertEqual(named[1].device, "Winbond W25Q128 · Read")
        XCTAssertNil(DeviceCatalog.annotate([read])[0].device)
    }

    func testSearchFindsDeviceNames() {
        let named = DeviceCatalog.annotate([transaction("i2c", .write, address: 0x3C, bytes: [0x40])])[0]
        XCTAssertTrue(TransactionQuery("ssd1306").matches(named))
    }
}
