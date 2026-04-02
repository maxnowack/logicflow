import Foundation

struct DeviceProfile: Codable, Equatable, Sendable {
    let displayName: String
    let usbMatchDescription: String
    let expectedChannelCount: Int
    let supportedSampleRatesMHz: [Int]
    let runtimeFirmwareMayBeNeeded: Bool
    let firmwareAssetNames: [String]
    let preferredChannelLabels: [String]
    let supportsSixteenBitMode: Bool

    nonisolated static let weActLogicAnalyzerV1 = DeviceProfile(
        displayName: "WeAct Logic Analyzer V1",
        usbMatchDescription: "CY7C68013A / fx2lafw-compatible",
        expectedChannelCount: 8,
        supportedSampleRatesMHz: [1, 2, 4, 8, 12, 16, 24],
        runtimeFirmwareMayBeNeeded: true,
        firmwareAssetNames: ["fx2lafw-placeholder.iic"],
        preferredChannelLabels: (0..<8).map { "D\($0)" },
        supportsSixteenBitMode: false
    )
}

enum LogicFlowAppState: String, CaseIterable, Codable, Sendable {
    case launching
    case idleNoDevice
    case detectingDevice
    case deviceFoundCheckingMode
    case uploadingFirmware
    case waitingForReenumeration
    case ready
    case armingCapture
    case capturing
    case stoppingCapture
    case processingCapture
    case captureComplete
    case errorRecoverable
    case errorFatal
}

enum DeviceOperationalState: String, Codable, Sendable {
    case disconnected
    case found
    case preparing
    case ready
    case captureInProgress
    case error
}

struct DeviceSummary: Identifiable, Codable, Equatable, Sendable {
    let id: String
    let displayName: String
    let profile: DeviceProfile
    let status: DeviceOperationalState
    let requiresRuntimeFirmware: Bool
    let channelCount: Int
    let supportedSampleRatesMHz: [Int]
}

enum CaptureLimitMode: String, Codable, CaseIterable, Sendable {
    case durationMilliseconds
    case sampleCount
}

struct CaptureLimit: Codable, Equatable, Sendable {
    var mode: CaptureLimitMode
    var value: Int

    static let short = CaptureLimit(mode: .durationMilliseconds, value: 10)
}

enum TriggerKind: String, Codable, CaseIterable, Sendable {
    case immediate
    case rising
    case falling
}

struct TriggerConfiguration: Codable, Equatable, Sendable {
    var kind: TriggerKind
    var channel: Int

    static let immediate = TriggerConfiguration(kind: .immediate, channel: 0)
}

struct CaptureConfiguration: Codable, Equatable, Sendable {
    var sampleRateMHz: Int
    var captureLimit: CaptureLimit
    var trigger: TriggerConfiguration
    var channelCount: Int

    static let `default` = CaptureConfiguration(
        sampleRateMHz: 8,
        captureLimit: .short,
        trigger: .immediate,
        channelCount: 8
    )
}

struct CaptureSessionSummary: Identifiable, Codable, Equatable, Sendable {
    let id: UUID
    let deviceName: String
    let startedAt: Date
    let configuration: CaptureConfiguration
}

struct LogicChunk: Codable, Equatable, Sendable {
    let startSampleIndex: Int
    let sampleCount: Int
    let unitSize: Int
    let channelCount: Int
    let sampleRateHz: Int
    let samples: [UInt16]
}

enum SessionSource: String, Codable, Sendable {
    case liveCapture
    case demo
    case imported
}

struct CaptureSession: Identifiable, Codable, Equatable, Sendable {
    let id: UUID
    var title: String
    var source: SessionSource
    var createdAt: Date
    var sampleRateHz: Int
    var channelCount: Int
    var channelLabels: [String]
    var triggerSampleIndex: Int?
    var samples: [UInt16]
    var cursorSamples: [Int]
    var selectedRangeLowerBound: Int?
    var selectedRangeUpperBound: Int?
    var annotations: [DecoderAnnotation]
    var activeDecoders: [DecoderConfiguration]

