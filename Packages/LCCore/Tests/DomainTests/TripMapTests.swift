import Foundation
import Testing
@testable import Domain

// Change 160: JB's field test, 15 Oct 09:48-09:51, route 422 from Charlton Park Road (Stop Q) to Wyndcliff Road.
// R120: dwelling at Charlton Road / Victoria Way, the bus glyph ran ~100 m ahead of the rider's GPS and the stop was
//       ticked passed (✓ 09:50) under "On board · position from your GPS".

@Suite("Trip map: glyph from the rider's GPS (R120)")
struct VehicleMapPositionTests {
    typealias R = Route422
    static var vw: Double { R.ch("Charlton Road / Victoria Way") }
    static var vwIndex: Int { R.idx("Charlton Road / Victoria Way") }

    /// TfL has already dropped Victoria Way (it does when the bus arrives): predictions from Wyndcliff Road on.
    static let fromWyndcliff = R.calls(from: "Wyndcliff Road", at: R.t0.addingTimeInterval(60), spacing: [0, 90, 60, 60])

    // The field bug. The tracker's GPS has a 5 m distance filter, so a bus standing at a stop gets no new fix. The
    // last one (taken while it slowed in, 4 m/s) went over 5 s old and was "carried on" at a bus's pace as if in a
    // tunnel: the glyph ran ~40 m on and the stop ticked passed while the rider was still standing at it.
    @Test func dwellingWithNoNewerFixHoldsTheBusAtTheRider() {
        let fix = R.fix(at: Self.vw + 4, speed: 4, after: -8)
        let t = R.track(R.t0.addingTimeInterval(60), rider: fix, onBoard: true)
        #expect(t.source == .gps)
        #expect(abs((t.vehicleChainage ?? 0) - (Self.vw + 4)) < 3, "at the rider's GPS, not carried on")
        #expect((t.target?.upper ?? .infinity) <= Self.vw + 4 + 0.5, "and it may not glide on from there")
        #expect(t.state(Self.vwIndex) == .here, "the rider is at the stop: not passed")
    }

    @Test func aFreshFixAtTheStopIsHereEvenWhenTfLHasDroppedIt() {
        let fix = R.fix(at: Self.vw + 3, speed: 0)
        let t = RouteTrack(sequence: R.seq, calls: Self.fromWyndcliff, lastPredicted: R.last, departure: R.dep,
                           monitoredId: R.seq.stations[38].id, monitoredName: "Charlton House", isBus: true,
                           now: R.t0.addingTimeInterval(60), rider: fix, onBoard: true)
        #expect(t.source == .gps)
        #expect(abs((t.vehicleChainage ?? 0) - (Self.vw + 3)) < 3)
        #expect(t.state(Self.vwIndex) == .here)
    }

    @Test func pullingAwayInsideTheStopRadiusIsNotYetPassed() {
        let fix = R.fix(at: Self.vw + 15, speed: 3)
        let t = R.track(R.t0.addingTimeInterval(60), rider: fix, onBoard: true)
        #expect(t.state(Self.vwIndex) != .passed, "15 m on: still at the stop by GPS error")
    }

    @Test func passedOnceTheRiderHasLeftTheStop() {
        let fix = R.fix(at: Self.vw + StopPassRule.leaveRadius + 5, speed: 5)
        let t = R.track(R.t0.addingTimeInterval(60), rider: fix, onBoard: true)
        #expect(t.state(Self.vwIndex) == .passed)
        #expect(t.state(R.idx("Wyndcliff Road")) == .next)
    }

    @Test func aRiderShortOfTheStopDoesNotPassItEvenWhenTfLDroppedIt() {
        let fix = R.fix(at: Self.vw - 60, speed: 6)
        let t = RouteTrack(sequence: R.seq, calls: Self.fromWyndcliff, lastPredicted: R.last, departure: R.dep,
                           monitoredId: R.seq.stations[38].id, monitoredName: "Charlton House", isBus: true,
                           now: R.t0.addingTimeInterval(60), rider: fix, onBoard: true)
        #expect(t.state(Self.vwIndex) == .next, "the GPS on board outranks TfL's lag")
    }

    @Test func aPoorFixFallsBackToTfL() {
        let fix = R.fix(at: Self.vw + 4, speed: 0, accuracy: 80)
        let t = R.track(R.t0.addingTimeInterval(60), rider: fix, onBoard: true)
        #expect(t.source == .live, "80 m is not good enough to place a bus")
        #expect(t.basis == .interpolated)
    }

    @Test func aStaleFixFallsBackToTfL() {
        let fix = R.fix(at: Self.vw + 4, speed: 0, after: -(VehicleMapPosition.stillHold + 20))
        let t = R.track(R.t0.addingTimeInterval(60), rider: fix, onBoard: true)
        #expect(t.source == .live)
    }

    @Test func aBusWhoseGPSTurnedVagueFallsBackToTfLRatherThanBeingCarriedOn() {
        let fix = R.fix(at: Self.vw + 4, speed: 4, after: -20)
        let t = R.track(R.t0.addingTimeInterval(60), rider: fix, onBoard: true, since: .onlyVague)
        #expect(t.source == .live)
        #expect(t.basis == .interpolated)
    }

