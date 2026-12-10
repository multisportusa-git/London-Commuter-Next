import Foundation

// Change 160: the route tracker's map, from JB's field test of 15 Oct (route 422, Charlton Park Road Stop Q to
// Wyndcliff Road, 09:48-09:51).
//
// R120: on board, dwelling at Charlton Road / Victoria Way, the bus glyph ran ~100 m ahead of the rider's blue dot
// and the stop was ticked passed, under "On board · position from your GPS". The tracker's GPS has a 5 m distance
// filter, so a bus standing at a stop gets no new fix; the last one (taken while it slowed in) went over 5 s old and
// was "carried on" at a bus's pace as if in a tunnel, never to come back (the drawn glyph never goes backwards, and
// was only put back once 150 m ahead). The stop then counted as passed because the glyph was 3 m beyond it.
// R121: the blue dot sat on the bus glyph; on board within 30 m the dot becomes a soft blue halo round the glyph.
// R122: the route line ran down the middle of the road (or the far side of it): it is now drawn a few points to the
// nearside of its own direction of travel (the UK drives on the left).

// MARK: - R120: where the glyph is drawn

/// Where the vehicle glyph goes while the rider may be on board: the rider's GPS snapped to the route when there is a
/// good fix, TfL's predictions (or the estimate) only when there is none.
public enum VehicleMapPosition {
    public enum Basis: String, Sendable, Equatable {
        /// A fresh, good fix: the vehicle is where the rider is, on the route.
        case riderGPS = "rider-gps"
        /// Held at the last good fix, never carried on: nothing newer while the GPS runs (it has not moved its 5 m
        /// distance filter: a bus at a stop, a train at a platform), or a bus whose location briefly failed. Said with
        /// the fix's age, never "not moving": no new fix is not proof of standing still (Change 160 review).
        case riderHeld = "rider-held"
        /// Rail only (Change 100, F5): only vague fixes since the last good one (a tunnel): carried on from it at a
        /// usual pace, never past the next stop.
        case tunnelCarry = "tunnel-carry"
        /// No usable rider evidence: TfL's predictions, or the estimate from the time due.
        case interpolated = "interpolated"

        public var isRider: Bool { self != .interpolated }
    }

    /// What the phone has reported since the last good fix.
    public enum SinceFix: Sendable, Equatable {
        /// Nothing, while the GPS has been running since before the fix and has not failed: with a distance filter
        /// that means it has not moved, except for a train with no signal at all (a tunnel), which looks the same.
        case nothing
        /// Only fixes too vague to place a vehicle (a tunnel, a canyon of tall buildings).
        case onlyVague
        /// Location failed since the good fix (CoreLocation's "location unknown": no signal): no evidence the rider
        /// is still. A bus keeps the fix with its age for `failedHold`; a train is carried on as in a tunnel.
        case failed
        /// The good fix was taken before the tracker last started or the app last came back to the front (it has no
        /// background updates): the phone may have gone a long way since. No evidence once it is not fresh.
        case beforeRestart
    }

    public struct Placement: Equatable, Sendable {
        public let chainage: Double
        public let basis: Basis
        public let target: MotionTarget
        /// Where the rider's last good fix is on the route: the evidence a stop has been left (`StopPassRule`).
        public let riderChainage: Double
        /// Metres per second the phone measured with that fix (0 when it did not know).
        public let riderSpeed: Double
        /// Seconds since that fix: the screen says it ("last GPS fix 40 s ago").
        public let fixAge: TimeInterval
    }

    /// A fix younger than this places the vehicle where it is (Change 100 review: waiting for 30 s stalled it).
    public static let freshFix: TimeInterval = 5
    /// No newer fix at all: the rider is held at the last good one for up to this long (a long dwell at a timing
    /// point), then TfL takes over again.
    public static let stillHold: TimeInterval = 180
    /// Location failed (no signal) on a bus: the last good fix is kept, with its age, for this long, then TfL takes over.
    public static let failedHold: TimeInterval = 30
    /// Rail in a tunnel: the last good fix carries the train on for this long (Change 100, F5).
    public static let tunnelCarry: TimeInterval = 180
    /// A fix stamped later than the phone's clock by more than this means the clock was moved back: no evidence.
    public static let clockSkew: TimeInterval = 5
    /// How far the drawn glyph may run ahead of a fresh fix between fixes (the glide), plus the speed measured.
    public static let leadMetres = 8.0
    /// The drawn glyph is put back on the rider's GPS when it has run more than this ahead of it (it never glides
    /// backwards), or fallen this far behind.
    public static let snapAhead = 15.0
    public static let snapBehind = 60.0
    /// The GPS gave way to TfL's figures, which are this far behind: placed there rather than frozen (Change 100).
    public static let snapFromInterpolation = 150.0

