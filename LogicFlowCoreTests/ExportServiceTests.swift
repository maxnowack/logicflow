import Foundation
import XCTest
@testable import LogicFlowCore

final class ExportServiceTests: XCTestCase {
    func testRawExportWritesBinaryPayload() throws {
        let session = DemoCaptureFactory.makeDemoSession(sampleCount: 256)
        let destination = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).bin")

        let result = try ExportService().export(session: session, configuration: ExportConfiguration(format: .raw), to: destination)
        let data = try Data(contentsOf: destination)

        XCTAssertEqual(result.format, .raw)
        XCTAssertEqual(result.byteCount, data.count)
        XCTAssertEqual(data.count, session.samples.count * MemoryLayout<UInt16>.size)
    }

    func testCSVExportIncludesHeaderAndRows() throws {
        let session = DemoCaptureFactory.makeDemoSession(sampleCount: 16)
        let destination = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).csv")

        let result = try ExportService().export(session: session, configuration: ExportConfiguration(format: .csv), to: destination)
        let contents = try String(contentsOf: destination)

        XCTAssertEqual(result.format, .csv)
        XCTAssertTrue(contents.contains("sample,time_seconds,value_hex"))
        XCTAssertTrue(contents.contains("0,"))
    }

    func testExportFailsForDirectoryDestination() throws {
        let session = DemoCaptureFactory.makeDemoSession(sampleCount: 16)
        let destination = FileManager.default.temporaryDirectory

        XCTAssertThrowsError(try ExportService().export(session: session, configuration: ExportConfiguration(format: .csv), to: destination))
    }
}
