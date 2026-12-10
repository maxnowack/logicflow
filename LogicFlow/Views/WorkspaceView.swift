import AppKit
import SwiftUI

struct WorkspaceView: View {
    @ObservedObject var model: AppModel

    var body: some View {
        VStack(spacing: 0) {
            CaptureStrip(model: model)

            let suggestions = model.visibleProtocolSuggestions
            if !suggestions.isEmpty {
                ProtocolSuggestionBar(model: model, suggestions: suggestions)
            }

            if let comparison = model.comparison {
                ComparisonBar(model: model, comparison: comparison)
            }

            if let session = model.currentSession, !session.samples.isEmpty {
                waveformWorkspace(session: session)
            } else {
                EmptyWorkspaceView(model: model)
            }
        }
        .background(Color(nsColor: .windowBackgroundColor))
    }

    private func waveformWorkspace(session: CaptureSession) -> some View {
        VSplitView {
            HStack(spacing: 0) {
                ChannelListView(model: model, session: session)
                    .frame(width: 104)

                Divider()

                WaveformSurface(model: model, session: session)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .frame(minHeight: 160)

            if model.isDataPanelVisible {
                DecodedDataPanel(model: model, session: session)
                    .frame(minHeight: 120, idealHeight: 220, maxHeight: .infinity)
            }
        }
        .background(Color(nsColor: .windowBackgroundColor))
    }
}

// MARK: - Protocol suggestions

/// After a capture: the protocols the signals look like, one click each to decode.
private struct ProtocolSuggestionBar: View {
    @ObservedObject var model: AppModel
    let suggestions: [ProtocolSuggestion]

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "wand.and.stars")
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            Text("Looks like")
                .foregroundStyle(.secondary)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(suggestions) { suggestion in
                        Button {
                            Task { await model.applySuggestion(suggestion) }
                        } label: {
                            Label(suggestion.title, systemImage: "play.fill")
                                .labelStyle(.titleAndIcon)
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .disabled(model.isDecoding)
                        .help("Decode \(suggestion.title)")
                        .accessibilityLabel("Decode \(suggestion.title)")
                    }
                }
            }
            Button {
                model.dismissProtocolSuggestions()
            } label: {
                Image(systemName: "xmark")
            }
            .buttonStyle(.borderless)
            .help("Hide suggestions for this capture")
            .accessibilityLabel("Hide protocol suggestions")
        }
        .font(.callout)
        .padding(.horizontal, 14)
        .padding(.vertical, 6)
        .background(.bar)
        .overlay(alignment: .bottom) { Divider() }
    }
}

// MARK: - Comparison

/// What the current capture is compared with, how many spans differ, and how to step through them.
private struct ComparisonBar: View {
    @ObservedObject var model: AppModel
    let comparison: CaptureComparison

    var body: some View {
        HStack(spacing: 10) {
            RoundedRectangle(cornerRadius: 1)
                .fill(Color.orange.opacity(0.75))
                .frame(width: 14, height: 3)
                .accessibilityHidden(true)
            Text("Comparing with \(comparison.referenceTitle)")
                .lineLimit(1)
                .truncationMode(.middle)
            Text(differenceSummary)
                .foregroundStyle(.secondary)
                .monospacedDigit()
            Spacer(minLength: 8)
            if model.comparisonAlignments.count > 1 {
                Picker("Align at", selection: alignment) {
                    ForEach(model.comparisonAlignments) { alignment in
                        Text(alignment.title).tag(alignment)
                    }
                }
                .fixedSize()
                .controlSize(.small)
                .help("The point at which both captures are lined up")
            }
            ControlGroup {
                Button {
                    model.showPreviousDifference()
                } label: {
                    Image(systemName: "chevron.left")
                }
                .help("Previous difference (⇧⌘')")
                .accessibilityLabel("Previous difference")
                Button {
                    model.showNextDifference()
                } label: {
                    Image(systemName: "chevron.right")
                }
                .help("Next difference (⌘')")
                .accessibilityLabel("Next difference")
            }
            .fixedSize()
            .controlSize(.small)
            .disabled(!model.canStepDifferences)
            Button {
                model.endComparison()
            } label: {
                Image(systemName: "xmark")
            }
            .buttonStyle(.borderless)
            .help("Stop comparing")
            .accessibilityLabel("Stop comparing")
        }
        .font(.callout)
        .padding(.horizontal, 14)
        .padding(.vertical, 5)
        .background(.bar)
        .overlay(alignment: .bottom) { Divider() }
    }

