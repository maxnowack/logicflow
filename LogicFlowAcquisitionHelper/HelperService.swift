import Foundation

final class HelperService: NSObject, AcquisitionXPCProtocol {
    private let bridge = SigrokBridge()
    private let engine = HelperMockEngine()
    private var scannedBridgeDevices: [String: DeviceSummary] = [:]
    private var connectedRealDeviceID: String?
    private var realCapturePlans: [UUID: RealHardwareCapturePlan] = [:]
    private var captureStreams: [UUID: HelperCaptureStreamState] = [:]

    func getAppDiagnostics(reply: @escaping (Data?, NSError?) -> Void) {
        reply(try? XPCPayloadCodec.encode(engine.diagnostics()), nil)
    }

    func scanDevices(reply: @escaping (Data?, NSError?) -> Void) {
        let bridgeDevices = bridge.scanDevices()
        let devices = bridgeDevices.compactMap { dictionary -> DeviceSummary? in
            guard
                let id = dictionary["id"] as? String,
                let name = dictionary["displayName"] as? String
            else {
                return nil
            }

            let channelCount = max((dictionary["channelCount"] as? NSNumber)?.intValue ?? 8, 1)
            let requiresRuntimeFirmware = (dictionary["requiresRuntimeFirmware"] as? NSNumber)?.boolValue ?? false
            let supportedRates = channelCount > 8 ? [1, 2, 4, 8, 12] : DeviceProfile.weActLogicAnalyzerV1.supportedSampleRatesMHz

            return DeviceSummary(
                id: id,
                displayName: name,
                profile: .weActLogicAnalyzerV1,
                status: requiresRuntimeFirmware ? .found : .ready,
                requiresRuntimeFirmware: requiresRuntimeFirmware,
                channelCount: channelCount,
                supportedSampleRatesMHz: supportedRates
            )
        }

        scannedBridgeDevices = Dictionary(uniqueKeysWithValues: devices.map { ($0.id, $0) })

        let result = devices.isEmpty ? (BuildFlags.demoModeEnabled ? engine.scanDevices() : []) : devices
        reply(try? XPCPayloadCodec.encode(result), nil)
    }

    func connect(deviceID: String, reply: @escaping (Data?, NSError?) -> Void) {
        if let device = scannedBridgeDevices[deviceID] {
            connectedRealDeviceID = deviceID
            reply(try? XPCPayloadCodec.encode(device), nil)
            return
        }

        guard BuildFlags.demoModeEnabled else {
            reply(nil, NSError(domain: "LogicFlowAcquisitionHelper", code: 11, userInfo: [NSLocalizedDescriptionKey: "Selected analyzer is unavailable"]))
            return
        }

        do {
            reply(try XPCPayloadCodec.encode(try engine.connect(deviceID: deviceID)), nil)
        } catch {
            reply(nil, error as NSError)
        }
    }

    func prepareDevice(deviceID: String, reply: @escaping (Data?, NSError?) -> Void) {
        guard BuildFlags.demoModeEnabled else {
            reply(nil, NSError(domain: "LogicFlowAcquisitionHelper", code: 12, userInfo: [NSLocalizedDescriptionKey: "Device preparation is unavailable without a real connected analyzer"]))
            return
        }
        _ = deviceID
        reply(try? XPCPayloadCodec.encode(engine.prepareDevice()), nil)
    }

    func disconnect(deviceID: String, reply: @escaping (NSError?) -> Void) {
        if connectedRealDeviceID == deviceID {
            connectedRealDeviceID = nil
        }
        reply(nil)
    }

    func startCapture(configData: Data, reply: @escaping (Data?, NSError?) -> Void) {
        do {
            let config = try XPCPayloadCodec.decode(CaptureConfiguration.self, from: configData)
            if let deviceID = connectedRealDeviceID, let device = scannedBridgeDevices[deviceID] {
                try validateRealCapture(config: config, for: device)
                let summary = CaptureSessionSummary(
                    id: UUID(),
                    deviceName: device.displayName,
                    startedAt: Date(),
                    configuration: config
                )
                try bridge.startCapture(
                    withID: summary.id.uuidString,
                    deviceID: deviceID,
                    sampleRateHz: UInt64(config.sampleRateMHz * 1_000_000),
                    channelCount: config.channelCount,
                    limitMode: config.captureLimit.mode.rawValue,
                    limitValue: config.captureLimit.value
                )

                realCapturePlans[summary.id] = RealHardwareCapturePlan(device: device, configuration: config)
                reply(try XPCPayloadCodec.encode(summary), nil)
                return
            }

            guard BuildFlags.demoModeEnabled else {
                throw NSError(domain: "LogicFlowAcquisitionHelper", code: 13, userInfo: [NSLocalizedDescriptionKey: "No real analyzer is connected for capture"])
            }

            let summary = engine.startCapture(config: config)
            captureStreams[summary.id] = HelperCaptureStreamState(
                pendingEvents: engine.captureEvents(for: summary),
                isTerminal: false,
                terminalError: nil
            )
            reply(try XPCPayloadCodec.encode(summary), nil)
        } catch {
            reply(nil, error as NSError)
        }
    }

