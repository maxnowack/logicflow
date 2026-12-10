import AppKit
import SwiftUI

@main
struct LogicFlowApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var model = AppModel.live()
    @StateObject private var updater = SoftwareUpdater()

    var body: some Scene {
        Window("LogicFlow", id: "main") {
            MainWindowView(model: model)
                .task {
                    appDelegate.model = model
                    AutomationTarget.model = model
                    await model.handleLaunch()
                }
        }
        .defaultSize(width: 1_180, height: 720)
        .windowResizability(.contentMinSize)
        .commands {
            CommandGroup(after: .appInfo) {
                if updater.isAvailable {
                    Button("Check for Updates…") {
                        updater.checkForUpdates()
                    }
                    .disabled(!updater.canCheckForUpdates)
                }
            }

            CommandGroup(replacing: .newItem) {
                Button("Open Session…") {
                    model.openSession()
                }
                .keyboardShortcut("o", modifiers: [.command])
                .disabled(model.isBusyCapturing)

                Menu("Open Recent") {
                    ForEach(model.recentSessions, id: \.path) { url in
                        Button(url.deletingPathExtension().lastPathComponent) {
                            model.reopenRecentSession(url)
                        }
                    }
                }
                .disabled(model.recentSessions.isEmpty || model.isBusyCapturing)
            }

            CommandGroup(replacing: .saveItem) {
                Button("Save") {
                    model.saveSession()
                }
                .keyboardShortcut("s", modifiers: [.command])
                .disabled(model.currentSession == nil || model.isBusyCapturing)

                Button("Save As…") {
                    model.saveSessionAs()
                }
                .keyboardShortcut("s", modifiers: [.command, .shift])
                .disabled(model.currentSession == nil || model.isBusyCapturing)

                Divider()

                Button("Export…") {
                    Task { await model.exportCurrentSession() }
                }
                .keyboardShortcut("e", modifiers: [.command, .shift])
                .disabled(model.currentSession == nil || model.isBusyCapturing)

                Button("Save Waveform as Image…") {
                    model.saveWaveformImage()
                }
                .disabled(!model.canRenderWaveformImage)
            }

            CommandMenu("Capture") {
                Button("Start Capture") {
                    Task { await model.startCapture() }
                }
                .keyboardShortcut("k", modifiers: [.command])
                .disabled(!model.canStartCapture)

                Button("Stop Capture") {
                    Task { await model.stopCapture() }
                }
                .keyboardShortcut(".", modifiers: [.command])
                .disabled(!model.canStopCapture)

                Button("Reconnect Analyzer") {
                    Task { await model.refreshDevices() }
                }
                .keyboardShortcut("r", modifiers: [.command])
                .disabled(model.isBusyCapturing)

                Divider()

                Button("Previous Capture") {
                    model.showPreviousCapture()
                }
                .keyboardShortcut("[", modifiers: [.command])
                .disabled(!model.canShowPreviousCapture)

                Button("Next Capture") {
                    model.showNextCapture()
                }
                .keyboardShortcut("]", modifiers: [.command])
                .disabled(!model.canShowNextCapture)

                Menu("Compare With") {
                    ForEach(model.comparisonCandidates) { entry in
                        Button(entry.session.title) {
                            model.compare(withCaptureID: entry.id)
                        }
                    }
                    if !model.comparisonCandidates.isEmpty {
                        Divider()
                    }
                    Button("Session File…") {
                        model.compareWithSessionFile()
                    }
                }
                .disabled(!model.canCompare)

                Button("Next Difference") {
                    model.showNextDifference()
                }
                .keyboardShortcut("'", modifiers: [.command])
                .disabled(!model.canStepDifferences)

                Button("Previous Difference") {
                    model.showPreviousDifference()
                }
                .keyboardShortcut("'", modifiers: [.command, .shift])
                .disabled(!model.canStepDifferences)

                Button("Stop Comparing") {
                    model.endComparison()
                }
                .disabled(model.comparison == nil)

                Divider()

                Button("Decode…") {
                    model.beginDecoderSetup()
                }
                .keyboardShortcut("d", modifiers: [.command, .shift])
                .disabled(model.currentSession?.samples.isEmpty != false)

                Button("Add Cursor") {
                    model.addCursorAtCenter()
                }
                .keyboardShortcut("c", modifiers: [.command, .option])
                .disabled(model.currentSession == nil)

                Button("Zoom to Fit") {
                    model.zoomToFit()
                }
                .keyboardShortcut("0", modifiers: [.command])
                .disabled(model.currentSession == nil)

                Button("Zoom to Selection") {
                    model.zoomToSelection()
                }
                .keyboardShortcut("0", modifiers: [.command, .shift])
                .disabled(model.currentSession?.selectedRange == nil)
            }

            CommandGroup(after: .sidebar) {
                Button(model.showsSecondaryPanel ? "Hide Inspector" : "Show Inspector") {
                    model.toggleSecondaryPanel()
                }
                .keyboardShortcut("i", modifiers: [.command, .option])

                Button(model.isDataPanelVisible ? "Hide Decoded Data" : "Show Decoded Data") {
                    model.toggleDataPanel()
                }
                .keyboardShortcut("d", modifiers: [.command, .option])
                .disabled(model.currentSession == nil)
            }

            CommandGroup(after: .pasteboard) {
                Button("Copy Waveform as Image") {
                    model.copyWaveformImage()
                }
                .keyboardShortcut("c", modifiers: [.command, .shift])
                .disabled(!model.canRenderWaveformImage)
            }

            CommandGroup(after: .textEditing) {
                Divider()
                Button("Find in Decoded Data…") {
                    model.beginSearch()
                }
                .keyboardShortcut("f", modifiers: [.command])
                .disabled(model.currentSession == nil)

                Button("Find Next") {
                    model.findNext()
                }
                .keyboardShortcut("g", modifiers: [.command])
                .disabled(!model.canFindInDecodedData)

                Button("Find Previous") {
                    model.findPrevious()
                }
                .keyboardShortcut("g", modifiers: [.command, .shift])
                .disabled(!model.canFindInDecodedData)
            }

            CommandGroup(replacing: .help) {
                Button("Copy Diagnostics") {
                    model.copyDiagnostics()
                }
            }
        }
    }
}