    private var differenceSummary: String {
        let count = comparison.differences.count
        switch count {
        case 0: return "no differences"
        case 1: return "1 difference"
        default: return "\(comparison.truncated ? "over " : "")\(AppModel.groupedNumber(count)) differences"
        }
    }

    private var alignment: Binding<CaptureComparison.Alignment> {
        Binding(get: { comparison.alignment }, set: { model.setComparisonAlignment($0) })
    }
}

// MARK: - Capture end

/// When a capture ends: after the duration or when stopped, and early when its live decode
/// matches. Its label never changes width; the state is in its symbol and help text.
private struct CaptureEndButton: View {
    @ObservedObject var model: AppModel
    @State private var isPresented = false

    var body: some View {
        Button {
            isPresented.toggle()
        } label: {
            Label("Ends…", systemImage: model.captureStopCondition?.isComplete == true || model.recordsUntilStopped ? "stop.circle.fill" : "stop.circle")
        }
        .help("Ends \(model.captureEndSummary.lowercased())")
        .accessibilityLabel("When the capture ends")
        .accessibilityValue(model.captureEndSummary)
        .disabled(model.isBusyCapturing)
        .popover(isPresented: $isPresented, arrowEdge: .bottom) {
            CaptureEndSettings(model: model)
                .padding(16)
                .frame(width: 340)
        }
    }
}

