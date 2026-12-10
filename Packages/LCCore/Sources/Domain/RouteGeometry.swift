import Foundation

// Route geometry for the tracker (Change 50, JB's field notes 2026-10-11 17:42).
//
// JB saw three things on route 486: the bus stopping short of stops, the
// route drawn as "straight lines connected by dots", and the corners of a
// roundabout drawn as chords. Causes: TfL's line string has 3-9 points
// between stops, and each stop dot was drawn at its own kerbside
// coordinate while the bus was placed by a chainage projected on the
// broker, so the two disagreed by tens of metres.
//
// Here the line is made smooth (every corner of TfL's line rounded
// into a curve, so a roundabout becomes an arc), or replaced stretch by stretch
// with Apple's road geometry when the app has it (`refined`), and every
// stop gets its chainage and its drawn point from that same line. The bus
// and the stops then share one reference: when the bus is at a stop's
// chainage it is drawn on the stop's dot.

/// The road line plus where each stop sits on it, built once per route.
public struct RouteGeometry: Sendable {
    /// The drawn road line, in sequence order.
    public let path: RoutePath
    /// Metres along `path` of each station, in sequence order; nil for a
    /// station without coordinates.
    public let chainage: [Double?]
    /// Where each station is drawn: its point on `path`.
    public let snapped: [Coordinate?]
    /// How the line was made, for the ride recorder and diagnostics.
    public let source: Source

    public enum Source: String, Sendable { case road = "apple", smoothed = "tfl-smoothed", chords = "stop-chords"
        /// Journey legs (Change 57): a TfL line's own track; rail chords rounded into curves.
        case tflLine = "tfl-line", railCurves = "rail-curves"
        /// Change 100: a rail line's own track from TfL's Journey Planner.
        case plannerTrack = "planner-track"
        /// Change 101: London's rail track, shipped with the app.
        case networkTrack = "network-track" }

    /// Builds the geometry. `refined`, when given, is a road-accurate line
    /// for the whole sequence (Apple's directions, stretch by stretch).
    public static func build(sequence: LineSequence, refined: [Coordinate]? = nil,
                             refinedSource: Source = .road) -> RouteGeometry {
        let stops = sequence.stations.map(\.coordinate)
        var source = Source.chords
        var coords: [Coordinate]
        if let refined, refined.count > 1 {
            // Track from the planner is drawn as given, with its gentlest
            // corners rounded (as a road from Apple is).
            coords = refinedSource == .plannerTrack || refinedSource == .networkTrack ? RouteSmoothing.rounded(RouteSmoothing.dedupe(refined), spacing: 3, maxCut: 20) : refined
            source = refinedSource
        } else {
            let raw = (sequence.path ?? []).compactMap { p -> Coordinate? in
                p.count == 2 ? Coordinate(latitude: p[0], longitude: p[1]) : nil
            }
            if raw.count > 1 {
                coords = RouteSmoothing.rounded(RouteSmoothing.dedupe(raw), spacing: 2)
                source = .smoothed
            } else {
                coords = RouteSmoothing.rounded(RouteSmoothing.dedupe(stops.compactMap { $0 }), spacing: 2)
            }
        }
        let path = RoutePath(coords)
        let chainage = RouteGeometry.snap(stops, to: path)
        let snapped = chainage.map { $0.flatMap { path.point(at: $0) } }
        return RouteGeometry(path: path, chainage: chainage, snapped: snapped, source: source)
    }

    public init(path: RoutePath, chainage: [Double?], snapped: [Coordinate?], source: Source) {
        self.path = path
        self.chainage = chainage
        self.snapped = snapped
        self.source = source
    }

    /// Each stop's chainage, in order and never going backwards. A stop is
    /// placed at the first stretch of road after the previous stop that
    /// passes within 30 m of it (so a road that loops back past a stop
    /// later can't steal it), else at its nearest point beyond the
    /// previous stop.
    static func snap(_ stops: [Coordinate?], to path: RoutePath) -> [Double?] {
        guard path.isUsable else { return stops.map { _ in nil } }
        var out: [Double?] = []
        var floor = 0.0
        for stop in stops {
            guard let stop, let hit = path.project(stop, from: floor, acceptWithin: 30) else { out.append(nil); continue }
            let c = max(hit.chainage, floor)
            out.append(c)
            floor = c
        }
        return out
    }
}