    var totalSamples: Int {
        samples.count
    }

    var durationSeconds: Double {
        guard sampleRateHz > 0 else { return 0 }
        return Double(totalSamples) / Double(sampleRateHz)
    }

    var selectedRange: ClosedRange<Int>? {
        guard let lower = selectedRangeLowerBound, let upper = selectedRangeUpperBound else {
            return nil
        }
        return min(lower, upper)...max(lower, upper)
    }

    static func empty(title: String = "Untitled Capture") -> CaptureSession {
        CaptureSession(
            id: UUID(),
            title: title,
            source: .liveCapture,
            createdAt: Date(),
            sampleRateHz: 8_000_000,
            channelCount: 8,
            channelLabels: DeviceProfile.weActLogicAnalyzerV1.preferredChannelLabels,
            triggerSampleIndex: nil,
            samples: [],
            cursorSamples: [],
            selectedRangeLowerBound: nil,
            selectedRangeUpperBound: nil,
            annotations: [],
            activeDecoders: []
        )
    }
}

enum ExportFormat: String, Codable, CaseIterable, Identifiable, Sendable {
    case raw
    case csv

    var id: String { rawValue }

    var pathExtension: String {
        switch self {
        case .raw: return "bin"
        case .csv: return "csv"
        }
    }
}

struct ExportConfiguration: Codable, Equatable, Sendable {
    var format: ExportFormat
}

struct ExportResult: Codable, Equatable, Sendable {
    let destinationURL: URL
    let byteCount: Int
    let format: ExportFormat
}

struct DecoderDescriptor: Identifiable, Codable, Equatable, Sendable {
    let id: String
    let displayName: String
    let requiredChannels: [DecoderChannelRole]
    let optionalChannels: [DecoderChannelRole]
}

enum DecoderChannelRole: String, Codable, CaseIterable, Identifiable, Sendable {
    case scl
    case sda
    case clk
    case mosi
    case miso
    case cs
    case rx
    case tx

    var id: String { rawValue }

    var title: String {
        rawValue.uppercased()
    }

    var channelHints: [String] {
        switch self {
        case .scl: return ["scl", "clk", "clock"]
        case .sda: return ["sda", "data"]
        case .clk: return ["clk", "sck", "clock"]
        case .mosi: return ["mosi", "copi", "sdo", "do"]
        case .miso: return ["miso", "cipo", "sdi", "di"]
        case .cs: return ["cs", "ss", "nss", "ce"]
        case .rx: return ["rx", "rxd"]
        case .tx: return ["tx", "txd"]
        }
    }
}

struct DecoderConfiguration: Codable, Equatable, Sendable {
    var decoderID: String
    var channelMap: [DecoderChannelRole: Int]
}

struct DecoderAnnotation: Identifiable, Codable, Equatable, Sendable {
    let id: UUID
    let decoderID: String
    let title: String
    let detail: String
    let startSample: Int
    let endSample: Int
    let laneTitle: String
}

struct UserPresentableError: Error, Identifiable, Codable, Equatable, Sendable {
    let id: UUID
    let title: String
    let body: String
    let primaryAction: String
    let secondaryAction: String?
    let diagnostics: String

    init(
        id: UUID = UUID(),
        title: String,
        body: String,
        primaryAction: String,
        secondaryAction: String? = nil,
        diagnostics: String
    ) {
        self.id = id
        self.title = title
        self.body = body
        self.primaryAction = primaryAction
        self.secondaryAction = secondaryAction
        self.diagnostics = diagnostics
    }
}

struct HelperDiagnostics: Codable, Equatable, Sendable {
    let protocolVersion: Int
    let backendName: String
    let firmwareSearchPaths: [String]
    let buildDescription: String
}

struct DiagnosticsEntry: Identifiable, Equatable, Sendable {
    let id = UUID()
    let timestamp: Date
    let category: String
    let message: String
}

