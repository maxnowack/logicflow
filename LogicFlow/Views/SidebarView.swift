import SwiftUI

/// Inspector: what the current capture is, the other captures of this session,
/// and how much the decoders found; the decoded data itself lives in the panel under the
/// waveform. Files and capture controls live in menus and the
/// capture strip, not here.
struct SidebarView: View {
    @ObservedObject var model: AppModel

    var body: some View {
        List {
            Section("Analyzer") {
                LabeledContent("Device", value: model.connectedDevice?.displayName ?? "Not connected")
                Text(model.statusPresentation.body)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }

            if let session = model.currentSession {
                Section("This Capture") {
                    LabeledContent("Name", value: session.title)
                    LabeledContent("Samples", value: AppModel.groupedNumber(session.totalSamples))
                    LabeledContent("Duration", value: AppModel.durationText(seconds: session.durationSeconds))
                    LabeledContent("Rate", value: "\(session.sampleRateHz / 1_000_000) MHz")
                    if let trigger = session.trigger, trigger.isEdgeTrigger {
                        LabeledContent("Trigger", value: "\(trigger.kind.title) on \(session.channelLabels[safe: trigger.channel] ?? "D\(trigger.channel)")")
                    }
                    saveStateRow
                }
            }

            if !model.captureHistory.isEmpty {
                Section {
                    ForEach(model.captureHistory) { entry in
                        historyRow(entry)
                    }
                } header: {
                    Text("Captures")
                } footer: {
                    Text("The last \(AppModel.historyLimit) captures stay here until you quit. ⌘[ and ⌘] switch between them.")
                }
            }

            if let session = model.currentSession, !session.annotations.isEmpty {
                Section("Decoded Data") {
                    LabeledContent("Transactions", value: model.decodedTransactions.count.formatted())
                    Button(model.isDataPanelVisible ? "Hide Decoded Data" : "Show Decoded Data") {
                        model.toggleDataPanel()
                    }
                    .buttonStyle(.link)
                }

                let warnings = model.timingWarnings
                if !warnings.isEmpty {
                    Section("Timing Warnings") {
                        ForEach(warnings.prefix(20)) { warning in
                            Button {
                                model.focus(on: warning)
                            } label: {
                                Label(warning.title, systemImage: "exclamationmark.triangle.fill")
                                    .symbolRenderingMode(.multicolor)
                                    .lineLimit(3)
                                    .multilineTextAlignment(.leading)
                            }
                            .buttonStyle(.plain)
                            .help("Show in the waveform")
                        }
                    }
                }
            }

            if let export = model.lastExportResult {
                Section("Last Export") {
                    LabeledContent(export.format.rawValue.uppercased(), value: export.destinationURL.lastPathComponent)
                    Button("Show in Finder") {
                        model.revealInFinder(export.destinationURL)
                    }
                    .buttonStyle(.link)
                }
            }

            if model.isDemoModeEnabled {
                Section {
                    Picker("Scenario", selection: Binding(
                        get: { model.selectedScenario },
                        set: { scenario in
                            Task {
                                await model.setScenario(scenario)
                            }
                        }
                    )) {
                        ForEach(MockDeviceScenario.allCases) { scenario in
                            Text(scenario.title).tag(scenario)
                        }
                    }
                } header: {
                    Text("Demo")
                } footer: {
                    Text("Simulates analyzer situations. Only in demo builds.")
                }
            }
        }
        .listStyle(.sidebar)
    }

