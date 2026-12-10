import Foundation
import OSLog

final class HelperService: NSObject, AcquisitionXPCProtocol {
    private let logger = Logger(subsystem: "de.unsou.LogicFlow", category: "HelperService")
    private let bridge = SigrokBridge()
    private let engine = HelperMockEngine()
    /// libsigrokdecode embeds one Python interpreter; every decoder call runs on this queue.
    private let decodeQueue = DispatchQueue(label: "de.unsou.LogicFlow.decode", qos: .userInitiated)
    /// Decodes fed while a capture runs, by stream ID, oldest first; used on `decodeQueue` only.
    private var decodeStreams: [(id: String, stream: LFDDecodeStream, request: DecodeRequest)] = []
    /// Streams kept open at once; an app that never closes one cannot pile up decoder sessions.
    private static let decodeStreamLimit = 4
    private lazy var decodeBridge: SigrokDecodeBridge = {
        let bundle = Bundle.main
        let frameworks = bundle.privateFrameworksPath
        let decoders = bundle.resourceURL?.appendingPathComponent("sigrokdecode/decoders").path
        return SigrokDecodeBridge(
            frameworksPath: frameworks,
            decodersPath: decoders.flatMap { FileManager.default.fileExists(atPath: $0) ? $0 : nil },
            pythonHome: frameworks.flatMap(Self.bundledPythonHome(frameworksPath:))
        )
    }()
    private var scannedBridgeDevices: [String: DeviceSummary] = [:]
    private var scannedBridgeDiagnostics: [String: String] = [:]
    private var connectedRealDeviceID: String?
    private var realCapturePlans: [UUID: RealHardwareCapturePlan] = [:]
    private var captureStreams: [UUID: HelperCaptureStreamState] = [:]

    func getAppDiagnostics(reply: @escaping (Data?, NSError?) -> Void) {
        reply(try? XPCPayloadCodec.encode(engine.diagnostics()), nil)
    }

    func scanDevices(reply: @escaping (Data?, NSError?) -> Void) {
        let bridgeDevices = bridge.scanDevices()
        logger.notice("Scanned \(bridgeDevices.count) bridge device(s)")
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
            let driverName = dictionary["driverName"] as? String ?? "unknown"
            let connectionID = dictionary["connectionID"] as? String ?? "<unknown>"
            scannedBridgeDiagnostics[id] = "driver=\(driverName), connection=\(connectionID), channels=\(channelCount), firmwareRequired=\(requiresRuntimeFirmware)"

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
        logger.notice("Returning \(result.count) device(s) to app")
        reply(try? XPCPayloadCodec.encode(result), nil)
    }

    func connect(deviceID: String, reply: @escaping (Data?, NSError?) -> Void) {
        if let device = scannedBridgeDevices[deviceID] {
            if connectedRealDeviceID == deviceID {
                logger.notice("Reusing existing real device connection for \(deviceID, privacy: .public)")
                reply(try? XPCPayloadCodec.encode(device), nil)
                return
            }

            do {
                try validateRealDeviceConnection(deviceID: deviceID)
            } catch {
                logger.error("Real device connect failed for \(deviceID, privacy: .public): \(String(describing: error), privacy: .public)")
                reply(nil, error as NSError)
                return
            }
            connectedRealDeviceID = deviceID
            logger.notice("Connected real device \(deviceID, privacy: .public)")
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
                logger.notice("Starting real capture for \(deviceID, privacy: .public) at \(config.sampleRateMHz) MHz")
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
                    limitValue: config.captureLimit.value,
                    triggerKind: config.trigger.kind.rawValue,
                    triggerChannel: config.trigger.channel
                )

                realCapturePlans[summary.id] = RealHardwareCapturePlan(device: device, configuration: config)
                reply(try XPCPayloadCodec.encode(summary), nil)
                return
            }

            guard BuildFlags.demoModeEnabled else {
                throw NSError(domain: "LogicFlowAcquisitionHelper", code: 13, userInfo: [NSLocalizedDescriptionKey: "No real analyzer is connected for capture"])
            }

