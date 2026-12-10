import SwiftUI

struct MainWindowView: View {
    @ObservedObject var model: AppModel
    @Environment(\.undoManager) private var undoManager

    var body: some View {
        WorkspaceView(model: model)
            .frame(minWidth: 860, minHeight: 480)
            .inspector(isPresented: $model.showsSecondaryPanel) {
                SidebarView(model: model)
                    .inspectorColumnWidth(min: 240, ideal: 280, max: 380)
            }
            .navigationTitle(windowTitle)
            .navigationSubtitle(windowSubtitle)
            .toolbar {
                ToolbarItemGroup(placement: .primaryAction) {
                    if model.canStopCapture {
                        Button {
                            Task { await model.stopCapture() }
                        } label: {
                            Label("Stop", systemImage: "stop.circle")
                        }
                        .help("Stop the capture and keep what was recorded (⌘.)")
                    } else {
                        Button {
                            Task { await model.startCapture() }
                        } label: {
                            Label("Capture", systemImage: "record.circle")
                        }
                        .disabled(!model.canStartCapture)
                        .help("Start a capture (⌘K)")
                    }

                    Button {
                        Task { await model.refreshDevices() }
                    } label: {
                        Label("Reconnect", systemImage: "arrow.triangle.2.circlepath")
                    }
                    .disabled(model.isBusyCapturing)
                    .help("Look for the analyzer again (⌘R)")
                }

                ToolbarItemGroup(placement: .automatic) {
                    Button {
                        model.zoomToFit()
                    } label: {
                        Label("Zoom to Fit", systemImage: "arrow.left.and.right.square")
                    }
                    .disabled(model.currentSession == nil)
                    .help("Show the whole capture (⌘0)")

                    Button {
                        model.addCursorAtCenter()
                    } label: {
                        Label("Add Cursor", systemImage: "plus.forwardslash.minus")
                    }
                    .disabled(model.currentSession == nil)
                    .help("Add a measurement cursor (⌥⌘C). Right-click the waveform for more.")

                    Button {
                        Task { await model.exportCurrentSession() }
                    } label: {
                        Label("Export", systemImage: "square.and.arrow.up")
                    }
                    .disabled(model.currentSession == nil)
                    .help("Export samples as CSV or raw binary (⇧⌘E)")

                    Button {
                        model.toggleSecondaryPanel()
                    } label: {
                        Label("Inspector", systemImage: "sidebar.right")
                    }
                    .help("Show capture details, earlier captures and decoded events (⌥⌘I)")
                }
            }
            .alert(
                model.lastError?.title ?? "",
                isPresented: Binding(
                    get: { model.lastError != nil },
                    set: { if !$0 { model.dismissError() } }
                ),
                presenting: model.lastError
            ) { error in
                if error.resolvedRecoveryAction == .dismiss {
                    Button("OK", role: .cancel) { model.dismissError() }
                } else {
                    Button(error.primaryAction) {
                        Task { await model.performRecovery(for: error) }
                    }
                    Button("Not Now", role: .cancel) { model.dismissError() }
                }
                Button("Copy Details") {
                    model.copyErrorDetails(error)
                }
            } message: { error in
                Text(error.body)
            }
            .sheet(isPresented: $model.isDecoderSetupPresented) {
                DecoderSetupView(model: model)
            }
            .animation(.default, value: model.statusMessage)
            .onAppear {
                model.undoManager = undoManager
            }
    }

    private var windowTitle: String {
        model.currentSession?.title ?? "LogicFlow"
    }

    private var windowSubtitle: String {
        guard let session = model.currentSession else { return "" }
        if session.source == .demo { return "Demo" }
        return model.currentSessionIsUnsaved ? "Not saved" : ""
    }
}
