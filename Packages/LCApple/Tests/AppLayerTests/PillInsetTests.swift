@testable import Presentation
@testable import Application
@testable import Domain
@testable import LookFeature
@testable import Composition
@testable import TestSupport
import CoreGraphics
import Foundation
import SwiftUI
import Testing

#if canImport(AppKit)
import AppKit
#endif

// R37 (Change 130): the On board pill must not cover a navigation bar. The root reserves the pill's space as an extra
// top safe-area inset on the app windows, so Back, the lock button and titles are laid out below the pill. These
// tests are the geometry of that composition on the Mac: the pill's frame as the overlay lays it out (below the top
// safe area, 4 pt down), the navigation bar as the app window lays it out (at the top safe area plus the root's
// inset), and the rule that no control of the bar meets the pill. The UIKit that applies the inset
// (additionalSafeAreaInsets) is device-only to verify.

@MainActor
private final class PillFlag {
    var on: Bool
    init(_ on: Bool) { self.on = on }
}

@MainActor
private func makeRoot(_ session: ScriptedTripSession?, on: Bool = true, locked: Bool = false) -> (TripRoot, PillFlag) {
    let flag = PillFlag(on)
    return (TripRoot(session: { session }, lock: AppLock(locked: locked), isEnabled: { flag.on }, now: { Date() }), flag)
}

/// iPhone 13 Pro portrait: 390 wide, status bar / notch safe area 47 pt.
private let screenWidth: CGFloat = 390
private let safeTop: CGFloat = 47

/// The pill as the overlay lays it out: below the safe area, 4 pt down, 12 pt in from each side.
private func pillFrame(height: CGFloat) -> CGRect {
    CGRect(x: 12, y: safeTop + 4, width: screenWidth - 24, height: height)
}

/// The navigation bar's controls as the app window lays them out under an extra top inset: Back at the leading
/// edge, the title in the middle, the lock button at the trailing edge; the bar is 44 pt tall.
private func navBarControls(extraInset: CGFloat) -> [String: CGRect] {
    let top = safeTop + extraInset
    return [
        "back": CGRect(x: 8, y: top, width: 80, height: 44),
        "title": CGRect(x: 100, y: top, width: 190, height: 44),
        "lock": CGRect(x: screenWidth - 52, y: top, width: 44, height: 44),
    ]
}

@Suite("R37: the pill reserves its own space")
@MainActor
struct PillInsetTests {
    // (1) Pill shown: the inset equals the pill's height plus spacing, and no nav-bar control meets the pill.
    @Test func pillShownInsetEqualsItsHeightPlusSpacingAndNoControlIsCovered() {
        let (root, _) = makeRoot(ScriptedTripSession(TripFixtures.make(.onBoard)))
        let pill = pillFrame(height: 52)
        root.pillMeasured(pill)
        let inset = root.reservedTopInset(safeAreaTop: safeTop)
        #expect(inset == 4 + 52 + PillInsetPolicy.spacing, "the pill's own 4 pt top gap, its height, then the spacing")
        for (name, frame) in navBarControls(extraInset: inset) {
            #expect(!frame.intersects(pill), "\(name) must not meet the pill")
        }
    }

    @Test func withoutTheInsetTheBarWouldBeCoveredSoTheTestMeansSomething() {
        let pill = pillFrame(height: 52)
        let covered = navBarControls(extraInset: 0).filter { $0.value.intersects(pill) }
        #expect(covered.keys.sorted() == ["back", "lock", "title"], "today's bug: all three sit under the pill")
    }

    // (2) No pill, flag off, no trip, not yet on board: exactly zero (layout identical to today).
    @Test func noPillMeansNoInset() {
        let measured = pillFrame(height: 52)
        let (noTrip, _) = makeRoot(ScriptedTripSession(nil))
        noTrip.pillMeasured(measured)
        #expect(noTrip.reservedTopInset(safeAreaTop: safeTop) == 0)

        let (atStop, _) = makeRoot(ScriptedTripSession(TripFixtures.make(.atStop)))
        atStop.pillMeasured(measured)
        #expect(atStop.pillPresentation == nil && atStop.reservedTopInset(safeAreaTop: safeTop) == 0, "no pill before boarding")

        let (unmeasured, _) = makeRoot(ScriptedTripSession(TripFixtures.make(.onBoard)))
        #expect(unmeasured.reservedTopInset(safeAreaTop: safeTop) == 0, "not measured yet: nothing reserved")
    }