    @Test func aTrainInATunnelIsStillCarriedOn() {
        let fix = R.fix(at: Self.vw - 1_500, speed: 12, after: -40)
        let t = RouteTrack(sequence: R.seq, calls: R.predicted, lastPredicted: R.last, departure: R.dep,
                           monitoredId: R.seq.stations[38].id, monitoredName: "Charlton House", isBus: false,
                           now: R.t0.addingTimeInterval(60), rider: fix, onBoard: true, riderSince: .onlyVague)
        #expect(t.source == .gps && t.basis == .tunnelCarry)
        #expect((t.vehicleChainage ?? 0) > Self.vw - 1_500 + 100)
    }

    // On board with no GPS at all: TfL's word, never the clock alone. Victoria Way is due at +120 and still listed
    // at +200; off board the stale-time rule carries the bus past it (Change 50), on board that is not evidence.
    @Test func onBoardWithoutGPSAStopIsPassedOnlyWhenTfLDropsIt() {
        let t = R.track(R.t0.addingTimeInterval(200), onBoard: true)
        #expect(t.state(Self.vwIndex) != .passed)
        #expect((t.vehicleChainage ?? .infinity) <= Self.vw + 0.5, "held at the stop TfL still lists")
        let off = R.track(R.t0.addingTimeInterval(200))
        #expect(off.state(Self.vwIndex) == .passed, "off board, unchanged")
    }

    @Test func theLabelSaysWhichSourceIsInUse() {
        let gps = R.track(R.t0.addingTimeInterval(60), rider: R.fix(at: Self.vw + 40, speed: 6), onBoard: true)
        #expect(gps.sourceLine(noun: "Bus") == "On board · position from your GPS")
        let held = R.track(R.t0.addingTimeInterval(60), rider: R.fix(at: Self.vw + 4, speed: 0, after: -20), onBoard: true)
        #expect(held.sourceLine(noun: "Bus") == "On board · last GPS fix 20 s ago", "its age, never \"not moving\"")
        let noFix = R.track(R.t0.addingTimeInterval(60), onBoard: true)
        #expect(noFix.sourceLine(noun: "Bus") == "On board · no GPS fix · TfL prediction for this bus")
        let off = R.track(R.t0.addingTimeInterval(60))
        #expect(off.sourceLine(noun: "Bus") == "Live · TfL prediction for this bus at every stop")
    }

    // The screen's smoothing never leaves the glyph ahead of the rider: it is placed back on the GPS.
    @Test func theDrawnGlyphIsPutBackOnTheRiderWhenItRanAhead() {
        let target = MotionTarget(chainage: 500, speed: 0, upper: 500)
        #expect(VehicleMapPosition.mustSnap(drawn: 500 + VehicleMapPosition.snapAhead + 1, target: target,
                                             basis: .riderHeld, previous: .riderGPS))
        #expect(!VehicleMapPosition.mustSnap(drawn: 503, target: target, basis: .riderGPS, previous: .riderGPS))
        #expect(VehicleMapPosition.mustSnap(drawn: 300, target: target, basis: .riderGPS, previous: .interpolated),
                "the GPS takes over: placed, not glided")
        #expect(!VehicleMapPosition.mustSnap(drawn: 560, target: target, basis: .interpolated, previous: .interpolated))
        #expect(!VehicleMapPosition.mustSnap(drawn: nil, target: target, basis: .riderGPS, previous: nil))
    }

    @Test func whatThePhoneSaidSinceTheGoodFix() {
        let good = Date(timeIntervalSince1970: 1_000)
        #expect(VehicleMapPosition.since(latest: nil, good: good) == .nothing)
        #expect(VehicleMapPosition.since(latest: good, good: good) == .nothing)
        #expect(VehicleMapPosition.since(latest: good.addingTimeInterval(4), good: good) == .onlyVague)
    }
}

// Change 160 review (blocking 1): "no newer fix" is proof of standing still only while the GPS is running and has
// not failed. A train in a tunnel with no signal, an app back from the background (no background updates) and a
// location failure all give no new fix too; none of them may show a minutes-old place as "not moving".
@Suite("Trip map: no new fix is not proof of standing still (Change 160 review)")
struct RiderEvidenceTests {
    typealias R = Route422
    static var vw: Double { R.ch("Charlton Road / Victoria Way") }

    static func rail(_ now: Date, rider: RiderFix, since: VehicleMapPosition.SinceFix) -> RouteTrack {
        RouteTrack(sequence: R.seq, calls: R.predicted, lastPredicted: R.last, departure: R.dep,
                   monitoredId: R.seq.stations[38].id, monitoredName: "Charlton House", isBus: false,
                   now: now, rider: rider, onBoard: true, riderSince: since)
    }

    /// The middle of the longest stretch between two stops: well away from every station.
    static var betweenStations: Double {
        let stops = R.track(R.t0).chainage
        let i = stops.indices.dropLast().max { stops[$0 + 1] - stops[$0] < stops[$1 + 1] - stops[$1] }!
        return (stops[i] + stops[i + 1]) / 2
    }

