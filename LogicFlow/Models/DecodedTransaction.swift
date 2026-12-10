import Foundation

/// One logical exchange on a bus, built from a decoder's events: an I2C transfer from start
/// to stop, an SPI frame while CS# is active, a UART line. Decoders without a grouping rule
/// give one transaction per event.
nonisolated struct DecodedTransaction: Identifiable, Equatable, Sendable {
    enum Direction: String, Sendable {
        case write, read, receive, transmit, exchange, event
    }

    /// Position in the transaction list, stable for one list.
    let id: Int
    let decoderID: String
    let protocolName: String
    let startSample: Int
    let endSample: Int
    let direction: Direction
    /// The bus address, where the protocol has one (I2C).
    let address: Int?
    /// Written, sent or received bytes; MOSI for SPI.
    let bytes: [UInt8]
    /// The answer on the second data line: MISO for SPI.
    let responseBytes: [UInt8]
    /// False when the device refused the address or a written byte (I2C NACK).
    let acknowledged: Bool?
    /// The event's text, for transactions that are not bytes.
    let text: String?
    /// The first decoder event of the transaction, to jump to.
    let firstAnnotationID: UUID
    /// The chip behind the transaction, from `DeviceCatalog`, e.g. "SSD1306 OLED display".
    var device: String? = nil

    var data: String {
        if let text { return text }
        if direction == .receive || direction == .transmit { return Self.escapedText(bytes) }
        let main = Self.hex(bytes)
        return responseBytes.isEmpty ? main : "\(main) → \(Self.hex(responseBytes))"
    }

    var operation: String {
        switch direction {
        case .write: return "Write"
        case .read: return "Read"
        case .receive: return "RX"
        case .transmit: return "TX"
        case .exchange: return "Transfer"
        case .event: return ""
        }
    }

    var addressText: String {
        address.map { String(format: "0x%02X", $0) } ?? ""
    }

    var summary: String {
        [operation, addressText, data].filter { !$0.isEmpty }.joined(separator: " ")
            + (acknowledged == false ? " (NACK)" : "")
    }

    static func hex(_ bytes: [UInt8]) -> String {
        bytes.map { String(format: "%02X", $0) }.joined(separator: " ")
    }

    /// Bytes as text, control and non-ASCII bytes escaped, so the line stays one line.
    static func escapedText(_ bytes: [UInt8]) -> String {
        var text = ""
        for byte in bytes {
            switch byte {
            case 0x0A: text += "\\n"
            case 0x0D: text += "\\r"
            case 0x09: text += "\\t"
            case 0x20...0x7E: text.append(Character(UnicodeScalar(byte)))
            default: text += String(format: "\\x%02X", byte)
            }
        }
        return text
    }
}

