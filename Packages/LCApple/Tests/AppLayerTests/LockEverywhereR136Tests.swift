@testable import Presentation
@testable import Application
@testable import Domain
@testable import LookFeature
@testable import Composition
import AppKit
@testable import TestSupport
import CoreGraphics
import Foundation
import SwiftUI
import Testing

// Change 165 (ledger R136, P1; JB's field test 15 Oct): "When the screen is locked there are only two actions available
// to the user: 1. scroll up or down (not on the map, only up and down on the page). 2. unlock." The lock is one lock for
// every rider, whatever Labs `newTrip` says (JB's phone has it off, so he only had the leaky legacy lock); a tap never
// unlocks (only the badge's one-second hold, or its VoiceOver action).

@MainActor
private final class R136Flag {
    var on: Bool
    init(_ on: Bool) { self.on = on }
}

@MainActor
private func r136Root(on: Bool, locked: Bool = false) -> (TripRoot, R136Flag) {
    let flag = R136Flag(on)
    let root = TripRoot(session: { ScriptedTripSession(TripFixtures.make(.onBoard)) }, lock: AppLock(locked: locked),
                        isEnabled: { flag.on }, now: { Date() })
    return (root, flag)
}

@Suite("R136: one lock for every rider (newTrip off too)")
@MainActor
struct LockEverywhereFlagTests {
    /// The legacy lock button locks the root lock, and screens below read it, with `newTrip` off.
    @Test func theRootLockIsOnWithNewTripOff() {
        let (root, _) = r136Root(on: false)
        #expect(root.legacyLockChanged(to: true) == true && root.lock.state.isLocked)
        #expect(root.environmentLock.isLocked, "newTrip off: the screens below read the same lock")
    }

    /// The root's own lock intent works with `newTrip` off (the Chassis lock control sends it).
    @Test func theLockIntentLocksWithNewTripOff() {
        let (root, _) = r136Root(on: false)
        #expect(root.send(.toggleLock) == true && root.lock.state.isLocked)
        // Trip intents are still newTrip-only.
        #expect(root.send(.trip(.openTrip)) == false && !root.isTripOpen)
    }

    /// The legacy flag going false (a tap on a legacy lock button) never unlocks while the cover is up, newTrip off
    /// or on.
    @Test(arguments: [false, true])
    func aLegacyTapNeverUnlocks(_ on: Bool) {
        let (root, _) = r136Root(on: on, locked: true)
        root.isCoverInstalled = true      // the overlay window is up: the badge can be held
        #expect(root.legacyLockChanged(to: false) == true, "put back to locked: only the hold unlocks")
        #expect(root.lock.state.isLocked && root.environmentLock.isLocked)
    }

    /// The hold unlocks with `newTrip` off.
    @Test func theHoldUnlocksWithNewTripOff() {
        let (root, _) = r136Root(on: false, locked: true)
        #expect(root.lock.holdBegan())
        #expect(root.lock.holdRecognized() && !root.lock.state.isLocked && !root.environmentLock.isLocked)
        #expect(root.legacyLockChanged(to: false) == false, "the legacy mirror follows")
    }

    /// Labs `newTrip` switched off while locked: the badge stays (it is drawn whatever the flag), so the lock stays
    /// until the hold. Before R136 the flag going off dropped the lock without the hold.
    /// Fail-safe (review, IMPORTANT 1): with no cover installed (no scene found, the window taken down) there is no
    /// badge to hold, so a legacy lock-button tap unlocks instead of leaving the rider locked until they kill the app.
    @Test(arguments: [false, true])
    func withNoCoverALegacyTapUnlocks(_ on: Bool) {
        let (root, _) = r136Root(on: on, locked: true)
        #expect(!root.isCoverInstalled, "nothing installed in a test")
        #expect(root.legacyLockChanged(to: false) == false && !root.lock.state.isLocked, "no badge: the tap unlocks")
        // The cover comes up: from then on only the hold unlocks.
        root.isCoverInstalled = true
        #expect(root.legacyLockChanged(to: true) && root.legacyLockChanged(to: false), "put back to locked")
        #expect(root.lock.state.isLocked)
        // The cover is taken down while locked: the next legacy tap unlocks again.
        root.isCoverInstalled = false
        #expect(root.legacyLockChanged(to: false) == false && !root.lock.state.isLocked)
    }

    @Test func theFlagGoingOffKeepsTheLock() {
        let (root, flag) = r136Root(on: true)
        root.lock.lock()
        flag.on = false
        root.flagTurnedOff()
        #expect(root.lock.state.isLocked && root.environmentLock.isLocked, "only the hold unlocks")
    }
}

