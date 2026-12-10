import Presentation
import Application
import Domain
import CoreLocation
import MapKit
import QuartzCore
import SwiftUI
import UIKit

// The Route tracker's map, on MapKit's own view (Change 50).
//
// JB's field notes, route 486, 2026-10-11 17:36-17:54:
// 1. The grey trail behind the bus "pulsates with a red hue" every time the
//    bus moves. Cause: SwiftUI's Map rebuilt the grey trail as a new overlay
//    every second, on top of the red route; MapKit removes the old overlay
//    before the new one has drawn, so the red underneath flashed through.
//    Here there is ONE route overlay for the life of the screen. Its
//    renderer draws grey up to the bus and the line colour after it, and is
//    only asked to redraw - nothing is ever removed and re-added.
// 2. The bus moved once a second, stalling and jumping. Here a display link
//    steps `MotionDriver` (CommuterCore) every frame and moves the marker,
//    the trail split and the final-approach chevrons with it.
// 3. Final approach (JB 17:54): Apple-style chevrons flowing along the line,
//    the last stretch 25% wider and radiating towards the last stop (JB
//    18:48), the bus always in its standard colours (JB 18:48), a red halo
//    radiating from the last stop, and a black outline on its bubble.

/// One stop marker as the screen wants it drawn.
struct TrackerStopMark: Equatable {
    let id: Int
    let coordinate: CLLocationCoordinate2D
    let name: String
    let role: StopRole
    let progress: StopProgress
    let showBubble: Bool
    let bubbleBelow: Bool
    /// The last stop on final approach / arrival: radiating red halo.
    let attention: Bool
    let lastStop: Bool
    /// The stop's own line colour (a journey has several, Change 57); nil
    /// for the map's single line.
    var lineColor: UIColor? = nil
    /// What is at the stop for VoiceOver ("bus", "train"...; R392).
    var noun = "train"

    static func == (a: Self, b: Self) -> Bool {
        a.id == b.id && a.coordinate.latitude == b.coordinate.latitude && a.coordinate.longitude == b.coordinate.longitude
            && a.name == b.name && a.role == b.role && a.progress == b.progress && a.showBubble == b.showBubble
            && a.bubbleBelow == b.bubbleBelow && a.attention == b.attention && a.lastStop == b.lastStop
            && a.lineColor == b.lineColor && a.noun == b.noun
    }
}

/// Holds the smooth motion between SwiftUI's once-a-second evidence and
/// the map's frames. A plain reference so per-frame steps don't redraw
/// SwiftUI.
@MainActor
final class TrackerMotion: ObservableObject {
    var driver = MotionDriver()
    /// The latest track (for geometry, stops, phase) the map draws from.
    var track: RouteTrack?
    /// Where the last evidence came from (estimate, TfL live, rider GPS).
    var source: TrackSource?
    /// TfL's live figures have been seen at least once on this screen.
    var hadLive = false
    /// The direction the last track ran the sequence in (rail can flip).
    var reversed: Bool?
    /// When the rider last touched the map or the list: following and
    /// auto-scroll wait 20 s after it. Not SwiftUI state, so a gesture
    /// doesn't redraw the screen every frame.
    var lastTouch = Date.distantPast
    /// DEBUG `-qaTrainOffset`: the screen's clock runs this far ahead, and
    /// the map's frames must use the same clock as the evidence.
    var clockOffset: TimeInterval = 0
    /// What placed the vehicle at the last tick (Change 160, R120): the rider's GPS, a carry, or TfL.
    var basis: VehicleMapPosition.Basis?
    /// Whether the camera follows the bus (Change 160, R131). Not published: the map reads it every frame.
    var follow = MapFollowState()
    /// The Re-centre button (R131): published, so the screen shows it; it changes only on a pan or a tap.
    @Published var showsRecentre = false

    /// Re-centre tapped: follow again from the next frame.
    func recentre() {
        follow.recentre()
        showsRecentre = false
    }
}

struct RouteTrackerMap: UIViewRepresentable {
    let track: RouteTrack
    let motion: TrackerMotion
    let stops: [TrackerStopMark]
    let lineColor: UIColor
    let passedColor: UIColor
    let casingColor: UIColor
    let isDark: Bool
    let vehicleSymbol: String
    let vehicleLineColor: Color
    /// The rider is on this vehicle (Change 160, R121): within ~30 m their dot becomes a halo round the glyph.
    var riderOnBoard = false
    /// The rider's latest fix, from the app's location source (UI review, 10 Dec: the view no longer reads MapKit's own
    /// user location; the map still draws its dot).
    var rider: LocationFix? = nil
    /// "Bus" / "Train", for VoiceOver.
    var vehicleNoun = "Bus"
    /// Frame the first view on these.
    let initialFocus: [CLLocationCoordinate2D]
    /// When the map comes to rest (for the bubble layout). Called after
    /// the current update, never during it.
    var onRegionChange: (MKCoordinateRegion) -> Void

    /// The map's part not under the headline pill and the sheet: framing and following keep things inside it.
    static let visibleInsets = UIEdgeInsets(top: 44, left: 36, bottom: 96, right: 36)

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> MKMapView {
        let map = MKMapView(frame: .zero)
        map.delegate = context.coordinator
        let config = MKStandardMapConfiguration(elevationStyle: .flat, emphasisStyle: .muted)
        config.pointOfInterestFilter = .excludingAll
        map.preferredConfiguration = config
        map.showsUserLocation = true
        map.showsCompass = false
        map.isPitchEnabled = false
        map.overrideUserInterfaceStyle = isDark ? .dark : .light
        context.coordinator.attach(map)
        return map
    }

    func updateUIView(_ map: MKMapView, context: Context) {
        context.coordinator.parent = self
        map.overrideUserInterfaceStyle = isDark ? .dark : .light
        context.coordinator.apply(track: track, to: map)
    }

    static func dismantleUIView(_ map: MKMapView, coordinator: Coordinator) {
        coordinator.detach()
    }

    // MARK: - Coordinator

    @MainActor
    final class Coordinator: NSObject, MKMapViewDelegate, UIGestureRecognizerDelegate {
        var parent: RouteTrackerMap
        private weak var map: MKMapView?
        private var link: CADisplayLink?

        private var routeOverlay: TrackerRouteOverlay?
        private var routeRenderer: TrackerRouteRenderer?
        private var stopAnnotations: [Int: TrackerAnnotation] = [:]
        private var stopModels: [Int: TrackerStopMark] = [:]
        private let vehicle = TrackerAnnotation(kind: .vehicle)
        private var vehicleAdded = false
        private var vehicleState: (phase: VehiclePhase, heading: Int, nose: Int, inverted: Bool, halo: Bool)?
        private var chevrons: [TrackerAnnotation] = []
        private var framed = false
        private var zoomedForFinal = false
        private var lastFollowCheck = Date.distantPast
        private var styleKey = ""
        private var lastDrawn: Double?
        /// R121: the rider's blue dot, or the halo round the glyph.
        private var riderStyle: RiderMarker.Style = .dot
        /// R122: the camera heading the stop markers' nearside offsets were worked out for (nil: work them out).
        private var stopOffsetHeading: Double?

        init(_ parent: RouteTrackerMap) { self.parent = parent }

