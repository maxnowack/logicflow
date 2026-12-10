import Foundation

struct DeviceProfile: Codable {
    let displayName: String
    let usbMatchDescription: String
    let expectedChannelCount: Int
    let supportedSampleRatesMHz: [Int]
    let runtimeFirmwareMayBeNeeded: Bool
    let firmwareAssetNames: [String]
    let preferredChannelLabels: [String]
    let supportsSixteenBitMode: Bool

    static let weActLogicAnalyzerV1 = DeviceProfile(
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

enum DeviceOperationalState: String, Codable {
    case disconnected
    case found
    case preparing
    case ready
    case captureInProgress
    case error
}

struct DeviceSummary: Codable {
    let id: String
    let displayName: String
    let profile: DeviceProfile
    let status: DeviceOperationalState
    let requiresRuntimeFirmware: Bool
    let channelCount: Int
    let supportedSampleRatesMHz: [Int]
}

enum CaptureLimitMode: String, Codable {
    case durationMilliseconds
    case sampleCount
}

struct CaptureLimit: Codable {
    var mode: CaptureLimitMode
    var value: Int
}

enum TriggerKind: String, Codable {
    case immediate
    case rising
    case falling
}

struct TriggerConfiguration: Codable {
    var kind: TriggerKind
    var channel: Int
}

struct CaptureConfiguration: Codable {
    var sampleRateMHz: Int
    var captureLimit: CaptureLimit
    var trigger: TriggerConfiguration
    var channelCount: Int
}

struct CaptureSessionSummary: Codable {
    let id: UUID
    let deviceName: String
    let startedAt: Date
    let configuration: CaptureConfiguration
}

struct LogicChunk: Codable, Equatable {
    let startSampleIndex: Int
    let sampleCount: Int
    let unitSize: Int
    let channelCount: Int
    let sampleRateHz: Int
    let samples: [UInt16]
}

enum SessionSource: String, Codable {
    case liveCapture
    case demo
    case imported
}

enum DecoderChannelRole: String, Codable {
    case scl
    case sda
    case clk
    case mosi
    case miso
    case cs
    case rx
    case tx
}

// Field for field the same as `LogicFlow/Models/LogicFlowModels.swift`.
struct DecoderConfiguration: Codable {
    var decoderID: String
    var channelMap: [DecoderChannelRole: Int]
    var channels: [String: Int]? = nil
    var options: [String: DecoderOptionValue]? = nil
    var visibleRows: [String]? = nil
    var stack: [StackedDecoder]? = nil
}

/// A decoder that reads another decoder's output instead of channels.
struct StackedDecoder: Codable {
    var decoderID: String
    var options: [String: DecoderOptionValue]? = nil
}

/// A stacked decoder as the helper runs it.
struct StackedDecodeRequest: Codable {
    let decoderID: String
    let displayName: String
    let options: [String: DecoderOptionValue]
}

struct DecoderAnnotation: Codable {
    let id: UUID
    let decoderID: String
    let title: String
    let detail: String
    let startSample: Int
    let endSample: Int
    let laneTitle: String
    var rowID: String? = nil
    var alternateTitles: [String]? = nil
    var classID: String? = nil
}

struct DecoderChannelSpec: Codable {
    let id: String
    let name: String
    let summary: String
    let isRequired: Bool
}

struct DecoderOptionSpec: Codable {
    let id: String
    let summary: String
    let defaultValue: DecoderOptionValue
    let allowedValues: [DecoderOptionValue]
}

enum DecoderOptionValue: Codable, Hashable {
    case string(String)
    case integer(Int)
    case number(Double)

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if let value = try? container.decode(Int.self) {
            self = .integer(value)
        } else if let value = try? container.decode(Double.self) {
            self = .number(value)
        } else {
            self = .string(try container.decode(String.self))
        }
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .string(let value): try container.encode(value)
        case .integer(let value): try container.encode(value)
        case .number(let value): try container.encode(value)
        }
    }
}

struct DecoderAnnotationRow: Codable {
    let id: String
    let summary: String
}

struct DecodeResult: Codable {
    let annotations: [DecoderAnnotation]
    let truncated: Bool
}

struct DecodeRequest: Codable {
    let decoderID: String
    let displayName: String
    let channels: [String: Int]
    let options: [String: DecoderOptionValue]
    let visibleRows: [String]?
    let sampleRateHz: Int
    let unitSize: Int
    let annotationLimit: Int
    var stack: [StackedDecodeRequest]? = nil
}

struct UserPresentableError: Error, Codable, Equatable {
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

struct DecoderDescriptor: Codable {
    let id: String
    let displayName: String
    let requiredChannels: [DecoderChannelRole]
    let optionalChannels: [DecoderChannelRole]
    var longName: String? = nil
    var summary: String? = nil
    var channels: [DecoderChannelSpec]? = nil
    var options: [DecoderOptionSpec]? = nil
    var annotationRows: [DecoderAnnotationRow]? = nil
    var inputs: [String]? = nil
    var outputs: [String]? = nil
}

struct CaptureSession: Codable {
    let id: UUID
    var title: String
    var source: SessionSource
    var createdAt: Date
    var sampleRateHz: Int
    var channelCount: Int
    var channelLabels: [String]
    var triggerSampleIndex: Int?
    var trigger: TriggerConfiguration?
    var samples: [UInt16]
    var cursorSamples: [Int]
    var selectedRangeLowerBound: Int?
    var selectedRangeUpperBound: Int?
    var annotations: [DecoderAnnotation]
    var activeDecoders: [DecoderConfiguration]
}

enum ExportFormat: String, Codable {
    case raw
    case csv
}

struct ExportConfiguration: Codable {
    var format: ExportFormat
}

struct ExportResult: Codable {
    let destinationURL: URL
    let byteCount: Int
    let format: ExportFormat
}

struct HelperDiagnostics: Codable {
    let protocolVersion: Int
    let backendName: String
    let firmwareSearchPaths: [String]
    let buildDescription: String
}

struct HelperBridgeStatus: Codable {
    let helperVersion: Int
    let sigrokAvailable: Bool
    let sigrokdecodeAvailable: Bool
    let backendDescription: String
}

struct RealHardwareCapturePlan {
    let device: DeviceSummary
    let configuration: CaptureConfiguration
}

struct HelperCaptureStreamState {
    var pendingEvents: [CaptureEvent]
    /// Demo chunks still to come, made as they are polled; nil for a real capture.
    var demoChunks: HelperDemoChunkSource? = nil
    var isTerminal: Bool
    var terminalError: UserPresentableError?
}

enum DevicePreparationEvent: Codable {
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

enum MockDeviceScenario: String, CaseIterable, Codable {
    case noDevice
    case readyDevice
    case needsFirmware
    case firmwareUploadFailure
    case reenumerationTimeout
    case disconnectDuringCapture
}

enum CaptureEvent: Equatable, Codable {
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

struct CaptureEventPollResponse: Codable, Equatable {
    let events: [CaptureEvent]
    let isTerminal: Bool
    let terminalError: UserPresentableError?
}