    /// Good enough to place a vehicle with. A rail line is drawn through its stations, so rail keeps Change 100's 100 m.
    public static func goodAccuracy(isBus: Bool) -> Double { isBus ? 50 : 100 }

    /// How far off the drawn line a rider on board may be (rail lines run 100-300 m off the track, Change 100).
    public static func offRouteLimit(isBus: Bool, accuracy: Double) -> Double { isBus ? max(60, 3 * accuracy) : 350 }

    /// What has happened since the good fix: `latest` the newest fix of any accuracy, `failedAt` the last location
    /// failure, `trackingSince` when the GPS last (re)started or the app last came back to the front.
    public static func since(latest: Date?, good: Date?, failedAt: Date? = nil, trackingSince: Date? = nil) -> SinceFix {
        guard let good, good.isFiniteInstant else { return .nothing }
        if let trackingSince, trackingSince.isFiniteInstant, good < trackingSince { return .beforeRestart }
        if let failedAt, failedAt.isFiniteInstant, failedAt > good { return .failed }
        guard let latest, latest.isFiniteInstant else { return .nothing }
        return latest > good ? .onlyVague : .nothing
    }

    /// The glyph's place from the rider, or nil when the rider's GPS is no evidence (not on board, no fix, a poor or
    /// stale fix, off the route, a clock moved back) and the predictions or the estimate place it instead.
    ///
    /// `looseRoute` (T2, JB 27 Oct): the drawn line is a known crude guess — a National Rail (or tube) leg with no
    /// line to fetch, drawn as a straight chord between the boarding and alighting stops (`TripMapBuilder.legSequence`).
    /// A rider on the real (curved) track is then far from that straight line as a matter of course, not evidence of
    /// the wrong vehicle, so the off-route gate is dropped: the rider's GPS still places the glyph (labelled "your
    /// position"). The accuracy and clock-skew gates stay; only the distance from a line that is itself a guess goes.
    public static func place(onBoard: Bool, fix: RiderFix?, since: SinceFix, path: RoutePath, stops: [Double],
                             isBus: Bool, now: Date, looseRoute: Bool = false) -> Placement? {
        guard onBoard, let fix, fix.coordinate.isUsablePlace, fix.accuracy.isFinite, fix.accuracy > 0,
              fix.accuracy <= goodAccuracy(isBus: isBus), fix.timestamp.isFiniteInstant, now.isFiniteInstant,
              let onPath = path.project(fix.coordinate), onPath.chainage.isFinite, onPath.offset.isFinite,
              looseRoute || onPath.offset <= offRouteLimit(isBus: isBus, accuracy: fix.accuracy) else { return nil }
        let rawAge = now.timeIntervalSince(fix.timestamp)
        guard rawAge.isFinite, rawAge > -clockSkew else { return nil }
        let age = max(0, rawAge)
        let s = onPath.chainage
        let speed = fix.speedKnown && fix.speed.isFinite ? max(0, fix.speed) : 0
        if age < freshFix {
            // A fresh fix places it, at the speed the phone measured, and it may glide on only a little before the
            // next fix (about one a second while moving).
            let upper = min(max(path.length, s), s + leadMetres + speed * 2)
            return Placement(chainage: s, basis: .riderGPS,
                             target: MotionTarget(chainage: s, speed: speed, upper: upper, responseTime: VehicleMotion.gpsResponse),
                             riderChainage: s, riderSpeed: speed, fixAge: age)
        }
        func held() -> Placement {
            Placement(chainage: s, basis: .riderHeld,
                      target: MotionTarget(chainage: s, speed: 0, upper: s, responseTime: VehicleMotion.gpsResponse),
                      riderChainage: s, riderSpeed: 0, fixAge: age)
        }
        func carry() -> Placement? {
            // A tunnel: carry on from the last good fix at a usual pace, never past the next stop on from it. A fix
            // that measured the rider standing still keeps it there.
            guard age < tunnelCarry else { return nil }
            let stopped = fix.speedKnown && fix.speed < 1
            let pace = stopped ? 0 : max(speed, 12)
            let nextStop = stops.first { $0 > s + RouteTrack.atStopMetres } ?? path.length
            let carried = min(s + age * pace, max(nextStop, s))
            return Placement(chainage: carried, basis: .tunnelCarry,
                             target: MotionTarget(chainage: carried, speed: carried >= nextStop ? 0 : pace, upper: max(nextStop, s),
                                                  responseTime: VehicleMotion.gpsResponse),
                             riderChainage: s, riderSpeed: speed, fixAge: age)
        }
        switch since {
        case .nothing:
            // Nothing new while the GPS runs: it has not moved 5 m (a bus at a stop: the field bug carried it on).
            // A train between stations with no fix at all is in a tunnel without signal (Change 100, F5): carried on.
            let atStation = stops.contains { $0.isFinite && abs($0 - s) <= RouteTrack.atStopMetres }
            if isBus || atStation { return age <= stillHold ? held() : nil }
            return carry()
        case .failed:
            // No signal: no evidence either way. A bus keeps the last good fix with its age, briefly; a train is in
            // a tunnel.
            if isBus { return age <= failedHold ? held() : nil }
            return carry()
        case .onlyVague:
            return isBus ? nil : carry()
        case .beforeRestart:
            // Held evidence comes only from the GPS as it runs now: a fix from before it (re)started is none.
            return nil
        }
    }

