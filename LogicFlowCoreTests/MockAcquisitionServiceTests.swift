import Foundation
import XCTest
@testable import LogicFlowCore

final class MockAcquisitionServiceTests: XCTestCase {
    func testNoDeviceScenarioReturnsEmptyList() async throws {
        let service = MockAcquisitionService(initialScenario: .noDevice)
        let devices = try await service.scanDevices()

        XCTAssertTrue(devices.isEmpty)
    }

    func testFirmwarePreparationScenarioEmitsWaitingAndReady() async throws {
        let service = MockAcquisitionService(initialScenario: .needsFirmware)
        let stream = try await service.prepareDevice(deviceID: "device")
        var sawWaiting = false
        var readyDevice: DeviceSummary?

        for try await event in stream {
            switch event {
            case .waitingForReenumeration:
                sawWaiting = true
            case .deviceReady(let device):
                readyDevice = device
            default:
                break
            }
        }

        XCTAssertTrue(sawWaiting)
        XCTAssertEqual(readyDevice?.status, .ready)
        XCTAssertEqual(readyDevice?.displayName, DeviceProfile.weActLogicAnalyzerV1.displayName)
    }

    func testCaptureStreamProducesSamplesAndTrigger() async throws {
        let service = MockAcquisitionService(initialScenario: .readyDevice)
        let summary = try await service.startCapture(config: .default)
        let stream = try await service.subscribeToCaptureStream(sessionID: summary.id)
        var sampleCount = 0
        var triggerIndex: Int?

        for try await event in stream {
            switch event {
            case .logicChunk(let chunk):
                sampleCount += chunk.samples.count
            case .triggerObserved(let sample):
                triggerIndex = sample
            default:
                break
            }
        }

        XCTAssertGreaterThan(sampleCount, 0)
        XCTAssertNotNil(triggerIndex)
    }

    func testDisconnectDuringCapturePreservesPartialStreamAndThrows() async throws {
        let service = MockAcquisitionService(initialScenario: .disconnectDuringCapture)
        let summary = try await service.startCapture(config: .default)
        let stream = try await service.subscribeToCaptureStream(sessionID: summary.id)
        var sampleCount = 0

        do {
            for try await event in stream {
                if case let .logicChunk(chunk) = event {
                    sampleCount += chunk.samples.count
                }
            }
            XCTFail("Expected disconnect error")
        } catch let error as UserPresentableError {
            XCTAssertEqual(error.title, "Analyzer disconnected during capture")
            XCTAssertGreaterThan(sampleCount, 0)
        }
    }

    func testDecoderCatalogAndMockOutputAreAvailable() async throws {
        let service = MockAcquisitionService(initialScenario: .readyDevice)
        let decoders = await service.listAvailableDecoders()

        XCTAssertEqual(decoders.map(\.id), ["i2c", "spi", "uart"])

        let annotations = try await service.runDecoder(
            sessionID: UUID(),
            decoderConfig: DecoderConfiguration(decoderID: "i2c", channelMap: [.scl: 0, .sda: 1])
        )

        XCTAssertFalse(annotations.isEmpty)
        XCTAssertEqual(annotations.first?.decoderID, "i2c")
    }
}
