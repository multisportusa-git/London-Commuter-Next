@testable import Presentation
@testable import Application
@testable import Domain
@testable import LookFeature
@testable import Composition
@testable import TestSupport
import Foundation
import Testing

// KU (L1 P2-L-1; JB 21 Oct 10:1x: "the lock works EVERYWHERE"): the lock control is on the Stations (Near me) and Settings
// tabs too, and behaves as everywhere else: a tap engages the app lock through the root's one router, a second tap (or an
// intent arriving while locked) never unlocks, and with no root it goes nowhere.

@MainActor
private func root(locked: Bool = false, newTrip: Bool = false) -> TripRoot {
    TripRoot(session: { nil }, lock: AppLock(locked: locked), isEnabled: { newTrip }, now: { Date() })
}

@Suite("KU: the lock on Stations and Settings")
@MainActor
struct LockEverywhereKUTests {
    /// Stations: the control's tap reaches the root and locks it, Labs newTrip off or on.
    @Test(arguments: [false, true])
    func theStationsControlLocksTheApp(newTrip: Bool) {
        let r = root(newTrip: newTrip)
        let tapped = ChassisLockControl.tap(lock: r.environmentLock) { intent in
            #expect(intent == .toggleLock)
            _ = NearMeSheet.routeLock(root: r)
        }
        #expect(tapped && r.lock.state.isLocked && r.environmentLock.isLocked)
    }

    @Test func theStationsRouteLocksOnceAndNeverUnlocks() {
        let r = root()
        #expect(NearMeSheet.routeLock(root: r))
        #expect(r.lock.state.isLocked)
        #expect(ChassisLockControl.tap(lock: r.environmentLock) { _ in _ = NearMeSheet.routeLock(root: r) } == false, "locked: the control is inert")
        #expect(NearMeSheet.routeLock(root: r) == false, "even if the intent arrives")
        #expect(r.lock.state.isLocked, "a second tap never unlocks")
    }

    @Test func theStationsRouteWithNoRootGoesNowhere() {
        #expect(NearMeSheet.routeLock(root: nil) == false)
    }

    /// Settings: the same.
    @Test(arguments: [false, true])
    func theSettingsControlLocksTheApp(newTrip: Bool) {
        let r = root(newTrip: newTrip)
        let tapped = ChassisLockControl.tap(lock: r.environmentLock) { _ = SettingsLockControl.route($0, root: r) }
        #expect(tapped && r.lock.state.isLocked && r.environmentLock.isLocked)
    }

    @Test func theSettingsRouteLocksOnceAndNeverUnlocks() {
        let r = root()
        #expect(SettingsLockControl.route(.toggleLock, root: r))
        #expect(r.lock.state.isLocked)
        #expect(ChassisLockControl.tap(lock: r.environmentLock) { _ = SettingsLockControl.route($0, root: r) } == false, "locked: the control is inert")
        #expect(SettingsLockControl.route(.toggleLock, root: r) == false, "even if the intent arrives")
        #expect(r.lock.state.isLocked)
    }

    @Test func theSettingsRouteTakesOnlyTheLockIntentAndNeedsARoot() {
        let r = root()
        for intent: Intent in [.refresh, .retry, .search] {
            #expect(SettingsLockControl.route(intent, root: r) == false)
        }
        #expect(!r.lock.state.isLocked, "no other intent locks")
        #expect(SettingsLockControl.route(.toggleLock, root: nil) == false, "no root: nowhere to lock")
    }

    @Test func eachNewScreenHasItsOwnAccessibilityID() {
        #expect(LockControlScreen.stations.accessibilityID == "stations.lock")
        #expect(LockControlScreen.settings.accessibilityID == "settings.lock")
        #expect(LockControlScreen.allCases.count == 6)
    }

    /// Every place the app shows a screen has the lock: the app's Settings hub draws the control (the app target is not built
    /// here, so its source is read) and nothing in the Look page's preview does.
    @Test func theSettingsHubDrawsTheLockControl() {
        let source = (try? SourceTree.read("SettingsHubView.swift")) ?? ""
        #expect(!source.isEmpty, "the hub's source was read")
        #expect(source.contains("SettingsLockControl()"), "the hub carries the lock control")
    }
}
