import Application
import Domain
import SwiftUI

// ADR-033 PR 2: the map as a SwiftUI drawing on the token ground, no tiles. It is what Theme Lab and the goldens render
// (a fixed Chassis clock: tiles would differ run to run), what the Mac and the Watch-free targets compile, and the fallback
// when MapKit is not there. Same `MapScene` as the real host draws, so what is tested is what is drawn.

/// Lat/lon to points: an equirectangular fit of a region into a size, one scale for both axes (a map is not stretched).
public struct MapProjection: Equatable, Sendable {
    public let centre: GeoPoint
    /// Points per metre.
    public let scale: Double
    public let size: CGSize
    /// D154: points of the view's top the fit leaves clear (the glyph row): `point` shifts down by it, `size` is the room below it.
    public let top: CGFloat

    /// nil for a size that is not a size, or a region that is not a place. `top` (default 0: no shift) is the band above the fit.
    public init?(region: GeoRegion, size: CGSize, top: CGFloat = 0) {
        guard size.width.isFinite, size.height.isFinite, size.width > 0, size.height > 0,
              region.latitudeDelta.isFinite, region.longitudeDelta.isFinite, region.latitudeDelta > 0, region.longitudeDelta > 0,
              let centre = GeoPoint(latitude: region.latitude, longitude: region.longitude) else { return nil }
        let heightMetres = region.latitudeDelta * 111_132
        let widthMetres = region.longitudeDelta * 111_320 * max(cos(region.latitude * .pi / 180), 0.01)
        let s = min(Double(size.width) / widthMetres, Double(size.height) / heightMetres)
        guard s.isFinite, s > 0 else { return nil }
        self.centre = centre
        self.scale = s
        self.size = size
        self.top = top.isFinite && top > 0 ? top : 0
    }

    public func point(_ p: GeoPoint) -> CGPoint {
        let east = (p.longitude - centre.longitude) * 111_320 * max(cos(centre.latitude * .pi / 180), 0.01)
        let north = (p.latitude - centre.latitude) * 111_132
        return CGPoint(x: size.width / 2 + CGFloat(east * scale), y: top + size.height / 2 - CGFloat(north * scale))
    }
}

extension MapScene {
    /// What to fit when the model gave no framing: every point the scene draws.
    public var fittedRegion: GeoRegion? {
        if let framing, framing.latitudeDelta > 0, framing.longitudeDelta > 0 { return framing }
        var all = linePoints + stops.map(\.point)
        if let glyph { all.append(glyph.point) }
        if let rider { all.append(rider.point) }
        return GeoRegion.enclosing(all)
    }
}

public struct MapSceneDrawing: View {
    let scene: MapScene

    /// D154: the top of the view the fit leaves clear (the glyph row). 0 (the default) fits the whole view, as before.
    let topInset: CGFloat

    public init(scene: MapScene, topInset: CGFloat = 0) {
        self.scene = scene
        self.topInset = topInset
    }

    /// D154: how much of the top of a view of `height` the fit leaves clear for the glyph row: `topInset`, unless the view is too
    /// short to give it up (then 0, the whole view is fitted).
    static func top(height: CGFloat, topInset: CGFloat) -> CGFloat {
        guard height.isFinite, topInset.isFinite, topInset > 0, height > 2 * topInset else { return 0 }
        return topInset
    }

    /// The fit of `scene` into a view of `size`, below the top `topInset` leaves clear: the one projection the drawing uses.
    static func projection(_ scene: MapScene, size: CGSize, topInset: CGFloat) -> MapProjection? {
        guard let region = scene.fittedRegion else { return nil }
        let t = top(height: size.height, topInset: topInset)
        return MapProjection(region: region, size: CGSize(width: size.width, height: size.height - t), top: t)
    }

