import SwiftUI

struct SidebarView: View {
    @ObservedObject var model: AppModel

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Analyzer")
                        .font(.headline)
                    Text(model.connectedDevice?.displayName ?? "No analyzer connected")
                        .font(.subheadline)
                    Text(model.statusPresentation.body)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }

                VStack(alignment: .leading, spacing: 10) {
                    Text("Quick actions")
                        .font(.headline)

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

                    Button("Save Session") {
                        model.saveSession()
                    }
                    .disabled(model.currentSession == nil)

                    Button("Run Decoder") {
                        Task {
                            await model.runSelectedDecoder()
                        }
                    }
                    .disabled(model.currentSession == nil || model.selectedDecoderID == nil)
                }

                if !model.recentSessions.isEmpty {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("Recent")
                            .font(.headline)
                        ForEach(model.recentSessions.prefix(4), id: \.path) { url in
                            Button(url.deletingPathExtension().lastPathComponent) {
                                model.reopenRecentSession(url)
                            }
                        }
                    }
                }

                if model.isDemoModeEnabled {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("Scenario")
                            .font(.headline)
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
                        .pickerStyle(.menu)
                    }
                }

                if !model.availableDecoders.isEmpty {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("Protocol")
                            .font(.headline)
                        Picker("Protocol", selection: Binding(
                            get: { model.selectedDecoderID ?? model.availableDecoders.first?.id ?? "" },
                            set: { model.selectedDecoderID = $0 }
                        )) {
                            ForEach(model.availableDecoders) { decoder in
                                Text(decoder.displayName).tag(decoder.id)
                            }
                        }
                        .pickerStyle(.menu)
                    }
                }

                if let session = model.currentSession, !session.annotations.isEmpty {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("Decoded Events")
                            .font(.headline)
                        ForEach(session.annotations.prefix(12)) { annotation in
                            VStack(alignment: .leading, spacing: 2) {
                                Text("\(annotation.laneTitle): \(annotation.title)")
                                    .font(.subheadline)
                                Text(annotation.detail)
                                    .font(.footnote)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }

                if let export = model.lastExportResult {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Last export")
                            .font(.headline)
                        Text(export.format.rawValue.uppercased())
                            .font(.subheadline)
                        Text(export.destinationURL.lastPathComponent)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .padding(16)
        }
    }
}