extension RoutePath {
    /// Nearest point on the path to `c`, searching only at or beyond
    /// `from` metres. Returns the first local match within `acceptWithin`
    /// metres when there is one (walking forward), else the global best
    /// beyond `from`.
    public func project(_ c: Coordinate, from: Double, acceptWithin: Double) -> (chainage: Double, offset: Double)? {
        guard isUsable, c.isUsablePlace, from.isFinite, !acceptWithin.isNaN else { return nil }
        let lat0 = c.latitude * .pi / 180
        func xy(_ p: Coordinate) -> (Double, Double) {
            (p.longitude * .pi / 180 * 6_371_000 * cos(lat0), p.latitude * .pi / 180 * 6_371_000)
        }
        let q = xy(c)
        var best = (chainage: from, offset: Double.infinity)
        var firstClose: (chainage: Double, offset: Double)?
        for i in 0..<(coordinates.count - 1) where cumulative[i + 1] >= from {
            let a = xy(coordinates[i]), b = xy(coordinates[i + 1])
            let dx = b.0 - a.0, dy = b.1 - a.1
            let l2 = dx * dx + dy * dy
            var t = l2 > 0 ? max(0, min(1, ((q.0 - a.0) * dx + (q.1 - a.1) * dy) / l2)) : 0
            // Don't look behind `from` on the segment that straddles it.
            let segLen = cumulative[i + 1] - cumulative[i]
            if cumulative[i] < from, segLen > 0 { t = max(t, (from - cumulative[i]) / segLen) }
            let d = hypot(q.0 - (a.0 + t * dx), q.1 - (a.1 + t * dy))
            let ch = cumulative[i] + t * segLen
            if d < best.offset { best = (ch, d) }
            if d <= acceptWithin {
                // Keep improving while still inside this close run.
                if firstClose == nil || d < firstClose!.offset { firstClose = (ch, d) }
            } else if firstClose != nil {
                break   // left the first close run: that's the stop's place
            }
        }
        return firstClose ?? (best.offset.isFinite ? best : nil)
    }

    /// The coordinates between two chainages (inclusive ends), for
    /// handing one stop-to-stop stretch to a road router.
    public func stretch(from a: Double, to b: Double) -> [Coordinate] { slice(from: a, to: b) }
}

public enum RouteSmoothing {
    /// Drops consecutive points closer than 0.5 m (TfL repeats points
    /// where its line strings join).
    /// Points that are not places (NaN, infinity, off the globe, (0, 0)) are dropped here too (R16).
    public static func dedupe(_ points: [Coordinate]) -> [Coordinate] {
        var out: [Coordinate] = []
        for p in points where p.isUsablePlace {
            if let last = out.last, RoutePath.metres(last, p) < 0.5 { continue }
            out.append(p)
        }
        return out
    }

    /// Rounds every corner of TfL's line into a curve, sampled about
    /// every `spacing` metres along it. Each corner becomes a quadratic
    /// Bézier from a point before it to a point after it, with the corner
    /// as control point, so the curve stays inside the turn (the way a bus
    /// takes it) and never swings out past the corner into buildings. A
    /// roundabout's many close points become one continuous arc; straight
    /// road stays straight. (A spline through the corner points instead
    /// bulged ~7 m outside a right-angle junction.)
    public static func rounded(_ points: [Coordinate], spacing: Double, maxCut: Double = 20) -> [Coordinate] {
        let points = points.filter(\.isUsablePlace)
        guard points.count > 2 else { return points }
        // A spacing that is zero or not a number would ask for an infinite number of samples (R16).
        let spacing = spacing.isFinite && spacing > 0.1 ? spacing : 0.1
        let lat0 = points[0].latitude * .pi / 180
        let k = 6_371_000.0
        let cosLat = cos(lat0)
        func xy(_ p: Coordinate) -> P2 {
            P2(x: p.longitude * .pi / 180 * k * cosLat, y: p.latitude * .pi / 180 * k)
        }
        func ll(_ v: P2) -> Coordinate {
            Coordinate(latitude: v.y / k * 180 / .pi, longitude: v.x / (k * cosLat) * 180 / .pi)
        }
        let p = points.map(xy)
        var out: [Coordinate] = [points[0]]
        for i in 1..<(p.count - 1) {
            let prev = p[i - 1], v = p[i], next = p[i + 1]
            let lin = prev.distance(to: v), lout = v.distance(to: next)
            guard lin > 0, lout > 0 else { continue }
            // Half of each neighbouring stretch at most, so neighbouring
            // corners' curves meet but never cross.
            let cut = min(maxCut, lin * 0.5, lout * 0.5)
            let a = P2.lerp(v, prev, cut / lin)
            let c = P2.lerp(v, next, cut / lout)
            out.append(ll(a))
            let n = min(max(2, Int(safe: (2 * cut / spacing).rounded(.up))), 10_000)
            for j in 1..<n {
                let t = Double(j) / Double(n)
                out.append(ll(P2.lerp(P2.lerp(a, v, t), P2.lerp(v, c, t), t)))
            }
            out.append(ll(c))
        }
        out.append(points[points.count - 1])
        return dedupe(out)
    }

    /// The largest distance, in metres, from any point of `a` to the
    /// polyline `b`. Used to accept Apple's road for a stretch only when
    /// it stays close to TfL's (buses use bus lanes and one-way pairs a
    /// car route can miss).
    public static func maxDeviation(_ a: [Coordinate], from b: [Coordinate]) -> Double {
        let path = RoutePath(b)
        guard path.isUsable else { return .infinity }
        return a.reduce(0) { worst, p in max(worst, path.project(p)?.offset ?? .infinity) }
    }
}

/// A point in local metres (east, north).
struct P2: Sendable {
    var x: Double
    var y: Double
    func distance(to o: P2) -> Double { ((o.x - x) * (o.x - x) + (o.y - y) * (o.y - y)).squareRoot() }
    /// a + (b - a) * t
    static func lerp(_ a: P2, _ b: P2, _ t: Double) -> P2 { P2(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t) }
}
