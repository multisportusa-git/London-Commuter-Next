import Presentation
import Application
import Domain
import SwiftUI
import MapKit
import UIKit

/// Palette for a map view, derived from the live ThemeTokens by callers
/// (Apple Maps integration, build 7 — see
/// apple-maps-implementation-plan.md §2.5). Deliberately a separate,
/// narrower type rather than passing ThemeTokens straight through: this
/// is the one place a UIKit view (MKMapView, via UIViewRepresentable)
/// needs theme colors, and only three of them.
struct MapPalette {
    let background: Color
    let ink: Color
    let accent: Color
    let isDark: Bool

    init(tokens: ThemeTokens, isDark: Bool) {
        background = tokens.background
        ink = tokens.ink
        accent = tokens.accent
        self.isDark = isDark
    }
}

/// The one shared map component (station pins + optional route
/// polylines), used both by StationSearchView's List|Map toggle
/// (interactive) and RouteSetupView's journey-context map
/// (non-interactive) — see apple-maps-implementation-plan.md §2.5.
struct StationMapView: UIViewRepresentable {
    var stations: [Station]
    var polylines: [(coords: [CLLocationCoordinate2D], hex: String)] = []
    var userLocation: LocationFix?
    var selectedID: String?
    /// false for the journey-context map (RouteSetupView §3.1) — no
    /// pan/zoom/selection, just a fixed illustration of the route.
    var interactive: Bool = true
    var palette: MapPalette
    var onSelect: ((Station) -> Void)? = nil
    /// Shown when there are no stations and no user location to fit a
    /// region to (StationSearchView's location-denied fallback — see
    /// apple-maps-implementation-plan.md §2.6.5). nil (the default) for
    /// every other caller, which always has real pins to fit to.
    var fallbackRegion: MKCoordinateRegion? = nil

    func makeUIView(context: Context) -> MKMapView {
        let map = MKMapView()
        map.delegate = context.coordinator
        map.pointOfInterestFilter = .excludingAll
        map.showsUserLocation = userLocation != nil
        map.overrideUserInterfaceStyle = palette.isDark ? .dark : .light
        map.isScrollEnabled = interactive
        map.isZoomEnabled = interactive
        map.isPitchEnabled = interactive
        map.isRotateEnabled = interactive
        map.register(StationPinView.self, forAnnotationViewWithReuseIdentifier: StationPinView.reuseID)
        return map
    }

    func updateUIView(_ map: MKMapView, context: Context) {
        context.coordinator.palette = palette
        context.coordinator.onSelect = onSelect

        // Product audit 2026-10-06, fix E: makeUIView only runs once per
        // map instance, so a theme switch (Auto/Day/Night/High Contrast)
        // after the map first appeared — e.g. opening Settings from the
        // App board, which keeps the underlying view alive — left the
        // map's own light/dark chrome stuck on whatever palette was
        // active at creation, out of sync with everything else on screen.
        let interfaceStyle: UIUserInterfaceStyle = palette.isDark ? .dark : .light
        if map.overrideUserInterfaceStyle != interfaceStyle {
            map.overrideUserInterfaceStyle = interfaceStyle
        }

        // Diff annotations by station id rather than clear+re-add every
        // render — the board (and therefore this view, when shown
        // alongside/under it) refreshes every 10s, and a full
        // remove/re-add on every tick made pins visibly flicker.
        let existing = map.annotations.compactMap { $0 as? StationAnnotation }
        let existingByID = Dictionary(uniqueKeysWithValues: existing.map { ($0.station.id, $0) })
        let incomingIDs = Set(stations.map(\.id))

        let toRemove = existing.filter { !incomingIDs.contains($0.station.id) }
        if !toRemove.isEmpty { map.removeAnnotations(toRemove) }

        var toAdd: [StationAnnotation] = []
        for station in stations {
            if let current = existingByID[station.id] {
                current.station = station
                current.isSelected = station.id == selectedID
            } else if let coordinate = station.coordinate {
                let annotation = StationAnnotation(station: station, coordinate: coordinate.cl)
                annotation.isSelected = station.id == selectedID
                toAdd.append(annotation)
            }
        }
        if !toAdd.isEmpty { map.addAnnotations(toAdd) }

        // Refresh selection-state visuals on views already on screen —
        // adding/removing annotations alone doesn't re-run
        // viewFor(annotation:) for ones that didn't change identity.
        for annotationView in map.annotations.compactMap({ map.view(for: $0) as? StationPinView }) {
            if let annotation = annotationView.annotation as? StationAnnotation {
                annotationView.apply(selected: annotation.isSelected, palette: palette)
            }
        }

        // Replace overlays (polylines are cheap to rebuild — this view
        // doesn't carry anywhere near enough of them for diffing to
        // matter the way pin flicker did).
        map.removeOverlays(map.overlays)
        for (coords, hex) in polylines where coords.count > 1 {
            let polyline = ColoredPolyline(coordinates: coords, count: coords.count)
            polyline.hex = hex
            map.addOverlay(polyline)
        }

        // Fit the region once per data change, not on every call —
        // tracked via a content signature on the coordinator so a
        // selection-only update (which still calls updateUIView) doesn't
        // yank the map back to the fitted region while someone's mid-pan.
        let signature = ContentSignature(stationIDs: incomingIDs, hasUser: userLocation != nil)
        if context.coordinator.lastFitted != signature {
            context.coordinator.lastFitted = signature
            fitRegion(map)
        }
    }