nonisolated enum TransactionBuilder {
    /// Groups the events of every decoder into transactions, ordered by time.
    /// - Parameters:
    ///   - decoderNames: display names by decoder ID.
    ///   - options: each decoder's options; UART's `format` and `data_bits` say how to read
    ///     its byte texts.
    static func transactions(
        from annotations: [DecoderAnnotation],
        decoderNames: [String: String] = [:],
        options: [String: [String: DecoderOptionValue]] = [:]
    ) -> [DecodedTransaction] {
        var drafts: [Draft] = []
        // Timing measurements belong in their lane; only timing warnings are listed.
        let byDecoder = Dictionary(grouping: annotations.filter { $0.classID != TimingCheck.infoClassID }, by: \.decoderID)
        for (decoderID, events) in byDecoder {
            let name = decoderNames[decoderID] ?? decoderID.uppercased()
            let sorted = events.sorted { ($0.startSample, $0.endSample) < ($1.startSample, $1.endSample) }
            // Sessions saved before 1.1 carry no annotation classes; they list events as they are.
            guard sorted.allSatisfy({ $0.classID != nil }) else {
                drafts += sorted.map { Draft.event($0, protocolName: name) }
                continue
            }
            switch decoderID {
            case "i2c": drafts += i2c(sorted, name: name)
            case "spi": drafts += spi(sorted, name: name)
            case "uart": drafts += uart(sorted, name: name, options: options[decoderID] ?? [:])
            default: drafts += sorted.filter { !isNoise($0) }.map { Draft.event($0, protocolName: name) }
            }
        }
        drafts.sort { ($0.start, $0.end, $0.protocolName) < ($1.start, $1.end, $1.protocolName) }
        return drafts.enumerated().map { $0.element.transaction(id: $0.offset) }
    }

    // MARK: Protocols

    private static func i2c(_ events: [DecoderAnnotation], name: String) -> [Draft] {
        var result: [Draft] = []
        var current: Draft?
        var lastByteWasAddress = false
        var lastWriteWasData = false

        func close() {
            if let draft = current { result.append(draft) }
            current = nil
        }

        for event in events {
            switch event.classID {
            case "start", "repeat-start":
                close()
                current = Draft(event: event, protocolName: name, direction: .write)
            case "address-read", "address-write":
                if current == nil { current = Draft(event: event, protocolName: name, direction: .write) }
                // The decoder also labels the R/W bit with this class ("Write", "Read"); only
                // the text with the number carries the address.
                if let address = lastHexValue(event.title) { current?.address = address }
                current?.direction = event.classID == "address-read" ? .read : .write
                current?.end = event.endSample
                lastByteWasAddress = true
                lastWriteWasData = false
            case "data-read", "data-write":
                if current == nil { current = Draft(event: event, protocolName: name, direction: event.classID == "data-read" ? .read : .write) }
                if let value = lastHexValue(event.title) { current?.bytes.append(UInt8(truncatingIfNeeded: value)) }
                current?.end = event.endSample
                lastByteWasAddress = false
                lastWriteWasData = event.classID == "data-write"
            case "ack", "nack":
                current?.end = event.endSample
                // A NACK on the address or on a written byte is a refusal; a reader NACKs its
                // last byte on purpose.
                if event.classID == "nack", lastByteWasAddress || lastWriteWasData {
                    current?.acknowledged = false
                } else if current?.acknowledged == nil {
                    current?.acknowledged = true
                }
            case "stop":
                current?.end = event.endSample
                close()
            case "bit":
                continue
            default:
                if !isNoise(event) { result.append(.event(event, protocolName: name)) }
            }
        }
        close()
        return result
    }

    private static func spi(_ events: [DecoderAnnotation], name: String) -> [Draft] {
        let frames = events.filter { $0.classID == "mosi-transfer" || $0.classID == "miso-transfer" }
        let mosi = events.filter { $0.classID == "mosi-data" }
        let miso = events.filter { $0.classID == "miso-data" }
        let others = events.filter {
            !["mosi-transfer", "miso-transfer", "mosi-data", "miso-data", "mosi-bits", "miso-bits"].contains($0.classID ?? "")
                && !isNoise($0)
        }.map { Draft.event($0, protocolName: name) }

        var spans: [(start: Int, end: Int, first: DecoderAnnotation)] = []
        if !frames.isEmpty {
            // CS# frames the transfer; MOSI and MISO report the same span.
            var seen = Set<Int>()
            for frame in frames where seen.insert(frame.startSample).inserted {
                spans.append((frame.startSample, frame.endSample, frame))
            }
        } else {
            // Without CS#, bytes that follow each other closely belong together.
            for run in runs(of: mosi.isEmpty ? miso : mosi, gapFactor: 4) {
                spans.append((run.first!.startSample, run.last!.endSample, run.first!))
            }
        }

        let drafts = spans.map { span -> Draft in
            var draft = Draft(event: span.first, protocolName: name, direction: .exchange)
            draft.end = span.end
            draft.bytes = values(in: mosi, from: span.start, to: span.end)
            draft.responseBytes = values(in: miso, from: span.start, to: span.end)
            if draft.bytes.isEmpty, !draft.responseBytes.isEmpty {
                draft.bytes = draft.responseBytes
                draft.responseBytes = []
            }
            return draft
        }
        return drafts + others
    }

    private static func uart(_ events: [DecoderAnnotation], name: String, options: [String: DecoderOptionValue]) -> [Draft] {
        let format: String
        if case .string(let value)? = options["format"] { format = value } else { format = "hex" }
        var result: [Draft] = []
        for (dataClass, direction) in [("rx-data", DecodedTransaction.Direction.receive), ("tx-data", .transmit)] {
            let data = events.filter { $0.classID == dataClass }
            for run in runs(of: data, gapFactor: 3, breakAfter: { uartValue($0.title, format: format) == 0x0A }) {
                var draft = Draft(event: run[0], protocolName: name, direction: direction)
                draft.end = run.last!.endSample
                draft.bytes = run.compactMap { uartValue($0.title, format: format).map { UInt8(truncatingIfNeeded: $0) } }
                result.append(draft)
            }
        }
        let shown: Set<String> = ["rx-parity-err", "tx-parity-err", "rx-warnings", "tx-warnings", "rx-break", "tx-break", "rx-packet", "tx-packet",
                                    TimingCheck.warningClassID]
        result += events.filter { shown.contains($0.classID ?? "") }.map { Draft.event($0, protocolName: name) }
        return result
    }

    // MARK: Helpers

    /// Splits events into runs; a gap longer than `gapFactor` event widths starts a new run.
    private static func runs(
        of events: [DecoderAnnotation],
        gapFactor: Int,
        breakAfter: (DecoderAnnotation) -> Bool = { _ in false }
    ) -> [[DecoderAnnotation]] {
        var runs: [[DecoderAnnotation]] = []
        var current: [DecoderAnnotation] = []
        for event in events {
            if let last = current.last {
                let width = max(last.endSample - last.startSample, 1)
                if event.startSample - last.endSample > width * gapFactor || breakAfter(last) {
                    runs.append(current)
                    current = []
                }
            }
            current.append(event)
        }
        if !current.isEmpty { runs.append(current) }
        return runs
    }

    private static func values(in events: [DecoderAnnotation], from start: Int, to end: Int) -> [UInt8] {
        events.filter { $0.startSample >= start && $0.startSample < end }
            .compactMap { UInt8(exactly: lastHexValue($0.title) ?? -1) }
    }

    /// The number after the last space or colon: `Address write: 3C` → 0x3C.
    static func lastHexValue(_ text: String) -> Int? {
        guard let token = text.split(whereSeparator: { $0 == " " || $0 == ":" }).last else { return nil }
        return Int(token, radix: 16)
    }

    /// A UART byte in the decoder's display format; `[0D]` is how the ASCII format shows
    /// control bytes.
    static func uartValue(_ text: String, format: String) -> Int? {
        switch format {
        case "ascii":
            if text.count == 1, let scalar = text.unicodeScalars.first, scalar.isASCII { return Int(scalar.value) }
            if text.hasPrefix("["), text.hasSuffix("]") { return Int(text.dropFirst().dropLast(), radix: 16) }
            return nil
        case "dec": return Int(text)
        case "oct": return Int(text, radix: 8)
        case "bin": return Int(text, radix: 2)
        default: return Int(text, radix: 16)
        }
    }

    /// Bit-level and framing events that a transaction list does not show.
    private static func isNoise(_ event: DecoderAnnotation) -> Bool {
        guard let classID = event.classID else { return false }
        return classID.hasSuffix("bits") || classID == "bit"
    }

    private struct Draft {
        let firstID: UUID
        let decoderID: String
        let protocolName: String
        let start: Int
        var end: Int
        var direction: DecodedTransaction.Direction
        var address: Int?
        var bytes: [UInt8] = []
        var responseBytes: [UInt8] = []
        var acknowledged: Bool?
        var text: String?

        init(event: DecoderAnnotation, protocolName: String, direction: DecodedTransaction.Direction) {
            firstID = event.id
            decoderID = event.decoderID
            self.protocolName = protocolName
            start = event.startSample
            end = event.endSample
            self.direction = direction
        }

        static func event(_ event: DecoderAnnotation, protocolName: String) -> Draft {
            var draft = Draft(event: event, protocolName: protocolName, direction: .event)
            draft.text = event.title
            return draft
        }

        func transaction(id: Int) -> DecodedTransaction {
            DecodedTransaction(
                id: id, decoderID: decoderID, protocolName: protocolName,
                startSample: start, endSample: max(end, start), direction: direction,
                address: address, bytes: bytes, responseBytes: responseBytes,
                acknowledged: acknowledged, text: text, firstAnnotationID: firstID
            )
        }
    }
}

