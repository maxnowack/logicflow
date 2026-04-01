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

                    Button("Open Demo Capture") {
                        Task {
                            await model.loadDemoCapture()
                        }
                    }

                    Button("Open Session") {
                        model.openSession()
                    }

                    Button("Save Session") {
                        model.saveSession()
                    }
                    .disabled(model.currentSession == nil)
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