    /// Whether the screen's smoothed glyph must be placed at the evidence rather than glide to it: the rider's GPS
    /// taking over, the glyph run ahead of the rider (it never glides backwards) or far behind, or the GPS giving way
    /// to TfL's figures well behind it.
    public static func mustSnap(drawn: Double?, target: MotionTarget?, basis: Basis, previous: Basis?) -> Bool {
        guard let drawn, drawn.isFinite, let target, target.isUsable else { return false }
        let ahead = drawn - target.chainage
        if basis.isRider {
            guard let previous, previous.isRider else { return true }
            return ahead > snapAhead || -ahead > snapBehind
        }
        if let previous, previous.isRider { return ahead > snapFromInterpolation }
        return false
    }
}

// MARK: - R120: when a stop is passed

/// On board, a stop is passed (✓) only on evidence: the rider's GPS has left it, beyond a small radius in the
/// direction of travel, or (with no good fix) TfL no longer predicts it. Only with neither (no good fix and no live
/// data) does `RouteTrack` fall back to the estimate from the time due: stops behind the estimated bus are then
/// greyed as passed by the clock, but shown as an estimate ("~09:50", no ✓) under "On board · no GPS fix ·
/// estimated from the time due" (LineTimelineView), never as called at.
public enum StopPassRule {
    /// The rider's GPS must be this far beyond a stop along the route (GPS error is 5-15 m).
    public static let leaveRadius = 25.0
    /// Within this of a stop by GPS, stopped or pulling away, the bus is at it.
    public static let atStopRadius = 25.0
    /// Slower than this, the bus is standing.
    public static let stoppedSpeed = 2.0

    public struct Progress: Equatable, Sendable {
        /// The last stop passed, or the stop it is at when `dwelling`.
        public let reached: Int?
        public let dwelling: Bool
        /// The stop it is heading for next.
        public let upcoming: Int?
    }

    public static func isPassed(stop: Double, riderChainage: Double?, droppedByLive: Bool) -> Bool {
        if let riderChainage, riderChainage.isFinite { return riderChainage >= stop + leaveRadius }
        return droppedByLive
    }

