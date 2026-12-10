import Domain
import Foundation
import Observation

// Cycle 1, PR-C: the app-wide lock (CLAUDE.md "Lock"). R136 (Change 165, JB 15 Oct): while locked there are only
// two actions: scroll a page up or down (not the map, not sideways) and unlock (press-and-hold the badge for a second,
// or its VoiceOver action). Tapping a lock button only locks. One lock for EVERY rider, whatever Labs `newTrip` says:
// the legacy lock buttons drive this one (TripRoot.legacyLockChanged / lockButtonTapped). Not persisted: a launch
// always starts unlocked.

/// The press-and-hold rule. The system's long-press recogniser (`AppLockState.holdToUnlock`, one second) guarantees
/// the hold: it calls its action only after a finger has stayed down for the full duration and never for a press
/// that lifted early or was cancelled. So the unlock does not depend on our own bookkeeping of press start/end
/// (SwiftUI may report "pressing ended" just before the action); that bookkeeping only draws the ring.
public enum HoldToUnlock {
    /// `AppLockState.holdToUnlock` in seconds.
    public static var duration: TimeInterval {
        let d = AppLockState.holdToUnlock.components
        return Double(d.seconds) + Double(d.attoseconds) / 1e18
    }
}

/// The lock's state and its hold. `AppLockProviding` for the session-facing code; the cover (RootOverlayViews)
/// drives `holdBegan` / `holdEnded` / `holdRecognized`, VoiceOver drives `voiceOverUnlock`.
@MainActor
@Observable
public final class AppLock: AppLockProviding {
    public private(set) var state: AppLockState
    /// A finger is down on the lock (the cover draws the ring filling).
    public private(set) var isHolding = false

    public init(locked: Bool = false) { state = AppLockState(isLocked: locked) }

    public func lock() {
        isHolding = false
        state.isLocked = true
    }

    public func unlock() {
        isHolding = false
        state.isLocked = false
    }

    /// A finger went down on the lock (draws the ring). False when not locked.
    @discardableResult
    public func holdBegan() -> Bool {
        guard state.isLocked else { return false }
        isHolding = true
        return true
    }

    /// The finger lifted, slid off, or the touch was cancelled, or the app left the foreground (stops the ring).
    /// Never unlocks.
    public func holdEnded() { isHolding = false }

    /// The long-press recogniser reached its second: unlock, whatever order "pressing ended" arrived in. A press
    /// that was cancelled or lifted early never gets here.
    @discardableResult
    public func holdRecognized() -> Bool {
        guard state.isLocked else { return false }
        unlock()
        return true
    }

    /// The VoiceOver action `lock.unlockAction`: an explicit, deliberate action, so no hold is needed.
    @discardableResult
    public func voiceOverUnlock() -> Bool {
        guard state.isLocked else { return false }
        unlock()
        return true
    }
}