    @Test func flagOffMeansExactlyZeroEvenWithAStaleFrame() {
        let (root, flag) = makeRoot(ScriptedTripSession(TripFixtures.make(.onBoard)))
        root.pillMeasured(pillFrame(height: 52))
        #expect(root.reservedTopInset(safeAreaTop: safeTop) > 0)
        flag.on = false
        #expect(root.reservedTopInset(safeAreaTop: safeTop) == 0)
        #expect(navBarControls(extraInset: 0)["back"]?.minY == safeTop, "the bar is exactly where it is today")
    }

    @Test func theTripScreenShowingMeansNoPillAndNoInset() {
        let (root, _) = makeRoot(ScriptedTripSession(TripFixtures.make(.onBoard)))
        root.pillMeasured(pillFrame(height: 52))
        _ = root.send(.trip(.openTrip))
        #expect(root.showsTripScreen && root.reservedTopInset(safeAreaTop: safeTop) == 0)
    }

    // (3) The pill appears and disappears while a screen is up: the inset follows, with no loop.
    @Test func theInsetFollowsThePillAsItComesAndGoes() {
        let session = ScriptedTripSession(TripFixtures.make(.atStop))
        let (root, _) = makeRoot(session)
        #expect(root.reservedTopInset(safeAreaTop: safeTop) == 0)
        session.current = TripFixtures.make(.onBoard)           // boarded: the pill appears
        root.pillMeasured(pillFrame(height: 52))
        let shown = root.reservedTopInset(safeAreaTop: safeTop)
        #expect(shown == 60)
        root.pillMeasured(pillFrame(height: 52))                // a re-measure of the same frame changes nothing
        #expect(root.reservedTopInset(safeAreaTop: safeTop) == shown)
        session.current = TripFixtures.make(.abandoned)         // the rider closed it
        root.pillMeasured(nil)
        #expect(root.reservedTopInset(safeAreaTop: safeTop) == 0)
        session.current = TripFixtures.make(.onBoard)           // a later leg: it comes back
        root.pillMeasured(pillFrame(height: 52))
        #expect(root.reservedTopInset(safeAreaTop: safeTop) == shown)
    }

    @Test func theConfirmPillIsTallerAndTheInsetGrowsWithIt() {
        let (root, _) = makeRoot(ScriptedTripSession(TripFixtures.make(.onBoard)))
        root.pillMeasured(pillFrame(height: 52))
        let normal = root.reservedTopInset(safeAreaTop: safeTop)
        root.pillMeasured(pillFrame(height: 76))
        #expect(root.reservedTopInset(safeAreaTop: safeTop) == normal + 24)
    }

    @Test func subPointJitterOnTheRawValueNeverStepsTheAppliedInset() {
        // Realistic raw measurements: the pill's bottom edge wobbles across a whole-point boundary (102.9 <-> 103.1).
        // The guard works on the RAW value, so rounding up after it can never turn 0.2 pt of noise into a 1 pt step.
        var raw: CGFloat = 0
        var applied: [CGFloat] = []
        for maxY in [102.9, 103.1, 102.95, 103.05, 102.9, 103.1] as [CGFloat] {
            let proposed = PillInsetPolicy.rawTopInset(pillShowing: true, pillFrame: CGRect(x: 12, y: 51, width: 366, height: maxY - 51),
                                                       safeAreaTop: safeTop)
            let next = PillInsetPolicy.step(previousRaw: raw, proposedRaw: proposed)
            raw = next.raw
            applied.append(next.inset)
        }
        #expect(Set(applied).count == 1, "one value for all six re-measures, got \(applied)")
        #expect(applied.first == 60, "102.9 + 4 - 47 = 59.9, rounded up")
        let grown = PillInsetPolicy.step(previousRaw: raw, proposedRaw: raw + 24)
        #expect(grown.inset == 84, "a real change goes through")
        #expect(PillInsetPolicy.step(previousRaw: raw, proposedRaw: 0).inset == 0, "the pill going always goes through")
        #expect(PillInsetPolicy.step(previousRaw: 0, proposedRaw: 59.9).inset == 60)
    }

