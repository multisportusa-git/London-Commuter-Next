@testable import Presentation
@testable import Application
@testable import Domain
@testable import LookFeature
@testable import Composition
@testable import TestSupport
import Foundation
import Testing

// G4 (L1 inventory L01; JB 20 Oct 21:5x): the new Board and the trip screen get their own tap control to ENGAGE the lock.
// The control sends `.toggleLock`; the root only ever locks on it (R136). While locked the control sends nothing, so a tap
// can never unlock: only the cover's one-second hold does. The new Board's store has no lock, so the board screen routes
// the lock intent to the root.

@MainActor
private func root(locked: Bool = false, newTrip: Bool = false) -> TripRoot {
    TripRoot(session: { nil }, lock: AppLock(locked: locked), isEnabled: { newTrip }, now: { Date() })
}

@MainActor
private final class Sent {
    var intents: [Intent] = []
}

@Suite("G4: the new layer's lock control")
@MainActor
struct LockControlG4Tests {
    @Test func aTapWhileUnlockedSendsTheLockIntentOnce() {
        let sent = Sent()
        #expect(ChassisLockControl.tap(lock: AppLockState(isLocked: false)) { sent.intents.append($0) })
        #expect(sent.intents == [.toggleLock])
    }

    @Test func aTapWhileLockedSendsNothing() {
        let sent = Sent()
        #expect(ChassisLockControl.tap(lock: AppLockState(isLocked: true)) { sent.intents.append($0) } == false)
        #expect(sent.intents.isEmpty, "locked: the control is inert (only the hold unlocks)")
    }

    /// The board's control reaches the root (BoardStore drops `.toggleLock`) and locks it, Labs newTrip off or on.
    @Test(arguments: [false, true])
    func theBoardsControlLocksTheApp(newTrip: Bool) {
        let r = root(newTrip: newTrip)
        let board = Sent()
        let tapped = ChassisLockControl.tap(lock: r.environmentLock) { _ = NewBoardScreen.route($0, root: r, board: { board.intents.append($0) }) }
        #expect(tapped && r.lock.state.isLocked && r.environmentLock.isLocked)
        #expect(board.intents.isEmpty, "the lock is the app's, not the board's")
    }

    /// Tapping twice (a double tap, or a tap through to the control behind the cover) never unlocks.
    @Test func aSecondTapNeverUnlocks() {
        let r = root()
        let route: (Intent) -> Void = { _ = NewBoardScreen.route($0, root: r, board: { _ in }) }
        ChassisLockControl.tap(lock: r.environmentLock, send: route)
        #expect(r.lock.state.isLocked)
        #expect(ChassisLockControl.tap(lock: r.environmentLock, send: route) == false)
        #expect(NewBoardScreen.route(.toggleLock, root: r, board: { _ in }) == false, "even if the intent arrives")
        #expect(r.lock.state.isLocked)
    }

    @Test func theBoardsOtherIntentsStillGoToTheBoard() {
        let r = root()
        let board = Sent()
        for intent: Intent in [.search, .selectTab(.arrivals), .refresh, .closePlatform] {
            #expect(NewBoardScreen.route(intent, root: r, board: { board.intents.append($0) }) == false)
        }
        #expect(board.intents == [.search, .selectTab(.arrivals), .refresh, .closePlatform])
        #expect(!r.lock.state.isLocked)
    }

    /// No root (a board drawn outside the app): the lock intent goes nowhere and never reaches the board's store.
    @Test func noRootTheLockIntentGoesNowhere() {
        let board = Sent()
        #expect(NewBoardScreen.route(.toggleLock, root: nil, board: { board.intents.append($0) }) == false)
        #expect(board.intents.isEmpty)
    }

    /// G4 7B (JB 21 Oct 00:1x: "LOCK IS ON PLATFORM AND COMMUTE SCREENS"): the Commute screen's control reaches the root
    /// (CommuteTabStore drops `.toggleLock`) and locks it, Labs newTrip off or on.
    @Test(arguments: [false, true])
    func theCommutesControlLocksTheApp(newTrip: Bool) {
        let r = root(newTrip: newTrip)
        let commute = Sent()
        let tapped = ChassisLockControl.tap(lock: r.environmentLock) { _ = NewCommuteScreen.route($0, root: r, commute: { commute.intents.append($0) }) }
        #expect(tapped && r.lock.state.isLocked && r.environmentLock.isLocked)
        #expect(commute.intents.isEmpty, "the lock is the app's, not the commute's")
        #expect(ChassisLockControl.tap(lock: r.environmentLock) { _ = NewCommuteScreen.route($0, root: r, commute: { _ in }) } == false)
        #expect(NewCommuteScreen.route(.toggleLock, root: r, commute: { _ in }) == false, "a second tap never unlocks")
        #expect(r.lock.state.isLocked)
    }

    @Test func theCommutesOtherIntentsStillGoToTheCommute() {
        let r = root()
        let commute = Sent()
        for intent: Intent in [.commute(.flip), .commute(.endTrip), .refresh, .retry] {
            #expect(NewCommuteScreen.route(intent, root: r, commute: { commute.intents.append($0) }) == false)
        }
        #expect(commute.intents == [.commute(.flip), .commute(.endTrip), .refresh, .retry])
        #expect(!r.lock.state.isLocked)
        let none = Sent()
        #expect(NewCommuteScreen.route(.toggleLock, root: nil, commute: { none.intents.append($0) }) == false)
        #expect(none.intents.isEmpty, "no root: the lock intent goes nowhere")
    }

    /// The trip screen's control sends through the root's router like Back's screen (newTrip on: the trip screen is up).
    @Test func theTripScreensControlLocksTheApp() {
        let r = root(newTrip: true)
        ChassisLockControl.tap(lock: r.environmentLock) { WiredTripScreen.deliver($0, to: { _ = r.send($0) }) }
        #expect(r.lock.state.isLocked)
    }

    /// G4 7C (JB 21 Oct 00:1x: "USE \"SCREEN LOCKED\""): locked, VoiceOver says the legacy LockButton's "Screen locked".
    @Test func voiceOverSaysLockScreenThenScreenLocked() {
        #expect(CopyKey.lockScreenLocked.text(.spoken) == "Screen locked")
        #expect(CopyKey.lockScreenLocked.text(.full) == "Screen locked")
        #expect(CopyKey.lockLockScreen.text(.spoken) == "Lock screen")
        #expect(CopyKey.lockLockScreen.text(.full) == "Lock screen")
        #expect(ChassisLockControl.label(AppLockState(isLocked: false)) == "Lock screen", "the legacy LockButton's words")
        #expect(ChassisLockControl.label(AppLockState(isLocked: true)) == "Screen locked", "the legacy LockButton's words")
        #expect(ChassisLockControl.symbol(AppLockState(isLocked: false)) == "lock.open.fill")
        #expect(ChassisLockControl.symbol(AppLockState(isLocked: true)) == "lock.fill")
    }

    /// One id per screen, in the KD registry's form (lowercase, dot-separated), for the click-through.
    @Test func eachScreenHasItsOwnAccessibilityID() {
        let ids = LockControlScreen.allCases.map(\.accessibilityID)
        #expect(ids == ["board.lock", "board.platform-lock", "trip.lock", "commute.lock", "stations.lock", "settings.lock"])
        #expect(Set(ids).count == ids.count)
        for id in ids { #expect(id.wholeMatch(of: /[a-z0-9]+([.\-][a-z0-9]+)*/) != nil, "bad id \(id)") }
    }
}