    private func fitRegion(_ map: MKMapView) {
        var coordinates = stations.compactMap(\.coordinate).map(\.cl)
        if let userLocation { coordinates.append(userLocation.coordinate.cl) }
        guard !coordinates.isEmpty else {
            if let fallbackRegion { map.setRegion(fallbackRegion, animated: false) }
            return
        }

        if coordinates.count == 1 {
            let region = MKCoordinateRegion(center: coordinates[0],
                                             latitudinalMeters: 1200, longitudinalMeters: 1200)
            map.setRegion(region, animated: false)
            return
        }

        var rect = MKMapRect.null
        for coordinate in coordinates {
            let point = MKMapPoint(coordinate)
            rect = rect.union(MKMapRect(x: point.x, y: point.y, width: 0, height: 0))
        }
        map.setVisibleMapRect(rect, edgePadding: UIEdgeInsets(top: 60, left: 40, bottom: 60, right: 40), animated: false)
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(palette: palette, onSelect: onSelect)
    }

    /// Only what fitRegion needs to decide "has the pin/user set
    /// actually changed" — a plain `[Station]`/`CLLocation?` equality
    /// check would also fire on every distanceM refresh from a 10s
    /// board poll, re-fitting the region on top of someone's pan.
    struct ContentSignature: Equatable {
        let stationIDs: Set<String>
        let hasUser: Bool
    }

    final class Coordinator: NSObject, MKMapViewDelegate {
        var palette: MapPalette
        var onSelect: ((Station) -> Void)?
        var lastFitted: ContentSignature?

        init(palette: MapPalette, onSelect: ((Station) -> Void)?) {
            self.palette = palette
            self.onSelect = onSelect
        }

        func mapView(_ mapView: MKMapView, viewFor annotation: MKAnnotation) -> MKAnnotationView? {
            guard let stationAnnotation = annotation as? StationAnnotation else { return nil }
            let view = mapView.dequeueReusableAnnotationView(withIdentifier: StationPinView.reuseID, for: annotation) as! StationPinView
            view.configure(with: stationAnnotation.station, selected: stationAnnotation.isSelected, palette: palette)
            return view
        }

        func mapView(_ mapView: MKMapView, didSelect view: MKAnnotationView) {
            guard let annotation = view.annotation as? StationAnnotation else { return }
            onSelect?(annotation.station)
        }

        func mapView(_ mapView: MKMapView, rendererFor overlay: MKOverlay) -> MKOverlayRenderer {
            guard let polyline = overlay as? ColoredPolyline else {
                return MKOverlayRenderer(overlay: overlay)
            }
            let renderer = MKPolylineRenderer(polyline: polyline)
            renderer.strokeColor = UIColor(Color(hex: polyline.hex))
            renderer.lineWidth = 5
            return renderer
        }
    }
}

/// MKOverlay doesn't carry custom data on its own — this just adds the
/// one field `rendererFor` needs (the leg's line color) onto a plain
/// MKPolyline.
private final class ColoredPolyline: MKPolyline {
    var hex: String = "#6F6F68"
}

private final class StationAnnotation: NSObject, MKAnnotation {
    var station: Station
    // MKAnnotation requires `coordinate` to be a settable `{ get set }`
    // property, not `let` — MapKit doesn't actually mutate it here (a
    // changed position becomes a new annotation, same as every other
    // field), but a `let` fails to satisfy the protocol.
    @objc dynamic var coordinate: CLLocationCoordinate2D
    var isSelected: Bool = false

    var title: String? { station.name }

    init(station: Station, coordinate: CLLocationCoordinate2D) {
        self.station = station
        self.coordinate = coordinate
    }
}

/// 28pt circle pin, colored by the station's first mode, with a callout
/// showing the name and (when available) an 80m/min walk estimate from
/// `distanceM` — see apple-maps-implementation-plan.md §2.5.
private final class StationPinView: MKAnnotationView {
    static let reuseID = "StationPinView"

    private let circle = UIView()

    override init(annotation: MKAnnotation?, reuseIdentifier: String?) {
        super.init(annotation: annotation, reuseIdentifier: reuseIdentifier)
        setUp()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        setUp()
    }

    private func setUp() {
        frame = CGRect(x: 0, y: 0, width: 28, height: 28)
        circle.frame = bounds
        circle.layer.cornerRadius = 14
        addSubview(circle)
        canShowCallout = true
        centerOffset = CGPoint(x: 0, y: -14)
    }

    func configure(with station: Station, selected: Bool, palette: MapPalette) {
        circle.backgroundColor = UIColor(Color(hex: TransitPalette.modeHex(station.modes?.first)))
        apply(selected: selected, palette: palette)

        if let minutes = station.walkMinutes {
            let detail = UILabel()
            detail.text = "\(minutes) min walk"
            detailCalloutAccessoryView = detail
        } else {
            detailCalloutAccessoryView = nil
        }
    }

    func apply(selected: Bool, palette: MapPalette) {
        circle.layer.borderWidth = 2
        circle.layer.borderColor = UIColor(palette.ink).cgColor
        let scale: CGFloat = selected ? 1.2 : 1.0
        transform = CGAffineTransform(scaleX: scale, y: scale)
    }
}