    /// The stops' progress on board. `riderChainage`: the rider's last good fix on the route (nil without one).
    /// `droppedThrough`: the last stop TfL no longer predicts (live only; nil when not live). `vehicle`: where the
    /// glyph is, for TfL's "waiting at the stop it still predicts".
    /// `alight`: the rider's own stop (Change 163), held while `holdsAtAlight`; `riderWalking`: the rider's fix
    /// measured a walking pace (a known speed under `RouteTrack.alightWalkSpeed`).
    public static func onBoard(stops: [Double], riderChainage: Double?, riderSpeed: Double, droppedThrough: Int?,
                               vehicle: Double?, alight: Int? = nil, riderWalking: Bool = false) -> Progress {
        let count = stops.count
        guard count > 0 else { return Progress(reached: nil, dwelling: false, upcoming: nil) }
        var passed: Int?
        if let rider = riderChainage, rider.isFinite {
            passed = stops.lastIndex { isPassed(stop: $0, riderChainage: rider, droppedByLive: false) }
            let u = (passed ?? -1) + 1
            if u < count, abs(rider - stops[u]) <= atStopRadius,
               u == count - 1 || !(riderSpeed >= stoppedSpeed) || rider >= stops[u] {
                return Progress(reached: u, dwelling: true, upcoming: u + 1 < count ? u + 1 : nil)
            }
            if let a = alight, stops.indices.contains(a), holdsAtAlight(rider: rider, stop: stops[a], walking: riderWalking) {
                return Progress(reached: a, dwelling: true, upcoming: a + 1 < count ? a + 1 : nil)
            }
        } else if let dropped = droppedThrough {
            passed = dropped >= 0 ? min(dropped, count - 1) : nil
            let u = (passed ?? -1) + 1
            if u >= count {
                return Progress(reached: count - 1, dwelling: true, upcoming: nil)          // the end of the route
            }
            if let v = vehicle, v.isFinite, abs(v - stops[u]) <= RouteTrack.dwellMetres {
                return Progress(reached: u, dwelling: true, upcoming: u + 1 < count ? u + 1 : nil)
            }
        } else {
            return Progress(reached: nil, dwelling: false, upcoming: nil)
        }
        let u = (passed ?? -1) + 1
        return Progress(reached: passed, dwelling: false, upcoming: u < count ? u : nil)
    }
}

extension StopPassRule {
    /// Change 163 (R124, the 54 at Charlton Park Road): on board by GPS, a rider at their own stop, or a short walk past
    /// it (`RouteTrack.alightHoldMetres`) at a measured walking pace (the bus has pulled away, or they are leaving it),
    /// is AT it: never ticked off with the list moved on to the stop after. Only the alighting stop; a bus carrying the
    /// rider on past it is faster than this and passes it as before; an unknown speed (iOS -1) holds nothing.
    public static func holdsAtAlight(rider: Double, stop: Double, walking: Bool) -> Bool {
        guard walking, rider.isFinite, stop.isFinite else { return false }
        return rider >= stop - RouteTrack.atStopMetres && rider <= stop + RouteTrack.alightHoldMetres
    }
}

// MARK: - R121: the rider's dot on the glyph

/// On board and within 30 m of the glyph, the rider's blue dot is not drawn over it: the glyph gets a soft blue halo
/// (JB's decision, 15 Oct 11:2x, option 1). Further apart, the dot is drawn as usual at its true place.
public enum RiderMarker {
    public enum Style: Equatable, Sendable { case dot, halo }

    /// Within this of the glyph, the dot becomes the halo.
    public static let mergeMetres = 30.0
    /// Once a halo, it splits back into the dot beyond this (no flicker at the edge).
    public static let splitMetres = 40.0
    /// A vaguer fix keeps its own dot and glow: the halo would hide how unsure it is.
    public static let maxAccuracy = 50.0
    /// An older fix keeps its own dot.
    public static let maxAge: TimeInterval = 30
    /// The halo: concentric fading system location blue, from under the glyph out to nothing, no hard edge (points).
    public static let haloInnerRadius = 25.0
    public static let haloOuterRadius = 46.0

    public static func style(onBoard: Bool, rider: Coordinate?, accuracy: Double?, age: TimeInterval?,
                             vehicle: Coordinate?, previous: Style = .dot) -> Style {
        guard onBoard, let rider, let vehicle, rider.isUsablePlace, vehicle.isUsablePlace,
              let accuracy, accuracy.isFinite, accuracy > 0, accuracy <= maxAccuracy,
              let age, age.isFinite, age > -VehicleMapPosition.clockSkew, age <= maxAge else { return .dot }
        let limit = previous == .halo ? splitMetres : mergeMetres
        return RoutePath.metres(rider, vehicle) <= limit ? .halo : .dot
    }