    @Test func whatThePhoneSaidSinceTheGoodFixIncludingRestartAndFailure() {
        let good = Date(timeIntervalSince1970: 1_000)
        #expect(VehicleMapPosition.since(latest: good, good: good, trackingSince: good.addingTimeInterval(-60)) == .nothing)
        #expect(VehicleMapPosition.since(latest: good, good: good, trackingSince: good.addingTimeInterval(30)) == .beforeRestart)
        #expect(VehicleMapPosition.since(latest: good, good: good, failedAt: good.addingTimeInterval(3)) == .failed)
        #expect(VehicleMapPosition.since(latest: good, good: good, failedAt: good.addingTimeInterval(-3)) == .nothing,
                "a failure before the good fix is over")
        #expect(VehicleMapPosition.since(latest: good.addingTimeInterval(4), good: good, failedAt: good.addingTimeInterval(2))
                == .failed, "a failure says more than a vague fix")
    }

    // (b) Back from the background: the tracker's last fix is minutes old and nothing newer has come. It is no
    // evidence: TfL places the bus, never the old place held as if the rider were standing there.
    @Test func aFixFromBeforeTheTrackerRestartedIsNoEvidence() {
        let fix = R.fix(at: Self.vw - 300, speed: 6, after: -40)
        let since = VehicleMapPosition.since(latest: fix.timestamp, good: fix.timestamp, trackingSince: R.fixNow.addingTimeInterval(-3))
        let bus = R.track(R.t0.addingTimeInterval(60), rider: fix, onBoard: true, since: since)
        #expect(bus.basis == .interpolated && bus.source == .live)
        #expect(bus.sourceLine(noun: "Bus") == "On board · no GPS fix · TfL prediction for this bus")
        let train = Self.rail(R.t0.addingTimeInterval(60), rider: R.fix(at: Self.betweenStations, speed: 12, after: -40), since: since)
        #expect(train.basis == .interpolated, "nor is a train carried on from before the restart")
        // A fix a moment old (CoreLocation's first, as the tracker starts) still places it.
        let fresh = R.fix(at: Self.vw - 300, speed: 6, after: -1)
        let first = VehicleMapPosition.since(latest: fresh.timestamp, good: fresh.timestamp, trackingSince: R.fixNow)
        #expect(R.track(R.t0.addingTimeInterval(60), rider: fresh, onBoard: true, since: first).basis == .riderGPS)
    }

    // (a) A train in a tunnel with no signal at all: no fix, not even a vague one. Before Change 160 it was carried
    // on (Change 100, F5); between stations it still is.
    @Test func aTrainBetweenStationsWithNoFixAtAllIsCarriedOn() {
        let s = Self.betweenStations
        let fix = R.fix(at: s, speed: 12, after: -40)
        let since = VehicleMapPosition.since(latest: fix.timestamp, good: fix.timestamp)
        let t = Self.rail(R.t0.addingTimeInterval(60), rider: fix, since: since)
        #expect(t.basis == .tunnelCarry && t.source == .gps)
        #expect((t.vehicleChainage ?? 0) > s + 20, "carried on, not held between stations")
        #expect(t.sourceLine(noun: "Train") == "On board · GPS lost · carried on from your fix 40 s ago")
        // At a station with nothing newer: the train is standing at the platform, held there with the fix's age.
        let atStation = R.ch("Charlton Road / Victoria Way") + 4
        let dwell = Self.rail(R.t0.addingTimeInterval(60), rider: R.fix(at: atStation, speed: 0, after: -40), since: .nothing)
        #expect(dwell.basis == .riderHeld && abs((dwell.vehicleChainage ?? 0) - atStation) < 3)
        #expect(dwell.sourceLine(noun: "Train") == "On board · last GPS fix 40 s ago")
    }

    // Change 175 (R148): RouteTrack's clock is the one injected, never the wall clock. The track's `now` here is an
    // hour from the wall clock, the fix is 40 s before it: the label says 40 s whatever the real time is.
    @Test func theFixAgeIsReadFromTheInjectedNowNotTheWallClock() {
        let now = Date().addingTimeInterval(3_600)
        let fix = R.fix(at: Self.vw + 4, speed: 0, after: -40, now: now)
        let bus = R.track(now, rider: fix, onBoard: true)
        #expect(bus.basis == .riderHeld && bus.source == .gps)
        #expect(bus.sourceLine(noun: "Bus") == "On board · last GPS fix 40 s ago")
        let train = Self.rail(now, rider: R.fix(at: Self.betweenStations, speed: 0, after: -40, now: now), since: .nothing)
        #expect(train.sourceLine(noun: "Train") == "On board · GPS lost · carried on from your fix 40 s ago")
        // And an hour behind the wall clock, the same.
        let past = Date().addingTimeInterval(-3_600)
        let old = R.track(past, rider: R.fix(at: Self.vw + 4, speed: 0, after: -40, now: past), onBoard: true)
        #expect(old.sourceLine(noun: "Bus") == "On board · last GPS fix 40 s ago")
    }

    // (c) Location failed (no signal): no evidence of standing still. A bus keeps the last good fix with its age for
    // a short while, then TfL; a train between stations is carried on as in a tunnel.
    @Test func aLocationFailureIsNoProofOfStandingStill() {
        func failed(_ fix: RiderFix) -> VehicleMapPosition.SinceFix {
            VehicleMapPosition.since(latest: fix.timestamp, good: fix.timestamp, failedAt: fix.timestamp.addingTimeInterval(2))
        }
        let recent = R.fix(at: Self.vw - 300, speed: 6, after: -20)
        let kept = R.track(R.t0.addingTimeInterval(60), rider: recent, onBoard: true, since: failed(recent))
        #expect(kept.basis == .riderHeld && kept.source == .gps)
        #expect(kept.sourceLine(noun: "Bus") == "On board · last GPS fix 20 s ago")
        let old = R.fix(at: Self.vw - 300, speed: 6, after: -(VehicleMapPosition.failedHold + 10))
        let tfl = R.track(R.t0.addingTimeInterval(60), rider: old, onBoard: true, since: failed(old))
        #expect(tfl.basis == .interpolated && tfl.source == .live, "not held for minutes without a signal")
        let trainFix = R.fix(at: Self.betweenStations, speed: 12, after: -40)
        let train = Self.rail(R.t0.addingTimeInterval(60), rider: trainFix, since: failed(trainFix))
        #expect(train.basis == .tunnelCarry)
    }
}

