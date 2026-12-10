import Foundation
import OSLog

@MainActor
final class XPCAcquisitionService: AcquisitionServing {
    let protocolVersion = 1

    private let logger = Logger(subsystem: "de.unsou.LogicFlow", category: "XPCAcquisitionService")
    private let connection: NSXPCConnection

    init(serviceName: String = AcquisitionXPC.serviceName) {
        connection = NSXPCConnection(serviceName: serviceName)
        connection.remoteObjectInterface = NSXPCInterface(with: AcquisitionXPCProtocol.self)
        connection.interruptionHandler = { [logger] in
            logger.error("XPC connection interrupted")
        }
        connection.invalidationHandler = { [logger] in
            logger.error("XPC connection invalidated")
        }
        connection.resume()
    }

    deinit {
        connection.invalidate()
    }

    func getAppDiagnostics() async -> HelperDiagnostics {
        do {
            let status: HelperBridgeStatus = try await request { proxy, reply in
                proxy.getBridgeStatus(reply: reply)
            }

            return HelperDiagnostics(
                protocolVersion: protocolVersion,
                backendName: status.backendDescription,
                firmwareSearchPaths: ["Bundled helper-managed firmware assets"],
                buildDescription: "XPC helper v\(status.helperVersion), sigrok=\(status.sigrokAvailable), sigrokdecode=\(status.sigrokdecodeAvailable)"
            )
        } catch {
            return HelperDiagnostics(
                protocolVersion: protocolVersion,
                backendName: "XPC helper unavailable",
                firmwareSearchPaths: [],
                buildDescription: String(describing: error)
            )
        }
    }

    func scanDevices() async throws -> [DeviceSummary] {
        try await request { proxy, reply in
            proxy.scanDevices(reply: reply)
        }
    }

    func connect(deviceID: String) async throws -> DeviceSummary {
        try await request { proxy, reply in
            proxy.connect(deviceID: deviceID, reply: reply)
        }
    }

    func prepareDevice(deviceID: String) async throws -> AsyncThrowingStream<DevicePreparationEvent, Error> {
        let events: [DevicePreparationEvent] = try await request { proxy, reply in
            proxy.prepareDevice(deviceID: deviceID, reply: reply)
        }

        return AsyncThrowingStream { continuation in
            for event in events {
                continuation.yield(event)
            }
            continuation.finish()
        }
    }

    func disconnect(deviceID: String) async {
        guard let proxy = remoteProxy else { return }
        await withCheckedContinuation { continuation in
            proxy.disconnect(deviceID: deviceID) { _ in
                continuation.resume()
            }
        }
    }

    func startCapture(config: CaptureConfiguration) async throws -> CaptureSessionSummary {
        let data = try XPCPayloadCodec.encode(config)
        return try await request { proxy, reply in
            proxy.startCapture(configData: data, reply: reply)
        }
    }

