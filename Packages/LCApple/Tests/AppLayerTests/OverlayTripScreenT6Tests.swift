@testable import Presentation
@testable import Application
import Domain
import AppKit
import SwiftUI
import Testing

// Port defect 3 (picture walk 2, 10 Dec): the trip overlay is its own window with its own SwiftUI tree, so the trip screen
// the app wires must reach it explicitly. With the screen only in the main window's environment (T3b's split) the overlay
// drew its placeholder on every trip phase. Red before: the overlay took no screen and read an environment it never had.
@Suite("T6 defect 3: the overlay draws the wired trip screen")
@MainActor
struct OverlayTripScreenT6Tests {
    @Test func theOverlayDrawsTheScreenItIsGiven() async {
        let fixture = FixtureTripSession(TripFixture(qaPhase: .onBoard), now: Date(timeIntervalSince1970: 1_761_350_400))
        let root = TripRoot(session: { fixture }, isEnabled: { true }, opensAtLaunch: true, now: { Date(timeIntervalSince1970: 1_761_350_400) })
        // R-INT (10 Dec, first run of this test): the screen opens at launch only once the hook's `.task` has resumed the
        // trip (`TripRoot.resumeOnce`); the test hosts the overlay alone, so it resumes the trip itself, as the hook does.
        await root.resumeOnce()
        var drawn = 0
        let screen: TripScreenFactory = { _, _, _ in drawn += 1; return AnyView(Text("wired")) }
        let host = NSHostingView(rootView: RootOverlayContent(root: root, regions: OverlayRegions(), screen: screen))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 390, height: 844), styleMask: [.titled], backing: .buffered, defer: false)
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        #expect(root.showsTripScreen, "the fixture opens the trip screen at launch")
        #expect(drawn > 0, "the overlay drew the wired trip screen, not its placeholder")
    }
}