// R121 (JB's decision 11:2x, option 1): on board within ~30 m of the glyph, no blue dot over it but a halo round it.
@Suite("Trip map: the rider's dot and the halo (R121)")
struct RiderMarkerTests {
    static let bus = Coordinate(latitude: 51.4815, longitude: 0.0300)
    /// `metres` due east of the bus.
    static func rider(_ metres: Double) -> Coordinate {
        Coordinate(latitude: bus.latitude, longitude: bus.longitude + metres / (111_320 * cos(bus.latitude * .pi / 180)))
    }

    @Test func haloWhenCloseDotWhenApart() {
        #expect(RiderMarker.style(onBoard: true, rider: Self.rider(12), accuracy: 8, age: 1, vehicle: Self.bus) == .halo)
        #expect(RiderMarker.style(onBoard: true, rider: Self.rider(29), accuracy: 8, age: 1, vehicle: Self.bus) == .halo)
        #expect(RiderMarker.style(onBoard: true, rider: Self.rider(35), accuracy: 8, age: 1, vehicle: Self.bus) == .dot)
        #expect(RiderMarker.style(onBoard: true, rider: Self.rider(100), accuracy: 8, age: 1, vehicle: Self.bus) == .dot)
    }

    @Test func noFlickerAtTheEdge() {
        #expect(RiderMarker.style(onBoard: true, rider: Self.rider(35), accuracy: 8, age: 1, vehicle: Self.bus, previous: .halo) == .halo)
        #expect(RiderMarker.style(onBoard: true, rider: Self.rider(45), accuracy: 8, age: 1, vehicle: Self.bus, previous: .halo) == .dot)
    }

    @Test func onlyOnBoardAndOnlyOnAGoodFreshFix() {
        #expect(RiderMarker.style(onBoard: false, rider: Self.rider(5), accuracy: 8, age: 1, vehicle: Self.bus) == .dot,
                "waiting at the stop as the bus pulls in: not on it")
        #expect(RiderMarker.style(onBoard: true, rider: Self.rider(5), accuracy: 80, age: 1, vehicle: Self.bus) == .dot,
                "a vague fix keeps its own glow")
        #expect(RiderMarker.style(onBoard: true, rider: Self.rider(5), accuracy: 8, age: 90, vehicle: Self.bus) == .dot)
        #expect(RiderMarker.style(onBoard: true, rider: nil, accuracy: nil, age: nil, vehicle: Self.bus) == .dot)
        #expect(RiderMarker.style(onBoard: true, rider: Self.rider(5), accuracy: 8, age: 1, vehicle: nil) == .dot)
        #expect(RiderMarker.style(onBoard: true, rider: Coordinate(latitude: .nan, longitude: 0), accuracy: 8, age: 1,
                                  vehicle: Self.bus) == .dot)
    }

    @Test func voiceOverSaysYoureOnThisBus() {
        #expect(RiderMarker.spokenLabel(.halo, noun: "Bus") == "You're on this bus")
        #expect(RiderMarker.spokenLabel(.dot, noun: "Bus") == nil)
    }
}

// R122: the UK drives on the left; each direction's line sits to its own nearside, side by side, never overlapping.
@Suite("Trip map: the line on the nearside (R122)")
struct RouteOffsetTests {
    typealias P = RouteOffset.PlanarPoint

    @Test func nearsideIsLeftOfTravelInTheUK() {
        let east = RouteOffset.nearsideOffset(for: 90)!
        #expect(abs(east.north - 1) < 1e-9 && abs(east.east) < 1e-9, "eastbound: the north side")
        let west = RouteOffset.nearsideOffset(for: 270)!
        #expect(abs(west.north + 1) < 1e-9 && abs(west.east) < 1e-9, "westbound: the south side")
        let north = RouteOffset.nearsideOffset(for: 0)!
        #expect(abs(north.east + 1) < 1e-9, "northbound: the west side")
        #expect(RouteOffset.uk == .left)
        #expect(RouteOffset.nearsideOffset(for: .nan) == nil)
    }

    @Test func onScreenTheNearsideIsUpForEastboundAndDownForWestbound() {
        let east = RouteOffset.screenOffset(heading: 90)!
        #expect(abs(east.y + RouteOffset.screenPoints) < 1e-9 && abs(east.x) < 1e-9)
        let west = RouteOffset.screenOffset(heading: 270)!
        #expect(abs(west.y - RouteOffset.screenPoints) < 1e-9 && abs(west.x) < 1e-9)
    }