    @Test func aNonsenseFrameReservesNothingAndNeverCrashes() {
        for bad in [CGRect(x: 0, y: CGFloat.nan, width: 100, height: 50), CGRect(x: 0, y: 0, width: 100, height: CGFloat.infinity),
                    CGRect(x: 0, y: -CGFloat.infinity, width: 1, height: 1), .null, .infinite] {
            let inset = PillInsetPolicy.topInset(pillShowing: true, pillFrame: bad, safeAreaTop: safeTop)
            #expect(inset.isFinite && inset >= 0)
        }
        #expect(PillInsetPolicy.topInset(pillShowing: true, pillFrame: pillFrame(height: 52), safeAreaTop: CGFloat.nan) == 0)
    }

    // (4) Largest accessibility text size: the pill is much taller; the bar still clears it.
    @Test func atTheLargestAccessibilityTextSizeTheBarStillClearsThePill() {
        for height in [44, 72, 130, 220, 320] as [CGFloat] {
            let (root, _) = makeRoot(ScriptedTripSession(TripFixtures.make(.onBoard)))
            let pill = pillFrame(height: height)
            root.pillMeasured(pill)
            let inset = root.reservedTopInset(safeAreaTop: safeTop)
            for (name, frame) in navBarControls(extraInset: inset) {
                #expect(!frame.intersects(pill), "\(name) meets a \(height) pt pill")
            }
            #expect(inset >= height)
        }
    }

    #if canImport(AppKit)
    /// The real pill, laid out by SwiftUI at the overlay's width. AppKit does not scale text with Dynamic Type, so
    /// the accessibility sizes are covered by the heights above; this proves the policy is fed by what the view
    /// really measures.
    @Test func theRealPillsMeasuredHeightIsWhatIsReserved() throws {
        let session = ScriptedTripSession(TripFixtures.make(.onBoard))
        let (root, _) = makeRoot(session)
        let pill = try #require(root.pillPresentation)
        let host = NSHostingController(rootView: OnBoardPillView(root: root, pill: pill)
            .frame(width: screenWidth - 24).fixedSize(horizontal: false, vertical: true))
        let height = host.sizeThatFits(in: CGSize(width: screenWidth - 24, height: 2000)).height
        #expect(height >= 44, "the pill is at least a tap target tall")
        root.pillMeasured(pillFrame(height: height))
        let inset = root.reservedTopInset(safeAreaTop: safeTop)
        #expect(inset == (4 + height + PillInsetPolicy.spacing).rounded(.up))
        for (name, frame) in navBarControls(extraInset: inset) {
            #expect(!frame.intersects(pillFrame(height: height)), "\(name) meets the real pill")
        }
    }
    #endif

    // (5) Locked: the pill is inert (nothing routes), but it is still there, so the inset is unchanged.
    @Test func lockedThePillIsInertAndTheInsetDoesNotMove() {
        let session = ScriptedTripSession(TripFixtures.make(.onBoard))
        let (root, _) = makeRoot(session)
        root.pillMeasured(pillFrame(height: 52))
        let before = root.reservedTopInset(safeAreaTop: safeTop)
        #expect(before > 0)
        root.lock.lock()
        #expect(root.reservedTopInset(safeAreaTop: safeTop) == before, "locking never moves the bar")
        #expect(!root.send(.trip(.openTrip)) && !root.send(.trip(.requestClose)), "the pill's two taps are dead while locked")
        #expect(session.sent.isEmpty && !root.isTripOpen)
        #expect(root.pillPresentation != nil)
        let pill = pillFrame(height: 52)
        let tap = CGPoint(x: pill.midX, y: pill.midY)
        #expect(OverlayHitPolicy.decide(isLocked: false, point: tap, interactive: [pill], lockBadge: nil,
                                        overlayCoversScreen: false) == .interactive, "unlocked: the pill takes the tap")
        #expect(OverlayHitPolicy.decide(isLocked: true, point: tap, interactive: [pill], lockBadge: nil,
                                        overlayCoversScreen: false) == .passThrough, "locked: a tap on the pill goes nowhere")
    }

    @Test func thePillsOwnTapTargetStaysAboveTheBar() {
        // The pill is in the overlay window, above the app window; with the bar pushed below it the two frames share
        // no point, so a tap lands on exactly one of them.
        let pill = pillFrame(height: 52)
        let (root, _) = makeRoot(ScriptedTripSession(TripFixtures.make(.onBoard)))
        root.pillMeasured(pill)
        let bar = navBarControls(extraInset: root.reservedTopInset(safeAreaTop: safeTop))
        for frame in bar.values {
            #expect(frame.minY >= pill.maxY, "the bar starts below the pill's bottom edge")
        }
    }
}