        func attach(_ map: MKMapView) {
            self.map = map
            // Touch tracking without stealing the map's own gestures.
            for recognizer in [UIPanGestureRecognizer(), UIPinchGestureRecognizer(), UIRotationGestureRecognizer()] as [UIGestureRecognizer] {
                recognizer.addTarget(self, action: #selector(touched(_:)))
                recognizer.delegate = self
                recognizer.cancelsTouchesInView = false
                map.addGestureRecognizer(recognizer)
            }
            // Through a weak proxy: the link never keeps this alive.
            let link = CADisplayLink(target: TrackerLinkProxy(self), selector: #selector(TrackerLinkProxy.tick(_:)))
            link.preferredFrameRateRange = CAFrameRateRange(minimum: 30, maximum: 60, preferred: 60)
            link.add(to: .main, forMode: .common)
            self.link = link
        }

        func detach() {
            link?.invalidate()
            link = nil
        }

        nonisolated func gestureRecognizer(_ g: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { true }

        @objc private func touched(_ recognizer: UIGestureRecognizer) {
            if recognizer.state == .began || recognizer.state == .changed { parent.motion.lastTouch = AppAmbient.now() }
            // R131: a pan, pinch or turn by hand pauses following until Re-centre is tapped.
            if recognizer.state == .began {
                parent.motion.follow.userMoved()
                if !parent.motion.showsRecentre { parent.motion.showsRecentre = true }
            }
        }

        // MARK: Track updates (about once a second, from SwiftUI)

        func apply(track: RouteTrack, to map: MKMapView) {
            stopOffsetHeading = nil                                    // stops may have moved: offsets again
            // The road line: one overlay, replaced only if the line itself
            // changes (Apple's road arrives), never as the bus moves.
            let line = track.path.coordinates
            if routeOverlay == nil || routeOverlay!.signature != TrackerRouteOverlay.signature(line.map(\.cl)) {
                if let old = routeOverlay { map.removeOverlay(old) }
                let start = track.chainage.first ?? 0
                let overlay = TrackerRouteOverlay(coordinates: line.map(\.cl), cumulative: track.path.cumulative, start: start,
                                                  end: track.chainage.last ?? track.path.length,
                                                  finalStart: track.chainage.count > 1 ? track.chainage[track.chainage.count - 2] : start)
                routeOverlay = overlay
                routeRenderer = nil
                map.addOverlay(overlay, level: .aboveRoads)
            }
            routeRenderer?.style(line: parent.lineColor, passed: parent.passedColor, casing: parent.casingColor)

            // Light/dark or line colour changed: every marker is redrawn.
            let key = "\(parent.isDark)|\(parent.lineColor.description)"
            if key != styleKey {
                let restyle = !styleKey.isEmpty
                styleKey = key
                if restyle {
                    stopModels = [:]                                  // forces a re-host below
                    vehicleState = nil
                }
            }

            // Stops: only the ones whose look changed are redrawn.
            let wanted = Dictionary(uniqueKeysWithValues: parent.stops.map { ($0.id, $0) })
            for (id, annotation) in stopAnnotations where wanted[id] == nil {
                map.removeAnnotation(annotation)
                stopAnnotations[id] = nil
                stopModels[id] = nil
            }
            for (id, model) in wanted {
                if let annotation = stopAnnotations[id] {
                    if annotation.coordinate.latitude != model.coordinate.latitude || annotation.coordinate.longitude != model.coordinate.longitude {
                        annotation.coordinate = model.coordinate
                    }
                    if stopModels[id] != model {
                        stopModels[id] = model
                        (map.view(for: annotation) as? TrackerHostingAnnotationView)?.host(stopView(model))
                    }
                } else {
                    let annotation = TrackerAnnotation(kind: .stop(id))
                    annotation.coordinate = model.coordinate
                    stopAnnotations[id] = annotation
                    stopModels[id] = model
                    map.addAnnotation(annotation)
                }
            }

            if !vehicleAdded, track.vehicleCoordinate != nil {
                vehicle.coordinate = track.vehicleCoordinate!.cl
                map.addAnnotation(vehicle)
                vehicleAdded = true
            }

            // Frame once the map has its real size: framed while SwiftUI
            // still had it a sliver high, MapKit kept a street-level zoom
            // (seen on the phone 18:39).
            if !framed, map.bounds.width > 100, map.bounds.height > 100, map.window != nil {
                framed = true
                let points = parent.initialFocus.isEmpty ? line.map(\.cl) : parent.initialFocus
                frame(points, in: map, minSpan: 0.012, animated: false)
                reportRegion(map)
            }
        }

        /// Fits the points with room for the headline pill and the sheet
        /// that overlap the map's bottom edge, so the bus is never under them.
        private func frame(_ points: [CLLocationCoordinate2D], in map: MKMapView, minSpan: Double, animated: Bool) {
            let region = MapFit.region(for: points.map(\.domain), padding: 1.0, minSpan: minSpan)
            let a = MKMapPoint(CLLocationCoordinate2D(latitude: region.center.latitude + region.span.latitudeDelta / 2,
                                                      longitude: region.center.longitude - region.span.longitudeDelta / 2))
            let b = MKMapPoint(CLLocationCoordinate2D(latitude: region.center.latitude - region.span.latitudeDelta / 2,
                                                      longitude: region.center.longitude + region.span.longitudeDelta / 2))
            let rect = MKMapRect(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(a.x - b.x), height: abs(a.y - b.y))
            map.setVisibleMapRect(rect, edgePadding: RouteTrackerMap.visibleInsets, animated: animated)
        }

        private func stopView(_ m: TrackerStopMark) -> AnyView {
            AnyView(
                StopMarkView(name: m.name, role: m.role, progress: m.progress, lineColor: Color(parent.lineColor),
                             showBubble: m.showBubble, dark: parent.isDark, bubbleBelow: m.bubbleBelow, attention: m.attention,
                             lastStop: m.lastStop, noun: parent.vehicleNoun.lowercased())
                    .frame(width: 300, height: 120)
            )
        }

        private func vehicleMarker(phase: VehiclePhase, heading: Double?, nose: HeadingNose.Placement? = nil, inverted: Bool,
                                   halo: Bool) -> VehicleMarker {
            VehicleMarker(symbol: parent.vehicleSymbol, lineColor: parent.vehicleLineColor, phase: phase,
                          heading: heading, nose: nose, inverted: inverted, riderHalo: halo, noun: parent.vehicleNoun)
        }

        /// Hosts the glyph in its annotation view, which is the one VoiceOver element for it (R121: "You're on this
        /// bus" with the halo).
        private func hostVehicle(_ view: TrackerHostingAnnotationView?, _ marker: VehicleMarker) {
            guard let view else { return }
            view.host(AnyView(marker.frame(width: 96, height: 96)))
            view.isAccessibilityElement = true
            view.accessibilityLabel = marker.label
        }

        /// R121: with the halo the MapKit blue dot is not drawn over the glyph; apart, it is drawn as usual.
        private func applyRiderDot(_ map: MKMapView) {
            map.view(for: map.userLocation)?.isHidden = riderStyle == .halo
        }

        /// Back to the plain blue dot (no halo).
        private func showRiderDot(_ map: MKMapView) {
            guard riderStyle != .dot else { return }
            riderStyle = .dot
            applyRiderDot(map)
        }

        /// R122: a marker on the line sits on its nearside too: the offset on screen for the line's bearing there.
        private func nearside(at chainage: Double, track: RouteTrack, cameraHeading: Double) -> CGPoint {
            guard let bearing = track.path.bearing(at: chainage),
                  let o = RouteOffset.screenOffset(heading: bearing - cameraHeading) else { return .zero }
            return CGPoint(x: o.x, y: o.y)
        }

        private func applyStopOffsets(track: RouteTrack, map: MKMapView, cameraHeading: Double) {
            for (id, annotation) in stopAnnotations {
                guard track.chainage.indices.contains(id),
                      let view = map.view(for: annotation) as? TrackerHostingAnnotationView else { continue }
                view.nearside = nearside(at: track.chainage[id], track: track, cameraHeading: cameraHeading)
            }
        }

        // MARK: Every display frame

        func frame() {
            // Off screen (another screen pushed on top, another tab): nothing to draw.
            guard let map, map.window != nil else { return }
            // No glyph drawn this frame: the rider's own blue dot comes back (a halo left on would hide it; review).
            guard let track = parent.motion.track else { showRiderDot(map); return }
            let now = AppAmbient.now().addingTimeInterval(parent.motion.clockOffset)
            guard let s = parent.motion.driver.frame(at: now), let point = track.path.point(at: s) else { showRiderDot(map); return }
            let cameraHeading = map.camera.heading

            // The bus (only when it has moved: each set re-lays out its view).
            if lastDrawn.map({ abs($0 - s) > 0.02 }) ?? true {
                vehicle.coordinate = point.cl
                lastDrawn = s
            }
            let phase = track.phase ?? .moving
            // Always the standard glyph: white plate, red outline, black
            // double-decker (JB 18:48, replacing the inverted final approach).
            let inverted = false
            let bearing = track.path.bearing(at: s).map { $0 - cameraHeading }
            let headingBucket = bearing.map { Heading.bucket($0) } ?? Int.min
            // R167: the nose on the route ahead at this zoom, not straight on past a bend.
            let nose = HeadingNose.placement(path: track.path, at: s, metresPerPoint: noseMetresPerPoint(map, at: point.cl),
                                             cameraHeading: cameraHeading)
            let noseBucket = noseKey(nose)

            // R121: the rider's dot, or a halo round the glyph (on board, within ~30 m, a good fresh fix).
            let rider = parent.rider
            let style = RiderMarker.style(onBoard: parent.riderOnBoard, rider: rider?.coordinate, accuracy: rider?.horizontalAccuracy,
                                          age: rider.map { AppAmbient.now().timeIntervalSince($0.timestamp) }, vehicle: point, previous: riderStyle)
            if style != riderStyle {
                riderStyle = style
                applyRiderDot(map)
            }
            let halo = style == .halo
            let vehicleView = map.view(for: vehicle) as? TrackerHostingAnnotationView
            if vehicleState == nil || vehicleState!.phase != phase || vehicleState!.heading != headingBucket
                || vehicleState!.nose != noseBucket || vehicleState!.inverted != inverted || vehicleState!.halo != halo {
                vehicleState = (phase, headingBucket, noseBucket, inverted, halo)
                hostVehicle(vehicleView, vehicleMarker(phase: phase, heading: bearing, nose: nose, inverted: inverted, halo: halo))
            }
            // R122: the glyph rides its direction's line, on the nearside.
            vehicleView?.nearside = nearside(at: s, track: track, cameraHeading: cameraHeading)
            if stopOffsetHeading.map({ abs($0 - cameraHeading) > 0.5 }) ?? true {
                stopOffsetHeading = cameraHeading
                applyStopOffsets(track: track, map: map, cameraHeading: cameraHeading)
            }

            // The trail: grey to the bus, line colour after it.
            routeRenderer?.setProgress(s, metresPerPoint: metresPerPoint(map))

            // Final approach: the last leg radiates towards the last stop.
            routeRenderer?.setPulse(phase == .finalApproach ? (now.timeIntervalSinceReferenceDate / TrackerRouteRenderer.pulsePeriod)
                .truncatingRemainder(dividingBy: 1) : nil)

            // Final approach: chevrons fixed on the last leg.
            updateChevrons(track: track, s: s, phase: phase, map: map, cameraHeading: cameraHeading)

            // Keep the bus on screen (once a second is plenty).
            if now.timeIntervalSince(lastFollowCheck) >= 1 {
                lastFollowCheck = now
                follow(point.cl, phase: phase, track: track, map: map)
            }
        }

        private func metresPerPoint(_ map: MKMapView) -> Double {
            let span = map.region.span.longitudeDelta * 111_320 * cos(map.region.center.latitude * .pi / 180)
            return span / max(Double(map.bounds.width), 1)
        }

        /// Final approach: three direction chevrons fixed on the road of the
        /// last stretch, like Apple Maps' route arrows. They don't move (JB
        /// 18:34: sliding small chevrons read as "a series of dots moving
        /// along the route"); each one goes once the bus has passed it.
        private func updateChevrons(track: RouteTrack, s: Double, phase: VehiclePhase, map: MKMapView, cameraHeading: Double) {
            let count = 3
            guard phase == .finalApproach, track.chainage.count > 1, let end = track.chainage.last else {
                if !chevrons.isEmpty { map.removeAnnotations(chevrons); chevrons = [] }
                return
            }
            let start = track.chainage[track.chainage.count - 2]
            let places = (1...count).map { start + (end - start) * Double($0) / Double(count + 1) }
            if chevrons.isEmpty {
                chevrons = (0..<count).map { TrackerAnnotation(kind: .chevron($0, count)) }
                for (i, c) in chevrons.enumerated() { c.coordinate = track.path.point(at: places[i])?.cl ?? CLLocationCoordinate2D() }
                map.addAnnotations(chevrons)
            }
            for (i, c) in chevrons.enumerated() {
                guard let view = map.view(for: c) as? TrackerHostingAnnotationView else { continue }
                view.isHidden = places[i] < s + 12                       // passed
                view.rotateChevron(degrees: (track.path.bearing(at: places[i]) ?? 0) - cameraHeading)
                view.nearside = nearside(at: places[i], track: track, cameraHeading: cameraHeading)   // R122
            }
        }

        /// R131: the camera keeps the bus (and the rider, on board) inside the visible part of the map, moving at
        /// most once a second, until the map is moved by hand; Re-centre resumes. It used to wait for the bus to be
        /// 35% of the whole map from its centre, most of which is under the sheet, and paused for 20 s on any list
        /// scroll (54 bus, 10:42: the glyph and the dot left the map).
        private func follow(_ vehicle: CLLocationCoordinate2D, phase: VehiclePhase, track: RouteTrack, map: MKMapView) {
            guard parent.motion.follow.isFollowing else { return }
            let animated = !UIAccessibility.isReduceMotionEnabled
            if phase == .finalApproach, !zoomedForFinal, let end = track.snappedStops.last.flatMap({ $0 }) ?? track.stops.last?.coordinate {
                zoomedForFinal = true
                frame([vehicle, end.cl], in: map, minSpan: 0.006, animated: animated)
                return
            }
            var keep = [vehicle]
            if parent.riderOnBoard, let rider = parent.rider, rider.coordinate.isUsablePlace,
               rider.horizontalAccuracy > 0, rider.horizontalAccuracy <= RiderMarker.maxAccuracy * 2,
               abs(rider.timestamp.timeIntervalSinceNow) < 60 {
                keep.append(rider.coordinate.cl)
            }
            let visible = map.bounds.inset(by: RouteTrackerMap.visibleInsets)
            guard visible.width > 10, visible.height > 10 else { return }
            let points = keep.map { map.convert($0, toPointTo: map) }
            guard parent.motion.follow.shouldMove(points: points.map { RouteOffset.PlanarPoint(x: Double($0.x), y: Double($0.y)) },
                                                  visible: (Double(visible.minX), Double(visible.minY),
                                                            Double(visible.width), Double(visible.height)),
                                                  now: AppAmbient.now()) else { return }
            let xs = points.map(\.x), ys = points.map(\.y)
            let spreadX = (xs.max() ?? 0) - (xs.min() ?? 0), spreadY = (ys.max() ?? 0) - (ys.min() ?? 0)
            let room = 1 - 2 * MapFollowState.comfortInset
            if spreadX > visible.width * room || spreadY > visible.height * room {
                // Too far apart for this zoom: both in view, zooming out only as far as needed.
                frame(keep, in: map, minSpan: map.region.span.latitudeDelta, animated: animated)
                return
            }
            // The middle of what is kept to the middle of the visible part.
            let mid = CGPoint(x: ((xs.max() ?? 0) + (xs.min() ?? 0)) / 2, y: ((ys.max() ?? 0) + (ys.min() ?? 0)) / 2)
            let centre = CGPoint(x: map.bounds.midX + mid.x - visible.midX, y: map.bounds.midY + mid.y - visible.midY)
            let coordinate = map.convert(centre, toCoordinateFrom: map)
            guard coordinate.domain.isUsablePlace else { return }
            map.setCenter(coordinate, animated: animated)
        }

        // MARK: MKMapViewDelegate

        func mapView(_ mapView: MKMapView, rendererFor overlay: MKOverlay) -> MKOverlayRenderer {
            guard let overlay = overlay as? TrackerRouteOverlay else { return MKOverlayRenderer(overlay: overlay) }
            // R122: the line on its nearside (the left in the UK), a fixed few points whatever the zoom.
            let renderer = TrackerRouteRenderer(route: overlay, nearsidePoints: CGFloat(RouteOffset.screenPoints))
            renderer.style(line: parent.lineColor, passed: parent.passedColor, casing: parent.casingColor)
            if let s = parent.motion.driver.chainage { renderer.setProgress(s, metresPerPoint: metresPerPoint(mapView), force: true) }
            routeRenderer = renderer
            return renderer
        }

        func mapView(_ mapView: MKMapView, viewFor annotation: MKAnnotation) -> MKAnnotationView? {
            guard let a = annotation as? TrackerAnnotation else { return nil }   // the user's blue dot
            let view = TrackerHostingAnnotationView(annotation: a, reuseIdentifier: nil)
            switch a.kind {
            case .vehicle:
                view.zPriority = .max
                let phase = parent.motion.track?.phase ?? .moving
                hostVehicle(view, vehicleMarker(phase: phase, heading: nil, inverted: false, halo: riderStyle == .halo))
                vehicleState = nil
            case .stop(let id):
                view.zPriority = .defaultUnselected
                if let m = stopModels[id] { view.host(stopView(m)) }
                if let track = parent.motion.track ?? Optional(parent.track), track.chainage.indices.contains(id) {
                    view.nearside = nearside(at: track.chainage[id], track: track, cameraHeading: mapView.camera.heading)
                }
            case .chevron(let index, let count):
                view.zPriority = MKAnnotationViewZPriority(rawValue: 400)
                view.hostChevron(index: index, count: count)
            }
            return view
        }

        /// R121: MapKit may make the blue dot's view again (authorisation, a new map style): it keeps the halo's rule.
        func mapView(_ mapView: MKMapView, didAdd views: [MKAnnotationView]) {
            for view in views where view.annotation is MKUserLocation {
                view.isHidden = riderStyle == .halo
            }
        }

        func mapView(_ mapView: MKMapView, regionDidChangeAnimated animated: Bool) {
            reportRegion(mapView)
        }

        /// The bubble layout follows the map once it comes to rest, after
        /// the current SwiftUI update (never inside it).
        private func reportRegion(_ map: MKMapView) {
            let region = map.region
            let report = parent.onRegionChange
            Task { @MainActor in report(region) }
        }
    }
}

/// Lets the display link call the coordinator without holding it.
final class TrackerLinkProxy: NSObject {
    weak var target: RouteTrackerMap.Coordinator?
    init(_ target: RouteTrackerMap.Coordinator) { self.target = target }
    @MainActor @objc func tick(_ link: CADisplayLink) {
        guard let target else { link.invalidate(); return }
        target.frame()
    }
}

// MARK: - The heading nose's scale (R167)

/// Metres per screen point at `coordinate` on `map`, measured sideways at the glyph itself (exact for a turned map,
/// unlike the region's span). NaN when the map can't say (no size yet, off the globe): HeadingNose then keeps its
/// fixed placement.
func noseMetresPerPoint(_ map: MKMapView, at coordinate: CLLocationCoordinate2D) -> Double {
    guard map.bounds.width > 0, coordinate.domain.isUsablePlace else { return .nan }
    let p = map.convert(coordinate, toPointTo: map)
    guard p.x.isFinite, p.y.isFinite else { return .nan }
    let step = 40.0
    let q = map.convert(CGPoint(x: p.x + step, y: p.y), toCoordinateFrom: map)
    guard CLLocationCoordinate2DIsValid(q) else { return .nan }
    let metres = RoutePath.metres(coordinate.domain, q.domain)
    return metres > 0 ? metres / step : .nan
}

/// When the glyph is hosted again for its nose: the turn in 3° steps and the centre in 2 pt steps.
func noseKey(_ nose: HeadingNose.Placement?) -> Int {
    guard let nose, nose.centre.x.isFinite, nose.centre.y.isFinite else { return Int.min }
    let x = Int((nose.centre.x / 2).rounded()), y = Int((nose.centre.y / 2).rounded())
    return Heading.bucket(nose.rotation) &* 10_000 &+ (x + 50) &* 100 &+ (y + 50)
}

// MARK: - Annotations

final class TrackerAnnotation: NSObject, MKAnnotation {
    enum Kind { case vehicle, stop(Int), chevron(Int, Int) }
    let kind: Kind
    @objc dynamic var coordinate = CLLocationCoordinate2D()
    init(kind: Kind) { self.kind = kind }
}

/// An annotation view that shows a SwiftUI view, centred on its point.
final class TrackerHostingAnnotationView: MKAnnotationView {
    private var hosting: UIHostingController<AnyView>?
    private var chevronHost: UIHostingController<TrackerChevron>?
    /// Change 160 (R122): the marker sits this far (screen points) off its coordinate, on the line's nearside.
    var nearside: CGPoint = .zero {
        didSet { if oldValue != nearside { centerOffset = nearside } }
    }

    override init(annotation: MKAnnotation?, reuseIdentifier: String?) {
        super.init(annotation: annotation, reuseIdentifier: reuseIdentifier)
        backgroundColor = .clear
        isUserInteractionEnabled = false
        canShowCallout = false
        displayPriority = .required
        collisionMode = .none
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    func host(_ view: AnyView) {
        if let hosting {
            hosting.rootView = view
        } else {
            let h = UIHostingController(rootView: view)
            if #available(iOS 16.4, *) { h.safeAreaRegions = [] }
            h.view.backgroundColor = .clear
            h.view.isUserInteractionEnabled = false
            addSubview(h.view)
            hosting = h
        }
        layoutHosted(hosting!.view)
    }

    func hostChevron(index: Int, count: Int) {
        let h = UIHostingController(rootView: TrackerChevron(index: index, count: count, heading: 0))
        if #available(iOS 16.4, *) { h.safeAreaRegions = [] }
        h.view.backgroundColor = .clear
        h.view.isUserInteractionEnabled = false
        addSubview(h.view)
        chevronHost = h
        layoutHosted(h.view)
    }

    func rotateChevron(degrees: Double) {
        guard let chevronHost, abs(chevronHost.rootView.heading - degrees) > 1 else { return }
        chevronHost.rootView = TrackerChevron(index: chevronHost.rootView.index, count: chevronHost.rootView.count, heading: degrees)
    }

    private func layoutHosted(_ v: UIView) {
        let size = v.intrinsicContentSize.width > 0 ? v.intrinsicContentSize : v.sizeThatFits(CGSize(width: 400, height: 400))
        frame = CGRect(origin: frame.origin, size: size)
        v.frame = CGRect(origin: .zero, size: size)
        centerOffset = nearside
    }
}

/// iOS-style direction chevrons for the last stretch (JB 17:54: "more iOS
/// v27 Apple like"): small, rounded, white, sitting on the line like Apple
/// Maps' route arrows, with a soft wave running towards the stop instead of
/// the old pulsing red arrowheads.
struct TrackerChevron: View {
    let index: Int
    let count: Int
    let heading: Double

    /// A white chevron on the line, outlined in a darker red so it reads as
    /// an arrow at any zoom; still (no pulsing), like Apple Maps.
    var body: some View {
        Image(systemName: "chevron.up")
            .font(.system(size: 15, weight: .black, design: .rounded))
            .foregroundStyle(.white)
            .shadow(color: Color(hex: "#7A1410").opacity(0.9), radius: 0, x: 0.8, y: 0.8)
            .shadow(color: Color(hex: "#7A1410").opacity(0.9), radius: 0, x: -0.8, y: -0.8)
            .shadow(color: .black.opacity(0.25), radius: 1.5, y: 1)
            .rotationEffect(.degrees(heading))
            .frame(width: 26, height: 26)
            .accessibilityHidden(true)
    }
}

// MARK: - The route line

/// The route's road line, plus each point's distance along it so the
/// renderer can split it at the bus.
final class TrackerRouteOverlay: MKPolyline {
    // Set once at creation and never changed: the renderer reads them on
    // MapKit's drawing threads.
    private(set) var cumulative: [Double] = []
    private(set) var start: Double = 0
    private(set) var end: Double = 0
    private(set) var finalStart: Double = 0
    private(set) var signature: Int = 0

    static func signature(_ c: [CLLocationCoordinate2D]) -> Int {
        var h = Hasher()
        h.combine(c.count)
        if let f = c.first { h.combine(f.latitude); h.combine(f.longitude) }
        if let l = c.last { h.combine(l.latitude); h.combine(l.longitude) }
        if c.count > 2 { h.combine(c[c.count / 2].latitude); h.combine(c[c.count / 2].longitude) }
        return h.finalize()
    }

    convenience init(coordinates: [CLLocationCoordinate2D], cumulative: [Double], start: Double, end: Double, finalStart: Double) {
        var c = coordinates
        self.init(coordinates: &c, count: c.count)
        signature = Self.signature(coordinates)
        self.cumulative = cumulative
        self.start = start
        self.end = end
        self.finalStart = finalStart
    }
}

/// Draws the whole route in one pass: casing, the travelled part in grey up
/// to the bus, the rest in the line colour, the last stretch 20% wider.
/// Moving the bus only changes `progress` and redraws in place, so there is
/// no frame where the route underneath can show through.
final class TrackerRouteRenderer: MKOverlayRenderer {
    private let route: TrackerRouteOverlay
    // Written on the main thread, read by MapKit's drawing threads.
    private let lock = NSLock()
    private var line = UIColor.red
    private var passed = UIColor.gray
    private var casing = UIColor.white
    /// The last stretch ahead of the vehicle, and its glow, in this colour
    /// instead of the line's (journeys: red into the last stop, Change 57).
    private var finalLine: UIColor?
    private var drawnProgress: Double = -1

    /// R122: the same widths the nearside offset is sized against (`RouteOffset`), so two directions' casings meet
    /// rather than overlap.
    static let width = CGFloat(RouteOffset.lineWidth)
    static let casingWidth = CGFloat(RouteOffset.casingWidth)
    /// JB 17:54: "thicken the last segment width by 20%".
    /// JB 18:48: "the last leg of the route needs to be 25% wider".
    static let finalScale: CGFloat = 1.25
    /// One glow every this many seconds runs along the last leg into the stop.
    static let pulsePeriod = 1.8
    private var pulse: Double?
    private var drawnPulse: Double?
    /// Change 160 (R122): how far (screen points) the line is drawn to its nearside, the left of its direction of
    /// travel in the UK. 0 draws it on the route's own line (the commute map). Fixed at creation: read while drawing.
    let nearsidePoints: CGFloat

    init(route: TrackerRouteOverlay, nearsidePoints: CGFloat = 0) {
        self.route = route
        self.nearsidePoints = nearsidePoints.isFinite ? nearsidePoints : 0
        super.init(overlay: route)
    }

    func style(line: UIColor, passed: UIColor, casing: UIColor, finalLine: UIColor? = nil) {
        lock.lock()
        let changed = line != self.line || passed != self.passed || casing != self.casing || finalLine != self.finalLine
        if changed { self.line = line; self.passed = passed; self.casing = casing; self.finalLine = finalLine }
        lock.unlock()
        if changed { setNeedsDisplay() }
    }

    /// Moves the split. Redraws only when it has moved about half a screen
    /// point, so a glide costs a few redraws a second, not sixty.
    func setProgress(_ s: Double, metresPerPoint: Double, force: Bool = false) {
        lock.lock()
        let old = drawnProgress
        let redraw = force || old < 0 || abs(s - old) >= max(0.5, metresPerPoint * 1.5)
        if redraw { drawnProgress = s }
        lock.unlock()
        guard redraw else { return }
        // Only the stretch between the old and new split changes colour:
        // redraw just that, plus the casing's width either side.
        if !force, old >= 0, let a = mapPoint(at: min(old, s)), let b = mapPoint(at: max(old, s)) {
            let pad = max(abs(a.x - b.x), abs(a.y - b.y)) + 40 * MKMapPointsPerMeterAtLatitude(route.coordinate.latitude)
            let rect = MKMapRect(x: min(a.x, b.x) - pad, y: min(a.y, b.y) - pad,
                                 width: abs(a.x - b.x) + 2 * pad, height: abs(a.y - b.y) + 2 * pad)
            setNeedsDisplay(rect)
        } else {
            setNeedsDisplay()
        }
    }

    /// The glow on the last leg: `phase` 0...1 of its run towards the
    /// stop, nil when off. Redraws only the last leg, about 24 times a
    /// second.
    func setPulse(_ phase: Double?) {
        lock.lock()
        let changed: Bool
        switch (phase, drawnPulse) {
        case (nil, nil): changed = false
        case let (p?, d?): changed = abs(p - d) >= 0.04 || p < d          // a step, or a new run
        default: changed = true
        }
        if changed { drawnPulse = phase }
        lock.unlock()
        guard changed else { return }
        if let rect = finalLegRect { setNeedsDisplay(rect) } else { setNeedsDisplay() }
    }

    private lazy var finalLegRect: MKMapRect? = {
        guard let a = mapPoint(at: route.finalStart), let b = mapPoint(at: route.end) else { return nil }
        let cum = route.cumulative, pts = route.points()
        var minX = min(a.x, b.x), minY = min(a.y, b.y), maxX = max(a.x, b.x), maxY = max(a.y, b.y)
        for i in 0..<route.pointCount where cum[i] > route.finalStart && cum[i] < route.end {
            minX = min(minX, pts[i].x); minY = min(minY, pts[i].y); maxX = max(maxX, pts[i].x); maxY = max(maxY, pts[i].y)
        }
        let pad = 60 * MKMapPointsPerMeterAtLatitude(route.coordinate.latitude)
        return MKMapRect(x: minX - pad, y: minY - pad, width: maxX - minX + 2 * pad, height: maxY - minY + 2 * pad)
    }()

    private func mapPoint(at d: Double) -> MKMapPoint? {
        let cum = route.cumulative, n = route.pointCount
        guard n > 1, cum.count == n else { return nil }
        let pts = route.points()
        let x = min(max(d, 0), cum[n - 1])
        var lo = 0, hi = n - 1
        while hi - lo > 1 { let mid = (lo + hi) / 2; if cum[mid] <= x { lo = mid } else { hi = mid } }
        let span = cum[hi] - cum[lo]
        let t = span > 0 ? (x - cum[lo]) / span : 0
        return MKMapPoint(x: pts[lo].x + (pts[hi].x - pts[lo].x) * t, y: pts[lo].y + (pts[hi].y - pts[lo].y) * t)
    }

    override func draw(_ mapRect: MKMapRect, zoomScale: MKZoomScale, in context: CGContext) {
        lock.lock()
        let progress = drawnProgress, line = self.line, passed = self.passed, casing = self.casing, pulse = drawnPulse
        let finalLine = self.finalLine ?? line
        lock.unlock()
        let s = min(max(progress, route.start), route.end)
        let finalStart = min(max(route.finalStart, route.start), route.end)
        let unit = 1 / zoomScale                              // map points per screen point
        context.setLineCap(.round)
        context.setLineJoin(.round)

        // Only the part of the route near this tile (plus the casing width and the nearside offset).
        let shift = Double(nearsidePoints * unit)
        let visible = mapRect.insetBy(dx: -Double(Self.casingWidth * 2) * unit - shift, dy: -Double(Self.casingWidth * 2) * unit - shift)
        func stroke(_ a: Double, _ b: Double, _ color: UIColor, _ width: CGFloat) {
            guard b > a, let path = path(from: a, to: b, within: visible, shift: shift) else { return }
            context.addPath(path)
            context.setStrokeColor(color.cgColor)
            context.setLineWidth(width * unit)
            context.strokePath()
        }
        // Casing under everything (wider on the last stretch).
        stroke(route.start, finalStart, casing, Self.casingWidth)
        stroke(finalStart, route.end, casing, Self.casingWidth * Self.finalScale)
        // Ahead of the bus: the line colour.
        stroke(max(s, route.start), finalStart, line, Self.width)
        stroke(max(s, finalStart), route.end, finalLine, Self.width * Self.finalScale)
        // Behind it: grey. Drawn last so its round end sits over the colour.
        stroke(route.start, min(s, finalStart), passed, Self.width)
        stroke(finalStart, s, passed, Self.width * Self.finalScale)

        // Final approach: a glow runs along the last leg from the bus into
        // the stop, brightest at its head (JB 18:48: "radiate towards the
        // last stop"). Drawn into the line itself, not as moving markers.
        if let pulse {
            let from = max(s, finalStart), to = route.end
            let length = to - from
            if length > 5 {
                let head = from + length * pulse
                let tail = max(from, head - max(length * 0.35, 25))
                let slices = 8
                // Butt ends: round ends would overlap between slices and show
                // as beads, the "dots" JB didn't want.
                context.setLineCap(.butt)
                for k in 0..<slices {
                    let a = tail + (head - tail) * Double(k) / Double(slices)
                    let b = tail + (head - tail) * Double(k + 1) / Double(slices)
                    let strength = CGFloat(k + 1) / CGFloat(slices)          // fades in towards the head
                    stroke(a, b, finalLine.withAlphaComponent(0.35 * strength), Self.width * Self.finalScale * 2.4)
                    stroke(a, b, UIColor.white.withAlphaComponent(0.75 * strength), Self.width * Self.finalScale * 0.55)
                }
            }
        }
    }

    /// The route between two distances, in this renderer's drawing space.
    /// Skips the stretches that don't come near `within`, so a tile only
    /// draws its own piece of a long route.
    private func path(from a: Double, to b: Double, within rect: MKMapRect, shift: Double = 0) -> CGPath? {
        let cum = route.cumulative
        let n = route.pointCount
        guard n > 1, cum.count == n, b > a, let first = mapPoint(at: a), let last = mapPoint(at: b) else { return nil }
        let pts = route.points()
        var chain: [MKMapPoint] = [first]
        for i in 0..<n where cum[i] > a && cum[i] < b { chain.append(pts[i]) }
        chain.append(last)
        if shift != 0 {
            // R122: to the nearside of travel (map points grow southwards, as RouteOffset's plane does).
            let moved = RouteOffset.offset(chain.map { RouteOffset.PlanarPoint(x: $0.x, y: $0.y) }, by: shift)
            chain = moved.map { MKMapPoint(x: $0.x, y: $0.y) }
        }
        let path = CGMutablePath()
        var penDown = false
        for i in 1..<chain.count {
            let p = chain[i - 1], q = chain[i]
            let seg = MKMapRect(x: min(p.x, q.x), y: min(p.y, q.y), width: abs(p.x - q.x) + 1e-6, height: abs(p.y - q.y) + 1e-6)
            if seg.intersects(rect) {
                if !penDown { path.move(to: point(for: p)); penDown = true }
                path.addLine(to: point(for: q))
            } else {
                penDown = false
            }
        }
        return path.isEmpty ? nil : path
    }
}

// MARK: - The Commute trip's map (Change 57)
//
// JourneyView drew the trip on SwiftUI's Map with the train placed by the
// clock every 5 seconds, so on JB's Southeastern ride (Charlton to London St
// Pancras, 2026-10-11) it moved in leaps and snapped onto each station. This
// is the route tracker's map for a whole journey: one overlay per transit
// leg (same renderer: grey trail split at the train, redrawn in place), the
// walks dashed, and the train moved every display frame by `MotionDriver`.
// Final approach exactly as Change 50: the last stretch 25% wider (red here,
// whatever the line), a glow running into the last stop, three fixed white
// chevrons, a red halo on the last stop and a black outline on its bubble.

/// One leg of the journey as the map draws it.
struct JourneyMapLeg {
    let index: Int
    let walking: Bool
    /// The leg's line (transit: its geometry's path).
    let coordinates: [CLLocationCoordinate2D]
    let cumulative: [Double]
    /// Chainage of its first and last calls, and of the start of the last
    /// stretch (= `end` unless this is the journey's last transit leg).
    let start: Double
    let end: Double
    let finalStart: Double
    let color: UIColor
    /// The train has finished this leg (it is all grey).
    let done: Bool
    let isFinal: Bool
    let vehicleSymbol: String
    /// "bus", "train"... for the marker's VoiceOver label (R392).
    let vehicleNoun: String
}

/// The smooth motion between SwiftUI's once-a-second evidence and the map's
/// frames, for a journey. A plain reference, so per-frame steps don't
/// redraw SwiftUI.
@MainActor
final class JourneyMotion: ObservableObject {
    var driver = MotionDriver(maxSpeed: TrainProgress.maxSpeed)
    /// The latest progress the screen was drawn from.
    var progress: TrainProgress?
    /// The leg the train was on at the last tick.
    var activeLeg: Int?
    /// Live data has been seen for the active leg.
    var hadLive = false
    /// Each transit leg's line, by leg index (for the frame loop).
    var paths: [Int: RoutePath] = [:]
    /// Lines already built, by leg index, with the input they came from.
    var geometries: [Int: (signature: Int, geometry: RouteGeometry)] = [:]
    var lastTouch = Date.distantPast
    var clockOffset: TimeInterval = 0
    /// When the ride recorder last got an estimate (Change 100, F5).
    var lastEstimateLog = Date.distantPast
}

/// A walk, drawn dashed.
final class JourneyWalkOverlay: MKPolyline {}

struct JourneyTrackerMap: UIViewRepresentable {
    let legs: [JourneyMapLeg]
    let motion: JourneyMotion
    let stops: [TrackerStopMark]
    let passedColor: UIColor
    let casingColor: UIColor
    /// The last stretch into the last stop.
    let finalColor: UIColor
    let isDark: Bool
    let initialFocus: [CLLocationCoordinate2D]
    var onRegionChange: (MKCoordinateRegion) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> MKMapView {
        let map = MKMapView(frame: .zero)
        map.delegate = context.coordinator
        let config = MKStandardMapConfiguration(elevationStyle: .flat, emphasisStyle: .muted)
        config.pointOfInterestFilter = .excludingAll
        map.preferredConfiguration = config
        map.showsUserLocation = true
        map.showsCompass = false
        map.isPitchEnabled = false
        map.overrideUserInterfaceStyle = isDark ? .dark : .light
        context.coordinator.attach(map)
        return map
    }

    func updateUIView(_ map: MKMapView, context: Context) {
        context.coordinator.parent = self
        map.overrideUserInterfaceStyle = isDark ? .dark : .light
        context.coordinator.apply(to: map)
    }

    static func dismantleUIView(_ map: MKMapView, coordinator: Coordinator) {
        coordinator.detach()
    }

    @MainActor
    final class Coordinator: NSObject, MKMapViewDelegate, UIGestureRecognizerDelegate {
        var parent: JourneyTrackerMap
        private weak var map: MKMapView?
        private var link: CADisplayLink?

        private var overlays: [Int: TrackerRouteOverlay] = [:]
        private var renderers: [Int: TrackerRouteRenderer] = [:]
        private var walks: [Int: JourneyWalkOverlay] = [:]
        private var walkSignatures: [Int: Int] = [:]
        /// The grey split last given to each leg the train isn't on.
        private var staticProgress: [Int: Double] = [:]
        private var stopAnnotations: [Int: TrackerAnnotation] = [:]
        private var stopModels: [Int: TrackerStopMark] = [:]
        private let vehicle = TrackerAnnotation(kind: .vehicle)
        private var vehicleAdded = false
        private var vehicleState: (phase: VehiclePhase, heading: Int, nose: Int, symbol: String, color: String)?
        private var chevrons: [TrackerAnnotation] = []
        private var chevronLeg: Int?
        private var framed = false
        private var zoomedForFinal = false
        private var lastFollowCheck = Date.distantPast
        private var styleKey = ""
        private var lastDrawn: (leg: Int, s: Double)?

        init(_ parent: JourneyTrackerMap) { self.parent = parent }

        func attach(_ map: MKMapView) {
            self.map = map
            for recognizer in [UIPanGestureRecognizer(), UIPinchGestureRecognizer(), UIRotationGestureRecognizer()] as [UIGestureRecognizer] {
                recognizer.addTarget(self, action: #selector(touched(_:)))
                recognizer.delegate = self
                recognizer.cancelsTouchesInView = false
                map.addGestureRecognizer(recognizer)
            }
            let link = CADisplayLink(target: JourneyLinkProxy(self), selector: #selector(JourneyLinkProxy.tick(_:)))
            link.preferredFrameRateRange = CAFrameRateRange(minimum: 30, maximum: 60, preferred: 60)
            link.add(to: .main, forMode: .common)
            self.link = link
        }

        func detach() {
            link?.invalidate()
            link = nil
        }

        nonisolated func gestureRecognizer(_ g: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { true }

        @objc private func touched(_ recognizer: UIGestureRecognizer) {
            if recognizer.state == .began || recognizer.state == .changed { parent.motion.lastTouch = AppAmbient.now() }
        }

        // MARK: Updates (about once a second, from SwiftUI)

        func apply(to map: MKMapView) {
            let key = "\(parent.isDark)"
            if key != styleKey {
                let restyle = !styleKey.isEmpty
                styleKey = key
                if restyle { stopModels = [:]; vehicleState = nil }
            }

            // Lines: replaced only when a leg's line itself changes (a TfL
            // track arriving), never as the train moves.
            let wanted = Set(parent.legs.map(\.index))
            for (index, overlay) in overlays where !wanted.contains(index) {
                map.removeOverlay(overlay); overlays[index] = nil; renderers[index] = nil; staticProgress[index] = nil
            }
            for (index, overlay) in walks where !wanted.contains(index) {
                map.removeOverlay(overlay); walks[index] = nil; walkSignatures[index] = nil
            }
            for leg in parent.legs where leg.coordinates.count > 1 {
                let signature = TrackerRouteOverlay.signature(leg.coordinates)
                if leg.walking {
                    if walkSignatures[leg.index] != signature {
                        if let old = walks[leg.index] { map.removeOverlay(old) }
                        var c = leg.coordinates
                        let overlay = JourneyWalkOverlay(coordinates: &c, count: c.count)
                        walks[leg.index] = overlay
                        walkSignatures[leg.index] = signature
                        map.addOverlay(overlay, level: .aboveRoads)
                    }
                    continue
                }
                if overlays[leg.index]?.signature != signature {
                    if let old = overlays[leg.index] { map.removeOverlay(old) }
                    let overlay = TrackerRouteOverlay(coordinates: leg.coordinates, cumulative: leg.cumulative, start: leg.start,
                                                      end: leg.end, finalStart: leg.finalStart)
                    overlays[leg.index] = overlay
                    renderers[leg.index] = nil
                    staticProgress[leg.index] = nil
                    map.addOverlay(overlay, level: .aboveRoads)
                    if chevronLeg == leg.index { map.removeAnnotations(chevrons); chevrons = []; chevronLeg = nil }
                }
                renderers[leg.index]?.style(line: leg.color, passed: parent.passedColor, casing: parent.casingColor,
                                            finalLine: leg.isFinal ? parent.finalColor : nil)
            }
            applyStaticProgress()

            // Stops: only the ones whose look changed are redrawn.
            let marks = Dictionary(parent.stops.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
            for (id, annotation) in stopAnnotations where marks[id] == nil {
                map.removeAnnotation(annotation); stopAnnotations[id] = nil; stopModels[id] = nil
            }
            for (id, model) in marks {
                if let annotation = stopAnnotations[id] {
                    if annotation.coordinate.latitude != model.coordinate.latitude || annotation.coordinate.longitude != model.coordinate.longitude {
                        annotation.coordinate = model.coordinate
                    }
                    if stopModels[id] != model {
                        stopModels[id] = model
                        (map.view(for: annotation) as? TrackerHostingAnnotationView)?.host(stopView(model))
                    }
                } else {
                    let annotation = TrackerAnnotation(kind: .stop(id))
                    annotation.coordinate = model.coordinate
                    stopAnnotations[id] = annotation
                    stopModels[id] = model
                    map.addAnnotation(annotation)
                }
            }

            if !framed, map.bounds.width > 100, map.bounds.height > 100, map.window != nil {
                framed = true
                let points = parent.initialFocus.isEmpty ? parent.legs.flatMap(\.coordinates) : parent.initialFocus
                frame(points, in: map, minSpan: 0.012, animated: false)
                reportRegion(map)
            }
        }

        /// Legs the train isn't on: all grey once done, none before.
        private func applyStaticProgress() {
            let active = parent.motion.progress?.position?.legIndex
            for leg in parent.legs where !leg.walking && leg.index != active {
                let s = leg.done ? leg.end : leg.start
                guard staticProgress[leg.index] != s, let renderer = renderers[leg.index] else { continue }
                staticProgress[leg.index] = s
                renderer.setProgress(s, metresPerPoint: 1, force: true)
                renderer.setPulse(nil)
            }
            if let active { staticProgress[active] = nil }
        }

        private func frame(_ points: [CLLocationCoordinate2D], in map: MKMapView, minSpan: Double, animated: Bool) {
            let region = MapFit.region(for: points.map(\.domain), padding: 1.0, minSpan: minSpan)
            let a = MKMapPoint(CLLocationCoordinate2D(latitude: region.center.latitude + region.span.latitudeDelta / 2,
                                                      longitude: region.center.longitude - region.span.longitudeDelta / 2))
            let b = MKMapPoint(CLLocationCoordinate2D(latitude: region.center.latitude - region.span.latitudeDelta / 2,
                                                      longitude: region.center.longitude + region.span.longitudeDelta / 2))
            let rect = MKMapRect(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(a.x - b.x), height: abs(a.y - b.y))
            // The panel overlaps the map's bottom edge and the pill sits above it.
            map.setVisibleMapRect(rect, edgePadding: UIEdgeInsets(top: 30, left: 36, bottom: 70, right: 36), animated: animated)
        }

        private func stopView(_ m: TrackerStopMark) -> AnyView {
            AnyView(
                StopMarkView(name: m.name, role: m.role, progress: m.progress, lineColor: Color(m.lineColor ?? .gray),
                             showBubble: m.showBubble, dark: parent.isDark, bubbleBelow: m.bubbleBelow, attention: m.attention,
                             lastStop: m.lastStop, noun: m.noun)
                    .frame(width: 300, height: 120)
            )
        }

        private func vehicleView(_ leg: JourneyMapLeg, phase: VehiclePhase, heading: Double?, nose: HeadingNose.Placement?) -> AnyView {
            AnyView(
                VehicleMarker(symbol: leg.vehicleSymbol, lineColor: Color(leg.color), phase: phase, heading: heading, nose: nose,
                              noun: leg.vehicleNoun)
                    .frame(width: 96, height: 96)
            )
        }

        // MARK: Every display frame

        func frame() {
            guard let map, map.window != nil else { return }
            let motion = parent.motion
            guard let progress = motion.progress, let position = progress.position,
                  let leg = parent.legs.first(where: { $0.index == position.legIndex }), let path = motion.paths[leg.index] else {
                if vehicleAdded { map.removeAnnotation(vehicle); vehicleAdded = false; vehicleState = nil; lastDrawn = nil }
                if !chevrons.isEmpty { map.removeAnnotations(chevrons); chevrons = []; chevronLeg = nil }
                return
            }
            let now = AppAmbient.now().addingTimeInterval(motion.clockOffset)
            guard let s = motion.driver.frame(at: now), let point = path.point(at: s) else { return }
            let cameraHeading = map.camera.heading

            if !vehicleAdded {
                vehicle.coordinate = point.cl
                map.addAnnotation(vehicle)
                vehicleAdded = true
            } else if lastDrawn.map({ $0.leg != leg.index || abs($0.s - s) > 0.02 }) ?? true {
                vehicle.coordinate = point.cl
            }
            lastDrawn = (leg.index, s)
            let phase = progress.phase ?? .moving
            let bearing = path.bearing(at: s).map { $0 - cameraHeading }
            let headingBucket = bearing.map { Heading.bucket($0) } ?? Int.min
            // R167: the nose on the route ahead at this zoom, not straight on past a bend.
            let nose = HeadingNose.placement(path: path, at: s, metresPerPoint: noseMetresPerPoint(map, at: point.cl),
                                             cameraHeading: cameraHeading)
            let noseBucket = noseKey(nose)
            let colorKey = leg.color.description
            if vehicleState == nil || vehicleState!.phase != phase || vehicleState!.heading != headingBucket
                || vehicleState!.nose != noseBucket || vehicleState!.symbol != leg.vehicleSymbol || vehicleState!.color != colorKey {
                vehicleState = (phase, headingBucket, noseBucket, leg.vehicleSymbol, colorKey)
                (map.view(for: vehicle) as? TrackerHostingAnnotationView)?.host(vehicleView(leg, phase: phase, heading: bearing, nose: nose))
            }

            let renderer = renderers[leg.index]
            renderer?.setProgress(s, metresPerPoint: metresPerPoint(map))
            renderer?.setPulse(phase == .finalApproach && leg.isFinal
                ? (now.timeIntervalSinceReferenceDate / TrackerRouteRenderer.pulsePeriod).truncatingRemainder(dividingBy: 1) : nil)
            updateChevrons(leg: leg, path: path, s: s, phase: phase, map: map, cameraHeading: cameraHeading)

            if now.timeIntervalSince(lastFollowCheck) >= 1 {
                lastFollowCheck = now
                follow(point.cl, phase: phase, map: map)
            }
        }

        private func metresPerPoint(_ map: MKMapView) -> Double {
            let span = map.region.span.longitudeDelta * 111_320 * cos(map.region.center.latitude * .pi / 180)
            return span / max(Double(map.bounds.width), 1)
        }

        /// Three chevrons fixed on the line of the last stretch (Change 50).
        private func updateChevrons(leg: JourneyMapLeg, path: RoutePath, s: Double, phase: VehiclePhase, map: MKMapView, cameraHeading: Double) {
            let count = 3
            guard phase == .finalApproach, leg.isFinal, leg.end > leg.finalStart else {
                if !chevrons.isEmpty { map.removeAnnotations(chevrons); chevrons = []; chevronLeg = nil }
                return
            }
            let places = (1...count).map { leg.finalStart + (leg.end - leg.finalStart) * Double($0) / Double(count + 1) }
            if chevrons.isEmpty {
                chevrons = (0..<count).map { TrackerAnnotation(kind: .chevron($0, count)) }
                for (i, c) in chevrons.enumerated() { c.coordinate = path.point(at: places[i])?.cl ?? CLLocationCoordinate2D() }
                map.addAnnotations(chevrons)
                chevronLeg = leg.index
            }
            for (i, c) in chevrons.enumerated() {
                guard let view = map.view(for: c) as? TrackerHostingAnnotationView else { continue }
                view.isHidden = places[i] < s + 12
                view.rotateChevron(degrees: (path.bearing(at: places[i]) ?? 0) - cameraHeading)
            }
        }

        private func follow(_ vehicle: CLLocationCoordinate2D, phase: VehiclePhase, map: MKMapView) {
            guard AppAmbient.now().timeIntervalSince(parent.motion.lastTouch) > 20 else { return }
            if phase == .finalApproach, !zoomedForFinal, let end = parent.stops.first(where: \.lastStop)?.coordinate {
                zoomedForFinal = true
                frame([vehicle, end], in: map, minSpan: 0.006, animated: true)
                return
            }
            if MapFollow.needsPan(vehicle.domain, in: map.region) {
                map.setCenter(vehicle, animated: true)
            }
        }

        // MARK: MKMapViewDelegate

        func mapView(_ mapView: MKMapView, rendererFor overlay: MKOverlay) -> MKOverlayRenderer {
            if let walk = overlay as? JourneyWalkOverlay {
                let renderer = MKPolylineRenderer(polyline: walk)
                renderer.strokeColor = UIColor(Color(hex: "#0A6CFF"))
                renderer.lineWidth = 4
                renderer.lineCap = .round
                renderer.lineDashPattern = [1, 8]
                return renderer
            }
            guard let route = overlay as? TrackerRouteOverlay,
                  let index = overlays.first(where: { $0.value === route })?.key,
                  let leg = parent.legs.first(where: { $0.index == index }) else { return MKOverlayRenderer(overlay: overlay) }
            let renderer = TrackerRouteRenderer(route: route)
            renderer.style(line: leg.color, passed: parent.passedColor, casing: parent.casingColor,
                           finalLine: leg.isFinal ? parent.finalColor : nil)
            renderers[index] = renderer
            if parent.motion.progress?.position?.legIndex == index, let s = parent.motion.driver.chainage {
                renderer.setProgress(s, metresPerPoint: metresPerPoint(mapView), force: true)
            } else {
                let s = leg.done ? leg.end : leg.start
                staticProgress[index] = s
                renderer.setProgress(s, metresPerPoint: 1, force: true)
            }
            return renderer
        }

        func mapView(_ mapView: MKMapView, viewFor annotation: MKAnnotation) -> MKAnnotationView? {
            guard let a = annotation as? TrackerAnnotation else { return nil }   // the user's blue dot
            let view = TrackerHostingAnnotationView(annotation: a, reuseIdentifier: nil)
            switch a.kind {
            case .vehicle:
                view.zPriority = .max
                if let position = parent.motion.progress?.position, let leg = parent.legs.first(where: { $0.index == position.legIndex }) {
                    view.host(vehicleView(leg, phase: parent.motion.progress?.phase ?? .moving, heading: nil, nose: nil))
                }
                vehicleState = nil
            case .stop(let id):
                view.zPriority = .defaultUnselected
                if let m = stopModels[id] { view.host(stopView(m)) }
            case .chevron(let index, let count):
                view.zPriority = MKAnnotationViewZPriority(rawValue: 400)
                view.hostChevron(index: index, count: count)
            }
            return view
        }

        func mapView(_ mapView: MKMapView, regionDidChangeAnimated animated: Bool) {
            reportRegion(mapView)
        }

        private func reportRegion(_ map: MKMapView) {
            let region = map.region
            let report = parent.onRegionChange
            Task { @MainActor in report(region) }
        }
    }
}

/// Lets the display link call the coordinator without holding it.
final class JourneyLinkProxy: NSObject {
    weak var target: JourneyTrackerMap.Coordinator?
    init(_ target: JourneyTrackerMap.Coordinator) { self.target = target }
    @MainActor @objc func tick(_ link: CADisplayLink) {
        guard let target else { link.invalidate(); return }
        target.frame()
    }
}