    @Test func bothDirectionsOfOneRoadSitSideBySide() {
        // One road, east-west, in map points (y down). The eastbound line and the westbound line.
        let road = (0...10).map { P(x: Double($0) * 50, y: 0) }
        let d = RouteOffset.screenPoints
        let eastbound = RouteOffset.offset(road, by: d)
        let westbound = RouteOffset.offset(road.reversed(), by: d)
        #expect(eastbound.allSatisfy { abs($0.y + d) < 1e-9 }, "eastbound on the north (up) side")
        #expect(westbound.allSatisfy { abs($0.y - d) < 1e-9 }, "westbound on the south (down) side")
        let gap = (westbound.map(\.y).min() ?? 0) - (eastbound.map(\.y).max() ?? 0)
        #expect(gap >= RouteOffset.lineWidth, "two 5 pt lines don't overlap")
        // Review: each line has a 9 pt white casing; the casings must meet, not overlap (centres a casing apart).
        let centres = (westbound.map(\.y).min() ?? 0) - (eastbound.map(\.y).max() ?? 0)
        let eastCasingBottom = (eastbound.map(\.y).max() ?? 0) + RouteOffset.casingWidth / 2
        let westCasingTop = (westbound.map(\.y).min() ?? 0) - RouteOffset.casingWidth / 2
        #expect(westCasingTop >= eastCasingBottom - 1e-9, "the two casings don't overlap (centres \(centres) pt apart)")
    }

    @Test func cornersKeepTheirDistanceAndBadPointsDoNothing() {
        // East then south (y down): a right turn.
        let bend = [P(x: 0, y: 0), P(x: 100, y: 0), P(x: 100, y: 100)]
        let out = RouteOffset.offset(bend, by: 4)
        #expect(abs(out[0].y + 4) < 1e-9, "eastbound leg: up")
        #expect(abs(out[2].x - 104) < 1e-9, "southbound leg: to the east, its left")
        #expect(abs(out[1].x - 104) < 1e-9 && abs(out[1].y + 4) < 1e-9, "the corner mitred")
        let repeated = [P(x: 0, y: 0), P(x: 0, y: 0), P(x: 50, y: 0)]
        #expect(RouteOffset.offset(repeated, by: 4).allSatisfy { $0.x.isFinite && abs($0.y + 4) < 1e-9 })
        let uTurn = [P(x: 0, y: 0), P(x: 50, y: 0), P(x: 0, y: 0)]
        #expect(RouteOffset.offset(uTurn, by: 4).allSatisfy { $0.x.isFinite && $0.y.isFinite })
        let one = [P(x: 3, y: 3)]
        #expect(RouteOffset.offset(one, by: 4) == one)
        #expect(RouteOffset.offset(bend, by: .nan) == bend)
    }
}

// R125 (Stations map, 10:37-10:39): the rider's dot above the stop glyphs, a halo on the stop they are at, and a
// first view centred on them close enough to tell the nearest stop apart.
@Suite("Stations map: the rider over the stops (R125)")
struct StationMapRiderTests {
    typealias M = RiderMarkerTests
    /// `metres` north of the bus point used for the stops.
    static func north(_ metres: Double) -> Coordinate {
        Coordinate(latitude: M.bus.latitude + metres / 111_320, longitude: M.bus.longitude)
    }

    @Test func theStopTheRiderIsAtGetsTheHalo() {
        let stops: [Coordinate?] = [Self.north(200), M.bus, nil, Self.north(25)]
        #expect(RiderMarker.coinciding(rider: M.rider(5), accuracy: 10, age: 2, glyphs: stops) == 1, "the nearest within 30 m")
        #expect(RiderMarker.coinciding(rider: M.rider(80), accuracy: 10, age: 2, glyphs: stops) == nil, "not at a stop: the dot")
        #expect(RiderMarker.coinciding(rider: M.rider(35), accuracy: 10, age: 2, glyphs: stops, previous: 1) == 1, "no flicker")
        #expect(RiderMarker.coinciding(rider: M.rider(5), accuracy: 90, age: 2, glyphs: stops) == nil, "a vague fix keeps its glow")
        #expect(RiderMarker.coinciding(rider: nil, accuracy: nil, age: nil, glyphs: stops) == nil)
        #expect(RiderMarker.coinciding(rider: M.rider(5), accuracy: 10, age: 2, glyphs: [], previous: 4) == nil)
    }

    @Test func opensOnTheRiderCloseEnoughForTheNearestStop() {
        let rider = M.bus
        let points = StationMapFraming.framePoints(rider: rider, stops: [Self.north(90), Self.north(600)], selected: Self.north(1_500))
        #expect(points.first?.latitude == rider.latitude && points.first?.longitude == rider.longitude)
        let lats = points.map(\.latitude), lons = points.map(\.longitude)
        #expect(abs((lats.max()! + lats.min()!) / 2 - rider.latitude) < 1e-9, "centred on the rider")
        #expect(abs((lons.max()! + lons.min()!) / 2 - rider.longitude) < 1e-9)
        let r = StationMapFraming.radius(rider: rider, stops: [Self.north(90), Self.north(600)], selected: Self.north(1_500))
        #expect(r == StationMapFraming.minRadius, "a stop 90 m off: the closest view; a station 1.5 km off does not zoom it out")
        let far = StationMapFraming.radius(rider: rider, stops: [Self.north(3_000)], selected: nil)
        #expect(far == StationMapFraming.maxRadius, "never further out than a street view")
        let picked = StationMapFraming.radius(rider: rider, stops: [Self.north(90)], selected: Self.north(300))
        #expect(abs(picked - 300) < 1, "a picked station within reach is in view too")
        #expect(StationMapFraming.framePoints(rider: Coordinate(latitude: .nan, longitude: 0), stops: [], selected: nil).isEmpty)
    }
}

