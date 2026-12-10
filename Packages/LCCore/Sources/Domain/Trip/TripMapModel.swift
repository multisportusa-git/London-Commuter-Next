import Foundation

// ADR-033 PR 1: the trip's map, as a value. Everything a map-first screen draws for this moment of the trip, as plain
// numbers (no MapKit, so the Watch product still builds): the leg's line, its stops (with the list's own status), the
// vehicle, the rider, and how to frame them. Pure, `Sendable`, `Equatable`. It is NOT part of `NowModel` or
// `TripScreenModel`: it is built beside them (`TripEngine.mapModel`, CommuterFeatures) from the same rules the legacy
// tracker map uses (`RouteTrack`, `VehicleMapPosition`, `RiderMarker`), and published with `current` so list and map agree.

/// A place as plain numbers. Always a usable place: finite, on the globe, and not the (0, 0) a missing value decodes to
/// (R16), so nothing downstream ever draws, frames or measures a NaN.
public struct GeoPoint: Equatable, Hashable, Sendable {
    public let latitude: Double
    public let longitude: Double

    public init?(latitude: Double, longitude: Double) {
        guard Coordinate(latitude: latitude, longitude: longitude).isUsablePlace else { return nil }
        self.latitude = latitude
        self.longitude = longitude
    }

    public init?(_ coordinate: Coordinate) {
        self.init(latitude: coordinate.latitude, longitude: coordinate.longitude)
    }

    public var coordinate: Coordinate { Coordinate(latitude: latitude, longitude: longitude) }
}

/// Why the rider's dot is not on the map. One line says it ("Location is off for this app"); never silent.
public enum RiderAbsence: String, Equatable, Sendable, CaseIterable {
    /// Permission not asked yet.
    case notAsked
    case denied
    case restricted
    /// "Precise Location" is off: an approximate place is never drawn as the rider's.
    case approximateOnly
    /// Allowed, but no fix yet (or an unreadable one).
    case noFix
    /// The newest fix is too old, or stamped later than the phone's clock.
    case stale
}

/// Defect V (JB 26 Oct): what the rider chose when the coming vehicle showed past the boarding stop.
public enum ComingVehicleChoice: String, Equatable, Sendable, CaseIterable {
    /// Keep tracking this vehicle (the pop-up is not asked again for it).
    case continueTracking
    /// Show the next approaching vehicle instead.
    case showNext
    /// Stop showing the coming vehicle (for this leg).
    case stopShowing
}

/// The trip's map for this moment.
public struct TripMapModel: Equatable, Sendable {
    /// One stop on the leg's line, boarding to alighting (or the end of the line when the alighting stop is unknown).
    public struct Stop: Equatable, Sendable, Identifiable {
        /// Position-based (a loop route repeats a stop id).
        public var id: String { "\(position):\(stopID)" }
        /// Place in the leg's stops, from the first stop drawn (the boarding stop, 0).
        public let position: Int
        public let stopID: String
        public let name: String
        /// The stop's place ON the drawn line (so a glyph at a stop sits on its dot). Stops without a place are not here.
        public let point: Sourced<GeoPoint>
        /// Metres along the whole line (the scale `Vehicle.chainage` is on too); nil when the line could not place it.
        public let chainage: Double?
        public let isBoarding: Bool
        public let isAlighting: Bool
        /// Copied from `NowModel.progress.stops[].status` (the list's own answer); nil when the list has no row for it.
        public let status: StopStatus?

        public init(position: Int, stopID: String, name: String, point: Sourced<GeoPoint>, chainage: Double?,
                    isBoarding: Bool, isAlighting: Bool, status: StopStatus?) {
            self.position = position; self.stopID = stopID; self.name = name; self.point = point; self.chainage = chainage
            self.isBoarding = isBoarding; self.isAlighting = isAlighting; self.status = status
        }
    }

