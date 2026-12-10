import SwiftUI

/// Inspector: what the current capture is, the other captures of this session,
/// and what the decoders found. Files and capture controls live in menus and the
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
                Section("Decoded Events") {
                    ForEach(session.annotations) { annotation in
                        Button {
                            model.focus(on: annotation)
                        } label: {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("\(annotation.laneTitle)  \(annotation.title)")
                                    .font(.system(.callout, design: .monospaced).weight(.semibold))
                                Text("\(annotation.detail) · \(AppModel.durationText(seconds: Double(annotation.startSample) / Double(max(session.sampleRateHz, 1))))")
                                    .font(.footnote)
                                    .foregroundStyle(.secondary)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .help("Show this event in the waveform")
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
    }
}

/// Picks a protocol and which channel carries each of its signals, then decodes.
struct DecoderSetupView: View {
    @ObservedObject var model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Decode")
                .font(.headline)

            Picker("Protocol", selection: Binding(
                get: { model.selectedDecoderID ?? model.availableDecoders.first?.id ?? "" },
                set: { model.selectDecoderInSetup($0) }
            )) {
                ForEach(model.availableDecoders) { decoder in
                    Text(decoder.displayName).tag(decoder.id)
                }
            }
            .frame(width: 240)

            if let descriptor, let draft = model.decoderDraft {
                Grid(alignment: .leading, horizontalSpacing: 10, verticalSpacing: 8) {
                    ForEach(descriptor.requiredChannels + descriptor.optionalChannels) { role in
                        GridRow {
                            Text(role.title + (descriptor.optionalChannels.contains(role) ? " (optional)" : ""))
                                .font(.system(.body, design: .monospaced))
                            Picker(role.title, selection: binding(for: role, draft: draft)) {
                                if descriptor.optionalChannels.contains(role) {
                                    Text("Not used").tag(-1)
                                }
                                ForEach(0..<(model.currentSession?.channelCount ?? 8), id: \.self) { channel in
                                    Text(model.channelName(channel)).tag(channel)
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

            HStack {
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
                .disabled(model.decoderDraft == nil)
            }
        }
        .padding(18)
        .frame(width: 340)
    }

    private var descriptor: DecoderDescriptor? {
        model.availableDecoders.first { $0.id == model.decoderDraft?.decoderID }
    }

    private func binding(for role: DecoderChannelRole, draft: DecoderConfiguration) -> Binding<Int> {
        Binding(
            get: { model.decoderDraft?.channelMap[role] ?? -1 },
            set: { channel in
                var updated = model.decoderDraft ?? draft
                if channel < 0 {
                    updated.channelMap[role] = nil
                } else {
                    updated.channelMap[role] = channel
                }
                model.decoderDraft = updated
            }
        )
    }
}