// R131 (54 bus, 10:42): the camera follows the bus; a pan by hand pauses it; Re-centre resumes.
@Suite("Trip map: the camera follows (R131)")
struct MapFollowTests {
    typealias P = RouteOffset.PlanarPoint
    static let visible = (x: 0.0, y: 0.0, width: 400.0, height: 200.0)
    static let t0 = Date(timeIntervalSince1970: 1_000)

    /// One camera decision (the state is mutated outside `#expect`).
    static func move(_ f: inout MapFollowState, _ points: [P], at seconds: Double) -> Bool {
        f.shouldMove(points: points, visible: visible, now: t0.addingTimeInterval(seconds))
    }

    @Test func followPauseRecentre() {
        var f = MapFollowState()
        #expect(f.isFollowing && !f.showsRecentre)
        let first = Self.move(&f, [P(x: 390, y: 100)], at: 0)
        #expect(first, "the bus near the edge: follow")
        f.userMoved()
        #expect(f.showsRecentre)
        let paused = Self.move(&f, [P(x: 900, y: 100)], at: 10)
        #expect(!paused, "panned by hand: left alone, even with the bus off the map")
        f.recentre()
        #expect(f.isFollowing && !f.showsRecentre)
        let resumed = Self.move(&f, [P(x: 900, y: 100)], at: 10.2)
        #expect(resumed, "Re-centre moves at once")
    }

    @Test func calmInsideTheComfortBoxAndRateLimited() {
        var f = MapFollowState()
        let middle = Self.move(&f, [P(x: 200, y: 100)], at: 0)
        #expect(!middle, "in the middle: still")
        let rider = Self.move(&f, [P(x: 200, y: 100), P(x: 10, y: 100)], at: 0)
        #expect(rider, "the rider near the edge counts too")
        let soon = Self.move(&f, [P(x: 395, y: 100)], at: 0.4)
        #expect(!soon, "at most once a second")
        let later = Self.move(&f, [P(x: 395, y: 100)], at: 1.1)
        #expect(later)
        let nan = Self.move(&f, [P(x: .nan, y: 0)], at: 5)
        #expect(!nan)
    }
}

// R130 (JB's decision 11:5x, option 3): the direction-of-travel nose turns to the heading on screen.
@Suite("Trip map: the heading nose (R130)")
struct HeadingNoseTests {
    @Test func headingToRotation() {
        #expect(HeadingNose.rotation(bearing: 90, cameraHeading: 0) == 90)
        #expect(HeadingNose.rotation(bearing: 0, cameraHeading: 90) == 270, "map turned: the nose turns back")
        #expect(HeadingNose.rotation(bearing: 725, cameraHeading: 0) == 5)
        #expect(HeadingNose.rotation(bearing: .nan, cameraHeading: 0) == nil)
        #expect(HeadingNose.rotation(bearing: 10, cameraHeading: .infinity) == nil)
    }

    @Test func theNoseSitsAtTheLeadingEdgeClearOfThePlate() {
        let east = HeadingNose.centre(rotation: 90)!
        #expect(abs(east.x - HeadingNose.distance) < 1e-9 && abs(east.y) < 1e-9)
        let up = HeadingNose.centre(rotation: 0)!
        #expect(abs(up.y + HeadingNose.distance) < 1e-9)
        // The plate is 30 x 24 pt: the disc's near edge is clear of its sides ahead and abeam.
        #expect(HeadingNose.distance - HeadingNose.discDiameter / 2 >= 15)
        #expect(HeadingNose.centre(rotation: .nan) == nil)
    }
}

// R167 (JB on the phone, 16 Oct 00:0x): at the default zoom the nose ran straight on past a bend in the road, off the
// road and the wrong way, then snapped round when the glyph reached the bend. It was a fixed 31 pt along the bearing
// at the glyph: ~8 m at close zoom, ~90 m at the default zoom. It now sits on the route ahead, turned to the route
// there. JB, 00:1x: the disc is 25% smaller, relatively speaking.
@Suite("Trip map: the heading nose follows the route ahead (R167)")
struct HeadingNoseRouteTests {
    static let origin = Coordinate(latitude: 51.48, longitude: 0.03)
    static let metresPerDegreeLat = 111_320.0
    static var metresPerDegreeLon: Double { metresPerDegreeLat * cos(origin.latitude * .pi / 180) }

    /// A place `east`, `north` metres from the origin.
    static func at(_ east: Double, _ north: Double) -> Coordinate {
        Coordinate(latitude: origin.latitude + north / metresPerDegreeLat,
                               longitude: origin.longitude + east / metresPerDegreeLon)
    }

