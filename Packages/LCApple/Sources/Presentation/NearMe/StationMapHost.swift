import Application
#if canImport(UIKit)
import Domain
import MapKit
import SwiftUI
import UIKit

// Change 252b (lane N): the Stations map. A plain MKMapView so the lock gate in the overlay window finds it and holds its
// gestures; the host never enables or disables them. The markers, the rider's dot and the pin are SwiftUI drawn over the
// map from the region this host reports (so they take the theme's tokens, scale with the text and speak to VoiceOver);
// the camera is framed from `NearMeModel.framePoints` whenever `framingRevision` changes and again when the view is
// resized, until the rider takes the map. Nothing here moves the camera while the app is locked.

struct StationMapHost: UIViewRepresentable {
    let framing: NearMeModel.Framing
    let framingRevision: Int
    /// The selected station: the camera follows it only once it drifts toward the edge (margin 0.22).
    let selected: NearMeCoordinate?
    let selectionToken: String?
    let locked: Bool
    let appleTransit: Bool
    /// Bumped by the locate button.
    let recentreCount: Int
    @Binding var state: StationMapState
    var onUserMoved: () -> Void
    var onLongPress: (NearMeCoordinate) -> Void
    @Environment(\.colorScheme) private var scheme

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> MKMapView {
        let map = NearMeMapView()
        map.delegate = context.coordinator
        map.showsCompass = true
        map.showsUserLocation = false
        map.isRotateEnabled = false
        map.isPitchEnabled = false
        map.mapType = .mutedStandard
        map.pointOfInterestFilter = .excludingAll
        context.coordinator.attach(map)
        return map
    }

    func updateUIView(_ map: MKMapView, context: Context) {
        map.overrideUserInterfaceStyle = scheme == .dark ? .dark : .light
        map.pointOfInterestFilter = appleTransit ? MKPointOfInterestFilter(including: [.publicTransport]) : .excludingAll
        let c = context.coordinator
        c.report = { new in if new != state { state = new } }
        c.onUserMoved = onUserMoved
        c.onLongPress = onLongPress
        c.update(framing: framing, revision: framingRevision, selected: selected, selectionToken: selectionToken,
                 locked: locked, recentreCount: recentreCount)
    }

    static func dismantleUIView(_ map: MKMapView, coordinator: Coordinator) { coordinator.detach() }

    final class NearMeMapView: MKMapView {
        var onLayout: (() -> Void)?
        override func layoutSubviews() { super.layoutSubviews(); onLayout?() }
    }

    @MainActor
    final class Coordinator: NSObject, MKMapViewDelegate, UIGestureRecognizerDelegate {
        private weak var map: NearMeMapView?
        var report: (StationMapState) -> Void = { _ in }
        var onUserMoved: () -> Void = {}
        var onLongPress: (NearMeCoordinate) -> Void = { _ in }
        private var points: [NearMeCoordinate] = []
        private var riderCentred = false
        private var seenRevision: Int?
        private var seenRecentre = 0
        private var seenSelection: String?
        private var lastFitSize: CGSize = .zero
        private var userTookMap = false
        private var lastRecentre = Date.distantPast
        private var locked = false
        /// A framing or locate that arrived while locked: applied on the first update or layout after unlock.
        private var pendingFit = false