    /// The vehicle the rider is on, and where it is drawn.
    public struct Vehicle: Equatable, Sendable {
        public let point: GeoPoint
        /// Compass bearing of the line there; nil when it cannot be said.
        public let heading: Double?
        /// Metres along the route.
        public let chainage: Double
        /// What the glide moves the drawn glyph towards (`VehicleMotion`).
        public let target: MotionTarget
        public let basis: VehicleMapPosition.Basis
        /// `.fromYourGPS` for the rider's fix or the held one; otherwise `.estimated` (TfL gives times, not places).
        public let source: Source
        /// The rider's fix time for GPS and carried positions (never "live"); the model's time for an estimate.
        public let asOf: Date
        /// Seconds since the rider's fix that placed it; nil when it was not placed by the rider.
        public let fixAge: TimeInterval?
        /// The glyph was held at the first stop the list has not passed (it never runs past the list).
        public let heldAtList: Bool
        /// Defect V: when TfL's answer this estimate rests on was true; nil when the rider's GPS placed it. An estimate is
        /// never passed off as exact: a screen says how old it is.
        public let dataAsOf: Date?
        /// Defect V (JB 26 Oct): the answer this estimate rests on is older than `staleAfter`. The glyph is NOT dropped: it is
        /// drawn greyed with the dashed ring and a stale-data notice, and its estimate keeps tracking.
        public let isStale: Bool
        /// Defect V (JB 26 Oct): before boarding, the vehicle is more than 5 m past the boarding stop. It is still drawn (while
        /// the rider is on the map); the screen asks whether to keep tracking it, show the next one, or stop showing it.
        public let passedBoardingStop: Bool
        /// Defect V: the rider chose "continue to track" for this vehicle past the stop: no pop-up.
        public let promptDismissed: Bool

        /// TfL's answer older than this many seconds makes a pre-board estimate stale (JB: 180 s).
        public static let staleAfter: TimeInterval = 180
        /// A vehicle this many metres past the boarding stop has passed it (JB: 5 m).
        public static let passedStopBy: Double = 5

        public init(point: GeoPoint, heading: Double?, chainage: Double, target: MotionTarget, basis: VehicleMapPosition.Basis,
                    source: Source, asOf: Date, fixAge: TimeInterval?, heldAtList: Bool, dataAsOf: Date? = nil,
                    isStale: Bool = false, passedBoardingStop: Bool = false, promptDismissed: Bool = false) {
            self.point = point; self.heading = heading; self.chainage = chainage; self.target = target; self.basis = basis
            self.source = source; self.asOf = asOf; self.fixAge = fixAge; self.heldAtList = heldAtList; self.dataAsOf = dataAsOf
            self.isStale = isStale; self.passedBoardingStop = passedBoardingStop; self.promptDismissed = promptDismissed
        }
    }

    /// The rider's dot: only a place the rules accept (authorised, a readable fix); the accuracy is drawn, not hidden.
    public struct Rider: Equatable, Sendable {
        public let point: GeoPoint
        public let accuracy: Double
        public let asOf: Date
        /// A soft halo round the glyph when on board within 30 m of it (R121), else the dot.
        public let style: RiderMarker.Style

        public init(point: GeoPoint, accuracy: Double, asOf: Date, style: RiderMarker.Style) {
            self.point = point; self.accuracy = accuracy; self.asOf = asOf; self.style = style
        }
    }

