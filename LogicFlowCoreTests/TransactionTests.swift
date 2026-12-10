import XCTest
@testable import LogicFlowCore

/// Transactions are built from events shaped like libsigrokdecode's output: the class IDs
/// and texts below are the ones the i2c, spi and uart decoders emit.
final class TransactionTests: XCTestCase {
    private func event(_ decoder: String, _ classID: String, _ title: String, _ start: Int, _ end: Int) -> DecoderAnnotation {
        DecoderAnnotation(id: UUID(), decoderID: decoder, title: title, detail: title, startSample: start, endSample: end,
                          laneTitle: decoder, classID: classID)
    }

    func testI2CTransfersRunFromStartToStop() {
        let events = [
            event("i2c", "start", "Start", 0, 1),
            event("i2c", "address-write", "Address write: 3C", 1, 9),
            // libsigrokdecode labels the R/W bit with the same class.
            event("i2c", "address-write", "Write", 8, 9),
            event("i2c", "ack", "ACK", 9, 10),
            event("i2c", "data-write", "Data write: 00", 10, 18),
            event("i2c", "ack", "ACK", 18, 19),
            event("i2c", "data-write", "Data write: AF", 19, 27),
            event("i2c", "ack", "ACK", 27, 28),
            event("i2c", "stop", "Stop", 28, 29),
            event("i2c", "start", "Start", 40, 41),
            event("i2c", "address-read", "Address read: 48", 41, 49),
            event("i2c", "address-read", "Read", 48, 49),
            event("i2c", "ack", "ACK", 49, 50),
            event("i2c", "data-read", "Data read: 19", 50, 58),
            event("i2c", "ack", "ACK", 58, 59),
            event("i2c", "data-read", "Data read: 80", 59, 67),
            event("i2c", "nack", "NACK", 67, 68),
            event("i2c", "stop", "Stop", 68, 69)
        ]
        let transactions = TransactionBuilder.transactions(from: events.shuffled(), decoderNames: ["i2c": "I²C"])

        XCTAssertEqual(transactions.count, 2)
        XCTAssertEqual(transactions[0].summary, "Write 0x3C 00 AF")
        XCTAssertEqual(transactions[0].startSample, 0)
        XCTAssertEqual(transactions[0].endSample, 29)
        XCTAssertEqual(transactions[1].direction, .read)
        XCTAssertEqual(transactions[1].address, 0x48)
        XCTAssertEqual(transactions[1].bytes, [0x19, 0x80])
        // The reader NACKs its last byte on purpose; that is not a refusal.
        XCTAssertEqual(transactions[1].acknowledged, true)
    }

    func testI2CAddressNackAndRepeatedStartAreSeparateTransfers() {
        let events = [
            event("i2c", "start", "Start", 0, 1),
            event("i2c", "address-write", "Address write: 50", 1, 9),
            event("i2c", "ack", "ACK", 9, 10),
            event("i2c", "data-write", "Data write: 10", 10, 18),
            event("i2c", "ack", "ACK", 18, 19),
            event("i2c", "repeat-start", "Start repeat", 19, 20),
            event("i2c", "address-read", "Address read: 50", 20, 28),
            event("i2c", "nack", "NACK", 28, 29),
            event("i2c", "stop", "Stop", 29, 30)
        ]
        let transactions = TransactionBuilder.transactions(from: events)

        XCTAssertEqual(transactions.map(\.direction), [.write, .read])
        XCTAssertEqual(transactions[0].bytes, [0x10])
        XCTAssertEqual(transactions[1].acknowledged, false)
        XCTAssertTrue(transactions[1].summary.hasSuffix("(NACK)"))
    }

    func testSPIFramesFollowChipSelect() {
        let events = [
            event("spi", "mosi-data", "9F", 10, 18), event("spi", "miso-data", "FF", 10, 18),
            event("spi", "mosi-data", "00", 18, 26), event("spi", "miso-data", "EF", 18, 26),
            event("spi", "mosi-data", "00", 26, 34), event("spi", "miso-data", "40", 26, 34),
            event("spi", "mosi-transfer", "9F 00 00", 8, 36), event("spi", "miso-transfer", "FF EF 40", 8, 36),
            event("spi", "mosi-data", "05", 50, 58), event("spi", "miso-data", "00", 50, 58),
            event("spi", "mosi-transfer", "05", 48, 60), event("spi", "miso-transfer", "00", 48, 60)
        ]
        let transactions = TransactionBuilder.transactions(from: events)

        XCTAssertEqual(transactions.count, 2)
        XCTAssertEqual(transactions[0].bytes, [0x9F, 0x00, 0x00])
        XCTAssertEqual(transactions[0].responseBytes, [0xFF, 0xEF, 0x40])
        XCTAssertEqual(transactions[0].data, "9F 00 00 → FF EF 40")
        XCTAssertEqual(transactions[1].bytes, [0x05])
    }

