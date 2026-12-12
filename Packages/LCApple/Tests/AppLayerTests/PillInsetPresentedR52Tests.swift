import CoreGraphics
@testable import Application
@testable import Presentation
@testable import LookFeature
@testable import Composition
import Foundation
import Testing

// R52: the On board pill covered the top of presented sheets (the Commute station picker, route setup) because only the
// host window's root controller carried the pill's space. Presented controllers now carry it too, through the same ledger.

@MainActor
private final class SheetTarget: InsetTarget {
    var additionalTopInset: CGFloat
    init(_ own: CGFloat = 0) { additionalTopInset = own }
}

@Suite("R52: the pill's space on presented sheets")
@MainActor
struct PillInsetPresentedR52Tests {
    private func cand(_ t: SheetTarget, top: CGFloat) -> PresentedInsetCandidate { .init(target: t, contentTop: top) }

    @Test func aSheetStartingUnderThePillGetsTheRestOfTheSpace() {
        let root = SheetTarget(), sheet = SheetTarget()
        // pill bottom + spacing = 104; the root already clears 59, so it carries 45; a page sheet's content starts at 54.
        let wanted = PillInsetApplier.wanted(root: root, rootExtra: 45, pillEdge: 104, presented: [cand(sheet, top: 54)])
        let applier = PillInsetApplier()
        applier.sync(wanted)
        #expect(root.additionalTopInset == 45)
        #expect(sheet.additionalTopInset == 50, "104 - 54: the sheet's title bar starts below the pill")
    }

    @Test func aSheetAlreadyBelowThePillIsLeftAlone() {
        let sheet = SheetTarget(4)
        let wanted = PillInsetApplier.wanted(root: SheetTarget(), rootExtra: 45, pillEdge: 104, presented: [cand(sheet, top: 120)])
        PillInsetApplier().sync(wanted)
        #expect(sheet.additionalTopInset == 4)
    }

    @Test func noPillMeansNothingIsWantedAnywhere() {
        let sheet = SheetTarget()
        let wanted = PillInsetApplier.wanted(root: SheetTarget(), rootExtra: 0, pillEdge: 0, presented: [cand(sheet, top: 54)])
        #expect(wanted.isEmpty)
    }

    @Test func aFractionalGapIsRoundedUp() {
        let sheet = SheetTarget()
        let wanted = PillInsetApplier.wanted(root: nil, rootExtra: 0, pillEdge: 103.2, presented: [cand(sheet, top: 54)])
        PillInsetApplier().sync(wanted)
        #expect(sheet.additionalTopInset == 50, "49.2 rounds up to 50: never a hairline of overlap")
    }

    @Test func aSheetThatLeavesIsPutBackAndItsOwnValueKept() {
        let applier = PillInsetApplier()
        let root = SheetTarget(), sheet = SheetTarget(6)
        applier.sync(PillInsetApplier.wanted(root: root, rootExtra: 45, pillEdge: 104, presented: [cand(sheet, top: 54)]))
        #expect(sheet.additionalTopInset == 56)
        applier.sync(PillInsetApplier.wanted(root: root, rootExtra: 45, pillEdge: 104, presented: []))
        #expect(sheet.additionalTopInset == 6, "dismissed (and maybe reused): back to its own value")
        #expect(root.additionalTopInset == 45)
    }

    @Test func thePillClosingPutsEverythingBack() {
        let applier = PillInsetApplier()
        let root = SheetTarget(), a = SheetTarget(), b = SheetTarget()
        applier.sync(PillInsetApplier.wanted(root: root, rootExtra: 45, pillEdge: 104, presented: [cand(a, top: 54), cand(b, top: 54)]))
        #expect(a.additionalTopInset == 50 && b.additionalTopInset == 50, "nested presentations are both covered")
        applier.sync(PillInsetApplier.wanted(root: root, rootExtra: 0, pillEdge: 0, presented: [cand(a, top: 54), cand(b, top: 54)]))
        #expect(root.additionalTopInset == 0 && a.additionalTopInset == 0 && b.additionalTopInset == 0)
        #expect(applier.ledger.isEmpty)
    }

    @Test func aSheetPresentedAfterThePillAppearedIsCaughtOnTheNextSync() {
        let applier = PillInsetApplier()
        let root = SheetTarget(), sheet = SheetTarget()
        applier.sync(PillInsetApplier.wanted(root: root, rootExtra: 45, pillEdge: 104, presented: []))
        #expect(sheet.additionalTopInset == 0)
        applier.sync(PillInsetApplier.wanted(root: root, rootExtra: 45, pillEdge: 104, presented: [cand(sheet, top: 54)]))
        #expect(sheet.additionalTopInset == 50)
        #expect(applier.sync(PillInsetApplier.wanted(root: root, rootExtra: 45, pillEdge: 104, presented: [cand(sheet, top: 54)])).isEmpty,
                "the content top is net of the inset already added, so nothing compounds")
    }

    @Test func thePillEdgeChangingWhileASheetStaysUpResizesTheSheetsInset() {
        let applier = PillInsetApplier()
        let root = SheetTarget(), sheet = SheetTarget(6)
        applier.sync(PillInsetApplier.wanted(root: root, rootExtra: 45, pillEdge: 104, presented: [cand(sheet, top: 54)]))
        #expect(sheet.additionalTopInset == 56)
        // Larger text or rotation: the pill is taller (edge 140) or shorter (edge 80); the sheet's own top (net of our inset) is unchanged.
        applier.sync(PillInsetApplier.wanted(root: root, rootExtra: 81, pillEdge: 140, presented: [cand(sheet, top: 54)]))
        #expect(sheet.additionalTopInset == 92, "own 6 + (140 - 54): the prior is added to once, never compounded")
        applier.sync(PillInsetApplier.wanted(root: root, rootExtra: 21, pillEdge: 80, presented: [cand(sheet, top: 54)]))
        #expect(sheet.additionalTopInset == 32)
        // The pill now ends above the sheet's content: the sheet is put back to its own value.
        applier.sync(PillInsetApplier.wanted(root: root, rootExtra: 1, pillEdge: 50, presented: [cand(sheet, top: 54)]))
        #expect(sheet.additionalTopInset == 6)
    }
}
