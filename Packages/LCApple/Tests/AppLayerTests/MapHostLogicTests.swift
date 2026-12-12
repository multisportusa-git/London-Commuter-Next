@testable import Presentation
@testable import Application
@testable import Domain
@testable import TestSupport
import CoreLocation
import Foundation
import Testing

// ADR-033 PR 2: the host's logic with no UIKit in it (`MapGlide`: the glide and the follow state; `MapPlacingToken`). The
// real MKMapView calls exactly these, so the failure-mode rows of the ADR that belong to the host are tested here, on the Mac.
// Each was checked red: the mutations in the PR description (rule removed, test fails).

private func metres(_ a: GeoPoint, _ b: GeoPoint) -> Double { RoutePath.metres(a.coordinate, b.coordinate) }

/// Frames every 0.1 s from `from` for `seconds`; returns the last glyph and every longitude seen.
private func run(_ g: inout MapGlide, from: Date, seconds: Double, snap: Bool = false) -> (last: MapGlyphDraw?, longitudes: [Double]) {
    var last: MapGlyphDraw?
    var lons: [Double] = []
    var t = 0.0
    while t <= seconds + 1e-9 {
        last = g.frame(at: from.addingTimeInterval(t), snap: snap)
        if let l = last { lons.append(l.point.longitude) }
        t += 0.1
    }
    return (last, lons)
}

@Suite("ADR-033 PR 2: the host's glide")
struct MapGlideTests {
    @Test func theGlyphGlidesAlongTheLineAndStopsAtTheHeldStop() throws {
        var g = MapGlide()
        g.ingest(MapFx.model(vehicle: .some(MapFx.vehicle(speed: 5))), at: MapFx.t0)
        let r = run(&g, from: MapFx.t0, seconds: 60)
        #expect(r.longitudes.count > 100)
        #expect(zip(r.longitudes, r.longitudes.dropFirst()).allSatisfy { $1 >= $0 - 1e-9 }, "never backwards")
        let last = try #require(r.last)
        #expect(last.point.longitude > MapFx.pt(1.5).longitude + 0.0003, "it moved on")
        #expect(last.point.longitude <= MapFx.pt(2).longitude + 1e-6, "never past the stop the list has not passed")
        #expect(last.heading != nil && abs(last.heading! - 90) < 1, "the route's bearing there (east)")
    }

    @Test func onARunThatRetracesARoadTheGlyphGlidesAlongItsOwnPass() throws {
        // Out east to point 2, back west over the same road: the vehicle is on the way back (3 of 6 steps along). Projecting its point
        // onto the line finds the first pass, so it would glide east, back along the road it has been down.
        let spur = [MapFx.pt(0), MapFx.pt(2), MapFx.pt(-2)]
        let unit = RoutePath(spur.map(\.coordinate)).length / 6
        let c = 500 + 3 * unit
        let v = TripMapModel.Vehicle(point: MapFx.pt(1), heading: 270, chainage: c, target: MotionTarget(chainage: c, speed: 5, upper: c + 2 * unit),
                                     basis: .interpolated, source: .estimated, asOf: MapFx.t0, fixAge: nil, heldAtList: false)
        var g = MapGlide()
        g.ingest(MapFx.model(vehicle: .some(v), run: spur, pathOrigin: 500), at: MapFx.t0)
        let r = run(&g, from: MapFx.t0, seconds: 30)
        let last = try #require(r.last)
        #expect(last.point.longitude < MapFx.pt(1).longitude - 0.0003, "it moved on, west")
        #expect(last.heading != nil && abs(last.heading! - 270) < 1, "heading west on the way back")
    }

    @Test func aSnappedFrameOnASpurStillCarriesTheVehiclesOwnPassMetres() throws {
        // Review of #510, finding 4: under Reduce Motion (snap) the frame has no glide, and the scene then projected the point onto
        // the first pass of the retraced road. It must carry the vehicle's own metres on the drawn line.
        let spur = [MapFx.pt(0), MapFx.pt(2), MapFx.pt(-2)]
        let unit = RoutePath(spur.map(\.coordinate)).length / 6
        let c = 500 + 3 * unit
        let v = TripMapModel.Vehicle(point: MapFx.pt(1), heading: 270, chainage: c, target: MotionTarget(chainage: c, speed: 5, upper: c + 2 * unit),
                                     basis: .interpolated, source: .estimated, asOf: MapFx.t0, fixAge: nil, heldAtList: false)
        var g = MapGlide()
        g.ingest(MapFx.model(vehicle: .some(v), run: spur, pathOrigin: 500), at: MapFx.t0)
        let snapped = g.frame(at: MapFx.t0, snap: true)
        let f = try #require(snapped)
        let at = try #require(f.chainage, "the snapped frame knows where on the line it is")
        #expect(abs(at - 3 * unit) < 1, "the vehicle's own metres from where the line begins, not the first pass")
    }

