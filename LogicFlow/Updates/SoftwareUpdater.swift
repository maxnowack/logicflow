import Combine
import Sparkle

/// Sparkle's updater behind "Check for Updates…". It runs only in Release builds, so a
/// development or demo build never replaces itself with a download (ADR 0011).
final class SoftwareUpdater: ObservableObject {
    @Published private(set) var canCheckForUpdates = false
    private let controller: SPUStandardUpdaterController?

    init() {
        #if DEBUG
        controller = nil
        #else
        let controller = SPUStandardUpdaterController(startingUpdater: true, updaterDelegate: nil, userDriverDelegate: nil)
        self.controller = controller
        controller.updater.publisher(for: \.canCheckForUpdates).assign(to: &$canCheckForUpdates)
        #endif
    }

    var isAvailable: Bool { controller != nil }

    func checkForUpdates() {
        controller?.checkForUpdates(nil)
    }
}