    /// R125 (Stations map, JB 10:37-10:39): the glyph the rider is at, if any: the nearest within `mergeMetres` on a
    /// good fresh fix (kept until `splitMetres` once chosen). That glyph gets the halo and the dot is not drawn over it.
    public static func coinciding(rider: Coordinate?, accuracy: Double?, age: TimeInterval?,
                                  glyphs: [Coordinate?], previous: Int? = nil) -> Int? {
        func near(_ i: Int, _ was: Style) -> Bool {
            RiderMarker.style(onBoard: true, rider: rider, accuracy: accuracy, age: age, vehicle: glyphs[i], previous: was) == .halo
        }
        if let previous, glyphs.indices.contains(previous), near(previous, .halo) { return previous }
        guard let rider, rider.isUsablePlace else { return nil }
        return glyphs.indices
            .compactMap { i -> (index: Int, metres: Double)? in
                guard let glyph = glyphs[i], near(i, .dot) else { return nil }
                return (i, RoutePath.metres(rider, glyph))
            }
            .min { $0.metres < $1.metres }?.index
    }

    /// What VoiceOver says for the glyph when the halo is shown ("You're on this bus"); nil otherwise.
    public static func spokenLabel(_ style: Style, noun: String) -> String? {
        style == .halo ? "You're on this \(noun.lowercased())" : nil
    }
}

// MARK: - R122: the line on the nearside

/// Each direction's route line is drawn a fixed few points to its own nearside (the left in the UK), so opposite
/// directions sit side by side and the line is on the side of the road the bus is on. The glyph and the stop markers
/// move with it.
public enum RouteOffset {
    public enum DrivingSide: Sendable, Equatable { case left, right }

    /// Great Britain drives on the left.
    public static let uk: DrivingSide = .left
    /// The offset, in screen points (whatever the zoom): half a casing, so the two directions' white casings meet
    /// rather than overlap (review: at 3.5 pt they overlapped by 2 pt).
    public static let screenPoints = casingWidth / 2
    /// The route line's width (TrackerRouteRenderer.width): two directions closer than this would overlap.
    public static let lineWidth = 5.0
    /// The white casing under the line (TrackerRouteRenderer.casingWidth).
    public static let casingWidth = 9.0

    /// A point in a plane whose y grows downwards (screen points, MapKit's map points).
    public struct PlanarPoint: Equatable, Sendable {
        public var x: Double
        public var y: Double
        public init(x: Double, y: Double) { self.x = x; self.y = y }
    }

    /// The unit vector to the nearside of travel on `bearing` (degrees clockwise from north), as (east, north).
    /// Nil for a bearing that is not a number.
    public static func nearsideOffset(for bearing: Double, side: DrivingSide = uk) -> (east: Double, north: Double)? {
        guard bearing.isFinite else { return nil }
        let b = bearing * .pi / 180
        // Travel is (sin b, cos b) east/north; its left is a quarter turn anticlockwise.
        let left = (east: -cos(b), north: sin(b))
        return side == .left ? left : (east: -left.east, north: -left.north)
    }

    /// The same on screen: `heading` is the direction of travel in degrees clockwise from screen-up (bearing less the
    /// camera's heading); the result is `points` long, y down.
    public static func screenOffset(heading: Double, points: Double = screenPoints, side: DrivingSide = uk) -> PlanarPoint? {
        guard points.isFinite, let n = nearsideOffset(for: heading, side: side) else { return nil }
        return PlanarPoint(x: n.east * points, y: -n.north * points)
    }

    /// A polyline (y down) moved `distance` to the nearside of its own direction. Corners are mitred (limited to
    /// twice the distance); repeated points and a U-turn are handled; anything not a number is left where it is.
    public static func offset(_ points: [PlanarPoint], by distance: Double, side: DrivingSide = uk) -> [PlanarPoint] {
        guard points.count > 1, distance.isFinite, distance != 0 else { return points }
        // Each segment's unit normal to the nearside (y down: the left of (dx, dy) is (dy, -dx)).
        let normals: [PlanarPoint?] = (0..<(points.count - 1)).map { i in
            let dx = points[i + 1].x - points[i].x, dy = points[i + 1].y - points[i].y
            let len = (dx * dx + dy * dy).squareRoot()
            guard len.isFinite, len > 1e-9 else { return nil }
            return side == .left ? PlanarPoint(x: dy / len, y: -dx / len) : PlanarPoint(x: -dy / len, y: dx / len)
        }
        guard normals.contains(where: { $0 != nil }) else { return points }
        return points.indices.map { i in
            let incoming = i > 0 ? normals[..<i].last(where: { $0 != nil }) ?? nil : nil
            let outgoing = i < normals.count ? normals[i...].first(where: { $0 != nil }) ?? nil : nil
            guard let base = incoming ?? outgoing else { return points[i] }
            var m = base
            if let a = incoming, let b = outgoing {
                let sum = PlanarPoint(x: a.x + b.x, y: a.y + b.y)
                let len = (sum.x * sum.x + sum.y * sum.y).squareRoot()
                m = len > 1e-9 ? PlanarPoint(x: sum.x / len, y: sum.y / len) : b
            }
            let cosine = m.x * base.x + m.y * base.y
            let scale = 1 / max(cosine, 0.5)
            let p = PlanarPoint(x: points[i].x + m.x * distance * scale, y: points[i].y + m.y * distance * scale)
            return p.x.isFinite && p.y.isFinite ? p : points[i]
        }
    }
}