    @Test func reduceMotionSnapsToTheEvidenceWithNoGlide() throws {
        var g = MapGlide()
        let v = MapFx.vehicle(speed: 5)
        g.ingest(MapFx.model(vehicle: .some(v)), at: MapFx.t0)
        let r = run(&g, from: MapFx.t0, seconds: 20, snap: true)
        #expect(Set(r.longitudes).count == 1 && r.last?.point == v.point, "where the evidence puts it, every frame")
    }

    @Test func newEvidenceMovesTheTargetNotTheGlyphInOneFrame() throws {
        var g = MapGlide()
        g.ingest(MapFx.model(vehicle: .some(MapFx.vehicle(at: 1.2, upper: 4 * MapFx.step))), at: MapFx.t0)
        _ = run(&g, from: MapFx.t0, seconds: 2)
        // TfL moves its figure 100 m on; the glyph closes the gap over seconds, never in one frame.
        let t1 = MapFx.t0.addingTimeInterval(2)
        g.ingest(MapFx.model(vehicle: .some(MapFx.vehicle(at: 2.0, upper: 4 * MapFx.step)), asOf: t1), at: t1)
        let firstRaw = g.frame(at: t1.addingTimeInterval(0.1), snap: false)
        let first = try #require(firstRaw)
        #expect(metres(first.point, MapFx.pt(2.0)) > 50, "still on its way")
        let laterRaw = run(&g, from: t1.addingTimeInterval(0.2), seconds: 40).last
        let later = try #require(laterRaw)
        #expect(metres(later.point, MapFx.pt(2.0)) < 5, "and there")
    }

    @Test func aLegHandoverLeavesNoGlyphFromTheLegBefore() throws {
        var g = MapGlide()
        g.ingest(MapFx.model(legID: "leg-0", vehicle: .some(MapFx.vehicle(at: 1.5, speed: 5))), at: MapFx.t0)
        _ = run(&g, from: MapFx.t0, seconds: 5)
        let t1 = MapFx.t0.addingTimeInterval(6)
        let next = MapFx.vehicle(at: 3.5, upper: 4 * MapFx.step)
        g.ingest(MapFx.model(legID: "leg-1", vehicle: .some(next), asOf: t1), at: t1)
        let fRaw = g.frame(at: t1, snap: false)
        let f = try #require(fRaw)
        #expect(metres(f.point, next.point) < 1, "straight at the next leg's vehicle, not gliding from the old one")
    }

    @Test func theLineRunBackwardsStartsTheGlideAgain() throws {
        var g = MapGlide()
        g.ingest(MapFx.model(vehicle: .some(MapFx.vehicle(at: 1.2, speed: 5, upper: 4 * MapFx.step)), reversed: false), at: MapFx.t0)
        _ = run(&g, from: MapFx.t0, seconds: 3)
        let t1 = MapFx.t0.addingTimeInterval(4)
        let far = MapFx.vehicle(at: 3.2, upper: 4 * MapFx.step)
        // Positions are measured from the other end now: placed at the new evidence, not run across the line.
        g.ingest(MapFx.model(vehicle: .some(far), reversed: true, asOf: t1), at: t1)
        let fRaw = g.frame(at: t1, snap: false)
        let f = try #require(fRaw)
        #expect(metres(f.point, far.point) < 1)
    }

