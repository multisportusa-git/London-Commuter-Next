import Application
import Domain
import Foundation

// ADR-033 PR 2: the host's motion and follow state, with no UIKit in it so the Mac tests it. Evidence (a `TripMapModel`)
// steps in once per Chassis tick; frames (a display link reading the Chassis clock, never `Date()`) read the glide. The
// rules are the Core ones, unchanged: `MotionDriver`/`VehicleMotion` glide the glyph along the line, `MapFollowState`
// decides when the camera follows (spec 11.3).

/// What the camera does to keep the followed points in the comfort box of the area below the glyph row (D154).
public enum FollowMove: Equatable, Sendable {
    /// The zoom stays; the view's centre goes here.
    case centre(GeoPoint)
    /// The camera zooms to fit this region into the area below the glyph row.
    case fit(GeoRegion)
}

public struct MapGlide: Sendable {
    /// What a change of this means the glide must start again, not run from the old place: another leg, or the line run the
    /// other way (positions are measured from the other end).
    private struct Key: Equatable, Sendable {
        let legID: String
        let reversed: Bool
    }

    private var driver = MotionDriver()
    private var key: Key?
    private var model: TripMapModel?
    private var path: RoutePath?
    private var pathKey: [GeoPoint]?
    private var baseChainage: Double?
    /// The legacy screen's state (`LineTimelineView.tick`): the basis last drawn from, and whether TfL's figures have been
    /// seen on this leg (the opening estimate giving way to them the FIRST time is placed; a later blip back and on again
    /// glides, because placing then could jump the glyph backwards).
    private var previousBasis: VehicleMapPosition.Basis?
    private var hadLive = false

    /// The camera's room round the points it follows: wider than the follow state's comfort box needs (1 / (1 - 2 x 0.18)),
    /// so a follow move leaves the points inside the box and the next frame does not move it again.
    public static let followPadding = 1.7

    /// What the camera does when following says it must move. `viewSpan` is the whole view's span, `height` its height and `top`
    /// the height the glyph row covers: the comfort box is the area below `top`, so the rider's zoom is kept only when the points
    /// fit THAT area (D154: the first version compared the whole view and centred at the view's middle, which left points above
    /// the box's line and never settled). nil when the points are not places.
    public static func followMove(points: [GeoPoint], viewSpan: (latitudeDelta: Double, longitudeDelta: Double),
                                  height: Double, top: Double) -> FollowMove? {
        guard let need = GeoRegion.enclosing(points, padding: followPadding, minimumMetres: 150) else { return nil }
        // The row's height. The host passes `MapSceneDrawing.top` (0 when the tile is too short to spare it), so this re-gate only
        // guards the arithmetic below: nothing usable, or a row as tall as the view, means no row to clear.
        let usable = height.isFinite && height > 0
        let t = usable && top.isFinite && top > 0 && top < height ? top : 0
        // The area below the row holds this share of the view's span; a view that says nothing (NaN, no height) never passes the test.
        let share = usable ? (height - t) / height : 0
        if usable, share * viewSpan.latitudeDelta >= need.latitudeDelta, viewSpan.longitudeDelta >= need.longitudeDelta,
           // The points' centre goes to the middle of that area, which is `t / 2` points below the view's middle: the view's centre
           // is that far north of it.
           let centre = GeoPoint(latitude: need.latitude + t / (2 * height) * viewSpan.latitudeDelta, longitude: need.longitude) {
            return .centre(centre)
        }
        return .fit(need)
    }

    public private(set) var follow = MapFollowState()

    public init() {}

    /// The line's glyph has a place to glide on.
    public var isGliding: Bool { model?.vehicle != nil && path?.isUsable == true }

