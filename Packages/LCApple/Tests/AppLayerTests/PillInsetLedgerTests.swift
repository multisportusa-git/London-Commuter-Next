import CoreGraphics
@testable import Application
@testable import Presentation
@testable import LookFeature
@testable import Composition
import Foundation
import Testing

// R37 (Change 130), review fixes: the bookkeeping that adds the pill's inset to a view controller and puts the
// controller's own value back. Driven through a fake target (a class with a settable value) because the real one is a
// UIViewController, which `swift test` on the Mac does not have.

@MainActor
private final class FakeTarget: InsetTarget {
    var additionalTopInset: CGFloat
    init(_ own: CGFloat = 0) { additionalTopInset = own }
}

@Suite("R37: the inset ledger and applier")
@MainActor
struct PillInsetLedgerTests {
    @Test func theTargetsOwnValueIsKeptAndRestoredExactly() {
        let ledger = InsetLedger()
        let vc = FakeTarget(10)
        #expect(ledger.apply(60, to: vc) && vc.additionalTopInset == 70)
        #expect(!ledger.apply(60, to: vc) && vc.additionalTopInset == 70, "applying again is idempotent: it never compounds")
        #expect(ledger.apply(84, to: vc) && vc.additionalTopInset == 94, "the prior is added to once, not to the last value")
        #expect(ledger.restoreAll().count == 1 && vc.additionalTopInset == 10, "back to its own value, exactly")
        #expect(ledger.isEmpty)
    }

    @Test func aZeroWantedInsetTouchesNothingThatWasNeverInset() {
        let ledger = InsetLedger()
        let vc = FakeTarget(10)
        #expect(!ledger.apply(0, to: vc) && vc.additionalTopInset == 10 && ledger.isEmpty)
        #expect(ledger.restoreAll().isEmpty && vc.additionalTopInset == 10)
    }

    @Test func aTargetHiddenMeanwhileIsRestoredWhenTheInsetDropsToZero() {
        let applier = PillInsetApplier()
        let visible = FakeTarget(0)
        let soonHidden = FakeTarget(3)
        applier.sync([(visible, 60), (soonHidden, 60)])
        #expect(visible.additionalTopInset == 60 && soonHidden.additionalTopInset == 63)
        // The second window is hidden: only the first is still wanted when the pill goes.
        applier.sync([(visible, 0)])
        #expect(visible.additionalTopInset == 0)
        #expect(soonHidden.additionalTopInset == 3, "a hidden window must not keep a stale inset")
        #expect(applier.ledger.isEmpty)
        applier.sync([])   // nothing wanted at all (the host window is gone): still nothing left behind
        #expect(applier.ledger.isEmpty)
    }

    @Test func aSwappedControllerNeverInheritsAnotherOnesPrior() {
        let applier = PillInsetApplier()
        let first = FakeTarget(5)
        applier.sync([(first, 60)])
        #expect(first.additionalTopInset == 65)
        let second = FakeTarget(0)               // the window got a new root controller
        applier.sync([(second, 60)])
        #expect(second.additionalTopInset == 60, "its own prior (0), not the first one's 5")
        applier.sync([])
        #expect(first.additionalTopInset == 5 && second.additionalTopInset == 0)
    }

    @Test func aReusedAddressIsToldApartByIdentity() {
        let ledger = InsetLedger()
        var vc: FakeTarget? = FakeTarget(7)
        if let vc { _ = ledger.apply(60, to: vc) }
        vc = nil                                 // deallocated: the entry's weak reference is nil
        let fresh = FakeTarget(2)
        _ = ledger.apply(60, to: fresh)
        #expect(fresh.additionalTopInset == 62)
        #expect(ledger.restoreAll().count == 1 && fresh.additionalTopInset == 2)
    }

    @Test func reapplyingTheSameInsetChangesNothingAndNeedsNoRelayout() {
        let applier = PillInsetApplier()
        let vc = FakeTarget(0)
        #expect(applier.sync([(vc, 60)]).count == 1)
        #expect(applier.sync([(vc, 60)]).isEmpty, "a window appearing re-applies: idempotent")
        #expect(applier.sync([(vc, 60)]).isEmpty && vc.additionalTopInset == 60)
    }

    @Test func eachWindowGetsItsOwnAmount() {
        let applier = PillInsetApplier()
        let portrait = FakeTarget(0), landscape = FakeTarget(0)
        applier.sync([(portrait, 60), (landscape, 17)])
        #expect(portrait.additionalTopInset == 60 && landscape.additionalTopInset == 17)
    }
}