    /// The legacy screen's rule (`LineTimelineView.tick`): the opening estimate giving way to TfL's figures the FIRST time is
    /// placed; a later blip back to the estimate and on to live again glides (placing then could jump the glyph backwards).
    @Test func onlyTheFirstEstimateToLivePlacesTheGlyph() throws {
        var g = MapGlide()
        func ingest(_ at: Double, live: Bool, chainageAt i: Double) {
            let t = MapFx.t0.addingTimeInterval(at)
            g.ingest(MapFx.model(vehicle: .some(MapFx.vehicle(at: i, upper: 4 * MapFx.step)), isLive: live, asOf: t), at: t)
        }
        ingest(0, live: false, chainageAt: 1.0)
        _ = run(&g, from: MapFx.t0, seconds: 2)
        // First live answer, well ahead: placed there at once.
        ingest(2, live: true, chainageAt: 2.5)
        let placedRaw = g.frame(at: MapFx.t0.addingTimeInterval(2), snap: false)
        let placed = try #require(placedRaw)
        #expect(metres(placed.point, MapFx.pt(2.5)) < 1, "first live: placed, not glided")
        _ = run(&g, from: MapFx.t0.addingTimeInterval(2), seconds: 20)
        // A TfL blip (an empty poll) and back: the evidence jumps 60 m back to the estimate; the glyph never jumps back.
        ingest(23, live: false, chainageAt: 2.1)
        let blipRaw = g.frame(at: MapFx.t0.addingTimeInterval(23.1), snap: false)
        let blip = try #require(blipRaw)
        #expect(blip.point.longitude >= MapFx.pt(2.5).longitude - 1e-5, "never backwards (to within the metres the test line is off the great circle)")
        ingest(25, live: true, chainageAt: 2.6)
        let againRaw = g.frame(at: MapFx.t0.addingTimeInterval(25.1), snap: false)
        let again = try #require(againRaw)
        #expect(metres(again.point, MapFx.pt(2.6)) > 5, "glides on: not placed at the new figure")
        #expect(again.point.longitude >= blip.point.longitude - 1e-9, "and still not backwards")
    }

    /// R120: the glyph never stays ahead of the rider's GPS while the line says "From your GPS".
    @Test func theRidersGPSTakingOverPlacesTheGlyphAtTheRider() throws {
        var g = MapGlide()
        // No fix: the estimate has the glyph at point 3 (gliding ahead, target well on).
        g.ingest(MapFx.model(vehicle: .some(MapFx.vehicle(at: 3.0, upper: 4 * MapFx.step))), at: MapFx.t0)
        _ = run(&g, from: MapFx.t0, seconds: 2)
        // A good fix arrives 80 m behind it: the glyph is put there, not left ahead of the rider.
        let t1 = MapFx.t0.addingTimeInterval(3)
        let rider = MapFx.vehicle(at: 2.4, upper: 4 * MapFx.step, basis: .riderGPS, source: .fromYourGPS, fixAge: 1)
        g.ingest(MapFx.model(vehicle: .some(rider), asOf: t1), at: t1)
        let fRaw = g.frame(at: t1, snap: false)
        let f = try #require(fRaw)
        #expect(metres(f.point, rider.point) < 1, "at the rider's GPS")
    }

    @Test func aTrainIsNotHeldToABusesSpeed() throws {
        // A 5 km line; the evidence runs 4.7 km on from where the glyph was: a long way to close at full tilt.
        let line = (0...40).map { MapFx.pt(Double($0)) }
        func progress(_ mode: WireMode) throws -> Double {
            var g = MapGlide()
            g.ingest(MapFx.model(mode: mode, route: line, stops: [], vehicle: .some(MapFx.vehicle(at: 1.0, upper: 40 * MapFx.step))), at: MapFx.t0)
            _ = run(&g, from: MapFx.t0, seconds: 1)
            let t1 = MapFx.t0.addingTimeInterval(1)
            g.ingest(MapFx.model(mode: mode, route: line, stops: [], vehicle: .some(MapFx.vehicle(at: 39.0, upper: 40 * MapFx.step)), asOf: t1), at: t1)
            let lastRaw = run(&g, from: t1, seconds: 40).last
            let last = try #require(lastRaw)
            return metres(MapFx.pt(1.0), last.point)
        }
        let bus = try progress(.bus), tube = try progress(.tube)
        #expect(tube > bus + 100, "the train closes the gap faster (40 m/s cap, not 16): \(tube) vs \(bus) m")
    }

    @Test func aLegBoardedPartWayAlongItsLineGlidesOnTheLegNotTheLine() throws {
        // The model's chainages are on the whole line's scale; the route is the leg only. 5 km in.
        var g = MapGlide()
        let v = MapFx.vehicle(at: 1.5, speed: 5, offset: 5_000)
        g.ingest(MapFx.model(vehicle: .some(v)), at: MapFx.t0)
        let r = run(&g, from: MapFx.t0, seconds: 60)
        let last = try #require(r.last)
        #expect(last.point.longitude > MapFx.pt(1.5).longitude + 0.0003 && last.point.longitude <= MapFx.pt(2).longitude + 1e-6)
        #expect(zip(r.longitudes, r.longitudes.dropFirst()).allSatisfy { $1 >= $0 - 1e-9 })
    }