            let summary = engine.startCapture(config: config)
            let start = engine.captureEvents(for: summary)
            captureStreams[summary.id] = HelperCaptureStreamState(
                pendingEvents: start.events,
                demoChunks: start.chunks,
                isTerminal: false,
                terminalError: nil
            )
            reply(try XPCPayloadCodec.encode(summary), nil)
        } catch {
            logger.error("startCapture failed: \(String(describing: error), privacy: .public)")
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

        // A demo capture makes its next chunks now; it ends once every sample was sent.
        if var source = stream.demoChunks, !stream.isTerminal {
            while stream.pendingEvents.count < 4, let next = source.nextChunk() {
                stream.pendingEvents.append(.logicChunk(next.chunk))
                stream.pendingEvents.append(.progress(next.progress))
            }
            if source.isExhausted {
                stream.pendingEvents.append(.captureEnded)
                stream.demoChunks = nil
            } else {
                stream.demoChunks = source
            }
        }
        let batchCount = min(stream.pendingEvents.count, 4)
        let events = Array(stream.pendingEvents.prefix(batchCount))
        stream.pendingEvents.removeFirst(batchCount)
        let finishedByEvents = events.contains(.captureEnded)
        let isTerminal = (stream.pendingEvents.isEmpty && stream.demoChunks == nil) || stream.isTerminal || finishedByEvents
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
                stream.demoChunks = nil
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
        decodeQueue.async { [self] in
            let catalog = decodeBridge.decoderCatalog().compactMap(Self.descriptor(from:))
                .sorted { $0.displayName.localizedCaseInsensitiveCompare($1.displayName) == .orderedAscending }
            if catalog.isEmpty {
                logger.error("No protocol decoders: \(self.decodeBridge.unavailableReason ?? "unknown", privacy: .public)")
            }
            reply(try? XPCPayloadCodec.encode(catalog), nil)
        }
    }

    func decode(requestData: Data, samples: Data, reply: @escaping (Data?, NSError?) -> Void) {
        decodeQueue.async { [self] in
            do {
                let request = try XPCPayloadCodec.decode(DecodeRequest.self, from: requestData)
                let options = Self.bridgeOptions(request.options)
                let stack = Self.bridgeStack(request)
                let output = try decodeBridge.decode(
                    withDecoderID: request.decoderID,
                    channels: request.channels.mapValues { NSNumber(value: $0) },
                    options: options,
                    visibleRows: request.visibleRows,
                    stack: stack.isEmpty ? nil : stack,
                    sampleRateHz: UInt64(max(request.sampleRateHz, 1)),
                    samples: samples,
                    unitSize: request.unitSize,
                    annotationLimit: request.annotationLimit
                )
                let result = Self.decodeResult(from: output, request: request)
                logger.notice("Decoded \(request.decoderID, privacy: .public): \(result.annotations.count) annotations, truncated=\(result.truncated)")
                reply(try XPCPayloadCodec.encode(result), nil)
            } catch {
                logger.error("Decode failed: \(String(describing: error), privacy: .public)")
                reply(nil, error as NSError)
            }
        }
    }

    func openDecodeStream(requestData: Data, reply: @escaping (String?, NSError?) -> Void) {
        decodeQueue.async { [self] in
            do {
                let request = try XPCPayloadCodec.decode(DecodeRequest.self, from: requestData)
                let stack = Self.bridgeStack(request)
                let stream = try decodeBridge.openStream(
                    withDecoderID: request.decoderID,
                    channels: request.channels.mapValues { NSNumber(value: $0) },
                    options: Self.bridgeOptions(request.options),
                    visibleRows: request.visibleRows,
                    stack: stack.isEmpty ? nil : stack,
                    sampleRateHz: UInt64(max(request.sampleRateHz, 1)),
                    unitSize: request.unitSize,
                    annotationLimit: request.annotationLimit
                )
                let id = UUID().uuidString
                decodeStreams.append((id, stream, request))
                if decodeStreams.count > Self.decodeStreamLimit {
                    decodeStreams.removeFirst(decodeStreams.count - Self.decodeStreamLimit)
                }
                logger.notice("Opened decode stream \(request.decoderID, privacy: .public)")
                reply(id, nil)
            } catch {
                logger.error("Opening a decode stream failed: \(String(describing: error), privacy: .public)")
                reply(nil, error as NSError)
            }
        }
    }

    func feedDecodeStream(streamID: String, samples: Data, reply: @escaping (Data?, NSError?) -> Void) {
        decodeQueue.async { [self] in
            guard let entry = decodeStreams.first(where: { $0.id == streamID }) else {
                reply(nil, NSError(domain: "LogicFlowAcquisitionHelper.Decode", code: 13, userInfo: [
                    NSLocalizedDescriptionKey: "Decoding while capturing stopped",
                    "details": "Unknown decode stream \(streamID)"
                ]))
                return
            }
            do {
                let annotations = try entry.stream.feedSamples(samples)
                let result = Self.decodeResult(from: ["annotations": annotations, "truncated": entry.stream.truncated], request: entry.request)
                reply(try XPCPayloadCodec.encode(result), nil)
            } catch {
                reply(nil, error as NSError)
            }
        }
    }

    func closeDecodeStream(streamID: String, reply: @escaping (NSError?) -> Void) {
        decodeQueue.async { [self] in
            decodeStreams.removeAll { $0.id == streamID }
            reply(nil)
        }
    }

    private static func bridgeOptions(_ options: [String: DecoderOptionValue]) -> [String: Any] {
        options.mapValues { value -> Any in
            switch value {
            case .string(let text): return text
            case .integer(let number): return NSNumber(value: number)
            case .number(let number): return NSNumber(value: number)
            }
        }
    }

    private static func bridgeStack(_ request: DecodeRequest) -> [[String: Any]] {
        (request.stack ?? []).map { ["id": $0.decoderID, "options": bridgeOptions($0.options)] }
    }

    /// `Python.framework/Versions/<x.y>` inside the helper, the interpreter's home.
    private static func bundledPythonHome(frameworksPath: String) -> String? {
        let versions = URL(fileURLWithPath: frameworksPath).appendingPathComponent("Python.framework/Versions")
        let entries = (try? FileManager.default.contentsOfDirectory(atPath: versions.path)) ?? []
        guard let version = entries.filter({ $0 != "Current" }).sorted().last else { return nil }
        return versions.appendingPathComponent(version).path
    }

    private static func descriptor(from entry: [AnyHashable: Any]) -> DecoderDescriptor? {
        guard let id = entry["id"] as? String, let name = entry["name"] as? String else { return nil }
        func channels(_ key: String, required: Bool) -> [DecoderChannelSpec] {
            ((entry[key] as? [[String: Any]]) ?? []).compactMap { channel in
                guard let channelID = channel["id"] as? String else { return nil }
                return DecoderChannelSpec(
                    id: channelID,
                    name: channel["name"] as? String ?? channelID,
                    summary: channel["desc"] as? String ?? "",
                    isRequired: required
                )
            }
        }
        let allChannels = channels("channels", required: true) + channels("optionalChannels", required: false)
        let options = ((entry["options"] as? [[String: Any]]) ?? []).compactMap { option -> DecoderOptionSpec? in
            guard let optionID = option["id"] as? String, let defaultValue = optionValue(option["default"]) else { return nil }
            return DecoderOptionSpec(
                id: optionID,
                summary: option["desc"] as? String ?? optionID,
                defaultValue: defaultValue,
                allowedValues: ((option["values"] as? [Any]) ?? []).compactMap(optionValue)
            )
        }
        let rows = ((entry["annotationRows"] as? [[String: Any]]) ?? []).compactMap { row -> DecoderAnnotationRow? in
            guard let rowID = row["id"] as? String else { return nil }
            return DecoderAnnotationRow(id: rowID, summary: row["desc"] as? String ?? rowID)
        }
        return DecoderDescriptor(
            id: id,
            displayName: name,
            requiredChannels: allChannels.filter(\.isRequired).compactMap { DecoderChannelRole(rawValue: $0.id) },
            optionalChannels: allChannels.filter { !$0.isRequired }.compactMap { DecoderChannelRole(rawValue: $0.id) },
            longName: entry["longname"] as? String,
            summary: entry["desc"] as? String,
            channels: allChannels,
            options: options,
            annotationRows: rows,
            inputs: entry["inputs"] as? [String],
            outputs: entry["outputs"] as? [String]
        )
    }

    private static func optionValue(_ value: Any?) -> DecoderOptionValue? {
        if let text = value as? String { return .string(text) }
        guard let number = value as? NSNumber else { return nil }
        let type = String(cString: number.objCType)
        return type == "d" || type == "f" ? .number(number.doubleValue) : .integer(number.intValue)
    }

    private static func decodeResult(from output: [AnyHashable: Any], request: DecodeRequest) -> DecodeResult {
        let entries = (output["annotations"] as? [[String: Any]]) ?? []
        let annotations = entries.compactMap { entry -> DecoderAnnotation? in
            guard let texts = entry["texts"] as? [String], let title = texts.first,
                  let start = (entry["start"] as? NSNumber)?.intValue,
                  let end = (entry["end"] as? NSNumber)?.intValue else { return nil }
            let rowDescription = entry["rowDesc"] as? String ?? ""
            let decoderID = entry["decoder"] as? String ?? request.decoderID
            let displayName = request.stack?.first { $0.decoderID == decoderID }?.displayName ?? request.displayName
            return DecoderAnnotation(
                id: UUID(),
                decoderID: decoderID,
                title: title,
                detail: title,
                startSample: start,
                endSample: max(end, start),
                laneTitle: rowDescription.isEmpty ? displayName : "\(displayName) \(rowDescription)",
                rowID: entry["row"] as? String,
                alternateTitles: texts.count > 1 ? Array(texts.dropFirst()) : nil,
                classID: entry["class"] as? String
            )
        }
        return DecodeResult(annotations: annotations, truncated: (output["truncated"] as? NSNumber)?.boolValue ?? false)
    }

    func runDecoder(sessionID: String, configData: Data, reply: @escaping (Data?, NSError?) -> Void) {
        // Superseded by decode(requestData:samples:reply:): the helper does not hold the
        // samples of a session, so it cannot decode by session ID.
        _ = (sessionID, configData)
        reply(nil, NSError(domain: "LogicFlowAcquisitionHelper.Decode", code: 11, userInfo: [
            NSLocalizedDescriptionKey: "Quit and reopen LogicFlow to decode",
            "details": "runDecoder(sessionID:) is no longer supported; the app must send the samples"
        ]))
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
        let backendDescription: String
        if bridge.sigrokAvailable {
            let scannedCount = scannedBridgeDevices.count
            if scannedCount > 0 {
                let summaries = scannedBridgeDiagnostics
                    .sorted { $0.key < $1.key }
                    .map { "\($0.key): \($0.value)" }
                    .joined(separator: " | ")
                backendDescription = "\(bridge.backendDescription); scanned=\(scannedCount); \(summaries)"
            } else {
                backendDescription = "\(bridge.backendDescription); scanned=0"
            }
        } else {
            backendDescription = bridge.backendDescription
        }

        let status = HelperBridgeStatus(
            helperVersion: 1,
            sigrokAvailable: bridge.sigrokAvailable,
            sigrokdecodeAvailable: bridge.sigrokdecodeAvailable,
            backendDescription: backendDescription
        )
        reply(try? XPCPayloadCodec.encode(status), nil)
    }

    private func validateRealDeviceConnection(deviceID: String) throws {
        try bridge.validateDevice(withID: deviceID)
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