    /// New evidence at `now` (once per tick; the same model again is harmless). A model with no vehicle clears the glide, so
    /// no glyph is left from a previous leg or before boarding. `now` is the Chassis clock. The rules are the legacy tick's
    /// (`LineTimelineView.tick`), unchanged: the speed cap by mode, the first estimate-to-live placing, a reversed line, and
    /// `VehicleMapPosition.mustSnap` (the rider's GPS taking over, the glyph run ahead of the rider or far behind, or the GPS
    /// giving way to TfL well behind).
    public mutating func ingest(_ next: TripMapModel?, at now: Date) {
        // A clock that is not a number moves nothing and forgets nothing.
        guard now.isFiniteInstant else { return }
        guard let next, let v = next.vehicle else {
            reset()
            model = next
            return
        }
        // A train can go faster than a bus (the legacy screen: 16 m/s, 40 for rail).
        let top = next.mode == .bus || next.mode == .replacementBus ? 16.0 : TrainProgress.maxSpeed
        if driver.motion.maxSpeed != top { driver = MotionDriver(maxSpeed: top) }
        let newKey = Key(legID: next.legID, reversed: next.reversed)
        if key != newKey { driver.reset(); key = newKey; hadLive = false; previousBasis = nil }
        if !hadLive, next.isLive { hadLive = true; driver.reset() }
        // Defect V: before boarding the glyph is on the approach (from where it is to the boarding stop), then the route: one path.
        let points = MapScene.glidePath(run: next.run?.value, route: next.route?.value, approach: next.approach?.value)
        if pathKey != points {
            pathKey = points
            let candidate = points.map { RoutePath($0.map(\.coordinate)) }
            path = candidate?.isUsable == true ? candidate : nil
            // The line was replaced (re-fetched): chainages are on the new line's scale. Place at the evidence.
            driver.reset()
        }
        model = next
        // Where the vehicle is on the leg's line, in the leg's own metres; the glide moves it from there by how far the
        // driver is from the model's chainage (both are on the line's scale).
        // Read by the model's own metres when it says where the line begins (a line that retraces a road has no unique projection).
        if let path, let o = next.pathOrigin, v.chainage.isFinite {
            baseChainage = min(max(v.chainage - o, 0), path.length)
        } else {
            baseChainage = path?.project(v.point.coordinate).flatMap { $0.chainage.isFinite ? $0.chainage : nil }
        }
        if VehicleMapPosition.mustSnap(drawn: driver.chainage, target: v.target, basis: v.basis, previous: previousBasis) { driver.reset() }
        previousBasis = v.basis
        // The evidence is as of its own time; a time in the future (a clock moved back) is taken as now.
        let at = next.asOf.isFiniteInstant && next.asOf <= now ? next.asOf : now
        driver.update(v.target, at: at)
    }

    /// The glyph this frame: gliding along the line, or (`snap`: Reduce Motion, a theme whose vehicle steps, a fixed clock)
    /// where the evidence puts it. nil when there is no vehicle.
    public mutating func frame(at now: Date, snap: Bool) -> MapGlyphDraw? {
        guard let model, let v = model.vehicle else { return nil }
        guard !snap, now.isFiniteInstant, let path, path.isUsable, let base = baseChainage,
              let drawn = driver.frame(at: now), drawn.isFinite else {
            return MapGlyphDraw(point: v.point, heading: v.heading, chainage: baseChainage)
        }
        let c = min(max(base + (drawn - v.chainage), 0), path.length)
        guard let place = path.point(at: c).flatMap(GeoPoint.init) else { return MapGlyphDraw(point: v.point, heading: v.heading, chainage: baseChainage) }
        return MapGlyphDraw(point: place, heading: path.bearing(at: c) ?? v.heading, chainage: c)
    }

    /// Forget the glide (the next frame places the glyph at the evidence).
    public mutating func reset() {
        driver.reset()
        key = nil
        previousBasis = nil
        path = nil
        pathKey = nil
        baseChainage = nil
    }

    // MARK: Follow

    /// The rider moved the map by hand: the camera stops following and Re-centre shows.
    public mutating func userMoved() { follow.userMoved() }

    /// Re-centre: following again, the next frame moves the camera at once.
    public mutating func recentre() { follow.recentre() }

    /// Whether the camera should move now to keep `points` in the visible part (screen points, y down).
    public mutating func shouldMoveCamera(points: [RouteOffset.PlanarPoint], visible: (x: Double, y: Double, width: Double, height: Double),
                                          now: Date) -> Bool {
        follow.shouldMove(points: points, visible: visible, now: now)
    }
}
