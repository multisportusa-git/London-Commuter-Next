import CoreGraphics
import Foundation
import Testing

@testable import Presentation
@testable import Application

// Change K17b (G1, 19 Oct): PC4 saw the board jump back to the top at a refresh on build dc95f5a4, which already holds
// Change 263's anchor. On the phone the page was at offset 0 after a refresh and later (t6) back down where the rider
// had left it: the held place survived, but a refresh moved the offset and nothing put it back in time. What can do that,
// and what the rule must survive (the UIKit bridge cannot run under `swift test`, so its decisions are pure here):
//  1. A layout pass that reports the held row at the top (new row views before their text size settles) made a correction
//     to the top, and landing at the top dropped the hold (`capture` is nil there): the next, true layout had nothing to
//     restore. Only a rider's scroll may drop a hold.
//  2. A layout pass with no rows at all (the board swapped under the scroll view) dropped the hold the same way.
//  3. An offset change that is the scroll view's own (UIKit clamping, SwiftUI rebuilding the content) landed in the keeper
//     as "the rider scrolled to the top" and cleared the hold; `ScrollOffsetJudge` calls an offset change the rider's only
//     when they were dragging, or when no layout happened around it. A stale "ignore the next offset" flag (review B1)
//     could instead swallow a real scroll; the judge has no such flag.

private func fiveRows(shiftedBy dy: CGFloat = 0) -> [ScrollAnchorRow] {
    (0..<5).map { ScrollAnchorRow(id: "r\($0)", minY: 400 + CGFloat($0) * 100 + dy, maxY: 500 + CGFloat($0) * 100 + dy) }
}

@Suite struct ScrollAnchorSurvivesTransientLayoutsK17bTests {
    @Test func aLayoutThatReportsTheHeldRowAtTheTopDoesNotLoseTheHold() {
        var k = ScrollAnchorKeeper()
        _ = k.layout(fiveRows(), offset: 0)
        k.scrolled(to: 640) // r3 (700) at 60 below the edge
        // Mid-refresh the rows are reported squeezed near the top: the held row is asked to sit 60 pt from the top of the page.
        let transient = (0..<5).map { ScrollAnchorRow(id: "r\($0)", minY: CGFloat($0) * 20 + 60, maxY: CGFloat($0) * 20 + 80) }
        #expect(k.layout(transient, offset: 640) == CGFloat(60)) // r3 asked to sit 60 pt below the top: its minY 120 - gap 60
        // The true layout arrives with the page now at the top: the rider is put back.
        #expect(k.layout(fiveRows(), offset: 0) == 640)
    }

    @Test func aCorrectionThePageCouldNotMakeIsMadeAgainWhenTheContentGrowsBack() {
        // Review G1 P1: the page was short, so the offset stayed at 0; when it is tall again the same rows ask again.
        var k = ScrollAnchorKeeper()
        _ = k.layout(fiveRows(), offset: 0)
        k.scrolled(to: 640)
        #expect(k.layout(fiveRows(), offset: 0) == 640) // clamped by the short page: the offset is still 0
        #expect(k.layout(fiveRows(), offset: 0) == 640) // the page grew back and asks the keeper once more
        #expect(k.layout(fiveRows(), offset: 640) == nil)
    }

    @Test func aCorrectionToTheTopKeepsTheHold() {
        var k = ScrollAnchorKeeper()
        _ = k.layout(fiveRows(), offset: 0)
        k.scrolled(to: 420)
        #expect(k.layout(fiveRows(shiftedBy: -900), offset: 420) == 0)
        #expect(k.hold?.id == "r1")
    }

    @Test func aLayoutWithNoRowsKeepsTheHold() {
        var k = ScrollAnchorKeeper()
        _ = k.layout(fiveRows(), offset: 0)
        k.scrolled(to: 640)
        #expect(k.layout([], offset: 0) == nil)
        #expect(k.hold?.id == "r3")
        #expect(k.layout(fiveRows(), offset: 0) == 640)
    }