/// Asks before quitting while captures are still unsaved.
final class AppDelegate: NSObject, NSApplicationDelegate {
    weak var model: AppModel? {
        didSet { openPendingFiles() }
    }
    /// Session files Finder asked to open before the window had its model.
    private var pendingFiles: [URL] = []

    func application(_ application: NSApplication, open urls: [URL]) {
        pendingFiles.append(contentsOf: urls)
        openPendingFiles()
    }

    private func openPendingFiles() {
        guard let model, !pendingFiles.isEmpty else { return }
        let files = pendingFiles
        pendingFiles = []
        for url in files {
            model.reopenRecentSession(url)
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        true
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard let model, model.hasUnsavedCaptures else { return .terminateNow }

        let count = model.unsavedSessionIDs.count
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = count == 1 ? "Save the capture before quitting?" : "\(count) captures are not saved"
        alert.informativeText = count == 1
            ? "If you quit now, the capture is lost."
            : "If you quit now, they are lost. Open the Inspector (⌥⌘I) to save the ones you need."

        let canSaveCurrent = count == 1 && model.currentSessionIsUnsaved
        if canSaveCurrent {
            alert.addButton(withTitle: "Save…")
        }
        alert.addButton(withTitle: "Cancel")
        alert.addButton(withTitle: "Quit Without Saving")
        alert.buttons.last?.hasDestructiveAction = true

        let response = alert.runModal()
        let buttonIndex = response.rawValue - NSApplication.ModalResponse.alertFirstButtonReturn.rawValue

        if canSaveCurrent && buttonIndex == 0 {
            model.saveSession()
            return model.hasUnsavedCaptures ? .terminateCancel : .terminateNow
        }
        let quitIndex = canSaveCurrent ? 2 : 1
        return buttonIndex == quitIndex ? .terminateNow : .terminateCancel
    }
}
