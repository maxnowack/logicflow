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

            if model.appState == .capturing || model.appState == .uploadingFirmware || model.appState == .processingCapture {
                ProgressView(value: model.captureProgress)
                    .frame(width: 120)
            }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 12)
        .background(.regularMaterial)
    }

    private func waveformWorkspace(session: CaptureSession) -> some View {
        HStack(spacing: 0) {
            ChannelListView(model: model, session: session)
                .frame(width: 88)

            Divider()

            WaveformSurface(model: model, session: session)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private var minimalStatusBody: String {
        switch model.appState {
        case .idleNoDevice:
            return "Connect analyzer or open demo"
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

            Text("Open the demo capture or connect a supported analyzer.")
                .font(.body)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 420)

            HStack {
                Button("Open Demo Capture") {
                    Task {
                        await model.loadDemoCapture()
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

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Color.clear
                .frame(height: WaveformSurface.rulerHeight)

            VStack(alignment: .leading, spacing: 0) {
                ForEach(Array(session.channelLabels.enumerated()), id: \.offset) { index, label in
                    Button {
                        model.setSelectedChannel(index)
                    } label: {
                        HStack {
                            Circle()
                                .fill(index == model.selectedChannelIndex ? Color.accentColor : Color.secondary.opacity(0.4))
                                .frame(width: 6, height: 6)
                            Text(label)
                                .font(.system(.callout, design: .monospaced))
                            Spacer()
                        }
                        .frame(height: WaveformSurface.laneHeight)
                        .padding(.horizontal, 8)
                        .background(index == model.selectedChannelIndex ? Color.accentColor.opacity(0.12) : Color.clear)
                        .clipShape(RoundedRectangle(cornerRadius: 8))
                    }
                    .buttonStyle(.plain)
                }
                Spacer(minLength: 0)
            }
            .offset(y: -model.verticalScrollOffset)
            .clipped()
        }
        .padding(.horizontal, 10)
        .background(Color(nsColor: .underPageBackgroundColor))
    }
}