    func pollCaptureEvents(sessionID: String, reply: @escaping (Data?, NSError?) -> Void) {
        if let bridgeResponse = bridge.pollCapture(withID: sessionID) {
            do {
                let response = try decodeBridgePollResponse(bridgeResponse)
                if response.isTerminal, let uuid = UUID(uuidString: sessionID) {
                    realCapturePlans.removeValue(forKey: uuid)
                }
                reply(try XPCPayloadCodec.encode(response), nil)
            } catch {
                reply(nil, error as NSError)
            }
            return
        }

        guard let uuid = UUID(uuidString: sessionID), var stream = captureStreams[uuid] else {
            let response = CaptureEventPollResponse(
                events: [],
                isTerminal: true,
                terminalError: UserPresentableError(
                    title: "Capture not found",
                    body: "The requested capture session could not be resumed.",
                    primaryAction: "Retry",
                    secondaryAction: "Show Details",
                    diagnostics: "Missing helper capture stream for session \(sessionID)"
                )
            )
            reply(try? XPCPayloadCodec.encode(response), nil)
            return
        }

        let batchCount = min(stream.pendingEvents.count, 4)
        let events = Array(stream.pendingEvents.prefix(batchCount))
        stream.pendingEvents.removeFirst(batchCount)
        let finishedByEvents = events.contains(.captureEnded)
        let isTerminal = stream.pendingEvents.isEmpty || stream.isTerminal || finishedByEvents
        let response = CaptureEventPollResponse(
            events: events,
            isTerminal: isTerminal,
            terminalError: isTerminal ? stream.terminalError : nil
        )

        if isTerminal {
            captureStreams.removeValue(forKey: uuid)
            realCapturePlans.removeValue(forKey: uuid)
        } else {
            captureStreams[uuid] = stream
        }

        reply(try? XPCPayloadCodec.encode(response), nil)
    }

    func stopCapture(sessionID: String, reply: @escaping (NSError?) -> Void) {
        if let uuid = UUID(uuidString: sessionID) {
            bridge.stopCapture(withID: sessionID)
            if var stream = captureStreams[uuid] {
                stream.pendingEvents.append(.captureEnded)
                stream.isTerminal = true
                captureStreams[uuid] = stream
            }
            realCapturePlans.removeValue(forKey: uuid)
        }
        reply(nil)
    }

    func cancelCapture(sessionID: String, reply: @escaping (NSError?) -> Void) {
        if let uuid = UUID(uuidString: sessionID) {
            bridge.cancelCapture(withID: sessionID)
            captureStreams.removeValue(forKey: uuid)
            realCapturePlans.removeValue(forKey: uuid)
        }
        reply(nil)
    }

    func listAvailableDecoders(reply: @escaping (Data?, NSError?) -> Void) {
        reply(try? XPCPayloadCodec.encode(engine.listAvailableDecoders()), nil)
    }

    func runDecoder(sessionID: String, configData: Data, reply: @escaping (Data?, NSError?) -> Void) {
        _ = sessionID
        do {
            let config = try XPCPayloadCodec.decode(DecoderConfiguration.self, from: configData)
            reply(try XPCPayloadCodec.encode(engine.runDecoder(config)), nil)
        } catch {
            reply(nil, error as NSError)
        }
    }

    func exportCapture(sessionData: Data, exportConfigData: Data, destinationPath: String, reply: @escaping (Data?, NSError?) -> Void) {
        do {
            let session = try XPCPayloadCodec.decode(CaptureSession.self, from: sessionData)
            let exportConfig = try XPCPayloadCodec.decode(ExportConfiguration.self, from: exportConfigData)
            let result = try engine.export(session: session, config: exportConfig, destinationPath: destinationPath)
            reply(try XPCPayloadCodec.encode(result), nil)
        } catch {
            reply(nil, error as NSError)
        }
    }

    func loadDemoCapture(reply: @escaping (Data?, NSError?) -> Void) {
        guard BuildFlags.demoModeEnabled else {
            reply(nil, NSError(domain: "LogicFlowAcquisitionHelper", code: 14, userInfo: [NSLocalizedDescriptionKey: "Demo mode is disabled in this build"]))
            return
        }
        reply(try? XPCPayloadCodec.encode(engine.demoCapture()), nil)
    }

    func getBridgeStatus(reply: @escaping (Data?, NSError?) -> Void) {
        let status = HelperBridgeStatus(
            helperVersion: 1,
            sigrokAvailable: bridge.sigrokAvailable,
            sigrokdecodeAvailable: bridge.sigrokdecodeAvailable,
            backendDescription: bridge.backendDescription
        )
        reply(try? XPCPayloadCodec.encode(status), nil)
    }

    private func validateRealCapture(config: CaptureConfiguration, for device: DeviceSummary) throws {
        guard config.channelCount > 0, config.channelCount <= device.channelCount else {
            throw NSError(
                domain: "LogicFlowAcquisitionHelper",
                code: 2,
                userInfo: [NSLocalizedDescriptionKey: "Requested channel count exceeds detected hardware capability"]
            )
        }

        guard device.supportedSampleRatesMHz.contains(config.sampleRateMHz) else {
            throw NSError(
                domain: "LogicFlowAcquisitionHelper",
                code: 3,
                userInfo: [NSLocalizedDescriptionKey: "Requested sample rate is not supported by the detected hardware"]
            )
        }

        if config.channelCount > 8 && config.sampleRateMHz > 12 {
            throw NSError(
                domain: "LogicFlowAcquisitionHelper",
                code: 4,
                userInfo: [NSLocalizedDescriptionKey: "16-channel capture cannot exceed 12 MHz on FX2-class hardware"]
            )
        }
    }

    private func decodeBridgePollResponse(_ dictionary: [AnyHashable: Any]) throws -> CaptureEventPollResponse {
        let data = try JSONSerialization.data(withJSONObject: dictionary, options: [])
        return try XPCPayloadCodec.decode(CaptureEventPollResponse.self, from: data)
    }
}