// MARK: - R131: the camera follows the bus

/// Whether the tracker's camera follows the bus (JB, 54 bus, 15 Oct 10:42: the glyph and his dot left the map and he
/// had to scroll by hand). Following keeps the bus (and the rider, on board) inside a comfort box of the map's visible
/// part, moving at most once a second. A pan, pinch or turn by hand pauses it until the rider taps Re-centre.
public struct MapFollowState: Equatable, Sendable {
    public enum Mode: Equatable, Sendable { case following, paused }

    public private(set) var mode: Mode = .following
    /// When the camera was last moved by following (nil: move at once).
    public private(set) var lastMove: Date?

    /// At most one camera move this often: smooth, no jitter.
    public static let minInterval: TimeInterval = 1
    /// The comfort box: the visible part of the map less this share of its width and height on each side. A point
    /// outside it brings the camera round.
    public static let comfortInset = 0.18

    public init() {}

    public var isFollowing: Bool { mode == .following }
    /// The Re-centre button shows while following is paused.
    public var showsRecentre: Bool { mode == .paused }

    /// The rider moved the map by hand.
    public mutating func userMoved() { mode = .paused }

    /// Re-centre tapped: following again, and the next frame moves the camera at once.
    public mutating func recentre() { mode = .following; lastMove = nil }

    /// Whether the camera should move now to keep `points` (screen points, y down) in view, given the map's visible
    /// part `visible` (x, y, width, height). Records the move when it says yes. Points not numbers are ignored.
    public mutating func shouldMove(points: [RouteOffset.PlanarPoint], visible: (x: Double, y: Double, width: Double, height: Double),
                                    now: Date) -> Bool {
        guard mode == .following, now.isFiniteInstant, visible.width > 0, visible.height > 0,
              visible.x.isFinite, visible.y.isFinite, visible.width.isFinite, visible.height.isFinite else { return false }
        if let lastMove, now.timeIntervalSince(lastMove) < Self.minInterval, now >= lastMove { return false }
        let dx = visible.width * Self.comfortInset, dy = visible.height * Self.comfortInset
        let outside = points.contains { p in
            guard p.x.isFinite, p.y.isFinite else { return false }
            return p.x < visible.x + dx || p.x > visible.x + visible.width - dx
                || p.y < visible.y + dy || p.y > visible.y + visible.height - dy
        }
        guard outside else { return false }
        lastMove = now
        return true
    }
}

// MARK: - R125: the Stations map opens on the rider

/// The Stations map opens centred on the rider, close enough in to tell the nearest stop apart (JB, 10:37: it opened
/// on the five nearest stations, a 2 km view where the bus stops were a heap over his dot).
public enum StationMapFraming {
    /// The view reaches at least this far from the rider, and no further than `maxRadius` to fit the nearest stop or
    /// the picked station.
    public static let minRadius = 120.0
    public static let maxRadius = 400.0

    /// Metres from the rider the map reaches on each side.
    public static func radius(rider: Coordinate, stops: [Coordinate], selected: Coordinate?) -> Double {
        guard rider.isUsablePlace else { return maxRadius }
        let nearest = stops.filter(\.isUsablePlace).map { RoutePath.metres(rider, $0) }.min() ?? minRadius
        var r = nearest
        if let selected, selected.isUsablePlace {
            let d = RoutePath.metres(rider, selected)
            if d <= maxRadius { r = max(r, d) }
        }
        return min(max(r, minRadius), maxRadius)
    }

