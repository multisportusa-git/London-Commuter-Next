import Application
import Domain
import Foundation
/// Device: the process's own launch arguments (moved out of Domain, trial COA B).
extension DebugLaunch {
    public static let current = DebugLaunch(arguments: ProcessInfo.processInfo.arguments)
    public static func string(_ name: Name) -> String? { current.string(name) }
    public static func int(_ name: Name) -> Int? { current.int(name) }
    public static func double(_ name: Name) -> Double? { current.double(name) }
    public static func bool(_ name: Name) -> Bool { current.bool(name) }
    public static func has(_ name: Name) -> Bool { current.string(name) != nil }
    public static func storeOverride(_ key: String) -> Data? { current.storeOverride(key) }
    public static var processNow: Date? { let launch: DebugLaunch = current; return launch.now }
}