    @Test func aReplacedLineStartsTheGlideAgainOnTheNewScale() throws {
        var g = MapGlide()
        g.ingest(MapFx.model(vehicle: .some(MapFx.vehicle(at: 1.5, speed: 5))), at: MapFx.t0)
        _ = run(&g, from: MapFx.t0, seconds: 5)
        // The line is re-fetched: the same leg, a route one point shorter and chainages 3 km further on.
        let t1 = MapFx.t0.addingTimeInterval(6)
        let shorter = Array(MapFx.route.dropLast())
        let v = MapFx.vehicle(at: 1.5, speed: 0, offset: 3_000)
        g.ingest(MapFx.model(route: shorter, vehicle: .some(v), asOf: t1), at: t1)
        let fRaw = g.frame(at: t1, snap: false)
        let f = try #require(fRaw)
        #expect(metres(f.point, v.point) < 1, "placed at the evidence on the new scale, not offset by the old one")
    }

    // MARK: Follow settles

    /// A follow move frames the points with room to spare: right after it, none of them is outside the comfort box, so the
    /// next frame does not move the camera again (and the rider's own pan is not undone a second later).
    @Test func aFollowMoveLeavesEveryPointInsideTheComfortBox() throws {
        let points = [MapFx.pt(1.5), MapFx.pt(2.0), MapFx.pt(4.0)]
        let region = try #require(GeoRegion.enclosing(points, padding: MapGlide.followPadding, minimumMetres: 150))
        for size in [CGSize(width: 390, height: 300), CGSize(width: 390, height: 700)] {
            let projection = try #require(MapProjection(region: region, size: size))
            let screen = points.map { p -> RouteOffset.PlanarPoint in
                let q = projection.point(p)
                return RouteOffset.PlanarPoint(x: Double(q.x), y: Double(q.y))
            }
            var follow = MapFollowState()
            let moved = follow.shouldMove(points: screen, visible: (x: 0, y: 0, width: Double(size.width), height: Double(size.height)), now: MapFx.t0)
            #expect(!moved, "\(size): settled")
        }
        // And the model's own framing (padding 1.25) would not have settled: why the follow does not use it.
        let tight = try #require(GeoRegion.enclosing(points, padding: 1.25, minimumMetres: 150))
        let projection = try #require(MapProjection(region: tight, size: CGSize(width: 390, height: 300)))
        let screen = points.map { p -> RouteOffset.PlanarPoint in
            let q = projection.point(p)
            return RouteOffset.PlanarPoint(x: Double(q.x), y: Double(q.y))
        }
        var follow = MapFollowState()
        let tightMoves = follow.shouldMove(points: screen, visible: (x: 0, y: 0, width: 390, height: 300), now: MapFx.t0)
        #expect(tightMoves)
    }

    // MARK: Follow settles below the glyph row (D154)

    /// A view `size` showing `lonSpan` degrees across, on a Mercator-like scale at `latitude`: its span, as `map.region.span` says it.
    private func viewSpan(size: CGSize, lonSpan: Double, latitude: Double) -> (latitudeDelta: Double, longitudeDelta: Double) {
        (Double(size.height / size.width) * lonSpan * cos(latitude * .pi / 180), lonSpan)
    }

    /// Where `points` land (screen points, y down) once the camera does `move`: `.centre` keeps the zoom and puts the view's centre
    /// there; `.fit` zooms to fit the region into the area below `top` (what `setVisibleMapRect(_:edgePadding:)` does).
    private func landing(_ move: FollowMove, points: [GeoPoint], size: CGSize, top: Double, span: (latitudeDelta: Double, longitudeDelta: Double))
        -> [RouteOffset.PlanarPoint] {
        let w = Double(size.width), h = Double(size.height), cosine = cos(points[0].latitude * .pi / 180)
        switch move {
        case .centre(let c):
            let perLon = w / span.longitudeDelta, perLat = h / span.latitudeDelta
            return points.map { RouteOffset.PlanarPoint(x: w / 2 + ($0.longitude - c.longitude) * perLon, y: h / 2 - ($0.latitude - c.latitude) * perLat) }
        case .fit(let r):
            let scale = min(w / r.longitudeDelta, (h - top) * cosine / r.latitudeDelta)
            return points.map {
                RouteOffset.PlanarPoint(x: w / 2 + ($0.longitude - r.longitude) * scale,
                                        y: top + (h - top) / 2 - ($0.latitude - r.latitude) * scale / cosine)
            }
        }
    }