    /// Points to frame: a box centred on the rider, `radius` to each side. Empty when the rider is not a place.
    public static func framePoints(rider: Coordinate, stops: [Coordinate],
                                   selected: Coordinate?) -> [Coordinate] {
        guard rider.isUsablePlace else { return [] }
        let r = radius(rider: rider, stops: stops, selected: selected)
        let dLat = r / 111_320
        let dLon = r / (111_320 * max(cos(rider.latitude * .pi / 180), 0.01))
        return [rider,
                Coordinate(latitude: rider.latitude + dLat, longitude: rider.longitude),
                Coordinate(latitude: rider.latitude - dLat, longitude: rider.longitude),
                Coordinate(latitude: rider.latitude, longitude: rider.longitude + dLon),
                Coordinate(latitude: rider.latitude, longitude: rider.longitude - dLon)]
    }
}

// MARK: - R130: the direction-of-travel nose

/// The glyph's direction-of-travel marker (JB's decision, 15 Oct 11:5x, option 3): a white chevron on a small dark
/// disc at the glyph's leading edge, turned to the heading. Replaces the small red arrowhead that vanished on the red
/// route line. Decorative: VoiceOver is not told about it.
public enum HeadingNose {
    /// R167 (JB, 16 Oct 00:1x): "reduce the arrow circle 25% from its current size, relatively speaking". Every
    /// part of the disc is this share of its R130 size (24 pt disc, 2 pt border, 3 pt chevron stroke, 10 x 6 pt
    /// chevron), so it keeps its proportions; the 30 x 24 pt plate is unchanged.
    public static let scale = 0.75
    /// The disc, in points: near-black fill, white border, white chevron with rounded caps.
    public static let discDiameter = 24.0 * scale
    public static let borderWidth = 2.0 * scale
    public static let chevronStroke = 3.0 * scale
    public static let chevronWidth = 10.0 * scale
    public static let chevronHeight = 6.0 * scale
    /// From the glyph's centre to the disc's centre: the disc's edge stays 19 pt from the glyph's centre, as in
    /// R130 (31 - 12), so it clears the 30 x 24 pt plate at every angle but its corners: 19 + 9 = 28.
    public static let distance = 19.0 + discDiameter / 2

    /// The disc's turn on screen, degrees clockwise from screen-up in [0, 360): the direction of travel (compass
    /// bearing) less the map camera's heading. Nil when either is not a number.
    public static func rotation(bearing: Double, cameraHeading: Double) -> Double? {
        guard bearing.isFinite, cameraHeading.isFinite else { return nil }
        let r = (bearing - cameraHeading).truncatingRemainder(dividingBy: 360)
        return r < 0 ? r + 360 : r
    }

    /// Where the disc's centre sits from the glyph's centre, on screen (y down), for a `rotation`.
    public static func centre(rotation: Double, distance: Double = distance) -> RouteOffset.PlanarPoint? {
        guard rotation.isFinite, distance.isFinite else { return nil }
        let r = rotation * .pi / 180
        return RouteOffset.PlanarPoint(x: sin(r) * distance, y: -cos(r) * distance)
    }

    /// The disc on screen: its centre from the glyph's centre (points, y down) and its turn (degrees clockwise
    /// from screen-up).
    public struct Placement: Equatable, Sendable {
        public let centre: RouteOffset.PlanarPoint
        public let rotation: Double
        public init(centre: RouteOffset.PlanarPoint, rotation: Double) { self.centre = centre; self.rotation = rotation }
    }

    /// R167: the disc for a glyph at `chainage` on `path`, with the map at `metresPerPoint` near the glyph and
    /// turned to `cameraHeading`. The disc sits where the route ahead leaves the circle of `distance` points round
    /// the glyph, turned to the route there: on the road after a bend at any zoom, never on the plate. A fixed
    /// 31 pt along the glyph's own bearing (R130) was ~8 m at close zoom but ~90 m at the default zoom, so it ran
    /// straight on past a bend, off the road, until the glyph reached it.
    /// - The route ends inside the circle: the route is taken on past its end along its last stretch, so the disc
    ///   stays on that stretch's extension, 28 pt away, and moves smoothly (review 1: the last bearing from the glyph
    ///   put it 84 m off the road when the route ends just after a bend).
    /// - A scale that isn't a positive number (no map size yet): the fixed nose on the glyph's bearing (R130).
    /// - No place or no bearing: nil (no nose), as before.
    public static func placement(path: RoutePath, at chainage: Double, metresPerPoint: Double,
                                 cameraHeading: Double) -> Placement? {
        guard path.isUsable, !chainage.isNaN, cameraHeading.isFinite else { return nil }
        let s = min(max(chainage, 0), path.length)
        func fixed(_ bearing: Double?) -> Placement? {
            guard let bearing, let r = rotation(bearing: bearing, cameraHeading: cameraHeading),
                  let c = centre(rotation: r) else { return nil }
            return Placement(centre: c, rotation: r)
        }
        let radius = distance * metresPerPoint
        guard metresPerPoint.isFinite, metresPerPoint > 0, radius.isFinite, let g = path.point(at: s) else {
            return fixed(path.bearing(at: s))
        }
        switch ahead(path: path, from: s, glyph: g, radius: radius, metresPerPoint: metresPerPoint, cameraHeading: cameraHeading) {
        case .placed(let p): return p
        case .unknown: return fixed(path.bearing(at: s))
        }
    }

