import SwiftUI

@main
struct LogicFlowApp: App {
    @StateObject private var model = AppModel.live()

    var body: some Scene {
        WindowGroup {
            MainWindowView(model: model)
                .task {
                    await model.handleLaunch()
                }
        }
        .commands {
            CommandMenu("Capture") {
                Button("Reconnect") {
                    Task {
                        await model.refreshDevices()
                    }
                }
                .keyboardShortcut("r", modifiers: [.command])

                Button("Start Capture") {
                    Task {
                        await model.startCapture()
                    }
                }
                .keyboardShortcut("k", modifiers: [.command])
                .disabled(!model.canStartCapture)

                Button("Stop Capture") {
                    Task {
                        await model.stopCapture()
                    }
                }
                .keyboardShortcut(".", modifiers: [.command])
                .disabled(!model.canStopCapture)

                Divider()

                Button("Zoom To Fit") {
                    model.zoomToFit()
                }
                .keyboardShortcut("0", modifiers: [.command])
                .disabled(model.currentSession == nil)

                Button("Add Cursor") {
                    model.addCursorAtCenter()
                }
                .keyboardShortcut("c", modifiers: [.command])
                .disabled(model.currentSession == nil)
            }
        }
    }
}
