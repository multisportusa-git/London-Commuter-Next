import Application
#if canImport(UIKit)
import Domain
import MapKit
import SwiftUI
import UIKit

// ADR-033 PR 2: the real map. An MKMapView (so the lock gate in the overlay window finds it and holds its gestures),
// styled from the theme's tokens, drawing a `MapScene`. The host owns the glide and the follow state (`MapGlide`): the
// evidence steps in once per Chassis tick (SwiftUI calls `updateUIView`), frames come from a display link that reads the
// Chassis clock, never `Date()` directly. Under Reduce Motion, a theme whose vehicle steps, or a fixed clock, there is no
// display link and the glyph snaps to the evidence. The host never turns the map's gestures on or off: the lock gate does.

struct ChassisMapHost: UIViewRepresentable {
    let model: TripMapModel
    let style: MapStyle
    let now: Date
    let snap: Bool
    @Binding var paused: Bool
    /// Bumped by the Re-centre button.
    let recentreCount: Int
    /// The stop the rider has open in the list (Change 231): the camera goes to it, a ring marks it; nil = the fitted route.
    var focus: StopFocus? = nil
    /// D154: the top of the map the glyph row covers; the fit and the follow box start below it (0: the whole view).
    var topInset: CGFloat = 0
    @Environment(\.chassisClock) private var clock
    @Environment(\.colorScheme) private var scheme

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> MKMapView {
        let map = MKMapView()
        map.delegate = context.coordinator
        map.showsCompass = false
        map.showsUserLocation = false
        map.isRotateEnabled = false
        map.isPitchEnabled = false
        map.mapType = .mutedStandard
        map.pointOfInterestFilter = .excludingAll
        context.coordinator.attach(map)
        return map
    }

    func updateUIView(_ map: MKMapView, context: Context) {
        let c = context.coordinator
        // The theme's resolved appearance (Convoy light only, Grid dark only), not the system's.
        map.overrideUserInterfaceStyle = scheme == .dark ? .dark : .light
        c.clock = clock
        c.topInset = topInset
        c.onUserMoved = { paused = true }
        c.update(model: model, style: style, now: now, snap: snap, recentreCount: recentreCount, focus: focus)
    }

    static func dismantleUIView(_ map: MKMapView, coordinator: Coordinator) { coordinator.detach() }

    @MainActor
    final class Coordinator: NSObject, MKMapViewDelegate, UIGestureRecognizerDelegate {
        private weak var map: MKMapView?
        var clock: ChassisClock = .live
        var onUserMoved: () -> Void = {}
        /// D154: see `ChassisMapHost.topInset`.
        var topInset: CGFloat = 0
        private var glide = MapGlide()
        private var scene: MapScene?
        private var model: TripMapModel?
        private var style: MapStyle?
        private var snap = true
        private var seenRecentre = 0
        private var framingState = MapFramingState()
        private var lastLines: LineSignature?
        private var accuracy: AccuracyCircle?
        private var accuracySignature: AccuracySignature?
        private var link: CADisplayLink?
        private var overlays: [MKOverlay] = []
        private var stopAnnotations: [String: StopAnnotation] = [:]
        private var glyphAnnotation: GlyphAnnotation?
        private var riderAnnotation: RiderAnnotation?
        /// The open stop's focus now, the key last applied to the camera, and its ring (Change 231).
        private var focus: StopFocus?
        private var focusCamera = StopFocusCamera()
        private var ring: FocusRingAnnotation?