    public let tripID: String
    public let legIndex: Int
    public let legID: String
    public let phase: LegPhase
    /// The line, for the official colour (resolved by the host; no colour is invented here) and the glyph.
    public let line: LineRef?
    public let mode: WireMode
    /// The leg's line: boarding stop to alighting stop (or the end of the line). nil when there is nothing to draw (one
    /// point or none, or none that is a place).
    public let route: Sourced<[GeoPoint]>?
    /// How the line was made: the TfL path (`.smoothed`), London's shipped track (`.networkTrack`), or chords between
    /// the stops when neither exists (`.chords`: said, never passed off as the road).
    public let geometry: RouteGeometry.Source?
    public let stops: [Stop]
    /// Defect V: the vehicle the rider is on, or (before boarding) the one coming to the boarding stop, from TfL's live
    /// calls. nil when it cannot be placed.
    public let vehicle: Vehicle?
    /// Defect V: before boarding, the line the coming vehicle still has to run, from the glyph to the boarding stop. nil on
    /// board and whenever there is no coming vehicle.
    public let approach: Sourced<[GeoPoint]>?
    /// Defect V (JB 26 Oct): the WHOLE run's line, origin to terminus (the trip's `route` lies inside it). The map draws it all,
    /// the part behind the vehicle (or, with no vehicle, behind the trip's start) greyed. nil when the run's own road line is
    /// not known (chords between the trip's stops are never stretched to a run).
    public let run: Sourced<[GeoPoint]>?
    /// Defect V (JB 26 Oct): the run's stops OUTSIDE the trip (before the boarding stop, after the alighting stop), with a place on
    /// the run's line. `position` is still boarding-relative (negative before the boarding stop, never renumbered). Empty without
    /// a `run`. The map draws them (before: grey); framing and the list never use them.
    public let runStops: [Stop]
    /// Defect V review: the track-scale chainage at which the drawn line (the run, else the approach then the route, else the route)
    /// begins. `Vehicle.chainage` and `Stop.chainage` minus this are the metres along the DRAWN line, so a run that retraces a road
    /// (a spur, a loop) is never read by projecting a point onto its first pass. nil when the drawn line is not on the track scale
    /// (chords): the map then projects.
    public let pathOrigin: Double?
    public let rider: Rider?
    /// Why `rider` is nil.
    public let riderAbsence: RiderAbsence?
    /// A region round what matters now (the vehicle through to the rider's stop, the rider), or the whole leg.
    public let framing: GeoRegion?
    /// The points the camera keeps in view while following (the vehicle, and the rider on board).
    public let followPoints: [GeoPoint]
    /// When this was worked out.
    public let asOf: Date
    /// How old the trip's data is; the map never says "live" alone.
    public let freshness: TripFreshness
    /// The line is run backwards along its sequence (rail): stop positions are measured from the other end, so a glide
    /// must start again when this flips (`LineTimelineView` resets its motion on it).
    public let reversed: Bool
    /// TfL's predictions for this run were in hand: an estimate is then "from TfL's times", not "from the time due".
    public let isLive: Bool

    public init(tripID: String, legIndex: Int, legID: String, phase: LegPhase, line: LineRef?, mode: WireMode,
                route: Sourced<[GeoPoint]>?, geometry: RouteGeometry.Source?, stops: [Stop], vehicle: Vehicle?, rider: Rider?,
                riderAbsence: RiderAbsence?, framing: GeoRegion?, followPoints: [GeoPoint], asOf: Date, freshness: TripFreshness,
                reversed: Bool = false, isLive: Bool = false, approach: Sourced<[GeoPoint]>? = nil,
                run: Sourced<[GeoPoint]>? = nil, runStops: [Stop] = [], pathOrigin: Double? = nil) {
        self.tripID = tripID; self.legIndex = legIndex; self.legID = legID; self.phase = phase; self.line = line; self.mode = mode
        self.route = route; self.geometry = geometry; self.stops = stops; self.vehicle = vehicle; self.rider = rider
        self.riderAbsence = riderAbsence; self.framing = framing; self.followPoints = followPoints; self.asOf = asOf
        self.freshness = freshness; self.reversed = reversed; self.isLive = isLive; self.approach = approach; self.run = run; self.runStops = runStops
        self.pathOrigin = pathOrigin.flatMap { $0.isFinite ? $0 : nil }
    }
}

extension GeoRegion {
    /// The smallest region round `points`, with `padding` (1.25 = a quarter more on each axis) and at least
    /// `minimumMetres` across. nil for no points.
    public static func enclosing(_ points: [GeoPoint], padding: Double = 1.25, minimumMetres: Double = 250) -> GeoRegion? {
        guard let first = points.first else { return nil }
        var minLat = first.latitude, maxLat = first.latitude, minLon = first.longitude, maxLon = first.longitude
        for p in points {
            minLat = min(minLat, p.latitude); maxLat = max(maxLat, p.latitude)
            minLon = min(minLon, p.longitude); maxLon = max(maxLon, p.longitude)
        }
        let lat = (minLat + maxLat) / 2, lon = (minLon + maxLon) / 2
        let pad = padding.isFinite && padding >= 1 ? padding : 1
        let minLatDelta = max(minimumMetres.isFinite ? minimumMetres : 250, 1) / 111_132
        let minLonDelta = max(minimumMetres.isFinite ? minimumMetres : 250, 1) / (111_320 * max(cos(lat * .pi / 180), 0.01))
        return GeoRegion(latitude: lat, longitude: lon,
                         // MKMapView.setRegion raises on a span over 180 / 360 degrees: valid points can be that far apart.
                         latitudeDelta: min(max((maxLat - minLat) * pad, minLatDelta), 180),
                         longitudeDelta: min(max((maxLon - minLon) * pad, minLonDelta), 360))
    }
}