@Suite("R136: the lock cover and the lock button")
@MainActor
struct LockEverywhereCoverTests {
    /// The badge (and the window's shields) follow the lock, not Labs `newTrip`.
    @Test(arguments: [false, true])
    func theCoverShowsWhateverTheFlag(_ on: Bool) {
        let (root, _) = r136Root(on: on)
        #expect(!root.showsLockCover)
        root.lockButtonTapped()
        #expect(root.showsLockCover && root.lock.state.isLocked)
    }

    /// A tap on a lock button only ever locks: tapping it again (or a pocket tap) never unlocks.
    @Test(arguments: [false, true])
    func aTapNeverUnlocks(_ on: Bool) {
        let (root, _) = r136Root(on: on)
        root.lockButtonTapped()
        root.lockButtonTapped()
        #expect(root.lock.state.isLocked, "only the one-second hold or the VoiceOver action unlocks")
        #expect(root.lock.voiceOverUnlock() && !root.showsLockCover)
    }
}

@Suite("R136: the shield lets through only a vertical page scroll")
struct LockShieldR136Tests {
    private static let phone = CGSize(width: 390, height: 700)
    private static let row = CGSize(width: 390, height: 44)
    private static let down = CGPoint(x: 1, y: 14)
    private static let sideways = CGPoint(x: 14, y: 2)

    private func pan(_ content: CGSize, bounds: CGSize = phone, insets: CGFloat = 0, bounceH: Bool = false,
                     bounceV: Bool = false, insideMap: Bool = false, moved: CGPoint = .zero) -> LockGestureKind {
        .scrollViewPan(LockScrollGeometry(contentSize: content, boundsSize: bounds, horizontalInsets: insets,
                                          alwaysBounceHorizontal: bounceH, alwaysBounceVertical: bounceV),
                       insideMap: insideMap, translation: moved)
    }

    @Test func aVerticalPageScrolls() {
        let long = CGSize(width: 390, height: 3_000)
        #expect(LockShieldPolicy.allowsSimultaneous(pan(long)), "a long page, before the finger has moved")
        #expect(LockShieldPolicy.allowsSimultaneous(pan(long, moved: Self.down)), "a long page dragged up or down")
        #expect(LockShieldPolicy.allowsSimultaneous(pan(CGSize(width: 390, height: 200), bounceV: true, moved: Self.down)),
                "a short page that bounces still pans")
        #expect(LockShieldPolicy.allowsSimultaneous(pan(CGSize(width: 390, height: 900), bounds: CGSize(width: 390, height: 500),
                                                        moved: Self.down)), "a sheet's own page")
        #expect(!LockShieldPolicy.mustWaitForTheShield(pan(long)))
    }

    /// Review IMPORTANT 2: a page that overflows a little sideways (large Dynamic Type, landscape insets) still
    /// scrolls up and down; a drag that starts mostly sideways on it is refused.
    @Test func aPageThatOverflowsSidewaysStillScrollsUpAndDown() {
        let wide = CGSize(width: 420, height: 3_000)
        #expect(!LockShieldPolicy.mustWaitForTheShield(pan(wide)), "it is a page")
        #expect(LockShieldPolicy.allowsSimultaneous(pan(wide, moved: Self.down)))
        #expect(LockShieldPolicy.allowsSimultaneous(pan(CGSize(width: 390, height: 3_000), insets: 88, moved: Self.down)),
                "landscape safe-area insets")
        #expect(!LockShieldPolicy.allowsSimultaneous(pan(wide, moved: Self.sideways)), "a sideways start is refused")
        #expect(!LockShieldPolicy.allowsSimultaneous(pan(CGSize(width: 2_000, height: 3_000), moved: Self.sideways)),
                "a both-ways canvas never moves sideways")
    }

    @Test func aChipRowOrCarouselDoesNotPan() {
        let chips = CGSize(width: 1_200, height: 44)
        #expect(!LockShieldPolicy.allowsSimultaneous(pan(chips, bounds: Self.row, bounceH: true, moved: Self.sideways)),
                "chip row wider than the screen")
        #expect(!LockShieldPolicy.allowsSimultaneous(pan(chips, bounds: Self.row, bounceH: true, moved: Self.down)),
                "not even with an up-and-down start")
        #expect(LockShieldPolicy.mustWaitForTheShield(pan(chips, bounds: Self.row)), "a row that can't scroll up and down")
        #expect(!LockShieldPolicy.allowsSimultaneous(pan(CGSize(width: 300, height: 44), bounds: Self.row, bounceH: true)),
                "a row whose chips fit still rubber-bands sideways")
        #expect(!LockShieldPolicy.allowsSimultaneous(pan(CGSize(width: 380, height: 44), bounds: Self.row, insets: 40)),
                "content plus insets wider than the view")
        #expect(!LockShieldPolicy.allowsSimultaneous(pan(CGSize(width: 390, height: 3_000), bounceH: true)),
                "a view that bounces only sideways is a row, whatever its height")
    }

    @Test func nothingInsideAMapPans() {
        #expect(!LockShieldPolicy.allowsSimultaneous(pan(CGSize(width: 390, height: 3_000), insideMap: true, moved: Self.down)))
        #expect(LockShieldPolicy.mustWaitForTheShield(pan(CGSize(width: 390, height: 3_000), insideMap: true)))
    }

    /// Taps, long presses, a scroll view's pinch, the map's pan / pinch / rotate / double tap / pitch, the back swipe,
    /// swipe actions, context menus and SwiftUI gestures all wait for the shield, which never fails.
    @Test func everythingElseIsBlocked() {
        #expect(!LockShieldPolicy.allowsSimultaneous(.other))
        #expect(LockShieldPolicy.mustWaitForTheShield(.other))
    }

    /// A scroll view whose shape or movement can't be read (not laid out, NaN) is blocked, never trusted, never a crash.
    @Test func unreadableGeometryIsBlocked() {
        #expect(!LockShieldPolicy.allowsSimultaneous(pan(CGSize(width: CGFloat.nan, height: 3_000))))
        #expect(!LockShieldPolicy.allowsSimultaneous(pan(CGSize(width: 390, height: 3_000), bounds: CGSize(width: CGFloat.infinity, height: 700))))
        #expect(LockShieldPolicy.mustWaitForTheShield(pan(CGSize(width: 390, height: CGFloat.nan))))
        #expect(!LockShieldPolicy.allowsSimultaneous(pan(CGSize(width: 390, height: 3_000), moved: CGPoint(x: CGFloat.nan, y: 1))))
    }

    @Test func theBadgeStillGetsTheHold() {
        let badge = CGRect(x: 300, y: 60, width: 70, height: 100)
        #expect(!LockShieldPolicy.shouldReceive(touch: CGPoint(x: 320, y: 100), exclusion: badge))
        #expect(LockShieldPolicy.shouldReceive(touch: CGPoint(x: 100, y: 400), exclusion: badge))
    }
}