    /// The follow's settle invariant, on the area the rider sees below the glyph row: whatever the tile, the zoom and the points'
    /// spread (including the spreads the whole view holds but the area below the row does not), after the move no point is outside
    /// the comfort box, so the next frame does not move the camera again. The first D154 version centred at the view's middle and
    /// settled for none of the spreads near the edge of what the whole view holds.
    @Test func aFollowMoveLeavesEveryPointInsideTheComfortBoxBelowTheGlyphRow() throws {
        let top = 52.0
        var tried = 0
        for size in [CGSize(width: 390, height: 240), CGSize(width: 390, height: 340), CGSize(width: 390, height: 680)] {
            for zoom in [0.004, 0.008, 0.016, 0.03, 0.06] {
                for spread in [0.0005, 0.002, 0.004, 0.008, 0.012, 0.02, 0.05] {
                    let points = [try #require(GeoPoint(latitude: 51.5, longitude: -0.1)),
                                  try #require(GeoPoint(latitude: 51.5 + spread * 0.3, longitude: -0.1 + spread))]
                    let span = viewSpan(size: size, lonSpan: zoom, latitude: 51.5)
                    let move = try #require(MapGlide.followMove(points: points, viewSpan: span, height: Double(size.height), top: top))
                    let screen = landing(move, points: points, size: size, top: top, span: span)
                    var follow = MapFollowState()
                    let moved = follow.shouldMove(points: screen, visible: (x: 0, y: top, width: Double(size.width), height: Double(size.height) - top),
                                                  now: MapFx.t0)
                    #expect(!moved, "\(size) zoom \(zoom) spread \(spread): \(move) leaves a point outside the comfort box: \(screen)")
                    tried += 1
                }
            }
        }
        #expect(tried == 105)
    }

    /// The review's case: the points fit the whole view at the rider's zoom but not the area below the glyph row, so the camera
    /// zooms out (a pan alone would leave them above the box's line for ever).
    @Test func pointsThatFitTheWholeViewButNotTheAreaBelowTheRowZoomOut() throws {
        let size = CGSize(width: 390, height: 340)
        let span = viewSpan(size: size, lonSpan: 0.02, latitude: 51.5)
        // Padded to 1.7 x the spread, 0.95 of the view's height: inside the whole view, over the 288 / 340 below the row.
        let spread = span.latitudeDelta * 0.95 / MapGlide.followPadding
        let points = [try #require(GeoPoint(latitude: 51.5, longitude: -0.1)), try #require(GeoPoint(latitude: 51.5 + spread, longitude: -0.1))]
        let move = try #require(MapGlide.followMove(points: points, viewSpan: span, height: 340, top: 52))
        guard case .fit = move else { Issue.record("\(move): expected a zoom out"); return }
        // And the same points in a tile with no row to clear keep the rider's zoom.
        let plain = try #require(MapGlide.followMove(points: points, viewSpan: span, height: 340, top: 0))
        guard case .centre = plain else { Issue.record("\(plain): expected a pan"); return }
    }

    @Test func nothingToFollowOrNoViewIsNeverACrashNorAPan() throws {
        let span = viewSpan(size: CGSize(width: 390, height: 340), lonSpan: 0.02, latitude: 51.5)
        #expect(MapGlide.followMove(points: [], viewSpan: span, height: 340, top: 52) == nil)
        let one = [try #require(GeoPoint(latitude: 51.5, longitude: -0.1))]
        // A view that says nothing (no span, no height): the camera fits the points, never pans on numbers it cannot trust.
        let blank: (latitudeDelta: Double, longitudeDelta: Double) = (.nan, .nan)
        guard case .fit = try #require(MapGlide.followMove(points: one, viewSpan: blank, height: 340, top: 52)) else {
            Issue.record("a view whose span is not a number should fit, not pan"); return
        }
        for height in [0.0, -1, .nan] {
            guard case .fit = try #require(MapGlide.followMove(points: one, viewSpan: span, height: height, top: 52)) else {
                Issue.record("height \(height): should fit, not pan"); return
            }
        }
    }

    @Test func noVehicleClearsTheGlyphAndItComesBackAtTheEvidence() throws {
        var g = MapGlide()
        g.ingest(MapFx.model(vehicle: .some(MapFx.vehicle(speed: 5))), at: MapFx.t0)
        _ = run(&g, from: MapFx.t0, seconds: 5)
        g.ingest(MapFx.model(vehicle: .some(nil)), at: MapFx.t0.addingTimeInterval(6))
        let cleared = g.frame(at: MapFx.t0.addingTimeInterval(6.1), snap: false)
        #expect(cleared == nil && !g.isGliding)
        g.ingest(nil, at: MapFx.t0.addingTimeInterval(7))
        let noModel = g.frame(at: MapFx.t0.addingTimeInterval(7.1), snap: false)
        #expect(noModel == nil, "no model, no glyph")
        let back = MapFx.vehicle(at: 3, upper: 4 * MapFx.step)
        g.ingest(MapFx.model(vehicle: .some(back)), at: MapFx.t0.addingTimeInterval(8))
        let fRaw = g.frame(at: MapFx.t0.addingTimeInterval(8), snap: false)
        let f = try #require(fRaw)
        #expect(metres(f.point, back.point) < 1)
    }

    @Test func aClockThatMovesBackNeverMovesTheGlyphBack() throws {
        var g = MapGlide()
        g.ingest(MapFx.model(vehicle: .some(MapFx.vehicle(speed: 5))), at: MapFx.t0)
        let aheadRaw = run(&g, from: MapFx.t0, seconds: 8).last
        let ahead = try #require(aheadRaw)
        let backRaw = g.frame(at: MapFx.t0.addingTimeInterval(-50), snap: false)
        let back = try #require(backRaw)
        #expect(back.point.longitude >= ahead.point.longitude - 1e-9)
        // And evidence stamped in the future is taken as now: it neither crashes nor jumps.
        g.ingest(MapFx.model(vehicle: .some(MapFx.vehicle(speed: 5)), asOf: MapFx.t0.addingTimeInterval(9_000)), at: MapFx.t0.addingTimeInterval(9))
        let future = g.frame(at: MapFx.t0.addingTimeInterval(9.1), snap: false)
        #expect(future != nil)
    }

    @Test func aTimeThatIsNotANumberMovesNothingAndForgetsNothing() throws {
        var g = MapGlide()
        g.ingest(MapFx.model(vehicle: .some(MapFx.vehicle(speed: 5))), at: MapFx.t0)
        let beforeRaw = run(&g, from: MapFx.t0, seconds: 4).last
        let before = try #require(beforeRaw)
        let nan = Date(timeIntervalSinceReferenceDate: Double.nan)
        g.ingest(MapFx.model(vehicle: .some(MapFx.vehicle(at: 3.5, upper: 4 * MapFx.step))), at: nan)
        let stillRaw = g.frame(at: nan, snap: false)
        let still = try #require(stillRaw)
        #expect(metres(still.point, before.point) < 40, "the old evidence still stands; not the new, not nothing")
        #expect(g.isGliding)
    }

    @Test func aTargetThatIsNotAPlaceIsIgnoredAndTheGlyphStaysAtTheEvidence() throws {
        var g = MapGlide()
        let bad = TripMapModel.Vehicle(point: MapFx.pt(1.5), heading: 90, chainage: 1.5 * MapFx.step,
                                       target: MotionTarget(chainage: Double.nan, speed: 5, upper: Double.infinity),
                                       basis: .interpolated, source: .estimated, asOf: MapFx.t0, fixAge: nil, heldAtList: false)
        g.ingest(MapFx.model(vehicle: .some(bad)), at: MapFx.t0)
        let fRaw = run(&g, from: MapFx.t0, seconds: 3).last
        let f = try #require(fRaw)
        #expect(f.point == bad.point)
    }

    @Test func aLongHitchPlacesTheGlyphAtTheEvidenceRatherThanRacingIt() throws {
        var g = MapGlide()
        g.ingest(MapFx.model(vehicle: .some(MapFx.vehicle(speed: 5))), at: MapFx.t0)
        _ = run(&g, from: MapFx.t0, seconds: 2)
        let fRaw = g.frame(at: MapFx.t0.addingTimeInterval(600), snap: false)
        let f = try #require(fRaw)
        #expect(f.point.longitude <= MapFx.pt(2).longitude + 1e-6 && f.point.longitude >= MapFx.pt(1.5).longitude - 1e-6)
    }

    @Test func aRouteWithNothingToGlideOnDrawsTheGlyphWhereTheEvidenceIs() throws {
        for route in [nil, [], [MapFx.pt(0)]] as [[GeoPoint]?] {
            var g = MapGlide()
            let v = MapFx.vehicle(speed: 5)
            g.ingest(MapFx.model(route: route, vehicle: .some(v)), at: MapFx.t0)
            #expect(!g.isGliding)
            let lastRaw = run(&g, from: MapFx.t0, seconds: 3).last
            let last = try #require(lastRaw)
            #expect(last.point == v.point, "route \(String(describing: route?.count))")
        }
    }

    // MARK: Follow

    @Test func theRiderMovingTheMapPausesFollowingUntilRecentre() {
        var g = MapGlide()
        let visible = (x: 0.0, y: 0.0, width: 400.0, height: 800.0)
        let edge = [RouteOffset.PlanarPoint(x: 395, y: 400)]
        #expect(g.follow.isFollowing && g.follow.isFollowing)
        let moved166 = g.shouldMoveCamera(points: edge, visible: visible, now: MapFx.t0)
        #expect(moved166, "outside the comfort box: the camera follows")
        g.userMoved()
        #expect(!g.follow.isFollowing && !g.follow.isFollowing)
        let moved170 = g.shouldMoveCamera(points: edge, visible: visible, now: MapFx.t0.addingTimeInterval(30))
        #expect(!moved170, "paused: the camera stays where the rider put it")
        g.recentre()
        #expect(g.follow.isFollowing && g.follow.isFollowing)
        let moved174 = g.shouldMoveCamera(points: edge, visible: visible, now: MapFx.t0.addingTimeInterval(31))
        #expect(moved174, "and the next frame moves it at once")
    }

    @Test func theCameraMovesAtMostOnceASecondAndIgnoresWhatIsNotAPlace() {
        var g = MapGlide()
        let visible = (x: 0.0, y: 0.0, width: 400.0, height: 800.0)
        let edge = [RouteOffset.PlanarPoint(x: 395, y: 400)]
        let moved182 = g.shouldMoveCamera(points: edge, visible: visible, now: MapFx.t0)
        #expect(moved182)
        let moved184 = g.shouldMoveCamera(points: edge, visible: visible, now: MapFx.t0.addingTimeInterval(0.5))
        #expect(!moved184, "smooth, no jitter")
        let moved186 = g.shouldMoveCamera(points: edge, visible: visible, now: MapFx.t0.addingTimeInterval(1.5))
        #expect(moved186)
        let moved188 = g.shouldMoveCamera(points: [RouteOffset.PlanarPoint(x: Double.nan, y: 5)], visible: visible, now: MapFx.t0.addingTimeInterval(5))
        #expect(!moved188)
        let moved190 = g.shouldMoveCamera(points: edge, visible: (x: 0, y: 0, width: 0, height: 0), now: MapFx.t0.addingTimeInterval(9))
        #expect(!moved190, "no size yet")
        let moved192 = g.shouldMoveCamera(points: edge, visible: visible, now: Date(timeIntervalSinceReferenceDate: Double.nan))
        #expect(!moved192)
    }
}

// MARK: - Framing state (M-trip-map-centre)

@Suite("Map framing state: camera fits to leg on first layout and resets on leg change")
struct MapFramingStateTests {
    @Test func framesWhenRegionAndBoundsAreReady() {
        var s = MapFramingState()
        let applied = s.apply(tripID: "T", legID: "A", hasRegion: true, hasBounds: true)
        #expect(applied)
        #expect(s.framed)
    }