    @Test func aScrollWhileNoRowsAreDrawnKeepsTheHold() {
        var k = ScrollAnchorKeeper()
        _ = k.layout(fiveRows(), offset: 0)
        k.scrolled(to: 640)
        _ = k.layout([], offset: 640)
        k.scrolled(to: 300) // UIKit clamping the offset of a page with nothing on it
        #expect(k.hold?.id == "r3")
    }

    @Test func theRidersOwnScrollToTheTopStillDropsTheHold() {
        var k = ScrollAnchorKeeper()
        _ = k.layout(fiveRows(), offset: 0)
        k.scrolled(to: 640)
        k.scrolled(to: 0)
        #expect(k.hold == nil)
        #expect(k.layout(fiveRows(shiftedBy: 300), offset: 0) == nil)
    }

    @Test func theHeldRowAndTheNextOnesLeaveTogetherAndTheNearestSurvivorTakesTheirPlace() {
        // The row at the rider's edge departs with the next one; the board refilled below. Never the top.
        var k = ScrollAnchorKeeper()
        _ = k.layout(fiveRows(), offset: 0)
        k.scrolled(to: 600) // r2 at the edge
        let after = [ScrollAnchorRow(id: "r0", minY: 400, maxY: 500), ScrollAnchorRow(id: "r1", minY: 500, maxY: 600),
                     ScrollAnchorRow(id: "r4", minY: 600, maxY: 700)]
        #expect(k.layout(after, offset: 600) == nil) // r4 is where r2 was
        #expect(k.hold?.id == "r4")
    }
}

@Suite struct ScrollOffsetJudgeK17bTests {
    @Test func aDragIsTheRidersAtOnce() {
        var j = ScrollOffsetJudge()
        j.layoutHappened(at: 10)
        #expect(j.offsetMoved(at: 10.01, riderDriven: true) == .rider)
    }

    @Test func anOffsetChangeRightAfterALayoutIsTheScrollViewsOwn() {
        // SwiftUI rebuilt the content and the offset went to the top in the same pass.
        var j = ScrollOffsetJudge()
        j.layoutHappened(at: 10)
        #expect(j.offsetMoved(at: 10.05, riderDriven: false) == .machine)
    }

    @Test func anOffsetChangeJustBeforeTheLayoutIsTheScrollViewsOwnToo() {
        // The offset event comes first and the content size follows in the same pass.
        var j = ScrollOffsetJudge()
        #expect(j.offsetMoved(at: 10, riderDriven: false) == nil)
        j.layoutHappened(at: 10.05)
        #expect(j.settle(at: 10 + ScrollOffsetJudge.window + 0.01) == .machine)
    }

    @Test func anOffsetChangeWithNoLayoutAroundItIsTheRidersAfterTheWindow() {
        // VoiceOver focus or a status-bar tap: not a drag, and nothing laid out around it.
        var j = ScrollOffsetJudge()
        #expect(j.offsetMoved(at: 50, riderDriven: false) == nil)
        #expect(j.settle(at: 50.01) == nil) // too early
        #expect(j.settle(at: 50 + ScrollOffsetJudge.window + 0.01) == .rider)
        #expect(j.settle(at: 51) == nil)    // one verdict per move
    }

    @Test func aLayoutDoesNotSwallowTheNextRealScroll() {
        // Review B1: the old flag set by a content-size change ate the next offset event, whatever it was.
        var j = ScrollOffsetJudge()
        j.layoutHappened(at: 10)
        #expect(j.offsetMoved(at: 12, riderDriven: true) == .rider)
        #expect(j.offsetMoved(at: 13, riderDriven: false) == nil)
        #expect(j.settle(at: 13 + ScrollOffsetJudge.window + 0.01) == .rider)
    }

    @Test func aLaterMoveReplacesAnEarlierPendingOne() {
        var j = ScrollOffsetJudge()
        #expect(j.offsetMoved(at: 50, riderDriven: false) == nil)
        #expect(j.offsetMoved(at: 50.2, riderDriven: false) == nil)
        #expect(j.settle(at: 50.2 + 0.1) == nil) // the window runs from the last move
        #expect(j.settle(at: 50.2 + ScrollOffsetJudge.window + 0.01) == .rider)
    }
}
