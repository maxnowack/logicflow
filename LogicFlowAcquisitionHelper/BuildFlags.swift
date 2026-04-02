import Foundation

enum BuildFlags {
    #if LOGICFLOW_DEMO_MODE
    static let demoModeEnabled = true
    #else
    static let demoModeEnabled = false
    #endif
}