        func attach(_ map: MKMapView) {
            self.map = map
            // The rider moving the map by hand is seen by this host's own recognizers, which recognise alongside the map's
            // (never MapKit's private views). They do not enable or disable anything: while the lock gate holds a gesture the
            // map's flag is off, and the flag is checked before a touch counts as the rider's move.
            let pan = UIPanGestureRecognizer(target: self, action: #selector(handleGesture(_:)))
            let pinch = UIPinchGestureRecognizer(target: self, action: #selector(handleGesture(_:)))
            let rotate = UIRotationGestureRecognizer(target: self, action: #selector(handleGesture(_:)))
            for g in [pan, pinch, rotate] as [UIGestureRecognizer] {
                g.delegate = self
                g.cancelsTouchesInView = false
                map.addGestureRecognizer(g)
            }
        }

        @objc private func handleGesture(_ g: UIGestureRecognizer) {
            guard g.state == .began, let map else { return }
            let allowed: Bool = switch g {
            case is UIPanGestureRecognizer: map.isScrollEnabled
            case is UIPinchGestureRecognizer: map.isZoomEnabled
            default: map.isRotateEnabled
            }
            guard allowed else { return }
            glide.userMoved()
            onUserMoved()
        }

        nonisolated func gestureRecognizer(_ g: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { true }

        func detach() {
            link?.invalidate()
            link = nil
            map = nil
        }

        // MARK: Evidence (once per tick)

        func update(model: TripMapModel, style: MapStyle, now: Date, snap: Bool, recentreCount: Int, focus: StopFocus? = nil) {
            guard let map else { return }
            self.focus = focus
            self.model = model
            self.style = style
            self.snap = snap
            let recentred = recentreCount != seenRecentre
            if recentred {
                seenRecentre = recentreCount
                glide.recentre()
            }
            glide.ingest(model, at: now)
            let frame = glide.frame(at: now, snap: snap)
            let scene = MapScene.make(model, style: style, now: now, glyph: frame)
            self.scene = scene
            sync(scene, in: map)
            // The whole leg's framing on the first layout (per leg) and on Re-centre; after that the camera
            // follows by panning. Pre-layout calls displace any stale MapKit-restored camera (M-trip-map-centre).
            let bounds = map.bounds.width > 0 && map.bounds.height > 0
            if recentred {
                if framingState.recentre(tripID: model.tripID, legID: model.legID, hasRegion: scene.fittedRegion != nil, hasBounds: bounds),
                   let region = scene.fittedRegion {
                    move(map, to: region, animated: !snap)
                }
            } else if let region = scene.fittedRegion,
                      framingState.apply(tripID: model.tripID, legID: model.legID, hasRegion: true, hasBounds: bounds) {
                move(map, to: region, animated: false)
            }
            applyFocus(focus, scene: scene, in: map)
            followCamera(map, glyph: scene.glyph?.point, points: scene.followPoints, now: now)
            setLink(running: !snap && glide.isGliding)
        }

        /// Change 231: an open stop is centred a little closer and ringed; closing it goes back to the fitted route. The camera
        /// moves once per change of stop (never every tick, so the rider's own pan is not fought), and following is paused
        /// while a stop is open (`followCamera`).
        private func applyFocus(_ focus: StopFocus?, scene: MapScene, in map: MKMapView) {
            if let focus {
                if let r = ring { r.coordinate = focus.point.coordinate.cl; r.style = scene.style; refresh(r, in: map) }
                else { let r = FocusRingAnnotation(point: focus.point, style: scene.style); ring = r; map.addAnnotation(r) }
            } else if let r = ring {
                map.removeAnnotation(r)
                ring = nil
            }
            switch focusCamera.next(focus: focus, ready: map.bounds.width > 0 && map.bounds.height > 0) {
            case .toStop(let region)?: move(map, to: region, animated: !snap)
            case .toFittedRoute?: if let fitted = scene.fittedRegion { move(map, to: fitted, animated: !snap) }
            case nil: break
            }
        }

        private func sync(_ scene: MapScene, in map: MKMapView) {
            // Lines: replaced as a set when they change (new ones in before the old ones go, so the line never blinks).
            let signature = LineSignature(scene)
            if signature != lastLines {
                lastLines = signature
                let lines = makeOverlays(scene)
                let old = overlays
                overlays = lines
                map.addOverlays(lines, level: .aboveRoads)
                map.removeOverlays(old)
            }

            // Stops.
            let wanted = Dictionary(scene.stops.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
            for (id, a) in stopAnnotations where wanted[id] == nil { map.removeAnnotation(a); stopAnnotations[id] = nil }
            for (id, mark) in wanted {
                if let a = stopAnnotations[id] {
                    if a.mark != mark || a.style != scene.style {
                        a.mark = mark; a.style = scene.style; a.coordinate = mark.point.coordinate.cl
                        refresh(a, in: map)
                    }
                } else {
                    let a = StopAnnotation(mark: mark, style: scene.style)
                    stopAnnotations[id] = a
                    map.addAnnotation(a)
                }
            }

            // The accuracy of the rider's fix is drawn, not hidden (a 60 m fix must not look exact).
            if let rider = scene.rider, !rider.halo, rider.accuracy.isFinite, rider.accuracy > 0 {
                let signature = AccuracySignature(point: rider.point, radius: Int(rider.accuracy.rounded()), style: scene.style)
                if signature != accuracySignature {
                    accuracySignature = signature
                    if let old = accuracy { map.removeOverlay(old) }
                    let c = AccuracyCircle(center: rider.point.coordinate.cl, radius: rider.accuracy)
                    c.style = scene.style
                    accuracy = c
                    map.addOverlay(c, level: .aboveRoads)
                }
            } else if let old = accuracy {
                map.removeOverlay(old)
                accuracy = nil
                accuracySignature = nil
            }

            // Rider (the dot; the halo is the glyph's).
            if let rider = scene.rider, !rider.halo || rider.gpsDot {
                if let a = riderAnnotation { a.coordinate = rider.point.coordinate.cl; a.mark = rider; a.style = scene.style; refresh(a, in: map) }
                else { let a = RiderAnnotation(mark: rider, style: scene.style); riderAnnotation = a; map.addAnnotation(a) }
            } else if let a = riderAnnotation {
                map.removeAnnotation(a)
                riderAnnotation = nil
            }

            // Glyph.
            if let glyph = scene.glyph {
                if let a = glyphAnnotation {
                    a.mark = glyph; a.halo = scene.rider?.halo == true; a.style = scene.style
                    a.coordinate = glyph.point.coordinate.cl
                    refresh(a, in: map)
                } else {
                    let a = GlyphAnnotation(mark: glyph, halo: scene.rider?.halo == true, style: scene.style)
                    glyphAnnotation = a
                    map.addAnnotation(a)
                }
            } else if let a = glyphAnnotation {
                map.removeAnnotation(a)
                glyphAnnotation = nil
            }
        }

        private func makeOverlays(_ scene: MapScene) -> [MKOverlay] {
            func poly(_ points: [GeoPoint], _ kind: LineOverlay.Kind) -> LineOverlay? {
                guard points.count >= 2 else { return nil }
                let p = LineOverlay(coordinates: points.map { $0.coordinate.cl }, count: points.count)
                p.kind = kind
                p.style = scene.style
                p.dashed = !scene.dash(for: kind).isEmpty
                return p
            }
            // The one list of strokes the SwiftUI drawing draws too (card 4: the amber leg on a verified fix).
            return scene.lineLayers.compactMap { poly($0.points, $0.kind) }
        }

        private func refresh(_ annotation: MKAnnotation, in map: MKMapView) {
            guard let view = map.view(for: annotation) else { return }
            (view as? RefreshableView)?.refresh()
        }

        // MARK: Frames (display link)

        private func setLink(running: Bool) {
            if running, link == nil {
                let l = CADisplayLink(target: LinkTarget(self), selector: #selector(LinkTarget.tick(_:)))
                l.preferredFrameRateRange = CAFrameRateRange(minimum: 30, maximum: 60, preferred: 60)
                l.add(to: .main, forMode: .common)
                link = l
            } else if !running, let l = link {
                l.invalidate()
                link = nil
            }
        }

        /// One display frame: the glyph moves along the line to where the glide has it. The clock is the Chassis clock.
        fileprivate func frame() {
            guard let map, let a = glyphAnnotation else { return }
            let now = clock.now()
            guard let draw = glide.frame(at: now, snap: snap) else { return }
            a.coordinate = draw.point.coordinate.cl
            a.mark = MapScene.GlyphMark(point: draw.point, heading: draw.heading, symbol: a.mark.symbol, estimated: a.mark.estimated,
                                         stale: a.mark.stale, passedStop: a.mark.passedStop)
            (map.view(for: a) as? GlyphAnnotationView)?.pointNose(cameraHeading: map.camera.heading)
            // The camera keeps the glyph (and the rider) in the comfort box while following.
            if let scene { followCamera(map, glyph: draw.point, points: scene.followPoints, now: now) }
        }

        /// Keeps the glyph (and the rider) inside the comfort box while following: pans to centre them, and zooms out only when
        /// they do not fit at the zoom the rider has. It settles (the box is wider than the points' spread), so the rider's
        /// own pan, seen by the recognizers, is never fought.
        private func followCamera(_ map: MKMapView, glyph: GeoPoint?, points followPoints: [GeoPoint], now: Date) {
            guard !StopFocusCamera.pausesFollowing(focus), glide.follow.isFollowing, map.bounds.width > 0, map.bounds.height > 0 else { return }
            var points = followPoints
            if let glyph { points = [glyph] + points.dropFirst() }
            guard !points.isEmpty else { return }
            let screen = points.map { p -> RouteOffset.PlanarPoint in
                let q = map.convert(p.coordinate.cl, toPointTo: map)
                return RouteOffset.PlanarPoint(x: Double(q.x), y: Double(q.y))
            }
            let t = MapSceneDrawing.top(height: map.bounds.height, topInset: topInset)
            let visible = (x: 0.0, y: Double(t), width: Double(map.bounds.width), height: Double(map.bounds.height - t))
            guard glide.shouldMoveCamera(points: screen, visible: visible, now: now),
                  let decision = MapGlide.followMove(points: points, viewSpan: (map.region.span.latitudeDelta, map.region.span.longitudeDelta),
                                                     height: Double(map.bounds.height), top: Double(t)) else { return }
            switch decision {
            case .centre(let c): map.setCenter(c.coordinate.cl, animated: !snap)
            case .fit(let region): move(map, to: region, animated: !snap)
            }
        }

        private func move(_ map: MKMapView, to region: GeoRegion, animated: Bool) {
            guard region.latitude.isFinite, region.longitude.isFinite, region.latitudeDelta.isFinite, region.longitudeDelta.isFinite,
                  region.latitudeDelta > 0, region.longitudeDelta > 0 else { return }
            // D154: the region is fitted below the glyph row, not under it.
            let t = MapSceneDrawing.top(height: map.bounds.height, topInset: topInset)
            if let rect = region.mapRect {
                map.setVisibleMapRect(rect, edgePadding: UIEdgeInsets(top: t, left: 0, bottom: 0, right: 0), animated: animated)
            } else {
                map.setRegion(MKCoordinateRegion(center: CLLocationCoordinate2D(latitude: region.latitude, longitude: region.longitude),
                                                 span: MKCoordinateSpan(latitudeDelta: region.latitudeDelta, longitudeDelta: region.longitudeDelta)),
                              animated: animated)
            }
        }

        // MARK: MKMapViewDelegate

        func mapView(_ mapView: MKMapView, rendererFor overlay: MKOverlay) -> MKOverlayRenderer {
            if let circle = overlay as? AccuracyCircle, let style = circle.style {
                let r = MKCircleRenderer(circle: circle)
                r.fillColor = UIColor(style.rider).withAlphaComponent(0.16)
                r.strokeColor = UIColor(style.rider).withAlphaComponent(0.35)
                r.lineWidth = 1
                return r
            }
            guard let line = overlay as? LineOverlay, let style = line.style else { return MKOverlayRenderer(overlay: overlay) }
            let r = MKPolylineRenderer(polyline: line)
            r.lineCap = .round
            r.lineJoin = .round
            r.strokeColor = UIColor(style.colour(for: line.kind))
            r.lineWidth = style.width(for: line.kind)
            // The line and the amber leg on it are dashed on chords (no road geometry: said, never passed off as the road); `dashed` is
            // `MapScene.dash(for:)` of this layer.
            if line.dashed { r.lineDashPattern = [6, 5] }
            return r
        }

        func mapView(_ mapView: MKMapView, viewFor annotation: MKAnnotation) -> MKAnnotationView? {
            switch annotation {
            case let a as StopAnnotation: return StopAnnotationView(annotation: a, reuseIdentifier: nil)
            case let a as RiderAnnotation: return RiderAnnotationView(annotation: a, reuseIdentifier: nil)
            case let a as FocusRingAnnotation: return FocusRingAnnotationView(annotation: a, reuseIdentifier: nil)
            case let a as GlyphAnnotation:
                let v = GlyphAnnotationView(annotation: a, reuseIdentifier: nil)
                v.pointNose(cameraHeading: mapView.camera.heading)
                return v
            default: return nil
            }
        }

        func mapView(_ mapView: MKMapView, regionDidChangeAnimated animated: Bool) {
            if let a = glyphAnnotation { (mapView.view(for: a) as? GlyphAnnotationView)?.pointNose(cameraHeading: mapView.camera.heading) }
        }
    }
}

// MARK: - Overlays and annotations

/// The line is replaced only when it changes by something a rider could see: the split between passed and ahead is
/// compared to about 20 m, so the polylines are not added and removed as the vehicle moves.
private struct LineSignature: Equatable {
    let first: GeoPoint?
    let last: GeoPoint?
    let count: Int
    let splitLat: Int
    let splitLon: Int
    let dashed: Bool
    let style: MapStyle
    /// Card 4: where the amber leg starts and ends (compared to about 2 m).
    let amberStartLat: Int
    let amberStartLon: Int
    let amberEndLat: Int
    let amberEndLon: Int

    init(_ scene: MapScene) {
        let start = scene.amber.first, end = scene.amber.last
        amberStartLat = start.map { Int(($0.latitude * 50_000).rounded()) } ?? Int.min
        amberStartLon = start.map { Int(($0.longitude * 50_000).rounded()) } ?? Int.min
        amberEndLat = end.map { Int(($0.latitude * 50_000).rounded()) } ?? Int.min
        amberEndLon = end.map { Int(($0.longitude * 50_000).rounded()) } ?? Int.min
        let line = scene.linePoints
        first = line.first; last = line.last; count = line.count
        let split = scene.passed.last
        splitLat = split.map { Int(($0.latitude * 5_000).rounded()) } ?? Int.min
        splitLon = split.map { Int(($0.longitude * 5_000).rounded()) } ?? Int.min
        dashed = scene.isChords
        style = scene.style
    }
}

private struct AccuracySignature: Equatable {
    let point: GeoPoint
    let radius: Int
    let style: MapStyle
}

final class AccuracyCircle: MKCircle {
    var style: MapStyle?
}

final class LineOverlay: MKPolyline {
    typealias Kind = MapScene.LineLayer.Kind
    var kind: Kind = .ahead
    var style: MapStyle?
    var dashed = false
}

@MainActor
private protocol RefreshableView: AnyObject { func refresh() }

private final class LinkTarget: NSObject {
    private weak var coordinator: ChassisMapHost.Coordinator?
    init(_ c: ChassisMapHost.Coordinator) { coordinator = c }
    @MainActor @objc func tick(_ link: CADisplayLink) {
        guard let coordinator else { link.invalidate(); return }
        coordinator.frame()
    }
}

final class StopAnnotation: NSObject, MKAnnotation {
    var mark: MapScene.StopMark
    var style: MapStyle
    @objc dynamic var coordinate: CLLocationCoordinate2D
    var title: String? { mark.name }
    init(mark: MapScene.StopMark, style: MapStyle) { self.mark = mark; self.style = style; coordinate = mark.point.coordinate.cl }
}

/// The ring round the open stop (Change 231). Decorative: the list row says which stop is open.
final class FocusRingAnnotation: NSObject, MKAnnotation {
    var style: MapStyle
    @objc dynamic var coordinate: CLLocationCoordinate2D
    init(point: GeoPoint, style: MapStyle) { self.style = style; coordinate = point.coordinate.cl }
}

final class FocusRingAnnotationView: MKAnnotationView, RefreshableView {
    override init(annotation: MKAnnotation?, reuseIdentifier: String?) {
        super.init(annotation: annotation, reuseIdentifier: reuseIdentifier)
        isEnabled = false
        isAccessibilityElement = false
        displayPriority = .required
        zPriority = .max
        refresh()
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    func refresh() {
        guard let a = annotation as? FocusRingAnnotation else { return }
        // A white ring inside a line-coloured one: it reads on the line, the grey trail, the parks and the dark map.
        let size: CGFloat = 36
        image = UIGraphicsImageRenderer(size: CGSize(width: size, height: size)).image { ctx in
            let outer = CGRect(x: 2, y: 2, width: size - 4, height: size - 4)
            ctx.cgContext.setLineWidth(5); UIColor.white.setStroke(); ctx.cgContext.strokeEllipse(in: outer)
            ctx.cgContext.setLineWidth(3); UIColor(a.style.line).setStroke(); ctx.cgContext.strokeEllipse(in: outer)
        }
        centerOffset = .zero
    }
}

final class RiderAnnotation: NSObject, MKAnnotation {
    var mark: MapScene.RiderMark
    var style: MapStyle
    @objc dynamic var coordinate: CLLocationCoordinate2D
    init(mark: MapScene.RiderMark, style: MapStyle) { self.mark = mark; self.style = style; coordinate = mark.point.coordinate.cl }
}

final class GlyphAnnotation: NSObject, MKAnnotation {
    var mark: MapScene.GlyphMark
    var halo: Bool
    var style: MapStyle
    @objc dynamic var coordinate: CLLocationCoordinate2D
    init(mark: MapScene.GlyphMark, halo: Bool, style: MapStyle) {
        self.mark = mark; self.halo = halo; self.style = style; coordinate = mark.point.coordinate.cl
    }
}

private func circleImage(diameter: CGFloat, fill: UIColor, stroke: UIColor, width: CGFloat) -> UIImage {
    UIGraphicsImageRenderer(size: CGSize(width: diameter, height: diameter)).image { ctx in
        let r = CGRect(x: width / 2, y: width / 2, width: diameter - width, height: diameter - width)
        fill.setFill(); stroke.setStroke()
        ctx.cgContext.setLineWidth(width)
        ctx.cgContext.fillEllipse(in: r)
        ctx.cgContext.strokeEllipse(in: r)
    }
}

/// Card 4 (board v13): the verified GPS fix, from the numbers in `GPSDotSpec` (the SwiftUI drawing's `GPSDot` draws the same).
private func gpsDotImage(rider: UIColor) -> UIImage {
    let ring = GPSDotSpec.ringRadius, dot = GPSDotSpec.dotDiameter
    let side = ((ring * 2 + dot) * 4).rounded(.up) / 4 + 1
    return UIGraphicsImageRenderer(size: CGSize(width: side, height: side)).image { ctx in
        let c = CGPoint(x: side / 2, y: side / 2)
        func disc(_ r: CGFloat, _ colour: UIColor) {
            colour.setFill()
            ctx.cgContext.fillEllipse(in: CGRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2))
        }
        disc(GPSDotSpec.haloRadius, .white)
        disc(GPSDotSpec.discRadius, rider)
        UIColor(GPSDotSpec.ringColour).setFill()
        for i in 0..<GPSDotSpec.dotCount {
            let angle = 2 * CGFloat.pi * CGFloat(i) / CGFloat(GPSDotSpec.dotCount)
            let p = CGPoint(x: c.x + ring * cos(angle), y: c.y + ring * sin(angle))
            ctx.cgContext.fillEllipse(in: CGRect(x: p.x - dot / 2, y: p.y - dot / 2, width: dot, height: dot))
        }
    }
}

final class StopAnnotationView: MKAnnotationView, RefreshableView {
    override var annotation: MKAnnotation? { didSet { refresh() } }

    override init(annotation: MKAnnotation?, reuseIdentifier: String?) {
        super.init(annotation: annotation, reuseIdentifier: reuseIdentifier)
        canShowCallout = true
        displayPriority = .defaultLow
        refresh()
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    func refresh() {
        guard let a = annotation as? StopAnnotation else { return }
        let m = a.mark, s = a.style
        let key = m.isBoarding || m.isAlighting
        let passed = m.role == .passed || m.role == .skipped
        let size: CGFloat = key ? 14 : m.role == .next || m.role == .here ? 12 : 9
        image = circleImage(diameter: size, fill: UIColor(passed ? s.passed : s.stopFill), stroke: UIColor(passed ? s.passed : s.stopStroke),
                            width: s.stopStrokeWidth)
        displayPriority = key || m.role == .next ? .required : .defaultLow
        centerOffset = .zero
    }
}

final class RiderAnnotationView: MKAnnotationView, RefreshableView {
    override init(annotation: MKAnnotation?, reuseIdentifier: String?) {
        super.init(annotation: annotation, reuseIdentifier: reuseIdentifier)
        isEnabled = false
        isAccessibilityElement = false
        displayPriority = .required
        refresh()
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    func refresh() {
        guard let a = annotation as? RiderAnnotation else { return }
        if a.mark.gpsDot {
            image = gpsDotImage(rider: UIColor(a.style.rider))
        } else {
            image = circleImage(diameter: 16, fill: UIColor(a.style.rider), stroke: .white, width: 2)
        }
    }
}

/// The glyph: the plate in the line's colour with the mode's symbol, the heading nose and (when the rider is on board
/// close to it) the soft halo. The nose is decorative: the position-source line is what VoiceOver reads.
final class GlyphAnnotationView: MKAnnotationView, RefreshableView {
    private let plate = UIView()
    private let symbol = UIImageView()
    private let nose = UIView()
    private let chevron = CAShapeLayer()
    private let halo = CAGradientLayer()
    /// R349: the dashed ring of a place that is worked out, not measured.
    private let estimatedRing = CAShapeLayer()

    override init(annotation: MKAnnotation?, reuseIdentifier: String?) {
        super.init(annotation: annotation, reuseIdentifier: reuseIdentifier)
        frame = CGRect(x: 0, y: 0, width: 100, height: 100)
        centerOffset = .zero
        isEnabled = false
        isAccessibilityElement = false
        displayPriority = .required
        zPriority = .max
        halo.type = .radial
        halo.startPoint = CGPoint(x: 0.5, y: 0.5)
        halo.endPoint = CGPoint(x: 1, y: 1)
        halo.frame = bounds
        layer.addSublayer(halo)
        plate.frame = CGRect(x: 35, y: 38, width: 30, height: 24)
        plate.layer.borderWidth = 3
        // The legacy plate's soft shadow (JourneyView.swift:1027-1034).
        plate.layer.shadowColor = UIColor.black.cgColor
        plate.layer.shadowOpacity = 0.3
        plate.layer.shadowRadius = 2.5
        plate.layer.shadowOffset = CGSize(width: 0, height: 1.5)
        estimatedRing.fillColor = nil
        estimatedRing.lineWidth = 1.5
        estimatedRing.lineDashPattern = [4, 3]
        estimatedRing.isHidden = true
        plate.layer.addSublayer(estimatedRing)
        symbol.frame = plate.bounds
        symbol.contentMode = .center
        plate.addSubview(symbol)
        addSubview(plate)
        let d = CGFloat(HeadingNose.discDiameter)
        nose.bounds = CGRect(x: 0, y: 0, width: d, height: d)
        nose.backgroundColor = UIColor(white: 0.08, alpha: 1)
        nose.layer.cornerRadius = d / 2
        nose.layer.borderColor = UIColor.white.cgColor
        nose.layer.borderWidth = CGFloat(HeadingNose.borderWidth)
        chevron.strokeColor = UIColor.white.cgColor
        chevron.fillColor = nil
        chevron.lineWidth = CGFloat(HeadingNose.chevronStroke)
        chevron.lineCap = .round
        chevron.lineJoin = .round
        nose.layer.addSublayer(chevron)
        addSubview(nose)
        refresh()
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    func refresh() {
        guard let a = annotation as? GlyphAnnotation else { return }
        let s = a.style
        plate.backgroundColor = UIColor(s.plateFill)
        plate.layer.borderColor = UIColor(a.mark.frame(style: s)).cgColor
        plate.layer.cornerRadius = s.plateRadius
        plate.layer.borderWidth = s.plateFrameWidth
        let ring = a.mark.ring(style: s)
        estimatedRing.isHidden = ring == nil
        if let ring {
            estimatedRing.lineWidth = ring.lineWidth
            estimatedRing.lineDashPattern = ring.dash.map { NSNumber(value: Double($0)) }
            estimatedRing.strokeColor = UIColor(ring.colour).cgColor
            estimatedRing.path = UIBezierPath(roundedRect: plate.bounds.insetBy(dx: ring.inset, dy: ring.inset),
                                              cornerRadius: max(0, s.plateRadius - ring.inset)).cgPath
        }
        symbol.image = UIImage(systemName: a.mark.symbol, withConfiguration: UIImage.SymbolConfiguration(pointSize: 12, weight: .bold))?
            .withTintColor(UIColor(a.mark.ink(style: s)), renderingMode: .alwaysOriginal)
        symbol.transform = a.mark.isMirrored ? CGAffineTransform(scaleX: -1, y: 1) : .identity
        let rider = UIColor(s.rider)
        halo.colors = [rider.withAlphaComponent(0.30).cgColor, rider.withAlphaComponent(0).cgColor]
        halo.isHidden = !a.halo
        let outer = CGFloat(RiderMarker.haloOuterRadius)
        halo.frame = CGRect(x: 50 - outer, y: 50 - outer, width: outer * 2, height: outer * 2)
        nose.isHidden = a.mark.heading == nil
        pointNose(cameraHeading: 0)
    }

    /// Turns the nose to the route's bearing on screen (R167): the direction of travel less the map camera's heading.
    func pointNose(cameraHeading: Double) {
        guard let a = annotation as? GlyphAnnotation, let heading = a.mark.heading,
              let r = HeadingNose.rotation(bearing: heading, cameraHeading: cameraHeading),
              let c = HeadingNose.centre(rotation: r) else { nose.isHidden = true; return }
        nose.isHidden = false
        nose.center = CGPoint(x: 50 + c.x, y: 50 + c.y)
        let w = CGFloat(HeadingNose.chevronWidth), h = CGFloat(HeadingNose.chevronHeight)
        let path = UIBezierPath()
        path.move(to: CGPoint(x: -w / 2, y: h / 2)); path.addLine(to: CGPoint(x: 0, y: -h / 2)); path.addLine(to: CGPoint(x: w / 2, y: h / 2))
        chevron.path = path.cgPath
        let d = CGFloat(HeadingNose.discDiameter)
        chevron.position = CGPoint(x: d / 2, y: d / 2 - 0.5)
        chevron.setAffineTransform(CGAffineTransform(rotationAngle: CGFloat(r * .pi / 180)))
    }
}
#endif

#if canImport(MapKit)
import Domain
import MapKit

extension GeoRegion {
    /// D154: the region as a map rect (what `setVisibleMapRect(_:edgePadding:)` takes). nil for a region that is not a place.
    var mapRect: MKMapRect? {
        guard latitude.isFinite, longitude.isFinite, latitudeDelta.isFinite, longitudeDelta.isFinite,
              latitudeDelta > 0, longitudeDelta > 0 else { return nil }
        // The map's own limits (`GeoRegion.enclosing` caps the spans at 180 / 360; MapKit's projection stops short of the poles).
        func clamp(_ v: Double, _ limit: Double) -> Double { min(max(v, -limit), limit) }
        let nw = MKMapPoint(CLLocationCoordinate2D(latitude: clamp(latitude + latitudeDelta / 2, 85),
                                                   longitude: clamp(longitude - longitudeDelta / 2, 180)))
        let se = MKMapPoint(CLLocationCoordinate2D(latitude: clamp(latitude - latitudeDelta / 2, 85),
                                                   longitude: clamp(longitude + longitudeDelta / 2, 180)))
        let rect = MKMapRect(x: min(nw.x, se.x), y: min(nw.y, se.y), width: abs(se.x - nw.x), height: abs(se.y - nw.y))
        guard rect.origin.x.isFinite, rect.origin.y.isFinite, rect.size.width.isFinite, rect.size.height.isFinite,
              rect.size.width > 0, rect.size.height > 0 else { return nil }
        return rect
    }
}
#endif