    public var body: some View {
        GeometryReader { geo in
            let style = scene.style
            ZStack {
                style.ground
                if let proj = Self.projection(scene, size: geo.size, topInset: topInset) {
                    // A fixed picture of the camera the live map would have, nothing more: no tiles.
                    // The one list of strokes the MKMapView host draws too (card 4: the amber leg on a verified fix).
                    ForEach(Array(scene.lineLayers.enumerated()), id: \.offset) { _, layer in
                        line(layer.points, proj, style.colour(for: layer.kind), style.width(for: layer.kind),
                             dash: scene.dash(for: layer.kind))
                    }
                    ForEach(scene.stops) { stop in StopDot(stop: stop, style: style).position(proj.point(stop.point)) }
                    StopLabels(stops: scene.stops, style: style, proj: proj)
                    if let rider = scene.rider, !rider.halo { RiderDot(mark: rider, style: style, projection: proj) }
                    if let glyph = scene.glyph {
                        let at = proj.point(glyph.point)
                        if scene.rider?.halo == true { RiderHalo(style: style).position(at) }
                        if let rider = scene.rider, rider.halo, rider.gpsDot { RiderDot(mark: rider, style: style, projection: proj) }
                        GlyphPlate(glyph: glyph, style: style, cameraHeading: 0).position(at)
                    }
                }
            }
            .clipped()
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(CopyKey.mapLabel.text(.spoken)))
        .accessibilityValue(Text(scene.text(.spoken)))
    }

    @ViewBuilder private func line(_ points: [GeoPoint], _ proj: MapProjection, _ colour: Color, _ width: CGFloat, dash: [CGFloat] = []) -> some View {
        if points.count >= 2 {
            Path { p in
                p.move(to: proj.point(points[0]))
                for q in points.dropFirst() { p.addLine(to: proj.point(q)) }
            }
            .stroke(colour, style: StrokeStyle(lineWidth: width, lineCap: .round, lineJoin: .round, dash: dash))
        }
    }
}

struct StopDot: View {
    let stop: MapScene.StopMark
    let style: MapStyle

    var body: some View {
        let key = stop.isBoarding || stop.isAlighting
        let size: CGFloat = key ? 14 : stop.role == .next || stop.role == .here ? 12 : 9
        let passed = stop.role == .passed || stop.role == .skipped
        Circle()
            .fill(passed ? style.passed : style.stopFill)
            .overlay(Circle().stroke(passed ? style.passed : style.stopStroke, lineWidth: style.stopStrokeWidth))
            .overlay { if stop.role == .here { Circle().fill(style.line).padding(3) } }
            .frame(width: size, height: size)
    }
}

/// The glyph: a plate in the line's colour with the mode's symbol, and the heading nose (decorative: the position source
/// line is what VoiceOver reads).
struct GlyphPlate: View {
    let glyph: MapScene.GlyphMark
    let style: MapStyle
    /// The map camera's heading, degrees: the nose turns with the route on screen.
    let cameraHeading: Double

    var body: some View {
        ZStack {
            if let heading = glyph.heading, let r = HeadingNose.rotation(bearing: heading, cameraHeading: cameraHeading),
               let c = HeadingNose.centre(rotation: r) {
                Nose(rotation: r).offset(x: c.x, y: c.y)
            }
            // Card 4: the legacy plate (JourneyView.swift:1027-1034): white, a 3 pt frame in the line's colour, 30 x 24, a soft shadow.
            RoundedRectangle(cornerRadius: style.plateRadius)
                .fill(style.plateFill)
                .overlay(RoundedRectangle(cornerRadius: style.plateRadius).strokeBorder(glyph.frame(style: style), lineWidth: style.plateFrameWidth))
                // R349: a place worked out, not measured, wears a dashed ring in the glyph's ink (it reads on the plate whatever
                // the tiles are).
                .overlay {
                    if let ring = glyph.ring(style: style) {
                        RoundedRectangle(cornerRadius: style.plateRadius).inset(by: ring.inset)
                            .stroke(ring.colour, style: StrokeStyle(lineWidth: ring.lineWidth, dash: ring.dash))
                    }
                }
                .overlay(Image(systemName: glyph.symbol).font(.system(size: 12, weight: .bold)).foregroundStyle(glyph.ink(style: style))
                    .scaleEffect(x: glyph.isMirrored ? -1 : 1, y: 1))
                .frame(width: 30, height: 24)
                .shadow(color: .black.opacity(0.3), radius: 2.5, x: 0, y: 1.5)
        }
        .accessibilityHidden(true)
    }
}

/// R167's disc: near-black with a white border and a white chevron, turned to the route.
struct Nose: View {
    let rotation: Double

