import Application
import Domain
import Foundation

/// Device: the QA launch argument `-qaPlanFail` (moved out of the store).
extension CommuteTabStore {
    public static var launchPlanFailures: Int {
        #if DEBUG
        max(0, DebugLaunch.current.int(.qaPlanFail) ?? 0)
        #else
        0
        #endif
    }
}