/// A stand-in for a UIKit object the lock switches off (a navigation controller's back swipe, a map's scrolling, a
/// refresh control, a sheet's `isModalInPresentation`).
@MainActor
private final class Switchable {
    var on: Bool { didSet { writes += 1 } }
    private(set) var writes = 0
    init(_ on: Bool) { self.on = on }
}

@MainActor
private func lockOff(_ ledger: LockRestoreLedger, _ thing: Switchable, _ field: LockRestoreLedger.Field = .mapScroll) {
    ledger.hold(thing, field, locked: false, get: { $0.on }) { $0.on = $1 }
}

@Suite("R136: what the lock switches off comes back exactly")
@MainActor
struct LockRestoreLedgerTests {
    @Test func priorValuesAreRestoredExactly() {
        let ledger = LockRestoreLedger()
        let map = Switchable(true), alreadyOff = Switchable(false)
        lockOff(ledger, map)
        lockOff(ledger, alreadyOff)
        #expect(!map.on && !alreadyOff.on)
        ledger.restoreAll()
        #expect(map.on, "back on")
        #expect(!alreadyOff.on, "a control that was already off before locking stays off")
        #expect(ledger.isEmpty)
    }

    /// Already in the locked state when the lock came (SwiftUI's own `interactionModes: []` on the Stations map, a row
    /// SwiftUI already disabled, a sheet the app made modal): never written, so unlock can't overwrite what SwiftUI puts
    /// back after it (a map left frozen after unlock).
    @Test func aControlAlreadyInTheLockedStateIsNeverTouched() {
        let ledger = LockRestoreLedger()
        let map = Switchable(false)
        lockOff(ledger, map)
        map.on = true       // SwiftUI turns it back on as the lock goes...
        let writesBefore = map.writes
        ledger.restoreAll() // ...and the restore must not switch it off again
        #expect(map.on && map.writes == writesBefore, "the lock wrote to a control it never changed")
    }

