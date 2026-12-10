import SwiftUI

/// Under the waveform: what the decoders found, as transactions or as a serial terminal,
/// with a search that highlights its hits in the decoder lanes.
struct DecodedDataPanel: View {
    enum Mode: String, CaseIterable, Identifiable {
        case transactions = "Transactions"
        case terminal = "Terminal"
        var id: String { rawValue }
    }

    @ObservedObject var model: AppModel
    let session: CaptureSession
    @State private var mode: Mode = .transactions
    @State private var showsHexInTerminal = false
    @FocusState private var searchFocused: Bool

    var body: some View {
        let transactions = model.decodedTransactions
        let hits = model.searchHits
        VStack(spacing: 0) {
            toolbar(transactions: transactions, hits: hits)
            Divider()
            if transactions.isEmpty {
                ContentUnavailableView(
                    "Nothing decoded yet",
                    systemImage: "text.magnifyingglass",
                    description: Text("Choose Decode… (⇧⌘D) to turn the signals into bytes.")
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                switch mode {
                case .transactions: transactionTable(transactions, hits: Set(hits))
                case .terminal: terminal(transactions, hits: Set(hits))
                }
            }
        }
        .background(Color(nsColor: .controlBackgroundColor))
        .onChange(of: model.searchFocusRequest) { _, _ in searchFocused = true }
    }

    // MARK: Toolbar

    private func toolbar(transactions: [DecodedTransaction], hits: [Int]) -> some View {
        HStack(spacing: 10) {
            Picker("View", selection: $mode) {
                ForEach(Mode.allCases) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()

            if mode == .terminal {
                Toggle("Hex", isOn: $showsHexInTerminal)
                    .toggleStyle(.checkbox)
                    .help("Show the received bytes as hex instead of text")
            }

            Spacer(minLength: 8)

            HStack(spacing: 4) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField("Find bytes, text or addr:0x48", text: $model.dataSearchText)
                    .textFieldStyle(.plain)
                    .focused($searchFocused)
                    .onSubmit { model.findNext() }
                    .accessibilityLabel("Find in decoded data")
                if !model.dataSearchText.isEmpty {
                    Text(searchStatus(hits: hits))
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(hits.isEmpty ? Color.orange : Color.secondary)
                    Button {
                        model.dataSearchText = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                    }
                    .buttonStyle(.borderless)
                    .foregroundStyle(.secondary)
                    .accessibilityLabel("Clear search")
                }
            }
            .padding(.horizontal, 7)
            .padding(.vertical, 4)
            .background(RoundedRectangle(cornerRadius: 6).fill(Color(nsColor: .textBackgroundColor)))
            .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Color(nsColor: .separatorColor)))
            .frame(width: 300)

            ControlGroup {
                Button { model.findPrevious() } label: { Image(systemName: "chevron.up") }
                    .help("Previous match (⇧⌘G)")
                    .accessibilityLabel("Previous match")
                Button { model.findNext() } label: { Image(systemName: "chevron.down") }
                    .help("Next match (⌘G)")
                    .accessibilityLabel("Next match")
            }
            .disabled(hits.isEmpty)
            .fixedSize()

            Button {
                model.exportTransactions()
            } label: {
                Image(systemName: "square.and.arrow.up")
            }
            .buttonStyle(.borderless)
            .disabled(transactions.isEmpty)
            .help("Export the transactions as CSV")
            .accessibilityLabel("Export transactions")

            Button {
                model.toggleDataPanel()
            } label: {
                Image(systemName: "xmark")
            }
            .buttonStyle(.borderless)
            .help("Hide decoded data (⌥⌘D)")
            .accessibilityLabel("Hide decoded data")
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
    }

    private func searchStatus(hits: [Int]) -> String {
        if hits.isEmpty { return "No matches" }
        if let position = model.searchHitPosition { return "\(position + 1) of \(hits.count)" }
        return "\(hits.count) match\(hits.count == 1 ? "" : "es")"
    }

    // MARK: Transactions