    /// 300 m east, then a right-angle bend and 300 m north.
    static let bend = RoutePath([at(0, 0), at(150, 0), at(300, 0), at(300, 150), at(300, 300)])
    /// The default tracker zoom on JB's phone is a few metres a point; close zoom well under one.
    static let defaultZoom = 3.0
    static let closeZoom = 0.3

    /// Where on the ground the disc's centre is, for a glyph at `chainage`.
    static func ground(_ p: HeadingNose.Placement, path: RoutePath, chainage: Double, metresPerPoint: Double,
                       cameraHeading: Double = 0) -> Coordinate {
        let g = path.point(at: chainage)!
        // Screen (x right, y down) back to the compass: screen-up is the camera heading.
        let h = cameraHeading * .pi / 180
        let right = p.centre.x * metresPerPoint, up = -p.centre.y * metresPerPoint
        let east = right * cos(h) + up * sin(h), north = -right * sin(h) + up * cos(h)
        return Coordinate(latitude: g.latitude + north / metresPerDegreeLat,
                                      longitude: g.longitude + east / metresPerDegreeLon)
    }

    static func length(_ c: RouteOffset.PlanarPoint) -> Double { hypot(c.x, c.y) }

    static func angle(_ a: Double, _ b: Double) -> Double {
        let d = abs(a - b).truncatingRemainder(dividingBy: 360)
        return min(d, 360 - d)
    }

    @Test func atTheDefaultZoomBeforeABendTheDiscIsOnTheRoadAheadTurnedToIt() throws {
        // The glyph 20 m before the bend; 28 pt is ~84 m here.
        let s = 280.0
        let p = try #require(HeadingNose.placement(path: Self.bend, at: s, metresPerPoint: Self.defaultZoom, cameraHeading: 0))
        let off = try #require(Self.bend.project(Self.ground(p, path: Self.bend, chainage: s, metresPerPoint: Self.defaultZoom)))
        #expect(off.offset < 1.5, "the disc is \(off.offset) m off the road")
        #expect(off.chainage > s, "the disc is on the route ahead of the glyph")
        #expect(Self.angle(p.rotation, 0) < 3, "turned north with the road after the bend, not east: \(p.rotation)")
        #expect(abs(Self.length(p.centre) - HeadingNose.distance) < 0.5, "still just ahead of the plate")
    }