    /// Review suggestion: a field the app or SwiftUI changed during the lock (and no sweep switched off again before
    /// unlock) keeps that newer value; the restore writes only fields still holding the lock's own value.
    @Test func aChangeMadeDuringTheLockIsKept() {
        let ledger = LockRestoreLedger()
        let modal = Switchable(false)
        ledger.hold(modal, .modalInPresentation, locked: true, get: { $0.on }) { $0.on = $1 }
        #expect(modal.on)
        modal.on = false        // the app made the sheet dismissable itself while locked
        let writes = modal.writes
        ledger.restoreAll()
        #expect(!modal.on && modal.writes == writes, "the app's own value is not overwritten")
    }

    /// The re-apply (touch-down, a sheet presented, a window shown, the sweep) sees the lock's own value: the first
    /// one is kept. The app turning a control back on while locked is switched off again.
    @Test func aSecondPassKeepsTheFirstValue() {
        let ledger = LockRestoreLedger()
        let back = Switchable(true)
        lockOff(ledger, back, .backSwipe)
        lockOff(ledger, back, .backSwipe)   // a second pass sees the lock's own `false`: it must not be remembered
        back.on = true      // SwiftUI re-enabled it while locked
        lockOff(ledger, back, .backSwipe)
        #expect(!back.on, "re-applied")
        ledger.restoreAll()
        #expect(back.on)
    }

    /// Something presented while locked is locked by the next pass and restored with the rest.
    @Test func somethingPresentedWhileLockedIsLockedAndRestored() {
        let ledger = LockRestoreLedger()
        let page = Switchable(true)
        lockOff(ledger, page, .tabBar)
        let sheet = Switchable(false)       // isModalInPresentation was false
        ledger.hold(sheet, .modalInPresentation, locked: true, get: { $0.on }) { $0.on = $1 }
        #expect(sheet.on, "the sheet can't be swiped away while locked")
        ledger.restoreAll()
        #expect(page.on && !sheet.on)
    }

    /// One object, several fields (a map's scroll, zoom, rotate and pitch): each restored separately.
    @Test func fieldsAreSeparate() {
        let ledger = LockRestoreLedger()
        final class Map { var scroll = true, pitch = false }
        let map = Map()
        ledger.hold(map, .mapScroll, locked: false, get: { $0.scroll }) { $0.scroll = $1 }
        ledger.hold(map, .mapPitch, locked: false, get: { $0.pitch }) { $0.pitch = $1 }
        ledger.restoreAll()
        #expect(map.scroll && !map.pitch)
    }

    /// An object that went away while locked (a sheet dismissed, a map torn down) is skipped, never a crash.
    @Test func aGoneObjectIsSkipped() {
        let ledger = LockRestoreLedger()
        var thing: Switchable? = Switchable(true)
        if let thing { lockOff(ledger, thing) }
        thing = nil
        ledger.restoreAll()
        #expect(ledger.isEmpty && thing == nil)
    }

    /// Locked and unlocked twice quickly, and unlock with nothing locked: exact each time, no crash.
    @Test func lockTwiceQuicklyAndUnlockTwice() {
        let ledger = LockRestoreLedger()
        let map = Switchable(true)
        lockOff(ledger, map)
        ledger.restoreAll()
        ledger.restoreAll()
        lockOff(ledger, map)
        lockOff(ledger, map)
        ledger.restoreAll()
        #expect(map.on && ledger.isEmpty)
    }
}

/// Review IMPORTANT 1 (b): the badge is really drawn with Labs `newTrip` off. The overlay's content reports the lock
/// badge's frame (the window uses it to let the hold through), so drawing the cover only with the flag on fails here.
@Suite("R136: the badge is drawn whatever the flag")
@MainActor
struct LockBadgeDrawnTests {
    @Test(arguments: [false, true])
    func theBadgeIsDrawnWhenLocked(_ on: Bool) {
        for locked in [true, false] {
            let (root, _) = r136Root(on: on, locked: locked)
            let regions = OverlayRegions()
            let host = NSHostingView(rootView: RootOverlayContent(root: root, regions: regions, screen: nil))
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 390, height: 844), styleMask: [.titled],
                                  backing: .buffered, defer: false)
            window.contentView = host
            host.layoutSubtreeIfNeeded()
            RunLoop.main.run(until: Date().addingTimeInterval(0.1))
            host.layoutSubtreeIfNeeded()
            if locked {
                let badge = regions.lockBadge
                #expect(badge != nil && (badge?.width ?? 0) > 20 && (badge?.height ?? 0) > 20,
                        "newTrip \(on), locked: the press-and-hold badge is drawn (\(String(describing: badge)))")
            } else {
                #expect(regions.lockBadge == nil, "newTrip \(on), unlocked: no badge")
            }
        }
    }
}