    private func transactionTable(_ transactions: [DecodedTransaction], hits: Set<Int>) -> some View {
        let selection = Binding<DecodedTransaction.ID?>(
            get: { model.selectedTransactionID },
            set: { id in
                if let id, transactions.indices.contains(id) {
                    model.focus(on: transactions[id])
                } else {
                    model.selectedTransactionID = nil
                }
            }
        )
        return ScrollViewReader { proxy in
            Table(transactions, selection: selection) {
                TableColumn("Time") { transaction in
                    Text(AppModel.durationText(seconds: Double(transaction.startSample) / Double(max(session.sampleRateHz, 1))))
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                }
                .width(min: 70, ideal: 90, max: 120)
                TableColumn("Protocol") { transaction in
                    Text(transaction.protocolName)
                }
                .width(min: 60, ideal: 90, max: 160)
                TableColumn("Operation") { transaction in
                    Text(transaction.operation)
                }
                .width(min: 50, ideal: 70, max: 90)
                TableColumn("Address") { transaction in
                    Text(transaction.addressText).monospaced()
                }
                .width(min: 50, ideal: 70, max: 90)
                TableColumn("Data") { transaction in
                    Text(transaction.data)
                        .monospaced()
                        .fontWeight(hits.contains(transaction.id) ? .bold : .regular)
                        .foregroundStyle(hits.contains(transaction.id) ? Color.orange : Color.primary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .help(transaction.data)
                }
                TableColumn("Device") { transaction in
                    Text(transaction.device ?? "")
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .help(transaction.device ?? "")
                }
                .width(min: 80, ideal: 220)
                TableColumn("Status") { transaction in
                    if transaction.acknowledged == false {
                        Label("NACK", systemImage: "exclamationmark.triangle.fill")
                            .foregroundStyle(.orange)
                            .help("The device did not acknowledge")
                    }
                }
                .width(min: 50, ideal: 70, max: 90)
            }
            .accessibilityLabel("Decoded transactions")
            .onChange(of: model.selectedTransactionID) { _, id in
                if let id { proxy.scrollTo(id) }
            }
        }
    }

    // MARK: Terminal

    private func terminal(_ transactions: [DecodedTransaction], hits: Set<Int>) -> some View {
        let lines = transactions.filter { $0.direction == .receive || $0.direction == .transmit }
        return Group {
            if lines.isEmpty {
                ContentUnavailableView(
                    "No serial data",
                    systemImage: "terminal",
                    description: Text("Decode a UART to read its lines here.")
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 1) {
                            ForEach(lines) { line in
                                terminalLine(line, isHit: hits.contains(line.id))
                                    .id(line.id)
                            }
                        }
                        .padding(8)
                    }
                    .background(Color(nsColor: .textBackgroundColor))
                    .onChange(of: model.selectedTransactionID) { _, id in
                        if let id { proxy.scrollTo(id, anchor: .center) }
                    }
                }
            }
        }
    }

    private func terminalLine(_ line: DecodedTransaction, isHit: Bool) -> some View {
        let isSelected = line.id == model.selectedTransactionID
        return HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(AppModel.durationText(seconds: Double(line.startSample) / Double(max(session.sampleRateHz, 1))))
                .foregroundStyle(.secondary)
                .frame(width: 80, alignment: .trailing)
            Text(line.direction == .receive ? "RX" : "TX")
                .foregroundStyle(line.direction == .receive ? Color.accentColor : Color.purple)
                .fontWeight(.semibold)
            Text(showsHexInTerminal ? DecodedTransaction.hex(line.bytes) : DecodedTransaction.escapedText(line.bytes))
                .textSelection(.enabled)
                .fontWeight(isHit ? .bold : .regular)
                .foregroundStyle(isHit ? Color.orange : Color.primary)
            Spacer(minLength: 0)
        }
        .font(.system(.callout, design: .monospaced))
        .padding(.vertical, 1)
        .padding(.horizontal, 4)
        .background(isSelected ? Color.accentColor.opacity(0.18) : Color.clear, in: RoundedRectangle(cornerRadius: 3))
        .contentShape(Rectangle())
        .onTapGesture { model.focus(on: line) }
    }
}
