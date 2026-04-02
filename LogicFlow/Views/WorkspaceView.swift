import AppKit
import SwiftUI

struct WorkspaceView: View {
    @ObservedObject var model: AppModel

    var body: some View {
        VStack(spacing: 0) {
            captureStrip

            if let session = model.currentSession, !session.samples.isEmpty {
                waveformWorkspace(session: session)
            } else {
                EmptyWorkspaceView(model: model)
            }
        }
        .background(Color(nsColor: .windowBackgroundColor))
    }

    private var captureStrip: some View {
        HStack(spacing: 16) {
            VStack(alignment: .leading, spacing: 2) {
                Text(model.statusPresentation.title)
                    .font(.headline)
                Text(minimalStatusBody)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Spacer()

            Picker("Rate", selection: $model.captureConfiguration.sampleRateMHz) {
                ForEach(DeviceProfile.weActLogicAnalyzerV1.supportedSampleRatesMHz, id: \.self) { rate in
                    Text("\(rate) MHz").tag(rate)
                }
            }
            .frame(width: 110)

            Picker("Length", selection: $model.captureConfiguration.captureLimit.mode) {
                Text("ms").tag(CaptureLimitMode.durationMilliseconds)
                Text("Samples").tag(CaptureLimitMode.sampleCount)
            }
            .frame(width: 110)

            TextField("Value", value: $model.captureConfiguration.captureLimit.value, format: .number)
                .textFieldStyle(.roundedBorder)
                .frame(width: 80)

            if !model.availableDecoders.isEmpty, model.currentSession != nil {
                Picker("Protocol", selection: Binding(
                    get: { model.selectedDecoderID ?? model.availableDecoders.first?.id ?? "" },
                    set: { model.selectedDecoderID = $0 }
                )) {
                    ForEach(model.availableDecoders) { decoder in
                        Text(decoder.displayName).tag(decoder.id)
                    }
                }
                .frame(width: 110)

                Button("Decode") {
                    Task {
                        await model.runSelectedDecoder()
                    }
                }

                Button(model.showsSecondaryPanel ? "Hide Analysis" : "Channels") {
                    model.toggleSecondaryPanel()
                }
            }

            if model.appState == .capturing || model.appState == .uploadingFirmware || model.appState == .processingCapture {
                ProgressView(value: model.captureProgress)
                    .frame(width: 120)
            }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 12)
        .background(.thinMaterial)
        .overlay(alignment: .bottom) {
            Divider()
        }
    }

    private func waveformWorkspace(session: CaptureSession) -> some View {
        HStack(spacing: 0) {
            ChannelListView(model: model, session: session)
                .frame(width: 88)

            Divider()

            WaveformSurface(model: model, session: session)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(Color(nsColor: .windowBackgroundColor))
    }

    private var minimalStatusBody: String {
        switch model.appState {
        case .idleNoDevice:
            return model.isDemoModeEnabled ? "Connect analyzer or open demo" : "Connect analyzer"
        case .ready:
            return "Ready"
        case .capturing:
            return "Capturing"
        case .captureComplete:
            return "Inspect waveform"
        case .uploadingFirmware, .waitingForReenumeration:
            return "Preparing analyzer"
        case .errorRecoverable, .errorFatal:
            return model.lastError?.title ?? "Needs attention"
        default:
            return "Working"
        }
    }
}

private struct EmptyWorkspaceView: View {
    @ObservedObject var model: AppModel

    var body: some View {
        VStack(spacing: 18) {
            Image(systemName: "waveform.path.ecg.rectangle")
                .font(.system(size: 46))
                .foregroundStyle(.secondary)

            Text("Connect your analyzer to begin")
                .font(.title3.weight(.semibold))

            Text(model.isDemoModeEnabled ? "Open the demo capture or connect a supported analyzer." : "Connect a supported analyzer or open a previously saved session.")
                .font(.body)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 420)

            HStack {
                if model.isDemoModeEnabled {
                    Button("Open Demo Capture") {
                        Task {
                            await model.loadDemoCapture()
                        }
                    }
                }

                Button("Open Session") {
                    model.openSession()
                }

                Button("Reconnect") {
                    Task {
                        await model.refreshDevices()
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(40)
    }
}

private struct ChannelListView: View {
    @ObservedObject var model: AppModel
    let session: CaptureSession
    @State private var editingChannelIndex: Int?
    @State private var draftChannelName = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Color.clear
                .frame(height: WaveformSurface.rulerHeight)

            VStack(alignment: .leading, spacing: 0) {
                ForEach(Array(session.channelLabels.enumerated()), id: \.offset) { index, label in
                    HStack {
                        Circle()
                            .fill(index == model.selectedChannelIndex ? Color.accentColor : Color.secondary.opacity(0.4))
                            .frame(width: 6, height: 6)

                        if editingChannelIndex == index {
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
                                .font(.system(.callout, design: .monospaced))
                                .onTapGesture(count: 2) {
                                    beginRename(index: index, currentName: label)
                                }
                        }

                        Spacer()
                    }
                    .contentShape(Rectangle())
                    .frame(height: WaveformSurface.laneHeight)
                    .padding(.horizontal, 8)
                    .background(index == model.selectedChannelIndex ? Color.accentColor.opacity(0.10) : Color.clear)
                    .clipShape(RoundedRectangle(cornerRadius: 8))
                    .onTapGesture {
                        if editingChannelIndex == index {
                            return
                        }
                        model.setSelectedChannel(index)
                    }
                }
                Spacer(minLength: 0)
            }
            .offset(y: -model.verticalScrollOffset)
            .clipped()
        }
        .padding(.horizontal, 10)
        .background(Color(nsColor: .controlBackgroundColor))
    }

    private func beginRename(index: Int, currentName: String) {
        editingChannelIndex = index
        draftChannelName = currentName
        model.setSelectedChannel(index)
    }

    private func commitRename(for index: Int) {
        model.renameChannel(index, to: draftChannelName)
        editingChannelIndex = nil
        draftChannelName = ""
    }

    private func cancelRename() {
        editingChannelIndex = nil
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
        editingChannelIndex = nextIndex
        draftChannelName = labels[nextIndex]
        model.setSelectedChannel(nextIndex)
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
