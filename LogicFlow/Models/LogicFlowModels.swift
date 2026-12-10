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

extension CaptureConfiguration {
    /// Upper bound for one capture. Samples are held in memory as `UInt16`,
    /// so this keeps a single capture at roughly 200 MB.
    nonisolated static let maximumSampleCount = 100_000_000
    nonisolated static let minimumDurationMilliseconds = 1

    nonisolated var sampleRateHz: Int { sampleRateMHz * 1_000_000 }

    /// Longest capture the current sample rate allows within `maximumSampleCount`.
    nonisolated var maximumDurationMilliseconds: Int {
        max(Self.maximumSampleCount / max(sampleRateMHz * 1_000, 1), Self.minimumDurationMilliseconds)
    }

    nonisolated var expectedSampleCount: Int {
        switch captureLimit.mode {
        case .durationMilliseconds:
            return sampleRateMHz * 1_000 * max(captureLimit.value, 0)
        case .sampleCount:
            return max(captureLimit.value, 0)
        }
    }

    nonisolated var expectedByteCount: Int { expectedSampleCount * MemoryLayout<UInt16>.size }

    /// The same configuration with the capture length forced into the range the device and memory allow.
    nonisolated var clampedForCapture: CaptureConfiguration {
        var copy = self
        switch copy.captureLimit.mode {
        case .durationMilliseconds:
            copy.captureLimit.value = min(max(copy.captureLimit.value, Self.minimumDurationMilliseconds), maximumDurationMilliseconds)
        case .sampleCount:
            copy.captureLimit.value = min(max(copy.captureLimit.value, 1_024), Self.maximumSampleCount)
        }
        copy.trigger.channel = min(max(copy.trigger.channel, 0), max(copy.channelCount - 1, 0))
        return copy
    }
}

extension TriggerKind {
    var title: String {
        switch self {
        case .immediate: return "Immediately"
        case .rising: return "Rising edge"
        case .falling: return "Falling edge"
        }
    }
}

extension TriggerConfiguration {
    nonisolated var isEdgeTrigger: Bool { kind != .immediate }

    /// Index of the first sample at which this trigger fires, or `nil` if it never does.
    nonisolated func firstMatch(in samples: [UInt16], startingAt start: Int = 1) -> Int? {
        guard isEdgeTrigger, samples.count > 1 else { return nil }
        let mask = UInt16(1) << UInt16(min(max(channel, 0), 15))
        var index = max(start, 1)
        while index < samples.count {
            let previous = samples[index - 1] & mask != 0
            let current = samples[index] & mask != 0
            if previous != current, current == (kind == .rising) {
                return index
            }
            index += 1
        }
        return nil
    }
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
    /// Trigger the capture was armed with. `nil` for sessions saved before triggers existed.
    var trigger: TriggerConfiguration?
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
            trigger: nil,
            samples: [],
            cursorSamples: [],
            selectedRangeLowerBound: nil,
            selectedRangeUpperBound: nil,
            annotations: [],
            activeDecoders: []
        )
    }

    /// A trigger marker is only meaningful when the capture was armed with an edge trigger.
    /// Older sessions without a stored trigger keep showing what they recorded.
    nonisolated var displayedTriggerSampleIndex: Int? {
        if let trigger, !trigger.isEdgeTrigger {
            return nil
        }
        return triggerSampleIndex
    }

    /// Ordered list of decoder lanes shown beneath the logic channels.
    nonisolated var decoderLaneTitles: [String] {
        var titles: [String] = []
        for annotation in annotations where !titles.contains(annotation.laneTitle) {
            titles.append(annotation.laneTitle)
        }
        return titles
    }
}

enum ExportFormat: String, Codable, CaseIterable, Identifiable, Sendable {
    case raw
    case csv

    var id: String { rawValue }

    var title: String {
        switch self {
        case .raw: return "Raw binary (.bin)"
        case .csv: return "CSV (.csv)"
        }
    }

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

/// A protocol decoder as libsigrokdecode describes it.
///
/// The enum-based channel lists come from the first, simulated decoders and stay for
/// helpers that predate `channels`; `allChannels` is what callers use.
struct DecoderDescriptor: Identifiable, Codable, Equatable, Sendable {
    let id: String
    let displayName: String
    let requiredChannels: [DecoderChannelRole]
    let optionalChannels: [DecoderChannelRole]
    var longName: String? = nil
    var summary: String? = nil
    var channels: [DecoderChannelSpec]? = nil
    var options: [DecoderOptionSpec]? = nil
    var annotationRows: [DecoderAnnotationRow]? = nil
    /// What the decoder reads and writes: `logic` for channels, or another decoder's
    /// output such as `i2c`; absent from a helper older than 1.1.
    var inputs: [String]? = nil
    var outputs: [String]? = nil