private struct CaptureEndSettings: View {
    @ObservedObject var model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Picker("Record", selection: $model.recordsUntilStopped) {
                Text("For the duration").tag(false)
                Text("Until stopped").tag(true)
            }
            .pickerStyle(.radioGroup)
            Text("Until stopped keeps at most \(AppModel.groupedNumber(CaptureConfiguration.maximumSampleCount)) samples, \(budgetDuration) at \(model.captureConfiguration.sampleRateMHz) MHz.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            Divider()

            Toggle("Stop early on decoded data", isOn: enabledBinding)
                .disabled(model.stopConditionDecoders.isEmpty)
            if model.stopConditionDecoders.isEmpty {
                Text("Decode a capture first; its protocol is then decoded while capturing.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else if let condition = model.captureStopCondition {
                Grid(alignment: .leading, horizontalSpacing: 8, verticalSpacing: 8) {
                    GridRow {
                        Text("Protocol")
                        Picker("Protocol", selection: decoderBinding) {
                            ForEach(model.stopConditionDecoders, id: \.decoderID) { config in
                                Text(model.decoderName(config.decoderID)).tag(config.decoderID)
                            }
                        }
                        .labelsHidden()
                    }
                    GridRow {
                        Text("When")
                        Picker("When", selection: kindBinding) {
                            ForEach(CaptureStopCondition.Kind.allCases) { kind in
                                Text(kind.title).tag(kind)
                            }
                        }
                        .labelsHidden()
                    }
                    if condition.kind != .decoderWarning {
                        GridRow {
                            Text(condition.kind == .writeToAddress ? "Address" : "Data")
                            TextField(condition.kind == .writeToAddress ? "50 or 0x50" : "Hello, 9F 00 or addr:0x48", text: valueBinding)
                                .textFieldStyle(.roundedBorder)
                                .accessibilityLabel(condition.kind == .writeToAddress ? "Stop address" : "Stop data")
                        }
                    }
                }
                Text("The protocol is decoded while capturing; the capture stops at the first match and shows it centered.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var budgetDuration: String {
        TimingCheck.formatDuration(Double(CaptureConfiguration.maximumSampleCount) / Double(max(model.captureConfiguration.sampleRateMHz, 1) * 1_000_000))
    }

    private var enabledBinding: Binding<Bool> {
        Binding(
            get: { model.captureStopCondition != nil },
            set: { isOn in
                guard isOn, let decoder = model.stopConditionDecoders.first else {
                    model.captureStopCondition = nil
                    return
                }
                model.captureStopCondition = CaptureStopCondition(decoder: decoder, kind: .matches, value: "")
            }
        )
    }

    private var decoderBinding: Binding<String> {
        Binding(
            get: { model.captureStopCondition?.decoder.decoderID ?? "" },
            set: { decoderID in
                guard let decoder = model.stopConditionDecoders.first(where: { $0.decoderID == decoderID }) else { return }
                model.captureStopCondition?.decoder = decoder
            }
        )
    }

    private var kindBinding: Binding<CaptureStopCondition.Kind> {
        Binding(
            get: { model.captureStopCondition?.kind ?? .matches },
            set: { model.captureStopCondition?.kind = $0 }
        )
    }

    private var valueBinding: Binding<String> {
        Binding(
            get: { model.captureStopCondition?.value ?? "" },
            set: { model.captureStopCondition?.value = $0 }
        )
    }
}

// MARK: - Capture strip

/// Status on the left, capture settings on the right. Every control keeps its size so
/// nothing jumps or collapses when the status text or the window width changes.
private struct CaptureStrip: View {
    @ObservedObject var model: AppModel
    @FocusState private var durationFieldFocused: Bool
    @State private var durationText = ""

    var body: some View {
        HStack(spacing: 14) {
            status
                .frame(minWidth: 150, maxWidth: 320, alignment: .leading)
                .layoutPriority(-1)

            Spacer(minLength: 8)

            settings
                .fixedSize()
                .disabled(model.isBusyCapturing)
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 10)
        .frame(height: 58)
        .background(.thinMaterial)
        .overlay(alignment: .bottom) {
            Divider()
        }
        .onAppear { syncDurationText() }
        .onChange(of: model.captureConfiguration.captureLimit.value) { _, _ in
            if !durationFieldFocused { syncDurationText() }
        }
        .onChange(of: model.captureSettingsFocusRequest) { _, _ in
            durationFieldFocused = true
        }
        .onChange(of: durationFieldFocused) { _, focused in
            if !focused { commitDuration() }
        }
    }

    // MARK: Status

    @ViewBuilder
    private var status: some View {
        if let message = model.statusMessage {
            HStack(spacing: 8) {
                Image(systemName: "checkmark.circle.fill")
                    .foregroundStyle(.green)
                Text(message.text)
                    .lineLimit(1)
                    .truncationMode(.middle)
                if let url = message.revealURL {
                    Button("Show in Finder") {
                        model.revealInFinder(url)
                    }
                    .buttonStyle(.link)
                    .fixedSize()
                }
            }
            .font(.callout)
            .transition(.opacity)
        } else {
            HStack(spacing: 10) {
                statusIcon
                VStack(alignment: .leading, spacing: 2) {
                    Text(model.statusTitle)
                        .font(.headline)
                        .lineLimit(1)
                        .truncationMode(.tail)
                    Text(model.statusDetail)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
            }
            .accessibilityElement(children: .combine)
        }
    }

    @ViewBuilder
    private var statusIcon: some View {
        if model.appState == .capturing, !model.isWaitingForTrigger {
            ProgressView(value: model.captureProgress)
                .progressViewStyle(.circular)
                .controlSize(.small)
        } else if model.isPreparingAnalyzer || model.isBusyCapturing {
            ProgressView()
                .controlSize(.small)
        } else {
            Image(systemName: statusSymbol)
                .foregroundStyle(statusColor)
                .font(.title3)
        }
    }

    private var statusSymbol: String {
        switch model.appState {
        case .ready, .captureComplete: return "checkmark.circle.fill"
        case .idleNoDevice: return "cable.connector.slash"
        case .errorRecoverable, .errorFatal: return "exclamationmark.triangle.fill"
        default: return "circle.dotted"
        }
    }

    private var statusColor: Color {
        switch model.appState {
        case .ready, .captureComplete: return .green
        case .errorRecoverable, .errorFatal: return .orange
        default: return .secondary
        }
    }

    // MARK: Settings

    private var settings: some View {
        HStack(spacing: 14) {
            Picker("Rate", selection: $model.captureConfiguration.sampleRateMHz) {
                ForEach(model.connectedDevice?.supportedSampleRatesMHz ?? DeviceProfile.weActLogicAnalyzerV1.supportedSampleRatesMHz, id: \.self) { rate in
                    Text("\(rate) MHz").tag(rate)
                }
            }
            .frame(width: 120)
            .help("Samples per second. Pick at least 4× the fastest signal you want to see.")

            durationControl

            triggerControl

            CaptureEndButton(model: model)

            // Always present so the strip never shifts; enabled once there is something to decode.
            Button {
                model.beginDecoderSetup()
            } label: {
                Label("Decode…", systemImage: "text.magnifyingglass")
            }
            .disabled(model.currentSession?.samples.isEmpty != false)
            .help("Decode I2C, SPI or UART on chosen channels (⇧⌘D)")
        }
    }

    private var durationControl: some View {
        VStack(alignment: .leading, spacing: 1) {
            HStack(spacing: 4) {
                Text("Duration")
                TextField("Duration", text: $durationText)
                    .textFieldStyle(.roundedBorder)
                    .multilineTextAlignment(.trailing)
                    .frame(width: 70)
                    .focused($durationFieldFocused)
                    .onSubmit { commitDuration() }
                    .accessibilityLabel("Capture duration in milliseconds")
                Text("ms")
                    .foregroundStyle(.secondary)
            }
            Text(durationHint)
                .font(.caption2)
                .foregroundStyle(durationIsOverLimit ? Color.orange : Color.secondary)
                .lineLimit(1)
        }
        .help("How long to record after the capture starts or the trigger fires.")
    }

    private var triggerControl: some View {
        HStack(spacing: 6) {
            Picker("Start", selection: $model.captureConfiguration.trigger.kind) {
                ForEach(TriggerKind.allCases, id: \.self) { kind in
                    Text(kind.title).tag(kind)
                }
            }
            .frame(width: 170)
            .help("Wait for an edge before recording, so a rare event is not missed.")

            if model.captureConfiguration.trigger.isEdgeTrigger {
                Picker("on", selection: $model.captureConfiguration.trigger.channel) {
                    ForEach(0..<model.captureConfiguration.channelCount, id: \.self) { channel in
                        Text(model.channelName(channel)).tag(channel)
                    }
                }
                .frame(width: 100)
                .accessibilityLabel("Trigger channel")
            }
        }
    }

    private var proposedDuration: Int? {
        Int(durationText.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: "").replacingOccurrences(of: ".", with: ""))
    }

    private var durationIsOverLimit: Bool {
        guard let value = proposedDuration else { return false }
        return value > model.captureConfiguration.maximumDurationMilliseconds
    }

    private var durationHint: String {
        var config = model.captureConfiguration
        config.captureLimit = CaptureLimit(mode: .durationMilliseconds, value: proposedDuration ?? config.captureLimit.value)
        if durationIsOverLimit {
            return "Max \(AppModel.groupedNumber(config.maximumDurationMilliseconds)) ms at \(config.sampleRateMHz) MHz"
        }
        let clamped = config.clampedForCapture
        return "\(AppModel.groupedNumber(clamped.expectedSampleCount)) samples · \(AppModel.byteText(clamped.expectedByteCount))"
    }

    private func syncDurationText() {
        durationText = String(model.captureConfiguration.captureLimit.value)
    }

    private func commitDuration() {
        var config = model.captureConfiguration
        config.captureLimit = CaptureLimit(mode: .durationMilliseconds, value: proposedDuration ?? config.captureLimit.value)
        model.captureConfiguration = config.clampedForCapture
        syncDurationText()
    }
}

// MARK: - Empty state

/// What the workspace shows before there is a waveform. It always matches the analyzer state.
private struct EmptyWorkspaceView: View {
    @ObservedObject var model: AppModel

    var body: some View {
        VStack(spacing: 16) {
            content
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(40)
    }

    @ViewBuilder
    private var content: some View {
        switch model.appState {
        case .launching, .detectingDevice, .deviceFoundCheckingMode, .uploadingFirmware, .waitingForReenumeration:
            ProgressView()
                .controlSize(.large)
            heading(model.statusPresentation.title, detail: model.statusPresentation.body)

        case .ready, .captureComplete:
            Image(systemName: "waveform.path")
                .font(.system(size: 46))
                .foregroundStyle(.green)
            heading("Analyzer ready", detail: model.configurationSummary)
            Button {
                Task { await model.startCapture() }
            } label: {
                Label("Capture", systemImage: "record.circle")
                    .frame(minWidth: 140)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .keyboardShortcut(.defaultAction)
            Text("⌘K starts a capture from anywhere.")
                .font(.caption)
                .foregroundStyle(.secondary)
            secondaryActions

        case .armingCapture, .capturing, .stoppingCapture, .processingCapture:
            ProgressView()
                .controlSize(.large)
            heading(model.statusTitle, detail: model.statusDetail)
            if model.canStopCapture {
                Button("Stop Capture") {
                    Task { await model.stopCapture() }
                }
                .keyboardShortcut(".", modifiers: [.command])
            }

        case .idleNoDevice:
            Image(systemName: "cable.connector")
                .font(.system(size: 46))
                .foregroundStyle(.secondary)
            heading("Connect your analyzer", detail: model.statusPresentation.body)
            HStack {
                if model.isDemoModeEnabled {
                    Button("Open Demo Capture") {
                        Task { await model.loadDemoCapture() }
                    }
                }
                Button("Look Again") {
                    Task { await model.refreshDevices() }
                }
            }
            secondaryActions

        case .errorRecoverable, .errorFatal:
            Image(systemName: "exclamationmark.triangle")
                .font(.system(size: 46))
                .foregroundStyle(.orange)
            heading(model.activeProblem?.title ?? model.statusPresentation.title,
                    detail: model.activeProblem?.body ?? model.statusPresentation.body)
            HStack {
                Button("Reconnect") {
                    Task { await model.refreshDevices() }
                }
                .buttonStyle(.borderedProminent)
                Button("Copy Diagnostics") {
                    model.copyDiagnostics()
                }
            }
        }
    }

    private func heading(_ title: String, detail: String) -> some View {
        VStack(spacing: 6) {
            Text(title)
                .font(.title3.weight(.semibold))
            Text(detail)
                .font(.body)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 440)
        }
    }

    @ViewBuilder
    private var secondaryActions: some View {
        VStack(spacing: 6) {
            Button("Open Session…") {
                model.openSession()
            }
            .buttonStyle(.link)
            ForEach(model.recentSessions.prefix(3), id: \.path) { url in
                Button(url.deletingPathExtension().lastPathComponent) {
                    model.reopenRecentSession(url)
                }
                .buttonStyle(.link)
                .font(.callout)
            }
        }
        .padding(.top, 8)
    }
}

// MARK: - Channel list

private struct ChannelListView: View {
    @ObservedObject var model: AppModel
    let session: CaptureSession
    @State private var draftChannelName = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Color.clear
                .frame(height: WaveformSurface.rulerHeight)

            VStack(alignment: .leading, spacing: 0) {
                ForEach(Array(session.channelLabels.enumerated()), id: \.offset) { index, label in
                    channelRow(index: index, label: label)
                }
                ForEach(session.decoderLaneTitles, id: \.self) { title in
                    HStack(spacing: 6) {
                        Image(systemName: "text.magnifyingglass")
                            .font(.caption)
                            .foregroundStyle(.purple)
                        Text(title)
                            .font(.system(.callout, design: .monospaced).weight(.semibold))
                        Spacer()
                    }
                    .frame(height: WaveformSurface.laneHeight)
                    .padding(.horizontal, 8)
                    .accessibilityLabel("\(title) decoder lane")
                }
                Spacer(minLength: 0)
            }
            .offset(y: -model.verticalScrollOffset)
            .clipped()
        }
        .padding(.horizontal, 8)
        .background(Color(nsColor: .controlBackgroundColor))
        .onChange(of: model.renamingChannelIndex) { _, index in
            if let index, session.channelLabels.indices.contains(index) {
                draftChannelName = session.channelLabels[index]
            }
        }
    }

    private func channelRow(index: Int, label: String) -> some View {
        let isSelected = index == model.selectedChannelIndex
        return HStack(spacing: 6) {
            Circle()
                .fill(isSelected ? Color.accentColor : Color.secondary.opacity(0.4))
                .frame(width: 6, height: 6)

            if model.renamingChannelIndex == index {
                ChannelRenameField(
                    text: $draftChannelName,
                    onCommit: { commitRename(for: index) },
                    onCancel: { cancelRename() },
                    onTab: { moveRenameFocus(from: index, direction: 1) },
                    onBacktab: { moveRenameFocus(from: index, direction: -1) }
                )
                .frame(height: 28)
            } else {
                Text(label)
                    .font(.system(.callout, design: .monospaced).weight(isSelected ? .bold : .regular))
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .onTapGesture(count: 2) {
                        model.beginRenamingChannel(index)
                    }
            }

            Spacer(minLength: 0)
        }
        .contentShape(Rectangle())
        .frame(height: WaveformSurface.laneHeight)
        .padding(.horizontal, 8)
        .background(isSelected ? Color.accentColor.opacity(0.14) : Color.clear)
        .overlay(alignment: .leading) {
            if isSelected {
                Rectangle()
                    .fill(Color.accentColor)
                    .frame(width: 3)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .onTapGesture {
            if model.renamingChannelIndex == index {
                return
            }
            model.setSelectedChannel(index)
        }
        .help("Double-click to rename. Decoders find channels by name, e.g. SCL or TX.")
        .contextMenu {
            Button("Rename…") {
                model.beginRenamingChannel(index)
            }
            Button("Use as Trigger") {
                model.captureConfiguration.trigger.channel = index
                if !model.captureConfiguration.trigger.isEdgeTrigger {
                    model.captureConfiguration.trigger.kind = .rising
                }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Channel \(label)")
        .accessibilityValue(isSelected ? "selected" : "")
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction(named: "Rename") {
            model.beginRenamingChannel(index)
        }
    }

    private func commitRename(for index: Int) {
        model.renameChannel(index, to: draftChannelName)
        model.renamingChannelIndex = nil
        draftChannelName = ""
    }

    private func cancelRename() {
        model.renamingChannelIndex = nil
        draftChannelName = ""
    }

    private func moveRenameFocus(from index: Int, direction: Int) {
        var labels = model.currentSession?.channelLabels ?? session.channelLabels
        guard !labels.isEmpty else {
            cancelRename()
            return
        }

        model.renameChannel(index, to: draftChannelName)
        let nextIndex = min(max(index + direction, 0), labels.count - 1)
        labels = model.currentSession?.channelLabels ?? labels
        draftChannelName = labels[nextIndex]
        model.beginRenamingChannel(nextIndex)
    }
}

private struct ChannelRenameField: NSViewRepresentable {
    @Binding var text: String
    let onCommit: () -> Void
    let onCancel: () -> Void
    let onTab: () -> Void
    let onBacktab: () -> Void

    func makeNSView(context: Context) -> RenamingTextField {
        let field = RenamingTextField()
        field.delegate = context.coordinator
        field.isBordered = true
        field.focusRingType = .none
        field.font = .monospacedSystemFont(ofSize: NSFont.systemFontSize, weight: .regular)
        field.backgroundColor = .textBackgroundColor
        field.onCommit = onCommit
        field.onCancel = onCancel
        field.onTab = onTab
        field.onBacktab = onBacktab
        field.setAccessibilityLabel("Channel name")
        return field
    }

    func updateNSView(_ nsView: RenamingTextField, context: Context) {
        if nsView.stringValue != text {
            nsView.stringValue = text
        }

        context.coordinator.onCommit = onCommit
        context.coordinator.onCancel = onCancel
        context.coordinator.onTab = onTab
        context.coordinator.onBacktab = onBacktab

        nsView.onCommit = onCommit
        nsView.onCancel = onCancel
        nsView.onTab = onTab
        nsView.onBacktab = onBacktab

        if nsView.window?.firstResponder !== nsView.currentEditor() && nsView.window?.firstResponder !== nsView {
            nsView.becomeFirstResponderAndSelectAll()
        }
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(text: $text, onCommit: onCommit, onCancel: onCancel, onTab: onTab, onBacktab: onBacktab)
    }

    final class Coordinator: NSObject, NSTextFieldDelegate {
        @Binding var text: String
        var onCommit: () -> Void
        var onCancel: () -> Void
        var onTab: () -> Void
        var onBacktab: () -> Void

        init(text: Binding<String>, onCommit: @escaping () -> Void, onCancel: @escaping () -> Void, onTab: @escaping () -> Void, onBacktab: @escaping () -> Void) {
            _text = text
            self.onCommit = onCommit
            self.onCancel = onCancel
            self.onTab = onTab
            self.onBacktab = onBacktab
        }

        func controlTextDidChange(_ obj: Notification) {
            guard let field = obj.object as? NSTextField else { return }
            text = field.stringValue
        }

        func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
            switch commandSelector {
            case #selector(NSResponder.insertTab(_:)):
                onTab()
                return true
            case #selector(NSResponder.insertBacktab(_:)):
                onBacktab()
                return true
            case #selector(NSResponder.insertNewline(_:)):
                onCommit()
                return true
            case #selector(NSResponder.cancelOperation(_:)):
                onCancel()
                return true
            default:
                return false
            }
        }
    }
}

private final class RenamingTextField: NSTextField {
    var onCommit: (() -> Void)?
    var onCancel: (() -> Void)?
    var onTab: (() -> Void)?
    var onBacktab: (() -> Void)?
    private var didAutoFocus = false

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        switch event.keyCode {
        case 36, 76:
            onCommit?()
            return true
        case 53:
            onCancel?()
            return true
        default:
            return super.performKeyEquivalent(with: event)
        }
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        becomeFirstResponderAndSelectAll()
    }

    func becomeFirstResponderAndSelectAll() {
        guard let window, !didAutoFocus else { return }
        didAutoFocus = true
        window.makeFirstResponder(self)
        currentEditor()?.selectAll(nil)
    }
}
