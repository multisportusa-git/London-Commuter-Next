import CoreFoundation
@testable import Presentation
@testable import Application
import Testing
#if canImport(UIKit)
import UIKit
#endif

// A143: the left and right edge strips on the trip map band. A horizontal drag into
// a dead zone is not seen by MKMapView (the dead zone is a sibling UIView, not a subview),
// so the outer UIScrollView handles it and the screen scrolls past the map without panning it.
@Suite("A143: map scroll dead zone width")
struct MapScrollDeadZoneTests {
    @Test func deadZoneWidthIsAbout30Points() {
        let w = MapDeadZone.edgeWidth
        #expect(w >= 28 && w <= 32, "expected ~30 pt dead zone, got \(w)")
    }

    // Finding 1 (f2): the Re-centre button is at Space.s (8 pt) from trailing, inside the 30 pt dead zone.
    // The dead zone overlay in TripMapBand sits above ChassisMap in Z-order, so its hitTest swallows taps
    // on the button. The button's trailing inset must be >= edgeWidth to clear the dead zone entirely.
    @Test func reCentreButtonInsetClearsDeadZone() {
        #expect(MapDeadZone.reCentreButtonInset >= MapDeadZone.edgeWidth,
                "Re-centre button trailing inset (\(MapDeadZone.reCentreButtonInset) pt) must be >= dead zone width (\(MapDeadZone.edgeWidth) pt)")
    }

    // Finding 2: the dead zone UIView intercepts touches inside the strip width.
    // Uses the real factory so this test fails if makeUIView changes behaviour.
    #if canImport(UIKit)
    @Test func touchesInsideStripAreIntercepted() {
        let view = MapScrollDeadZone.makeDeadZoneView()
        view.frame = CGRect(x: 0, y: 0, width: MapDeadZone.edgeWidth, height: 240)
        let hit = view.hitTest(CGPoint(x: MapDeadZone.edgeWidth / 2, y: 120), with: nil)
        #expect(hit === view, "dead zone view must intercept touches inside the strip")
    }
    #endif
}
