import Application
import SwiftUI

// A143: transparent edge strips on the trip map band. A horizontal touch landing on a dead zone
// is not a subview touch of MKMapView, so MKMapView's gesture recognizers never fire for it;
// the outer UIScrollView's pan recognizer (an ancestor) still fires for vertical drags.

/// Width of each edge strip in points. Tested in MapScrollDeadZoneTests.
public enum MapDeadZone {
    public static let edgeWidth: CGFloat = 30
    /// Trailing inset for the Re-centre button. Must be >= edgeWidth so no part of the button sits
    /// under the dead zone UIView; the dead zone overlay is placed in TripMapBand above ChassisMap in Z-order.
    public static let reCentreButtonInset: CGFloat = edgeWidth
}

#if canImport(UIKit)
import UIKit

/// A transparent UIView strip at the map band's left or right edge. Being a sibling of MKMapView
/// (not a subview), touches on it are not delivered to the map's gesture recognizers.
public struct MapScrollDeadZone: UIViewRepresentable {
    /// Returns the UIView that makeUIView produces. Exposed so tests can use the real factory.
    public static func makeDeadZoneView() -> UIView {
        let v = UIView()
        v.backgroundColor = .clear
        v.isOpaque = false
        return v
    }

    public func makeUIView(context: Context) -> UIView { MapScrollDeadZone.makeDeadZoneView() }

    public func updateUIView(_ uiView: UIView, context: Context) {}
}
#endif