    @ViewBuilder
    private var saveStateRow: some View {
        if model.currentSession?.source == .demo {
            Label("Demo capture", systemImage: "sparkles")
                .foregroundStyle(.secondary)
        } else if model.currentSessionIsUnsaved {
            HStack {
                Label("Not saved", systemImage: "circle.fill")
                    .foregroundStyle(.orange)
                Spacer()
                Button("Save…") {
                    model.saveSession()
                }
            }
        } else if let url = model.currentSessionSavedURL {
            Label(url.lastPathComponent, systemImage: "checkmark.circle")
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.middle)
        }
    }

    private func historyRow(_ entry: CaptureHistoryEntry) -> some View {
        let isCurrent = entry.id == model.currentSession?.id
        let isUnsaved = model.unsavedSessionIDs.contains(entry.id)
        return Button {
            model.showCapture(entry.id)
        } label: {
            HStack(spacing: 8) {
                Image(systemName: isCurrent ? "waveform.circle.fill" : "waveform.circle")
                    .foregroundStyle(isCurrent ? Color.accentColor : .secondary)
                VStack(alignment: .leading, spacing: 1) {
                    Text(entry.session.title)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Text("\(AppModel.durationText(seconds: entry.session.durationSeconds)) · \(entry.session.sampleRateHz / 1_000_000) MHz")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
                if isUnsaved {
                    Circle()
                        .fill(Color.orange)
                        .frame(width: 7, height: 7)
                        .help("Not saved")
                        .accessibilityLabel("Not saved")
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(model.isBusyCapturing)
        .accessibilityAddTraits(isCurrent ? .isSelected : [])
        .contextMenu {
            Button("Compare with Current Capture") {
                model.compare(withCaptureID: entry.id)
            }
            .disabled(isCurrent || !model.canCompare || entry.session.samples.isEmpty)
        }
    }
}

/// Picks a protocol, which channel carries each of its signals and its options, then decodes.
struct DecoderSetupView: View {
    @ObservedObject var model: AppModel
    @State private var search = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Decode")
                .font(.headline)

            if model.availableDecoders.isEmpty {
                ContentUnavailableView(
                    "Protocol decoding is unavailable",
                    systemImage: "exclamationmark.triangle",
                    description: Text("Quit and reopen LogicFlow. Help ▸ Copy Diagnostics collects details for a bug report.")
                )
                .frame(height: 200)
            } else {
                HStack(alignment: .top, spacing: 16) {
                    decoderList
                    if let descriptor, let draft = model.decoderDraft {
                        ScrollView {
                            settings(descriptor: descriptor, draft: draft)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .frame(width: 360, height: 420)
                    }
                }
            }

            HStack {
                if model.isDecoding {
                    ProgressView()
                        .controlSize(.small)
                    Text("Decoding…")
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button("Cancel") {
                    model.isDecoderSetupPresented = false
                }
                .keyboardShortcut(.cancelAction)
                Button("Decode") {
                    guard let draft = model.decoderDraft else { return }
                    Task { await model.runDecoder(draft) }
                }
                .keyboardShortcut(.defaultAction)
                .disabled(model.decoderDraft == nil || model.isDecoding)
            }
        }
        .padding(18)
    }

    private var decoderList: some View {
        VStack(alignment: .leading, spacing: 6) {
            TextField("Search protocols", text: $search)
                .textFieldStyle(.roundedBorder)
                .accessibilityLabel("Search protocols")
            List(filteredDecoders, selection: Binding(
                get: { model.decoderDraft?.decoderID },
                set: { if let id = $0 { model.selectDecoderInSetup(id) } }
            )) { decoder in
                VStack(alignment: .leading, spacing: 1) {
                    Text(decoder.displayName)
                    if let longName = decoder.longName, longName != decoder.displayName {
                        Text(longName)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
                .tag(decoder.id)
                .accessibilityElement(children: .combine)
            }
            .listStyle(.bordered)
            .accessibilityLabel("Protocols")
        }
        .frame(width: 230, height: 448)
    }

    private var filteredDecoders: [DecoderDescriptor] {
        let query = search.trimmingCharacters(in: .whitespaces)
        // Decoders that read another decoder's output are offered on top of one, not here.
        let readingChannels = model.availableDecoders.filter(\.readsChannels)
        guard !query.isEmpty else { return readingChannels }
        return readingChannels.filter { decoder in
            [decoder.id, decoder.displayName, decoder.longName ?? "", decoder.summary ?? ""]
                .contains { $0.localizedCaseInsensitiveContains(query) }
        }
    }

    @ViewBuilder
    private func settings(descriptor: DecoderDescriptor, draft: DecoderConfiguration) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 2) {
                Text(descriptor.longName ?? descriptor.displayName)
                    .font(.title3.weight(.semibold))
                if let summary = descriptor.summary, !summary.isEmpty {
                    Text(summary)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            section("Signals") {
                Grid(alignment: .leading, horizontalSpacing: 10, verticalSpacing: 6) {
                    ForEach(descriptor.allChannels) { channel in
                        GridRow {
                            Text(channel.name + (channel.isRequired ? "" : " (optional)"))
                                .help(channel.summary)
                            Picker(channel.name, selection: channelBinding(channel.id, draft: draft)) {
                                if !channel.isRequired {
                                    Text("Not used").tag(-1)
                                }
                                ForEach(0..<(model.currentSession?.channelCount ?? 8), id: \.self) { index in
                                    Text(model.channelName(index)).tag(index)
                                }
                            }
                            .labelsHidden()
                            .frame(width: 140)
                        }
                    }
                }
                Text("Channels still called D0, D1 … are renamed to their signal, so you can see the mapping in the waveform.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if let options = descriptor.options, !options.isEmpty {
                section("Options") {
                    Grid(alignment: .leading, horizontalSpacing: 10, verticalSpacing: 6) {
                        ForEach(options) { option in
                            GridRow {
                                Text(option.summary)
                                    .fixedSize(horizontal: false, vertical: true)
                                optionControl(option, binding: optionBinding(option, draft: draft))
                                    .frame(width: 140)
                            }
                        }
                    }
                }
            }

            let candidates = model.availableDecoders.filter { $0.canStack(on: descriptor) }
            if !candidates.isEmpty {
                section("On Top") {
                    Picker("Decoder on top", selection: stackBinding(draft: draft)) {
                        Text("None").tag("")
                        ForEach(candidates) { candidate in
                            Text(candidate.longName ?? candidate.displayName).tag(candidate.id)
                        }
                    }
                    .frame(maxWidth: 320)
                    .help("Decode what \(descriptor.displayName) carries, for example the contents of an EEPROM")
                    if let stacked = candidates.first(where: { $0.id == (model.decoderDraft ?? draft).stack?.first?.decoderID }),
                       let options = stacked.options, !options.isEmpty {
                        Grid(alignment: .leading, horizontalSpacing: 10, verticalSpacing: 6) {
                            ForEach(options) { option in
                                GridRow {
                                    Text(option.summary)
                                        .fixedSize(horizontal: false, vertical: true)
                                    optionControl(option, binding: stackedOptionBinding(option, draft: draft))
                                        .frame(width: 140)
                                }
                            }
                        }
                    }
                }
            }

            if let rows = descriptor.annotationRows, rows.count > 1 {
                section("Lanes") {
                    ForEach(rows) { row in
                        Toggle(row.summary, isOn: rowBinding(row.id, descriptor: descriptor, draft: draft))
                    }
                }
            }
        }
    }

    private func section<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.secondary)
            content()
        }
    }

    @ViewBuilder
    private func optionControl(_ option: DecoderOptionSpec, binding: Binding<DecoderOptionValue>) -> some View {
        if option.allowedValues.isEmpty {
            TextField(option.summary, text: Binding(
                get: { binding.wrappedValue.description },
                set: { text in
                    if let value = DecoderOptionValue.parse(text, like: option.defaultValue) {
                        binding.wrappedValue = value
                    }
                }
            ))
            .labelsHidden()
            .textFieldStyle(.roundedBorder)
        } else {
            Picker(option.summary, selection: binding) {
                ForEach(option.allowedValues, id: \.self) { value in
                    Text(value.description).tag(value)
                }
            }
            .labelsHidden()
        }
    }

    private var descriptor: DecoderDescriptor? {
        model.availableDecoders.first { $0.id == model.decoderDraft?.decoderID }
    }

    private func channelBinding(_ channelID: String, draft: DecoderConfiguration) -> Binding<Int> {
        Binding(
            get: { model.decoderDraft?.assignments[channelID] ?? -1 },
            set: { channel in
                var updated = model.decoderDraft ?? draft
                updated.assign(channelID, to: channel < 0 ? nil : channel)
                model.decoderDraft = updated
            }
        )
    }

    private func optionBinding(_ option: DecoderOptionSpec, draft: DecoderConfiguration) -> Binding<DecoderOptionValue> {
        Binding(
            get: { model.decoderDraft?.options?[option.id] ?? option.defaultValue },
            set: { value in
                var updated = model.decoderDraft ?? draft
                var options = updated.options ?? [:]
                options[option.id] = value == option.defaultValue ? nil : value
                updated.options = options
                model.decoderDraft = updated
            }
        )
    }

    /// The decoder stacked on the draft, "" for none; one level is offered.
    private func stackBinding(draft: DecoderConfiguration) -> Binding<String> {
        Binding(
            get: { model.decoderDraft?.stack?.first?.decoderID ?? "" },
            set: { decoderID in
                var updated = model.decoderDraft ?? draft
                updated.stack = decoderID.isEmpty ? nil : [StackedDecoder(decoderID: decoderID)]
                model.decoderDraft = updated
            }
        )
    }

    private func stackedOptionBinding(_ option: DecoderOptionSpec, draft: DecoderConfiguration) -> Binding<DecoderOptionValue> {
        Binding(
            get: { model.decoderDraft?.stack?.first?.options?[option.id] ?? option.defaultValue },
            set: { value in
                var updated = model.decoderDraft ?? draft
                guard var stacked = updated.stack?.first else { return }
                var options = stacked.options ?? [:]
                options[option.id] = value == option.defaultValue ? nil : value
                stacked.options = options
                updated.stack = [stacked]
                model.decoderDraft = updated
            }
        )
    }

    private func rowBinding(_ rowID: String, descriptor: DecoderDescriptor, draft: DecoderConfiguration) -> Binding<Bool> {
        let current = { (model.decoderDraft ?? draft).visibleRows ?? descriptor.defaultVisibleRows ?? [] }
        return Binding(
            get: { current().contains(rowID) },
            set: { isOn in
                var rows = current().filter { $0 != rowID }
                if isOn { rows.append(rowID) }
                var updated = model.decoderDraft ?? draft
                updated.visibleRows = rows
                model.decoderDraft = updated
            }
        )
    }
}