enum MockDeviceScenario: String, CaseIterable, Codable, Identifiable, Sendable {
    case noDevice
    case readyDevice
    case needsFirmware
    case firmwareUploadFailure
    case reenumerationTimeout
    case disconnectDuringCapture

    var id: String { rawValue }

    var title: String {
        switch self {
        case .noDevice: return "No Device"
        case .readyDevice: return "Ready Analyzer"
        case .needsFirmware: return "Needs Firmware"
        case .firmwareUploadFailure: return "Upload Failure"
        case .reenumerationTimeout: return "Re-enumeration Timeout"
        case .disconnectDuringCapture: return "Disconnect Mid Capture"
        }
    }
}

enum DevicePreparationEvent: Equatable, Codable, Sendable {
    case devicePreparing(message: String)
    case firmwareUploadProgress(Double)
    case waitingForReenumeration
    case deviceReady(DeviceSummary)

    private enum CodingKeys: String, CodingKey {
        case kind
        case message
        case progress
        case device
    }

    private enum Kind: String, Codable {
        case devicePreparing
        case firmwareUploadProgress
        case waitingForReenumeration
        case deviceReady
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        switch try container.decode(Kind.self, forKey: .kind) {
        case .devicePreparing:
            self = .devicePreparing(message: try container.decode(String.self, forKey: .message))
        case .firmwareUploadProgress:
            self = .firmwareUploadProgress(try container.decode(Double.self, forKey: .progress))
        case .waitingForReenumeration:
            self = .waitingForReenumeration
        case .deviceReady:
            self = .deviceReady(try container.decode(DeviceSummary.self, forKey: .device))
        }
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case .devicePreparing(let message):
            try container.encode(Kind.devicePreparing, forKey: .kind)
            try container.encode(message, forKey: .message)
        case .firmwareUploadProgress(let progress):
            try container.encode(Kind.firmwareUploadProgress, forKey: .kind)
            try container.encode(progress, forKey: .progress)
        case .waitingForReenumeration:
            try container.encode(Kind.waitingForReenumeration, forKey: .kind)
        case .deviceReady(let device):
            try container.encode(Kind.deviceReady, forKey: .kind)
            try container.encode(device, forKey: .device)
        }
    }
}

enum CaptureEvent: Equatable, Codable, Sendable {
    case header(channelCount: Int, sampleRateHz: Int)
    case progress(Double)
    case logicChunk(LogicChunk)
    case triggerObserved(sampleIndex: Int)
    case captureEnded

    private enum CodingKeys: String, CodingKey {
        case kind
        case channelCount
        case sampleRateHz
        case progress
        case chunk
        case sampleIndex
    }

    private enum Kind: String, Codable {
        case header
        case progress
        case logicChunk
        case triggerObserved
        case captureEnded
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        switch try container.decode(Kind.self, forKey: .kind) {
        case .header:
            self = .header(
                channelCount: try container.decode(Int.self, forKey: .channelCount),
                sampleRateHz: try container.decode(Int.self, forKey: .sampleRateHz)
            )
        case .progress:
            self = .progress(try container.decode(Double.self, forKey: .progress))
        case .logicChunk:
            self = .logicChunk(try container.decode(LogicChunk.self, forKey: .chunk))
        case .triggerObserved:
            self = .triggerObserved(sampleIndex: try container.decode(Int.self, forKey: .sampleIndex))
        case .captureEnded:
            self = .captureEnded
        }
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case .header(let channelCount, let sampleRateHz):
            try container.encode(Kind.header, forKey: .kind)
            try container.encode(channelCount, forKey: .channelCount)
            try container.encode(sampleRateHz, forKey: .sampleRateHz)
        case .progress(let progress):
            try container.encode(Kind.progress, forKey: .kind)
            try container.encode(progress, forKey: .progress)
        case .logicChunk(let chunk):
            try container.encode(Kind.logicChunk, forKey: .kind)
            try container.encode(chunk, forKey: .chunk)
        case .triggerObserved(let sampleIndex):
            try container.encode(Kind.triggerObserved, forKey: .kind)
            try container.encode(sampleIndex, forKey: .sampleIndex)
        case .captureEnded:
            try container.encode(Kind.captureEnded, forKey: .kind)
        }
    }
}