    @Test func appliesBeforeBoundsToDisplaceStaleCameraButNotYetFramed() {
        // Pre-layout: the call goes out to override any stale MapKit-restored camera, but framed
        // stays false so the call is retried once the map has valid bounds.
        var s = MapFramingState()
        let r1 = s.apply(tripID: "T", legID: "A", hasRegion: true, hasBounds: false)
        #expect(r1, "region applied pre-layout")
        #expect(!s.framed, "not yet finalized")
        let r2 = s.apply(tripID: "T", legID: "A", hasRegion: true, hasBounds: true)
        #expect(r2, "applied and finalized post-layout")
        #expect(s.framed)
        let r3 = s.apply(tripID: "T", legID: "A", hasRegion: true, hasBounds: true)
        #expect(!r3, "already framed: no further calls")
    }

    @Test func noRegionNoFrame() {
        var s = MapFramingState()
        let r = s.apply(tripID: "T", legID: "A", hasRegion: false, hasBounds: true)
        #expect(!r)
        #expect(!s.framed)
    }

    @Test func framingResetsOnLegChange() {
        // Bug (phone 27 Oct): a reused ChassisMapHost kept framed=true from the previous trip so
        // the new trip's camera was never applied — map opened on the old trip's location (Oxted/Godstone,
        // ~25 km from the 486 route). Only Re-centre fixed it.
        var s = MapFramingState()
        let r1 = s.apply(tripID: "T", legID: "leg-A", hasRegion: true, hasBounds: true)
        #expect(r1)
        #expect(s.framed)
        let reframed = s.apply(tripID: "T", legID: "leg-B", hasRegion: true, hasBounds: true)
        #expect(reframed, "a new leg must receive its own initial camera frame")
        #expect(s.framed)
        let r3 = s.apply(tripID: "T", legID: "leg-B", hasRegion: true, hasBounds: true)
        #expect(!r3, "framed: no second call")
    }