    func subscribeToCaptureStream(sessionID: UUID) async throws -> AsyncThrowingStream<CaptureEvent, Error> {
        let sessionIDString = sessionID.uuidString
        return AsyncThrowingStream { continuation in
            Task {
                do {
                    while !Task.isCancelled {
                        let response: CaptureEventPollResponse = try await self.request { proxy, reply in
                            proxy.pollCaptureEvents(sessionID: sessionIDString, reply: reply)
                        }

                        for event in response.events {
                            continuation.yield(event)
                        }

                        if response.isTerminal {
                            if let error = response.terminalError {
                                continuation.finish(throwing: error)
                            } else {
                                continuation.finish()
                            }
                            return
                        }

                        try await Task.sleep(for: .milliseconds(60))
                    }

                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
        }
    }

    func stopCapture(sessionID: UUID) async throws {
        guard let proxy = remoteProxy else { throw unavailableError() }
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            proxy.stopCapture(sessionID: sessionID.uuidString) { error in
                if let error {
                    continuation.resume(throwing: error)
                } else {
                    continuation.resume()
                }
            }
        }
    }

    func cancelCapture(sessionID: UUID) async {
        guard let proxy = remoteProxy else { return }
        await withCheckedContinuation { continuation in
            proxy.cancelCapture(sessionID: sessionID.uuidString) { _ in
                continuation.resume()
            }
        }
    }

    func listAvailableDecoders() async -> [DecoderDescriptor] {
        do {
            return try await request { proxy, reply in
                proxy.listAvailableDecoders(reply: reply)
            }
        } catch {
            return []
        }
    }

    func decode(session: CaptureSession, request decodeRequest: DecodeRequest) async throws -> DecodeResult {
        let requestData = try XPCPayloadCodec.encode(decodeRequest)
        let samples = DecodeRequest.packedSamples(session.samples, unitSize: decodeRequest.unitSize)
        do {
            return try await request { proxy, reply in
                proxy.decode(requestData: requestData, samples: samples, reply: reply)
            }
        } catch let error as NSError where error.domain == "LogicFlowAcquisitionHelper.Decode" {
            // Decoder failures concern the chosen channels or options, never the analyzer.
            throw UserPresentableError(
                title: error.localizedDescription,
                body: "Check that each signal is on the right channel and that the options match the bus, then decode again.",
                primaryAction: "Choose Channels",
                secondaryAction: "Copy Details",
                diagnostics: (error.userInfo["details"] as? String) ?? String(describing: error),
                recoveryAction: .reviewDecoderChannels
            )
        }
    }

    func exportCapture(session: CaptureSession, exportConfig: ExportConfiguration, destinationURL: URL) async throws -> ExportResult {
        let sessionData = try XPCPayloadCodec.encode(session)
        let exportData = try XPCPayloadCodec.encode(exportConfig)
        return try await request { proxy, reply in
            proxy.exportCapture(sessionData: sessionData, exportConfigData: exportData, destinationPath: destinationURL.path, reply: reply)
        }
    }

    func loadDemoCapture() async throws -> CaptureSession {
        try await request { proxy, reply in
            proxy.loadDemoCapture(reply: reply)
        }
    }

    func setScenario(_ scenario: MockDeviceScenario) async {
        _ = scenario
    }

    private var remoteProxy: AcquisitionXPCProtocol? {
        connection.remoteObjectProxyWithErrorHandler { [logger] error in
            logger.error("Remote proxy error: \(error.localizedDescription, privacy: .public)")
        } as? AcquisitionXPCProtocol
    }

    private func request<T: Decodable>(
        _ body: @escaping (AcquisitionXPCProtocol, @escaping (Data?, NSError?) -> Void) -> Void
    ) async throws -> T {
        guard let proxy = remoteProxy else {
            throw unavailableError()
        }

        return try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<T, Error>) in
            body(proxy) { data, error in
                if let error {
                    self.logger.error("XPC request failed: \(error.localizedDescription, privacy: .public)")
                    continuation.resume(throwing: error)
                    return
                }

                guard let data else {
                    self.logger.error("XPC request returned no data")
                    continuation.resume(throwing: self.unavailableError())
                    return
                }

                do {
                    continuation.resume(returning: try XPCPayloadCodec.decode(T.self, from: data))
                } catch {
                    self.logger.error("XPC decode failed: \(String(describing: error), privacy: .public)")
                    continuation.resume(throwing: error)
                }
            }
        }
    }

    private func unavailableError() -> UserPresentableError {
        UserPresentableError(
            title: "Acquisition helper unavailable",
            body: "The bundled helper could not be reached. Check the embedded XPC service and reconnect the analyzer.",
            primaryAction: "Reconnect",
            secondaryAction: "Show Details",
            diagnostics: "NSXPCConnection remote proxy unavailable"
        )
    }
}

private struct HelperBridgeStatus: Codable {
    let helperVersion: Int
    let sigrokAvailable: Bool
    let sigrokdecodeAvailable: Bool
    let backendDescription: String
}