struct CaptureEventPollResponse: Codable, Equatable, Sendable {
    let events: [CaptureEvent]
    let isTerminal: Bool
    let terminalError: UserPresentableError?
}

struct AppStatusPresentation: Equatable, Sendable {
    let title: String
    let body: String
    let primaryActionTitle: String?
}

enum InspectorTab: String, CaseIterable, Identifiable {
    case capture
    case trigger
    case decode
    case export
    case sessionInfo
    case diagnostics

    var id: String { rawValue }

    var title: String {
        switch self {
        case .capture: return "Capture"
        case .trigger: return "Trigger"
        case .decode: return "Decode"
        case .export: return "Export"
        case .sessionInfo: return "Session"
        case .diagnostics: return "Diagnostics"
        }
    }
}

enum WaveformTheme: String, CaseIterable, Identifiable, Codable {
    case standard
    case highContrast

    var id: String { rawValue }
}

extension LogicFlowAppState {
    var presentation: AppStatusPresentation {
        switch self {
        case .launching:
            return AppStatusPresentation(title: "Launching LogicFlow", body: "Preparing the analyzer workspace and helper connection.", primaryActionTitle: nil)
        case .idleNoDevice:
            if BuildFlags.demoModeEnabled {
                return AppStatusPresentation(title: "Connect your analyzer to begin", body: "Plug in a supported FX2 logic analyzer or open the built-in demo capture.", primaryActionTitle: "Open Demo")
            }
            return AppStatusPresentation(title: "Connect your analyzer to begin", body: "Plug in a supported FX2 logic analyzer to start capturing.", primaryActionTitle: "Reconnect")
        case .detectingDevice:
            return AppStatusPresentation(title: "Looking for analyzer", body: "Scanning for a supported FX2LAFW-compatible device.", primaryActionTitle: nil)
        case .deviceFoundCheckingMode:
            return AppStatusPresentation(title: "Analyzer found", body: "Checking whether runtime firmware is already active.", primaryActionTitle: nil)
        case .uploadingFirmware:
            return AppStatusPresentation(title: "Preparing analyzer", body: "Uploading runtime firmware so the analyzer can reconnect in capture mode.", primaryActionTitle: nil)
        case .waitingForReenumeration:
            return AppStatusPresentation(title: "Waiting for analyzer", body: "The analyzer is restarting. Reconnection should complete within a few seconds.", primaryActionTitle: nil)
        case .ready:
            return AppStatusPresentation(title: "Ready to capture", body: "Choose a sample rate and capture length, then start capture.", primaryActionTitle: "Start Capture")
        case .armingCapture:
            return AppStatusPresentation(title: "Arming capture", body: "Sending capture configuration to the acquisition helper.", primaryActionTitle: nil)
        case .capturing:
            return AppStatusPresentation(title: "Capturing", body: "Streaming logic samples into the current session.", primaryActionTitle: "Stop")
        case .stoppingCapture:
            return AppStatusPresentation(title: "Stopping capture", body: "Finishing the current stream and preserving already received samples.", primaryActionTitle: nil)
        case .processingCapture:
            return AppStatusPresentation(title: "Processing capture", body: "Finalizing the timeline and annotations.", primaryActionTitle: nil)
        case .captureComplete:
            return AppStatusPresentation(title: "Capture complete", body: "Inspect the waveform, place cursors, or export the session.", primaryActionTitle: "Export")
        case .errorRecoverable:
            return AppStatusPresentation(title: "Action needed", body: "The analyzer flow can continue after a retry or fallback action.", primaryActionTitle: "Retry")
        case .errorFatal:
            return AppStatusPresentation(title: "LogicFlow cannot continue", body: "The helper reported an unrecoverable error. Review diagnostics and reconnect.", primaryActionTitle: "Reconnect")
        }
    }
}