    @Test func recentreAlwaysAppliesRegardlessOfFramed() {
        var s = MapFramingState()
        _ = s.apply(tripID: "T", legID: "A", hasRegion: true, hasBounds: true)
        let r = s.recentre(tripID: "T", legID: "A", hasRegion: true, hasBounds: true)
        #expect(r)
    }

    @Test func recentreWithNoRegionOrNoBoundsDoesNothing() {
        var s = MapFramingState()
        _ = s.apply(tripID: "T", legID: "A", hasRegion: true, hasBounds: true)
        let r1 = s.recentre(tripID: "T", legID: "A", hasRegion: false, hasBounds: true)
        #expect(!r1)
        let r2 = s.recentre(tripID: "T", legID: "A", hasRegion: true, hasBounds: false)
        #expect(!r2)
    }

    @Test func framingResetsOnTripChangeEvenWhenLegIDIsUnchanged() {
        // Finding 1: leg IDs are positional ("leg-1"), so every fresh trip's first ride leg is "leg-1".
        // A reused Coordinator serving two consecutive trips must reset the camera even when legID matches.
        var s = MapFramingState()
        _ = s.apply(tripID: "trip-A", legID: "leg-1", hasRegion: true, hasBounds: true)
        #expect(s.framed)
        let reframed = s.apply(tripID: "trip-B", legID: "leg-1", hasRegion: true, hasBounds: true)
        #expect(reframed, "a new trip must receive its own initial camera frame even when legID is unchanged")
        #expect(s.framed)
        let r3 = s.apply(tripID: "trip-B", legID: "leg-1", hasRegion: true, hasBounds: true)
        #expect(!r3, "framed: no second call")
    }

