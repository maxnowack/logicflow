import Foundation

/// What ends a capture early, judged on data decoded while capturing. Kept by the app for
/// the next captures; not saved with a session and never sent to the helper.
nonisolated struct CaptureStopCondition: Equatable, Sendable {
    enum Kind: String, CaseIterable, Identifiable, Sendable {
        /// The Find syntax: bytes (`9F 00`), an address (`addr:0x48`) or text (`Hello`).
        case matches
        /// A write transaction to an I2C address, typed as `50` or `0x50`.
        case writeToAddress
        /// Any warning or error the decoder reports.
        case decoderWarning

        var id: String { rawValue }

        var title: String {
            switch self {
            case .matches: return "Data matches"
            case .writeToAddress: return "Write to address"
            case .decoderWarning: return "Any decoder warning"
            }
        }
    }

    var decoder: DecoderConfiguration
    var kind: Kind
    var value: String

    /// The address a `.writeToAddress` condition names, or nil when the text is no address.
    var address: Int? {
        let text = value.trimmingCharacters(in: .whitespaces).lowercased()
        let digits = text.hasPrefix("0x") ? String(text.dropFirst(2)) : text
        guard let address = Int(digits, radix: 16), (0...0x3FF).contains(address) else { return nil }
        return address
    }

    /// False while the condition cannot match anything, such as an empty search.
    var isComplete: Bool {
        switch kind {
        case .matches: return !value.trimmingCharacters(in: .whitespaces).isEmpty
        case .writeToAddress: return address != nil
        case .decoderWarning: return true
        }
    }

    /// A short description for the capture strip, e.g. `“Hello” in UART`.
    func summary(decoderName: String) -> String {
        switch kind {
        case .matches: return "“\(value)” in \(decoderName)"
        case .writeToAddress: return "a write to 0x\(String(address ?? 0, radix: 16, uppercase: true)) on \(decoderName)"
        case .decoderWarning: return "a \(decoderName) warning"
        }
    }

    /// True for an annotation class a decoder uses for warnings and errors, e.g. `warnings`,
    /// `rx-warnings`, `rx-parity-err`.
    static func isWarningClass(_ classID: String?) -> Bool {
        guard let classID else { return false }
        return classID.contains("warning") || classID.hasSuffix("-err") || classID.contains("error")
    }
}

/// Watches the annotations a capture's live decode delivers, part by part, for the first
/// transaction that meets a stop condition. Transactions are built from the annotations not
/// yet ruled out, so a transaction split across two parts still matches.
nonisolated struct LiveDecodeMonitor {
    let condition: CaptureStopCondition
    let decoderNames: [String: String]
    private let query: TransactionQuery
    /// Annotations of transactions that may still grow.
    private var pending: [DecoderAnnotation] = []

    init(condition: CaptureStopCondition, decoderNames: [String: String]) {
        self.condition = condition
        self.decoderNames = decoderNames
        query = TransactionQuery(condition.value)
    }

    /// Adds the next annotations; returns the samples of the first match, if they hold one.
    mutating func add(_ annotations: [DecoderAnnotation]) -> Range<Int>? {
        guard condition.isComplete, !annotations.isEmpty else { return nil }
        if condition.kind == .decoderWarning {
            return annotations.first { CaptureStopCondition.isWarningClass($0.classID) }
                .map { $0.startSample..<max($0.endSample, $0.startSample + 1) }
        }

        pending.append(contentsOf: annotations)
        let options = [condition.decoder.decoderID: condition.decoder.options ?? [:]]
        let transactions = DeviceCatalog.annotate(
            TransactionBuilder.transactions(from: pending, decoderNames: decoderNames, options: options)
        ).sorted { $0.startSample < $1.startSample }
        if let match = transactions.first(where: meets) {
            return match.startSample..<max(match.endSample, match.startSample + 1)
        }
        // Every transaction but the last is complete and did not match.
        if let last = transactions.last {
            pending.removeAll { $0.endSample < last.startSample }
        }
        return nil
    }

    private func meets(_ transaction: DecodedTransaction) -> Bool {
        switch condition.kind {
        case .matches:
            return query.matches(transaction)
        case .writeToAddress:
            return transaction.direction == .write && transaction.address == condition.address
        case .decoderWarning:
            return false
        }
    }
}
