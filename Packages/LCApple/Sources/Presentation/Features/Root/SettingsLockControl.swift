import Application
import Domain
import SwiftUI

/// The lock control on the Settings hub (KU, JB 21 Oct 10:1x: "the lock works EVERYWHERE"). Settings is the app target's own
/// screen, so it takes the Chassis control and sends it to the root's one router, as the Board and Commute do.
public struct SettingsLockControl: View {
    @Environment(\.tripRoot) private var root

    public init() {}

    public var body: some View {
        ChassisLockControl(.settings) { _ = Self.route($0, root: root) }
    }

    /// The tap's route: `.toggleLock` to the root (which only ever locks on it); with no root it goes nowhere.
    @discardableResult
    @MainActor public static func route(_ intent: Intent, root: TripRoot?) -> Bool {
        guard intent == .toggleLock else { return false }
        return root?.send(.toggleLock) ?? false
    }
}