    /// True for a decoder that reads channels rather than another decoder's output.
    nonisolated var readsChannels: Bool {
        inputs?.contains("logic") ?? true
    }

    /// True when this decoder can read `base`'s output.
    nonisolated func canStack(on base: DecoderDescriptor) -> Bool {
        guard !readsChannels, let inputs, let outputs = base.outputs else { return false }
        return !Set(inputs).isDisjoint(with: outputs)
    }

    /// The decoder's signals, required ones first.
    nonisolated var allChannels: [DecoderChannelSpec] {
        if let channels { return channels }
        return requiredChannels.map { DecoderChannelSpec(id: $0.rawValue, name: $0.title, summary: "", isRequired: true) }
            + optionalChannels.map { DecoderChannelSpec(id: $0.rawValue, name: $0.title, summary: "", isRequired: false) }
    }

    /// Rows shown unless the user picks others: everything except bit-level rows,
    /// which hold about ten annotations per byte.
    nonisolated var defaultVisibleRows: [String]? {
        guard let rows = annotationRows, !rows.isEmpty else { return nil }
        return rows.map(\.id).filter { !$0.hasSuffix("bits") }
    }
}

struct DecoderChannelSpec: Identifiable, Codable, Equatable, Sendable {
    /// The decoder's channel ID, e.g. `scl` or `rx`.
    let id: String
    let name: String
    let summary: String
    let isRequired: Bool

    /// Words a channel name may contain to carry this signal.
    nonisolated var nameHints: [String] {
        if let role = DecoderChannelRole(rawValue: id) { return role.channelHints }
        return [id.lowercased(), name.lowercased()]
    }
}

struct DecoderOptionSpec: Identifiable, Codable, Equatable, Sendable {
    let id: String
    let summary: String
    let defaultValue: DecoderOptionValue
    /// The allowed values; empty when any value of the default's type is allowed.
    let allowedValues: [DecoderOptionValue]
}

/// A decoder option value. libsigrokdecode options are strings, integers or numbers.
enum DecoderOptionValue: Codable, Hashable, Sendable, CustomStringConvertible {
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

    nonisolated var description: String {
        switch self {
        case .string(let value): return value
        case .integer(let value): return String(value)
        case .number(let value): return String(value)
        }
    }

    /// Parses user input into the kind of value `template` is.
    nonisolated static func parse(_ text: String, like template: DecoderOptionValue) -> DecoderOptionValue? {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        switch template {
        case .string: return .string(trimmed)
        case .integer: return Int(trimmed).map { .integer($0) }
        case .number: return Double(trimmed).map { .number($0) }
        }
    }
}

struct DecoderAnnotationRow: Identifiable, Codable, Equatable, Sendable {
    let id: String
    let summary: String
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

    nonisolated var title: String {
        rawValue.uppercased()
    }

    /// Channel a decoder uses when no channel name matches the role.
    nonisolated var fallbackChannel: Int {
        switch self {
        case .scl, .clk, .rx: return 0
        case .sda, .mosi, .tx: return 1
        case .miso: return 2
        case .cs: return 3
        }
    }

