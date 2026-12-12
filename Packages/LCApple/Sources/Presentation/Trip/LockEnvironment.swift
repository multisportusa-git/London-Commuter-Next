import Application
import Domain
import SwiftUI

// Cycle 1 trip contract: the app-wide lock as screens see it (CLAUDE.md "Lock"). PR-C owns the lock, the cover,
// the tab bar, back and the pill, and sets this value at the root; screens (PR-B's trip screen, later every
// Chassis screen) read it and disable their own actions while locked, so nothing changes under a pocket tap even
// where the cover lets scrolling through.

private struct AppLockKey: EnvironmentKey {
    static let defaultValue = AppLockState(isLocked: false)
}

extension EnvironmentValues {
    /// The app lock; unlocked unless the composition root says otherwise.
    public var appLock: AppLockState {
        get { self[AppLockKey.self] }
        set { self[AppLockKey.self] = newValue }
    }
}

extension View {
    /// Sets the lock for everything below (the composition root does this once).
    public func appLock(_ state: AppLockState) -> some View { environment(\.appLock, state) }
}

private struct ChassisShowsLockControlKey: EnvironmentKey {
    static let defaultValue = true
}

extension EnvironmentValues {
    /// Whether the Chassis draws its lock control (every screen does). A sample that only pictures a screen (Settings > Look's
    /// preview card) turns it off: a sample has no lock to press.
    public var chassisShowsLockControl: Bool {
        get { self[ChassisShowsLockControlKey.self] }
        set { self[ChassisShowsLockControlKey.self] = newValue }
    }
}
