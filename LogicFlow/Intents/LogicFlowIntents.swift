import AppIntents
import Foundation
import UniformTypeIdentifiers

/// The window's model, for the Shortcuts actions; set once the window appears.
enum AutomationTarget {
    static weak var model: AppModel?

    /// The model, waiting briefly for a window that a shortcut just opened.
    static func model() async throws -> AppModel {
        for _ in 0..<100 {
            if let model { return model }
            try await Task.sleep(for: .milliseconds(100))
        }
        throw AutomationError(message: "LogicFlow did not finish starting. Open it and run the shortcut again.")
    }
}

enum ExportFormatOption: String, AppEnum {
    case csv
    case raw

    static var typeDisplayRepresentation: TypeDisplayRepresentation { "Export Format" }
    static var caseDisplayRepresentations: [ExportFormatOption: DisplayRepresentation] {
        [.csv: "CSV", .raw: "RAW"]
    }

    var format: ExportFormat {
        switch self {
        case .csv: .csv
        case .raw: .raw
        }
    }
}

enum DecodeProtocolOption: String, AppEnum {
    case recognized
    case uart
    case i2c
    case spi

    static var typeDisplayRepresentation: TypeDisplayRepresentation { "Protocol" }
    static var caseDisplayRepresentations: [DecodeProtocolOption: DisplayRepresentation] {
        [.recognized: "Recognized Protocol", .uart: "UART", .i2c: "I²C", .spi: "SPI"]
    }

    var decoderID: String? {
        self == .recognized ? nil : rawValue
    }
}

struct CaptureIntent: AppIntent {
    static var title: LocalizedStringResource { "Capture" }
    static var description: IntentDescription {
        IntentDescription("Captures with the analyzer using LogicFlow's current settings and shows the capture.")
    }
    static var openAppWhenRun: Bool { true }

    @Parameter(title: "Duration (ms)", description: "Leave empty to use the duration set in LogicFlow.", inclusiveRange: (1, 60_000))
    var durationMilliseconds: Int?

    @MainActor func perform() async throws -> some IntentResult & ReturnsValue<String> {
        let model = try await AutomationTarget.model()
        let session = try await model.captureForAutomation(durationMilliseconds: durationMilliseconds)
        return .result(value: "\(AppModel.groupedNumber(session.samples.count)) samples at \(session.sampleRateHz / 1_000_000) MHz")
    }
}

struct DecodeIntent: AppIntent {
    static var title: LocalizedStringResource { "Decode Capture" }
    static var description: IntentDescription {
        IntentDescription("Decodes the current capture and returns its transactions as CSV text.")
    }
    static var openAppWhenRun: Bool { true }

    @Parameter(title: "Protocol", default: .recognized)
    var protocolOption: DecodeProtocolOption

    @MainActor func perform() async throws -> some IntentResult & ReturnsValue<String> {
        let model = try await AutomationTarget.model()
        return .result(value: try await model.decodeForAutomation(decoderID: protocolOption.decoderID))
    }
}

struct ExportCaptureIntent: AppIntent {
    static var title: LocalizedStringResource { "Export Capture" }
    static var description: IntentDescription {
        IntentDescription("Exports the current capture as CSV or RAW and returns the file.")
    }
    static var openAppWhenRun: Bool { true }

    @Parameter(title: "Format", default: .csv)
    var format: ExportFormatOption

    @MainActor func perform() async throws -> some IntentResult & ReturnsValue<IntentFile> {
        let model = try await AutomationTarget.model()
        let url = try await model.exportForAutomation(format: format.format)
        let type: UTType = format == .csv ? .commaSeparatedText : .data
        return .result(value: IntentFile(fileURL: url, filename: url.lastPathComponent, type: type))
    }
}

struct OpenSessionIntent: AppIntent {
    static var title: LocalizedStringResource { "Open Session" }
    static var description: IntentDescription {
        IntentDescription("Opens a LogicFlow session file.")
    }
    static var openAppWhenRun: Bool { true }

    @Parameter(title: "Session", supportedContentTypes: [.json])
    var file: IntentFile

    @MainActor func perform() async throws -> some IntentResult {
        let model = try await AutomationTarget.model()
        if let url = file.fileURL {
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            try model.openForAutomation(url: url)
        } else {
            let url = FileManager.default.temporaryDirectory.appendingPathComponent(file.filename)
            try file.data.write(to: url, options: .atomic)
            try model.openForAutomation(url: url)
        }
        return .result()
    }
}

struct LogicFlowShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: CaptureIntent(),
            phrases: ["Capture with \(.applicationName)", "Start a \(.applicationName) capture"],
            shortTitle: "Capture",
            systemImageName: "record.circle"
        )
        AppShortcut(
            intent: ExportCaptureIntent(),
            phrases: ["Export the \(.applicationName) capture"],
            shortTitle: "Export Capture",
            systemImageName: "square.and.arrow.up"
        )
    }
}