        func attach(_ map: NearMeMapView) {
            self.map = map
            map.onLayout = { [weak self] in self?.layoutChanged() }
            let pan = UIPanGestureRecognizer(target: self, action: #selector(handleMove(_:)))
            let pinch = UIPinchGestureRecognizer(target: self, action: #selector(handleMove(_:)))
            for g in [pan, pinch] as [UIGestureRecognizer] {
                g.delegate = self
                g.cancelsTouchesInView = false
                map.addGestureRecognizer(g)
            }
            let press = UILongPressGestureRecognizer(target: self, action: #selector(handlePress(_:)))
            press.minimumPressDuration = 0.5
            press.delegate = self
            map.addGestureRecognizer(press)
        }

        func detach() { map?.onLayout = nil; map = nil }

        nonisolated func gestureRecognizer(_ g: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { true }

        /// A move counts as the rider's only if the map itself was free to move (the lock holds its gestures).
        @objc private func handleMove(_ g: UIGestureRecognizer) {
            guard g.state == .began, let map else { return }
            let free = g is UIPanGestureRecognizer ? map.isScrollEnabled : map.isZoomEnabled
            guard free, !locked else { return }
            userTookMap = true
            onUserMoved()
        }

        @objc private func handlePress(_ g: UILongPressGestureRecognizer) {
            guard g.state == .began, let map, map.isScrollEnabled, !locked else { return }
            let c = map.convert(g.location(in: map), toCoordinateFrom: map)
            let point = NearMeCoordinate(latitude: c.latitude, longitude: c.longitude)
            if point.isValid { onLongPress(point) }
        }

        func update(framing: NearMeModel.Framing, revision: Int, selected: NearMeCoordinate?, selectionToken: String?,
                    locked: Bool, recentreCount: Int) {
            guard let map else { return }
            self.locked = locked
            points = framing.points
            riderCentred = framing.riderCentred
            let newFraming = seenRevision != revision
            let recentred = recentreCount != seenRecentre
            if newFraming || recentred {
                seenRevision = revision
                seenRecentre = recentreCount
                userTookMap = false
                lastRecentre = Date()
                if locked { pendingFit = true } else { pendingFit = false; fit(animated: !newFraming || recentred) }
            } else if !locked, pendingFit {
                pendingFit = false
                fit(animated: true)
            }
            // A newly picked station pans into view only when it is toward the edge, never while locked or just after re-centring.
            if selectionToken != seenSelection {
                seenSelection = selectionToken
                if !locked, let selected, Date().timeIntervalSince(lastRecentre) > 2, selected.isValid,
                   NearMeFollow.needsPan(selected, in: Self.region(of: map), margin: 0.22) {
                    map.setCenter(CLLocationCoordinate2D(latitude: selected.latitude, longitude: selected.longitude), animated: true)
                }
            }
            // No report from here: this runs inside SwiftUI's view update, and the map's own region and layout callbacks report.
        }

        private func layoutChanged() {
            guard let map, map.bounds.size != lastFitSize else { return }
            // Re-fit on resize until the rider takes the map, so the same points and size always give the same picture.
            if locked { pendingFit = pendingFit || !userTookMap } else if !userTookMap || pendingFit { pendingFit = false; fit(animated: false) }
            reportState(map)
        }

        private func fit(animated: Bool) {
            guard let map, map.bounds.width > 0, map.bounds.height > 0 else { return }
            lastFitSize = map.bounds.size
            let minSpan = riderCentred ? 0.002 : 0.01
            let base = NearMeFit.region(for: points, padding: riderCentred ? 1.0 : 1.45, minSpan: minSpan)
            let r = base.fitted(toViewWidth: Double(map.bounds.width), height: Double(map.bounds.height))
            map.setRegion(MKCoordinateRegion(center: CLLocationCoordinate2D(latitude: r.latitude, longitude: r.longitude),
                                             span: MKCoordinateSpan(latitudeDelta: r.latitudeDelta, longitudeDelta: r.longitudeDelta)),
                          animated: animated)
        }

        static func region(of map: MKMapView) -> GeoRegion {
            let r = map.region
            return GeoRegion(latitude: r.center.latitude, longitude: r.center.longitude,
                             latitudeDelta: r.span.latitudeDelta, longitudeDelta: r.span.longitudeDelta)
        }

        private func reportState(_ map: MKMapView) {
            guard map.bounds.width > 0, map.bounds.height > 0 else { return }
            report(StationMapState(region: Self.region(of: map), size: map.bounds.size))
        }

        func mapViewDidChangeVisibleRegion(_ map: MKMapView) { reportState(map) }
    }
}
#endif
