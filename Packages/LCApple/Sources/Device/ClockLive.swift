import Application
import Domain
import Foundation
/// Device: the real clock, or the DEBUG launch-argument overrides (`-now`, `-qaHour`).
extension Clock {
    /// The phone's own time, never pinned by a QA launch: ages, waits and what the feeds and recorders stamp (v4 `Date()`).
    public static let wall = Clock(source: { Date() })

    public static var live: Clock {
        #if DEBUG
        if let fixed = DebugLaunch.processNow { return Clock(fixed: fixed, hourOverride: DebugLaunch.int(.qaHour)) }
        return Clock(hourOverride: DebugLaunch.int(.qaHour), source: { Date() })
        #else
        return Clock(source: { Date() })
        #endif
    }
}