    nonisolated var channelHints: [String] {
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

/// How one decoder runs on a capture. Saved in session files.
///
/// `channelMap` is the format of the first, simulated decoders; its role names are the
/// channel IDs of the i2c, spi and uart decoders. `channels` replaces it.
nonisolated struct DecoderConfiguration: Codable, Equatable, Sendable {
    var decoderID: String
    var channelMap: [DecoderChannelRole: Int]
    var channels: [String: Int]? = nil
    var options: [String: DecoderOptionValue]? = nil
    /// Annotation rows to keep; nil keeps the descriptor's default rows.
    var visibleRows: [String]? = nil
    /// Decoders stacked on this one, bottom first; absent in sessions saved by 1.0.
    var stack: [StackedDecoder]? = nil

    /// Every decoder this configuration runs, its own first.
    nonisolated var decoderIDs: [String] {
        [decoderID] + (stack ?? []).map(\.decoderID)
    }

    /// Channel index per decoder channel ID.
    nonisolated var assignments: [String: Int] {
        if let channels { return channels }
        return Dictionary(uniqueKeysWithValues: channelMap.map { ($0.key.rawValue, $0.value) })
    }

    /// Assigns a capture channel to a decoder channel, or clears it with nil.
    nonisolated mutating func assign(_ channelID: String, to channel: Int?) {
        var updated = assignments
        updated[channelID] = channel
        channels = updated
        if let role = DecoderChannelRole(rawValue: channelID) {
            channelMap[role] = channel
        }
    }
}

/// A decoder that reads another decoder's output instead of channels, e.g. `eeprom24xx`
/// on `i2c`. Saved in session files.
nonisolated struct StackedDecoder: Codable, Equatable, Sendable {
    var decoderID: String
    var options: [String: DecoderOptionValue]? = nil
}

/// A stacked decoder as the helper runs it.
struct StackedDecodeRequest: Codable, Equatable, Sendable {
    let decoderID: String
    let displayName: String
    let options: [String: DecoderOptionValue]
}

struct DecoderAnnotation: Identifiable, Codable, Equatable, Sendable {
    let id: UUID
    let decoderID: String
    /// The decoder's longest text for this event.
    let title: String
    let detail: String
    let startSample: Int
    let endSample: Int
    let laneTitle: String
    /// The decoder's annotation row, e.g. `addr-data`.
    var rowID: String? = nil
    /// Shorter texts for the same event, longest first, for narrow boxes.
    var alternateTitles: [String]? = nil
    /// The decoder's annotation class, e.g. `address-write`; absent in sessions saved by 1.0.
    var classID: String? = nil
}

/// The outcome of one decoder run.
struct DecodeResult: Codable, Equatable, Sendable {
    let annotations: [DecoderAnnotation]
    /// True when the run stopped at `DecodeRequest.annotationLimit`.
    let truncated: Bool
}

/// What the app sends the helper to decode; the samples travel next to it.
struct DecodeRequest: Codable, Equatable, Sendable {
    let decoderID: String
    let displayName: String
    let channels: [String: Int]
    let options: [String: DecoderOptionValue]
    let visibleRows: [String]?
    let sampleRateHz: Int
    /// Bytes per sample in the packed sample data: 1 up to 8 channels, else 2.
    let unitSize: Int
    let annotationLimit: Int
    /// Decoders stacked on this one, bottom first.
    var stack: [StackedDecodeRequest]? = nil

    /// Most annotations one decode keeps; the rest of the capture is not decoded.
    nonisolated static let defaultAnnotationLimit = 500_000

    nonisolated init(
        decoderID: String,
        displayName: String,
        channels: [String: Int],
        options: [String: DecoderOptionValue],
        visibleRows: [String]?,
        sampleRateHz: Int,
        unitSize: Int,
        annotationLimit: Int,
        stack: [StackedDecodeRequest]? = nil
    ) {
        self.stack = stack
        self.decoderID = decoderID
        self.displayName = displayName
        self.channels = channels
        self.options = options
        self.visibleRows = visibleRows
        self.sampleRateHz = sampleRateHz
        self.unitSize = unitSize
        self.annotationLimit = annotationLimit
    }

    /// The request for running `configuration` on `session`; `catalog` names the stacked decoders.
    nonisolated init(session: CaptureSession, configuration: DecoderConfiguration, descriptor: DecoderDescriptor,
                     catalog: [DecoderDescriptor] = [], annotationLimit: Int = defaultAnnotationLimit) {
        let stack = (configuration.stack ?? []).map { entry in
            StackedDecodeRequest(
                decoderID: entry.decoderID,
                displayName: catalog.first { $0.id == entry.decoderID }?.displayName ?? entry.decoderID,
                options: entry.options ?? [:]
            )
        }
        self.init(
            decoderID: configuration.decoderID,
            displayName: descriptor.displayName,
            channels: configuration.assignments,
            options: configuration.options ?? [:],
            visibleRows: configuration.visibleRows ?? descriptor.defaultVisibleRows,
            sampleRateHz: session.sampleRateHz,
            unitSize: session.channelCount > 8 ? 2 : 1,
            annotationLimit: annotationLimit,
            stack: stack.isEmpty ? nil : stack
        )
    }

    /// Samples as libsigrokdecode reads them: `unitSize` little-endian bytes each.
    nonisolated static func packedSamples(_ samples: [UInt16], unitSize: Int) -> Data {
        if unitSize == 1 {
            return Data(samples.map { UInt8(truncatingIfNeeded: $0) })
        }
        var data = Data(count: samples.count * 2)
        data.withUnsafeMutableBytes { raw in
            let bytes = raw.bindMemory(to: UInt8.self)
            for (index, sample) in samples.enumerated() {
                bytes[index * 2] = UInt8(truncatingIfNeeded: sample)
                bytes[index * 2 + 1] = UInt8(truncatingIfNeeded: sample >> 8)
            }
        }
        return data
    }
}

/// What the primary button of an error alert actually does.
enum ErrorRecoveryAction: String, Codable, Sendable {
    /// Scan for the analyzer again and prepare it.
    case reconnect
    /// Open the decoder setup so the user can pick channels.
    case reviewDecoderChannels
    /// Move focus to the capture settings.
    case adjustCaptureSettings
    /// Nothing to do beyond closing the alert.
    case dismiss

    /// Usage errors leave the analyzer untouched, so capture stays available.
    nonisolated var affectsAnalyzer: Bool {
        switch self {
        case .reconnect: return true
        case .reviewDecoderChannels, .adjustCaptureSettings, .dismiss: return false
        }
    }
}

struct UserPresentableError: Error, Identifiable, Codable, Equatable, Sendable {
    let id: UUID
    let title: String
    let body: String
    let primaryAction: String
    let secondaryAction: String?
    let diagnostics: String
    /// Explicit recovery. Errors from the helper omit it; see `resolvedRecoveryAction`.
    let recoveryAction: ErrorRecoveryAction?

    init(
        id: UUID = UUID(),
        title: String,
        body: String,
        primaryAction: String,
        secondaryAction: String? = nil,
        diagnostics: String,
        recoveryAction: ErrorRecoveryAction? = nil
    ) {
        self.id = id
        self.title = title
        self.body = body
        self.primaryAction = primaryAction
        self.secondaryAction = secondaryAction
        self.diagnostics = diagnostics
        self.recoveryAction = recoveryAction
    }

    /// Helper errors carry only a button title. Anything they report concerns the analyzer.
    nonisolated var resolvedRecoveryAction: ErrorRecoveryAction {
        recoveryAction ?? .reconnect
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
            return AppStatusPresentation(title: "Starting", body: "Looking for your analyzer.", primaryActionTitle: nil)
        case .idleNoDevice:
            if BuildFlags.demoModeEnabled {
                return AppStatusPresentation(title: "No analyzer connected", body: "Plug in your analyzer, or open the demo capture to look around.", primaryActionTitle: "Open Demo")
            }
            return AppStatusPresentation(title: "No analyzer connected", body: "Plug in your analyzer over USB. LogicFlow picks it up automatically.", primaryActionTitle: "Reconnect")
        case .detectingDevice:
            return AppStatusPresentation(title: "Looking for analyzer", body: "Checking the USB ports.", primaryActionTitle: nil)
        case .deviceFoundCheckingMode:
            return AppStatusPresentation(title: "Analyzer found", body: "Checking whether it is ready to capture.", primaryActionTitle: nil)
        case .uploadingFirmware:
            return AppStatusPresentation(title: "Preparing analyzer", body: "Loading the capture firmware. This takes a few seconds.", primaryActionTitle: nil)
        case .waitingForReenumeration:
            return AppStatusPresentation(title: "Analyzer restarting", body: "Takes up to 3 seconds. Keep it plugged in.", primaryActionTitle: nil)
        case .ready:
            return AppStatusPresentation(title: "Ready to capture", body: "Press Capture or ⌘K.", primaryActionTitle: "Capture")
        case .armingCapture:
            return AppStatusPresentation(title: "Starting capture", body: "Sending settings to the analyzer.", primaryActionTitle: nil)
        case .capturing:
            return AppStatusPresentation(title: "Capturing", body: "Recording samples.", primaryActionTitle: "Stop")
        case .stoppingCapture:
            return AppStatusPresentation(title: "Stopping", body: "Keeping everything recorded so far.", primaryActionTitle: nil)
        case .processingCapture:
            return AppStatusPresentation(title: "Finishing capture", body: "Preparing the waveform.", primaryActionTitle: nil)
        case .captureComplete:
            return AppStatusPresentation(title: "Capture complete", body: "Ready for the next capture.", primaryActionTitle: "Capture")
        case .errorRecoverable:
            return AppStatusPresentation(title: "Analyzer needs attention", body: "Check the USB cable, then press Reconnect (⌘R).", primaryActionTitle: "Reconnect")
        case .errorFatal:
            return AppStatusPresentation(title: "Capture service stopped", body: "Quit and reopen LogicFlow. Help ▸ Copy Diagnostics collects details for a bug report.", primaryActionTitle: "Reconnect")
        }
    }
}