    private enum Ahead { case placed(Placement), unknown }

    /// Walks the route from the glyph to where it leaves the circle of `radius` metres.
    private static func ahead(path: RoutePath, from s: Double, glyph g: Coordinate, radius: Double,
                              metresPerPoint: Double, cameraHeading: Double) -> Ahead {
        // Flat metres (east, north) round the glyph: exact enough over a few hundred metres.
        let mLat = 111_320.0, mLon = 111_320.0 * cos(g.latitude * .pi / 180)
        func xy(_ c: Coordinate) -> (x: Double, y: Double) {
            ((c.longitude - g.longitude) * mLon, (c.latitude - g.latitude) * mLat)
        }
        // The first vertex past the glyph.
        var lo = 0, hi = path.cumulative.count
        while lo < hi {
            let mid = (lo + hi) / 2
            if path.cumulative[mid] <= s { lo = mid + 1 } else { hi = mid }
        }
        typealias XY = (x: Double, y: Double)
        // Where a→b leaves the circle (a inside it, b outside), as a fraction of a→b; nil if it can't be found.
        func exit(_ a: XY, _ b: XY) -> Double? {
            let dx = b.x - a.x, dy = b.y - a.y
            let qa = dx * dx + dy * dy, qb = 2 * (a.x * dx + a.y * dy), qc = a.x * a.x + a.y * a.y - radius * radius
            let disc = qb * qb - 4 * qa * qc
            guard qa > 0, disc >= 0 else { return nil }
            let t = (-qb + disc.squareRoot()) / (2 * qa)
            return t.isFinite ? min(max(t, 0), 1) : nil
        }
        // The disc at `p` (metres from the glyph), turned to the compass `bearing`, onto the screen.
        func disc(at p: XY, bearing: Double?) -> Ahead {
            let towards = atan2(p.x, p.y) * 180 / .pi
            guard let bearing, let r = rotation(bearing: bearing, cameraHeading: cameraHeading),
                  let side = rotation(bearing: towards, cameraHeading: cameraHeading),
                  let c = centre(rotation: side, distance: hypot(p.x, p.y) / metresPerPoint),
                  c.x.isFinite, c.y.isFinite else { return .unknown }
            return .placed(Placement(centre: c, rotation: r))
        }
        var a: XY = (0, 0), aChainage = s
        // A zoomed-out map can put thousands of vertices inside the circle: stop looking after enough of them.
        let last = min(path.coordinates.count, lo + 2_000)
        for i in lo..<last {
            let b = xy(path.coordinates[i]), bChainage = path.cumulative[i]
            guard hypot(b.x, b.y) >= radius else { a = b; aChainage = bChainage; continue }
            guard let t = exit(a, b) else { return .unknown }
            return disc(at: (a.x + t * (b.x - a.x), a.y + t * (b.y - a.y)), bearing: path.bearing(at: aChainage + t * (bChainage - aChainage)))
        }
        guard last == path.coordinates.count else { return .unknown }
        // The route ends inside the circle: carry it on past its end along the bearing at its end (the same bearing the
        // disc had just before, so it doesn't snap round), out to the circle.
        guard let bearing = path.bearing(at: path.length) else { return .unknown }
        let end = xy(path.coordinates[path.coordinates.count - 1])
        let b = bearing * .pi / 180
        let far: XY = (end.x + sin(b) * 2 * radius, end.y + cos(b) * 2 * radius)
        guard let t = exit(a, far) else { return .unknown }
        return disc(at: (a.x + t * (far.x - a.x), a.y + t * (far.y - a.y)), bearing: bearing)
    }
}
