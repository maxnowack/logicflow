import Foundation
import UniformTypeIdentifiers

extension UTType {
    /// LogicFlow session files. They are JSON, so plain `.json` files open too.
    static let logicFlowSession = UTType(filenameExtension: "logicflowsession", conformingTo: .json) ?? .json
}

struct SessionDocumentStore {
    private let encoder: JSONEncoder
    private let decoder: JSONDecoder
    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601

        decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
    }

    func save(session: CaptureSession, to url: URL) throws {
        let data = try encoder.encode(session)
        try data.write(to: url, options: .atomic)
        rememberRecent(url)
    }

    func load(from url: URL) throws -> CaptureSession {
        let data = try Data(contentsOf: url)
        let session = try decoder.decode(CaptureSession.self, from: data)
        rememberRecent(url)
        return session
    }

    func recentSessionURLs() -> [URL] {
        let rawValues = defaults.array(forKey: Self.recentSessionsKey) as? [String] ?? []
        return rawValues.compactMap { URL(fileURLWithPath: $0) }
    }

    func defaultSaveURL(for session: CaptureSession) -> URL {
        let sanitizedTitle = session.title.replacingOccurrences(of: " ", with: "-")
        let baseDirectory = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first ?? URL(fileURLWithPath: NSTemporaryDirectory())
        return baseDirectory.appendingPathComponent("\(sanitizedTitle).logicflowsession")
    }

    private func rememberRecent(_ url: URL) {
        var values = recentSessionURLs().filter { $0 != url }
        values.insert(url, at: 0)
        defaults.set(Array(values.prefix(8)).map(\.path), forKey: Self.recentSessionsKey)
    }

    private static let recentSessionsKey = "recentSessionPaths"
}
