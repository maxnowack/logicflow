import AppKit
import Foundation
import UniformTypeIdentifiers

/// Identifies one state of the current capture's decoded events, so transactions and search
/// hits are rebuilt only when the events change.
struct TransactionCacheKey: Equatable {
    let sessionID: UUID
    let annotationCount: Int
    let lastAnnotationID: UUID?
    let decoders: [DecoderConfiguration]
}

/// The decoded-data panel: transactions grouped from decoder events, search over them,
/// and their CSV export.
extension AppModel {
    private var transactionCacheKey: TransactionCacheKey? {
        guard let session = currentSession else { return nil }
        return TransactionCacheKey(
            sessionID: session.id,
            annotationCount: session.annotations.count,
            lastAnnotationID: session.annotations.last?.id,
            decoders: session.activeDecoders
        )
    }

    /// The current capture's transactions, in time order.
    var decodedTransactions: [DecodedTransaction] {
        guard let key = transactionCacheKey, let session = currentSession else { return [] }
        if let cache = transactionCache, cache.key == key { return cache.transactions }
        let names = Dictionary(availableDecoders.map { ($0.id, $0.displayName) }, uniquingKeysWith: { first, _ in first })
        let options = Dictionary(session.activeDecoders.map { ($0.decoderID, $0.options ?? [:]) }, uniquingKeysWith: { _, last in last })
        let transactions = DeviceCatalog.annotate(
            TransactionBuilder.transactions(from: session.annotations, decoderNames: names, options: options)
        )
        transactionCache = (key, transactions)
        return transactions
    }

    /// Positions in `decodedTransactions` that match the search field.
    var searchHits: [Int] {
        let query = TransactionQuery(dataSearchText)
        guard !query.isEmpty, let key = transactionCacheKey else { return [] }
        if let cache = searchCache, cache.key == key, cache.query == dataSearchText { return cache.hits }
        let hits = decodedTransactions.indices.filter { query.matches(decodedTransactions[$0]) }
        searchCache = (key, dataSearchText, hits)
        return hits
    }

    /// Sample ranges of the search hits, for highlighting in the decoder lanes.
    var searchHitRanges: [ClosedRange<Int>] {
        let transactions = decodedTransactions
        return searchHits.map { transactions[$0].startSample...transactions[$0].endSample }
    }

    var canFindInDecodedData: Bool { !searchHits.isEmpty }

    func toggleDataPanel() {
        isDataPanelVisible.toggle()
    }

    /// Find (⌘F): opens the panel and puts the cursor in its search field.
    func beginSearch() {
        isDataPanelVisible = true
        requestSearchFocus()
    }

    func findNext() { stepSearch(by: 1) }
    func findPrevious() { stepSearch(by: -1) }

    private func stepSearch(by step: Int) {
        let hits = searchHits
        guard !hits.isEmpty else { return }
        let position: Int
        if let current = searchHitPosition {
            position = (current + step + hits.count) % hits.count
        } else {
            position = step > 0 ? 0 : hits.count - 1
        }
        searchHitPosition = position
        focus(on: decodedTransactions[hits[position]])
    }

    /// Scrolls to a transaction and selects its span.
    func focus(on transaction: DecodedTransaction) {
        selectedTransactionID = transaction.id
        revealDecoderLanes()
        updateSelection(range: transaction.startSample...transaction.endSample)
        show(range: transaction.startSample..<(transaction.endSample + 1))
    }

    /// The transactions as CSV: one row each, times in seconds from the capture start.
    static func transactionsCSV(_ transactions: [DecodedTransaction], sampleRateHz: Int) -> String {
        func field(_ value: String) -> String {
            value.contains(where: { $0 == "," || $0 == "\"" || $0 == "\n" })
                ? "\"\(value.replacingOccurrences(of: "\"", with: "\"\""))\""
                : value
        }
        let rate = Double(max(sampleRateHz, 1))
        var lines = ["start_s,end_s,protocol,operation,address,data,response,acknowledged,device"]
        for transaction in transactions {
            let data = transaction.text ?? (transaction.direction == .receive || transaction.direction == .transmit
                ? DecodedTransaction.escapedText(transaction.bytes)
                : DecodedTransaction.hex(transaction.bytes))
            lines.append([
                String(format: "%.9f", Double(transaction.startSample) / rate),
                String(format: "%.9f", Double(transaction.endSample) / rate),
                field(transaction.protocolName),
                transaction.operation,
                transaction.addressText,
                field(data),
                DecodedTransaction.hex(transaction.responseBytes),
                transaction.acknowledged.map { $0 ? "yes" : "no" } ?? "",
                field(transaction.device ?? "")
            ].joined(separator: ","))
        }
        return lines.joined(separator: "\n") + "\n"
    }

    func exportTransactions() {
        guard let session = currentSession else { return }
        let transactions = decodedTransactions
        guard !transactions.isEmpty else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.commaSeparatedText]
        panel.nameFieldStringValue = "\(session.title.replacingOccurrences(of: ":", with: "-")) transactions.csv"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try Self.transactionsCSV(transactions, sampleRateHz: session.sampleRateHz).write(to: url, atomically: true, encoding: .utf8)
            showStatusMessage("Exported \(url.lastPathComponent)", revealURL: url)
        } catch {
            handle(error: UserPresentableError(
                title: "Export failed",
                body: "LogicFlow could not write \(url.lastPathComponent). Choose another folder and try again.",
                primaryAction: "OK",
                diagnostics: String(describing: error),
                recoveryAction: .dismiss
            ), fatal: false)
        }
    }
}