/// What the user searches the decoded data for.
nonisolated struct TransactionQuery: Equatable, Sendable {
    let text: String
    /// Bytes to find in order, when the query reads as hex (`3C`, `0x3C`, `9F 00`).
    let bytes: [UInt8]?
    /// `addr:0x48` finds transactions to that address.
    let address: Int?

    init(_ raw: String) {
        let trimmed = raw.trimmingCharacters(in: .whitespaces)
        var text = trimmed
        if text.count >= 2, text.hasPrefix("\""), text.hasSuffix("\"") {
            text = String(text.dropFirst().dropLast())
            self.text = text
            bytes = nil
            address = nil
            return
        }
        self.text = text
        if text.lowercased().hasPrefix("addr:") {
            let value = text.dropFirst(5).trimmingCharacters(in: .whitespaces).lowercased()
            address = Int(value.hasPrefix("0x") ? String(value.dropFirst(2)) : value, radix: 16)
            bytes = nil
            return
        }
        address = nil
        let tokens = text.split(separator: " ").map { token -> String in
            let lower = token.lowercased()
            return lower.hasPrefix("0x") ? String(lower.dropFirst(2)) : lower
        }
        let parsed = tokens.compactMap { $0.count <= 2 ? UInt8($0, radix: 16) : nil }
        bytes = !tokens.isEmpty && parsed.count == tokens.count ? parsed : nil
    }

    var isEmpty: Bool { text.isEmpty }

    func matches(_ transaction: DecodedTransaction) -> Bool {
        if let address { return transaction.address == address }
        if let bytes {
            if bytes.count == 1, transaction.address == Int(bytes[0]) { return true }
            if Self.contains(transaction.bytes, bytes) || Self.contains(transaction.responseBytes, bytes) { return true }
        }
        let needle = text.lowercased()
        let haystack = transaction.direction == .receive || transaction.direction == .transmit
            ? String(decoding: transaction.bytes, as: UTF8.self).lowercased()
            : transaction.summary.lowercased()
        return haystack.contains(needle) || transaction.summary.lowercased().contains(needle)
            || transaction.device?.lowercased().contains(needle) == true
    }

    private static func contains(_ haystack: [UInt8], _ needle: [UInt8]) -> Bool {
        guard !needle.isEmpty, haystack.count >= needle.count else { return false }
        for start in 0...(haystack.count - needle.count) where Array(haystack[start..<(start + needle.count)]) == needle {
            return true
        }
        return false
    }
}