    var body: some View {
        Circle()
            .fill(Color(white: 0.08))
            .overlay(Circle().stroke(Color.white, lineWidth: HeadingNose.borderWidth))
            .overlay(Chevron().stroke(Color.white, style: StrokeStyle(lineWidth: HeadingNose.chevronStroke, lineCap: .round, lineJoin: .round))
                .frame(width: HeadingNose.chevronWidth, height: HeadingNose.chevronHeight)
                .offset(y: -0.5)
                .rotationEffect(.degrees(rotation)))
            .frame(width: HeadingNose.discDiameter, height: HeadingNose.discDiameter)
    }
}

private struct Chevron: Shape {
    func path(in r: CGRect) -> Path {
        Path { p in
            p.move(to: CGPoint(x: r.minX, y: r.maxY))
            p.addLine(to: CGPoint(x: r.midX, y: r.minY))
            p.addLine(to: CGPoint(x: r.maxX, y: r.maxY))
        }
    }
}

struct RiderDot: View {
    let mark: MapScene.RiderMark
    let style: MapStyle
    let projection: MapProjection

    var body: some View {
        let at = projection.point(mark.point)
        // Accuracy is drawn, not hidden; a vaguer fix is a bigger, fainter circle (never smaller than the dot).
        let radius = max(8, CGFloat(mark.accuracy * projection.scale))
        ZStack {
            if !mark.halo { Circle().fill(style.rider.opacity(0.16)).frame(width: radius * 2, height: radius * 2) }
            if mark.gpsDot {
                GPSDot(style: style)
            } else {
                Circle().fill(style.rider).overlay(Circle().stroke(Color.white, lineWidth: 2)).frame(width: 14, height: 14)
            }
        }
        .position(at)
        .accessibilityHidden(true)
    }
}

/// Card 4 (board v13): a verified GPS fix: a blue disc in a white halo, ringed by a tight dotted dark-grey border. Every number is
/// `GPSDotSpec`'s, which the MKMapView host draws from too.
struct GPSDot: View {
    let style: MapStyle

    var body: some View {
        let ring = GPSDotSpec.ringRadius, circumference = 2 * CGFloat.pi * ring
        let outer = ring * 2 + GPSDotSpec.dotDiameter
        ZStack {
            Circle().fill(Color.white).frame(width: GPSDotSpec.haloRadius * 2, height: GPSDotSpec.haloRadius * 2)
            Circle().fill(style.rider).frame(width: GPSDotSpec.discRadius * 2, height: GPSDotSpec.discRadius * 2)
            Circle()
                .stroke(GPSDotSpec.ringColour, style: StrokeStyle(lineWidth: GPSDotSpec.dotDiameter, lineCap: .round,
                                                                   dash: [0, circumference / CGFloat(GPSDotSpec.dotCount)]))
                .frame(width: ring * 2, height: ring * 2)
        }
        .frame(width: outer, height: outer)
    }
}

/// On board within 30 m of the glyph: concentric fading rings from under the glyph out to nothing (R121).
struct RiderHalo: View {
    let style: MapStyle

    var body: some View {
        let inner = CGFloat(RiderMarker.haloInnerRadius), outer = CGFloat(RiderMarker.haloOuterRadius)
        Circle()
            .fill(RadialGradient(colors: [style.rider.opacity(0.30), style.rider.opacity(0)], center: .center,
                                 startRadius: inner * 0.5, endRadius: outer))
            .frame(width: outer * 2, height: outer * 2)
            .accessibilityHidden(true)
    }
}

// A145: non-overlapping stop name labels in the scene drawing.
struct StopLabels: View {
    let stops: [MapScene.StopMark]
    let style: MapStyle
    let proj: MapProjection

    private static let labelSize = CGSize(width: 60, height: 14)

    private static func priority(_ s: MapScene.StopMark) -> Int {
        s.isBoarding || s.isAlighting ? 0 : (s.role == .next || s.role == .here ? 1 : 2)
    }

    var body: some View {
        let input = stops.map { MapLabelLayout.Stop(id: $0.id, point: proj.point($0.point), priority: Self.priority($0)) }
        let visible = Set(MapLabelLayout.layout(input, labelSize: Self.labelSize).map(\.id))
        ForEach(stops.filter { visible.contains($0.id) }) { stop in
            Text(stop.name).font(.system(size: 9, weight: .medium))
                .foregroundStyle(style.caption).fixedSize()
                .offset(y: -12).position(proj.point(stop.point))
                .accessibilityHidden(true)
        }
    }
}