    @Test func recentrePreLayoutOnLegChangeResetsFramedForSubsequentApply() {
        // Finding 3: when a leg change and a Re-centre coincide before layout (hasBounds=false), recentre
        // must reset framed so the next post-layout apply fires. Without the reset, framed=true from the
        // prior leg persists and the new leg's frame is never applied.
        var s = MapFramingState()
        _ = s.apply(tripID: "T", legID: "leg-A", hasRegion: true, hasBounds: true)
        _ = s.recentre(tripID: "T", legID: "leg-B", hasRegion: true, hasBounds: false)
        #expect(!s.framed, "recentre at a leg boundary pre-layout must reset framed so post-layout apply fires")
        let r = s.apply(tripID: "T", legID: "leg-B", hasRegion: true, hasBounds: true)
        #expect(r, "post-layout apply must fire after a leg-boundary recentre pre-layout")
    }
}

// MARK: - The token (R325)

@Suite("ADR-033 PR 2: placing the map holds a token", .endsAHang)
@MainActor
struct MapPlacingTokenTests {
    @Test func releaseIsIdempotent() {
        var released = 0
        let t = MapPlacingToken { released += 1 }
        #expect(!t.isReleased)
        t.release(); t.release(); t.release()
        #expect(released == 1 && t.isReleased)
    }

    @Test func oneStrayReleaseCannotSwitchOffAnotherScreensMap() {
        var placers = 0
        func place() -> MapPlacingToken { placers += 1; return MapPlacingToken { placers -= 1 } }
        let a = place(), b = place()
        a.release(); a.release(); a.release()
        #expect(placers == 1, "b still places the map")
        b.release()
        #expect(placers == 0)
    }

    @Test func aTokenThatIsDroppedReleasesItself() async {
        let released = Watched(0)
        do { _ = MapPlacingToken { released.update { $0 += 1 } } }
        await waitUntil { released.value > 0 }
        #expect(released.value == 1)
        // And one released by hand does not release again when dropped.
        do { let t = MapPlacingToken { released.update { $0 += 1 } }; t.release() }
        await Task { @MainActor in }.value   // queued after anything the drop (wrongly) queued
        #expect(released.value == 2)
    }

    @Test func anInertTokenDoesNothing() {
        let t = MapPlacingToken.inert
        t.release()
        #expect(t.isReleased)
    }
}