    func testSPIWithoutChipSelectGroupsByGaps() {
        let events = [
            event("spi", "mosi-data", "01", 0, 8), event("spi", "mosi-data", "02", 8, 16),
            event("spi", "mosi-data", "03", 200, 208)
        ]
        XCTAssertEqual(TransactionBuilder.transactions(from: events).map(\.bytes), [[0x01, 0x02], [0x03]])
    }

    func testUARTLinesEndAtNewlineOrPause() {
        let text = Array("Hi\r\nOK".utf8)
        var events: [DecoderAnnotation] = []
        for (index, byte) in text.enumerated() {
            let start = index * 10 + (index >= 4 ? 0 : 0)
            events.append(event("uart", "rx-start", "Start bit", start, start + 1))
            events.append(event("uart", "rx-data", String(format: "%02X", byte), start + 1, start + 9))
            events.append(event("uart", "rx-stop", "Stop bit", start + 9, start + 10))
        }
        events.append(event("uart", "tx-data", "41", 1_000, 1_008))
        let transactions = TransactionBuilder.transactions(from: events, decoderNames: ["uart": "UART"])

        XCTAssertEqual(transactions.map(\.data), ["Hi\\r\\n", "OK", "A"])
        XCTAssertEqual(transactions.map(\.operation), ["RX", "RX", "TX"])
    }

    func testUARTReadsTheConfiguredDataFormat() {
        XCTAssertEqual(TransactionBuilder.uartValue("H", format: "ascii"), 0x48)
        XCTAssertEqual(TransactionBuilder.uartValue("[0D]", format: "ascii"), 0x0D)
        XCTAssertEqual(TransactionBuilder.uartValue("72", format: "dec"), 72)
        XCTAssertEqual(TransactionBuilder.uartValue("110", format: "oct"), 72)
        XCTAssertEqual(TransactionBuilder.uartValue("01001000", format: "bin"), 72)
        let events = [event("uart", "rx-data", "O", 0, 8), event("uart", "rx-data", "K", 10, 18)]
        let transactions = TransactionBuilder.transactions(from: events, options: ["uart": ["format": .string("ascii")]])
        XCTAssertEqual(transactions.first?.bytes, Array("OK".utf8))
    }

    func testOtherDecodersAndOldSessionsListOneRowPerEvent() {
        var legacy = event("i2c", "start", "Start", 0, 1)
        legacy.classID = nil
        let events = [
            legacy,
            event("can", "data", "Data byte 0: 0x12", 5, 9),
            event("can", "bit", "1", 5, 6)
        ]
        let transactions = TransactionBuilder.transactions(from: events)

        XCTAssertEqual(transactions.map(\.data), ["Start", "Data byte 0: 0x12"])
        XCTAssertEqual(transactions.map(\.id), [0, 1])
    }

    func testSearchFindsBytesAddressesAndText() {
        let i2c = TransactionBuilder.transactions(from: [
            event("i2c", "start", "Start", 0, 1),
            event("i2c", "address-write", "Address write: 3C", 1, 9),
            event("i2c", "data-write", "Data write: 00", 10, 18),
            event("i2c", "data-write", "Data write: AF", 19, 27),
            event("i2c", "stop", "Stop", 28, 29)
        ])[0]
        let line = TransactionBuilder.transactions(from: "Hello".utf8.enumerated().map {
            event("uart", "rx-data", String(format: "%02X", $0.element), $0.offset * 10, $0.offset * 10 + 8)
        })[0]

        XCTAssertTrue(TransactionQuery("3C").matches(i2c))
        XCTAssertTrue(TransactionQuery("0x3c").matches(i2c))
        XCTAssertTrue(TransactionQuery("00 AF").matches(i2c))
        XCTAssertFalse(TransactionQuery("AF 00").matches(i2c))
        XCTAssertTrue(TransactionQuery("addr:0x3C").matches(i2c))
        XCTAssertFalse(TransactionQuery("addr:48").matches(i2c))
        XCTAssertTrue(TransactionQuery("hello").matches(line))
        XCTAssertTrue(TransactionQuery("\"ell\"").matches(line))
        XCTAssertFalse(TransactionQuery("\"3C\"").matches(line))
        XCTAssertTrue(TransactionQuery("48 65").matches(line))
    }
}