    @Test func aTurnedMapKeepsTheDiscOnTheRoad() throws {
        let s = 280.0
        for camera in [0.0, 37, 90, 200, 315] {
            let p = try #require(HeadingNose.placement(path: Self.bend, at: s, metresPerPoint: Self.defaultZoom, cameraHeading: camera))
            let off = try #require(Self.bend.project(Self.ground(p, path: Self.bend, chainage: s, metresPerPoint: Self.defaultZoom,
                                                                 cameraHeading: camera)))
            #expect(off.offset < 1.5, "camera \(camera): \(off.offset) m off the road")
            #expect(Self.angle(p.rotation, (360 - camera).truncatingRemainder(dividingBy: 360)) < 3, "camera \(camera): \(p.rotation)")
        }
    }

    @Test func atCloseZoomTheNoseIsWhereItWas() throws {
        // 100 m before the bend, 28 pt is ~8 m: straight road ahead, so the R130 placement.
        let p = try #require(HeadingNose.placement(path: Self.bend, at: 200, metresPerPoint: Self.closeZoom, cameraHeading: 0))
        let old = try #require(HeadingNose.centre(rotation: 90))
        #expect(abs(p.centre.x - old.x) < 0.5 && abs(p.centre.y - old.y) < 0.5)
        #expect(Self.angle(p.rotation, 90) < 1)
    }

    @Test func nearTheEndTheDiscKeepsTheLastBearing() throws {
        // 10 m from the end of the north leg; the route ahead is inside the disc's circle.
        let s = Self.bend.length - 10
        let p = try #require(HeadingNose.placement(path: Self.bend, at: s, metresPerPoint: Self.defaultZoom, cameraHeading: 0))
        #expect(Self.angle(p.rotation, 0) < 1)
        let ahead = try #require(HeadingNose.centre(rotation: 0))
        #expect(abs(p.centre.x - ahead.x) < 0.5 && abs(p.centre.y - ahead.y) < 0.5)
        let atEnd = try #require(HeadingNose.placement(path: Self.bend, at: Self.bend.length, metresPerPoint: Self.defaultZoom, cameraHeading: 0))
        #expect(Self.angle(atEnd.rotation, 0) < 1)
    }

    /// 300 m east, then a bend and only 40 m north to the end: the alighting approach of a journey-map leg.
    static let bendAtEnd = RoutePath([at(0, 0), at(300, 0), at(300, 40)])

    @Test func aBendInsideTheLastCircleKeepsTheDiscOnTheRoadOrItsExtension() throws {
        // Review 1 (182): with the end inside the circle the disc went 28 pt along the LAST stretch's bearing from the
        // glyph: 84 m off the road, 73 m before the bend. Past the end it now sits on the last stretch's extension.
        let extended = RoutePath(Self.bendAtEnd.coordinates + [Self.at(300, 40 + 1_000)])
        for s in stride(from: 200.0, through: Self.bendAtEnd.length, by: 1) {
            let p = try #require(HeadingNose.placement(path: Self.bendAtEnd, at: s, metresPerPoint: Self.defaultZoom, cameraHeading: 0))
            let off = try #require(extended.project(Self.ground(p, path: Self.bendAtEnd, chainage: s, metresPerPoint: Self.defaultZoom)))
            #expect(off.offset < 1.5, "s \(s): \(off.offset) m off the road")
            #expect(abs(Self.length(p.centre) - HeadingNose.distance) < 0.5, "s \(s): \(Self.length(p.centre)) pt")
            // Turned with the road where it sits: east before the bend, north on the last stretch and past the end.
            // Within 15 m of the bend the route's bearing is a 30 m chord, so the disc turns round it gradually.
            if abs(off.chainage - 300) > 15 {
                #expect(Self.angle(p.rotation, off.chainage > 300 ? 0 : 90) < 3, "s \(s): \(p.rotation)")
            }
        }
    }

    @Test func theDiscMovesSmoothlyAsTheGlyphMoves() throws {
        // Quarter-metre steps at the default zoom: the disc never jumps. (Where a bend first enters the circle the exit
        // point moves as the square root of the glyph's travel: at most sqrt(2 x 84 m x step), 4.3 pt for a 1 m step,
        // 2.2 pt for 0.25 m. It shrinks with the step, so it is a quick swing round the bend, not a jump; the 28 pt
        // jump review 1 found did not shrink.)
        for (name, path) in [("bend", Self.bend), ("bend at end", Self.bendAtEnd)] {
            var previous: HeadingNose.Placement?
            for s in stride(from: 0.0, through: path.length, by: 0.25) {
                let p = try #require(HeadingNose.placement(path: path, at: s, metresPerPoint: Self.defaultZoom, cameraHeading: 0))
                if let q = previous {
                    let jump = hypot(p.centre.x - q.centre.x, p.centre.y - q.centre.y)
                    #expect(jump <= 3, "\(name), s \(s): the disc jumped \(jump) pt")
                }
                previous = p
            }
        }
    }

    @Test func aRouteThatDoublesBackPutsTheDiscOnTheWayBack() throws {
        // A hairpin: 300 m east, then back west 6 m further north.
        let hairpin = RoutePath([Self.at(0, 0), Self.at(300, 0), Self.at(300, 6), Self.at(0, 6)])
        let s = 280.0
        let p = try #require(HeadingNose.placement(path: hairpin, at: s, metresPerPoint: Self.defaultZoom, cameraHeading: 0))
        let off = try #require(hairpin.project(Self.ground(p, path: hairpin, chainage: s, metresPerPoint: Self.defaultZoom)))
        #expect(off.offset < 1.5)
        #expect(Self.angle(p.rotation, 270) < 3, "heading west on the way back")
        #expect(Self.length(p.centre) >= HeadingNose.distance - 0.5, "never on top of the plate")
    }

    @Test func anUnreadableScaleFallsBackToTheFixedNose() throws {
        // Robustness: 0, NaN, infinity or a negative scale never hides the glyph's nose or crashes.
        let s = 280.0
        let bearing = try #require(Self.bend.bearing(at: s))
        let r = try #require(HeadingNose.rotation(bearing: bearing, cameraHeading: 0))
        let old = try #require(HeadingNose.centre(rotation: r))
        for mpp in [0.0, -2, .nan, .infinity] {
            let p = try #require(HeadingNose.placement(path: Self.bend, at: s, metresPerPoint: mpp, cameraHeading: 0), "mpp \(mpp)")
            #expect(p.centre == old && p.rotation == r, "mpp \(mpp)")
        }
    }

    @Test func noPlaceNoNose() {
        #expect(HeadingNose.placement(path: Self.bend, at: .nan, metresPerPoint: 3, cameraHeading: 0) == nil)
        #expect(HeadingNose.placement(path: Self.bend, at: 280, metresPerPoint: 3, cameraHeading: .nan) == nil)
        #expect(HeadingNose.placement(path: RoutePath([Self.at(0, 0)]), at: 0, metresPerPoint: 3, cameraHeading: 0) == nil)
        for s in [-50.0, 0, 299.999, 300, 300.001, 600, 900, .infinity] {
            if let p = HeadingNose.placement(path: Self.bend, at: s, metresPerPoint: Self.defaultZoom, cameraHeading: 0) {
                #expect(p.centre.x.isFinite && p.centre.y.isFinite && p.rotation.isFinite, "s \(s)")
            }
        }
    }

    @Test func theDiscIsThreeQuartersOfItsR130Size() {
        #expect(HeadingNose.scale == 0.75)
        #expect(HeadingNose.discDiameter == 18)
        #expect(HeadingNose.borderWidth == 1.5)
        #expect(HeadingNose.chevronStroke == 2.25)
        #expect(HeadingNose.chevronWidth == 7.5 && HeadingNose.chevronHeight == 4.5)
        // The same 19 pt from the glyph's centre to the disc's edge as R130 (31 - 12): 28 pt.
        #expect(HeadingNose.distance - HeadingNose.discDiameter / 2 == 19)
        #expect(HeadingNose.distance == 28)
        // The whole disc stays inside the glyph's 76 pt frame.
        #expect(HeadingNose.distance + HeadingNose.discDiameter / 2 <= 38)
    }
}
