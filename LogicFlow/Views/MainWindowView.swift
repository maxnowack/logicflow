import SwiftUI

struct MainWindowView: View {
    @ObservedObject var model: AppModel

    var body: some View {
        HStack(spacing: 0) {
            WorkspaceView(model: model)

            if model.showsSecondaryPanel {
                Divider()

                SidebarView(model: model)
                    .frame(width: 280)
            }
        }
        .toolbar {
            ToolbarItemGroup(placement: .automatic) {
                Button("Reconnect") {
                    Task {
                        await model.refreshDevices()
                    }
                }

                Button("Capture") {
                    Task {
                        await model.startCapture()
                    }
                }
                .disabled(!model.canStartCapture)

                Button("Stop") {
                    Task {
                        await model.stopCapture()
                    }
                }
                .disabled(!model.canStopCapture)

                Divider()

                Button("Zoom to Fit") {
                    model.zoomToFit()
                }
                .disabled(model.currentSession == nil)

                Button("Add Cursor") {
                    model.addCursorAtCenter()
                }
                .disabled(model.currentSession == nil)

                Button("Export") {
                    Task {
                        await model.exportCurrentSession(format: .csv)
                    }
                }
                .disabled(model.currentSession == nil)

                Button(model.showsSecondaryPanel ? "Hide Analysis" : "Analysis") {
                    model.toggleSecondaryPanel()
                }
            }
        }
        .alert(item: Binding(
            get: { model.lastError },
            set: { _ in }
        )) { error in
            Alert(
                title: Text(error.title),
                message: Text(error.body),
                dismissButton: .default(Text(error.primaryAction))
            )
        }
    }
}
