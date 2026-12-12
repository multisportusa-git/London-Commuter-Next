@testable import Domain
@testable import Application
@testable import Device
@testable import Presentation
@testable import LookFeature
@testable import Composition
@testable import TestSupport
import CoreLocation
import Foundation
import Testing

// ADR-033 PR 1: the trip's map as a value (`TripMapModel`), built from the field-tested Core map rules beside the trip
// screen's model and published in the same step (`TripSession.currentMap`). One test per row of the ADR's failure-mode
// table that belongs to the model. Each was checked red: the mutations in the PR description (rule removed, test fails).
//
// The bus route: stops S0...S6 northwards 333 m apart (T.busStops), board S1, alight S5; calls from S2 at 08:06 every two
// minutes, so at 08:05 the bus is between S1 and S2: the list says S1 passed, S2 next.

/// A rig on board the 486 at 08:05, one poll in, with a screen placing the map.
@MainActor
struct MapRig {
    let rig: Rig
    let calls: CallsBox
    var session: TripSession { rig.session }
    var map: TripMapModel? { rig.session.currentMap }

    nonisolated static let row = T.row(line: "486", mode: .bus, at: T.at(1), destination: "North Greenwich", vehicle: "YX61DPF")

    static func onBus(sequence: LineSequence = T.busSequence, leg: TripPlanLeg = T.busLeg(),
                      location: FakeLocation = FakeLocation(status: .denied), store: MemoryStore = MemoryStore(),
                      callsFrom: Int = 2, place: Bool = true, startAt: Date = T.t0) async -> MapRig {
        let calls = CallsBox()
        calls.calls = T.busCalls(from: callsFrom, first: T.at(1))
        // `startAt`: when the trip (and its GPS) started; the poll is at 08:05. A fix taken before the start is no evidence
        // once it is not fresh (the app has no background updates).
        let rig = Rig(now: startAt, location: location, store: store)
        let clock = rig.clock
        rig.provider.sequence = { _, _ in .fresh(sequence, asOf: clock.now) }
        rig.provider.vehicle = { _, _ in .fresh(calls.calls, asOf: clock.now) }
        rig.provider.arrivals = { _ in .fresh([row], asOf: clock.now) }
        rig.session.start(TripStartRequest(plan: T.plan([leg]), alreadyOnBoard: true))
        if place { rig.session.beginPlacingMap() }
        await rig.at(T.t0)
        return MapRig(rig: rig, calls: calls)
    }

    func at(_ minutes: Double) async { await rig.at(T.at(minutes)) }
}

/// The 486's line with TfL's road shape (here: straight through the stops).
private let shapedSequence = LineSequence(lineId: "486", lineName: "486", direction: "North Greenwich",
                                          stations: T.busSequence.stations, stationIndex: 1,
                                          path: T.busStops.map { [$0.lat, $0.lon] })

private func metres(_ a: GeoPoint, _ b: (lat: Double, lon: Double)) -> Double {
    RoutePath.metres(a.coordinate, Coordinate(latitude: b.lat, longitude: b.lon))
}

@Suite("ADR-033 PR 1: the trip's map model")
@MainActor
struct TripMapModelTests {
    // MARK: Published with `current`, worked out only while a screen places a map

    @Test func noMapIsWorkedOutUntilAScreenPlacesOne() async throws {
        let r = await MapRig.onBus(place: false)
        #expect(r.session.current != nil, "the trip itself runs")
        #expect(r.map == nil, "no screen places a map: nothing worked out")
        r.session.beginPlacingMap()
        #expect(r.map != nil, "worked out at once, not at the next poll")
        #expect(r.map?.asOf == r.session.current?.generatedAt, "the moment the trip screen describes")
        r.session.endPlacingMap()
        #expect(r.map == nil)
        // Calls nest: two screens, one leaves.
        r.session.beginPlacingMap(); r.session.beginPlacingMap(); r.session.endPlacingMap()
        #expect(r.map != nil)
        // An end too many never goes below zero: the next begin still counts.
        r.session.endPlacingMap(); r.session.endPlacingMap(); r.session.endPlacingMap()
        #expect(r.map == nil)
        r.session.beginPlacingMap()
        #expect(r.map != nil)
    }

    @Test func theMapIsPublishedWithCurrentAndAnswersTheSameAsTheList() async throws {
        let r = await MapRig.onBus()
        for minutes in [0.0, 2.5, 4.5] {
            if minutes > 0 {
                r.calls.calls = T.busCalls(from: minutes < 4 ? 3 : 4, first: T.at(minutes))
                await r.at(minutes)
            }
            let now = try #require(r.session.current)
            let map = try #require(r.map)
            #expect(map.asOf == now.generatedAt && map.legIndex == now.legIndex && map.tripID == now.tripID, "one step, one moment")
            #expect(map.freshness == now.freshness)
            let list = try #require(now.progress?.stops)
            #expect(map.stops.map(\.stopID) == list.map(\.id), "boarding stop to alighting stop")
            #expect(map.stops.map(\.status) == list.map { Optional($0.status) }, "one answer on the list and the map")
            #expect(map.stops.first?.isBoarding == true && map.stops.last?.isAlighting == true)
            #expect(map.stops.map(\.position) == Array(0..<map.stops.count))
        }
    }

    @Test func theLegWithNoAlightingStopRunsToTheEndOfTheLine() async throws {
        let r = await MapRig.onBus(leg: T.busLeg(walk: nil, alight: false))
        let map = try #require(r.map)
        #expect(map.stops.map(\.stopID) == ["S1", "S2", "S3", "S4", "S5", "S6"])
        #expect(map.stops.contains { $0.isAlighting } == false)
    }

    @Test func theMapIsTheLegsLineNotTheWholeLine() async throws {
        let r = await MapRig.onBus(sequence: shapedSequence)
        let route = try #require(r.map?.route?.value)
        let first = try #require(route.first), last = try #require(route.last)
        #expect(metres(first, (T.busStops[1].lat, T.busStops[1].lon)) < 5, "starts at the boarding stop")
        #expect(metres(last, (T.busStops[5].lat, T.busStops[5].lon)) < 5, "ends at the alighting stop")
        #expect(route.allSatisfy { $0.latitude >= T.busStops[1].lat - 1e-6 && $0.latitude <= T.busStops[5].lat + 1e-6 })
    }

    @Test func theMapAndItsGeometryAreBuiltOncePerLeg() async throws {
        let r = await MapRig.onBus()
        #expect(r.session.mapGeometryBuilds == 1)
        for minutes in [1.0, 2.0, 3.0, 4.0] { await r.at(minutes) }
        #expect(r.session.mapGeometryBuilds == 1, "polls and publishes do not rebuild the line")
        r.session.endPlacingMap()
        r.session.beginPlacingMap()
        #expect(r.session.mapGeometryBuilds == 1, "nor does a screen coming back")
    }

    @Test func endingTheTripOrStartingAnotherClearsTheMap() async throws {
        let r = await MapRig.onBus()
        #expect(r.map != nil)
        r.session.end()
        #expect(r.map == nil && r.session.current == nil)
        let r2 = await MapRig.onBus()
        r2.session.start(TripStartRequest(plan: T.plan([]), alreadyOnBoard: true))
        #expect(r2.map == nil, "an empty plan is no trip")
    }

    @Test func sessionsWithoutAMapKeepTheDefaults() {
        let fixture = FixtureTripSession(.onBoard)
        #expect(fixture.current != nil && fixture.currentMap == nil)
        fixture.beginPlacingMap()
        fixture.endPlacingMap()
        #expect(fixture.currentMap == nil)
    }

    // MARK: No geometry, one point, not a place

    @Test func noGeometryDrawsALineThroughTheStopsAndSaysSo() async throws {
        let r = await MapRig.onBus()
        let map = try #require(r.map)
        #expect(map.geometry == .chords, "an old broker, or TfL has none")
        #expect(map.route?.source == .estimated, "the app's own line through the stops is an estimate, not the road")
        #expect((map.route?.value.count ?? 0) >= 2)
        #expect(map.vehicle != nil, "the glyph still has a line to sit on")
    }

    @Test func theTfLPathIsNamedAsSuch() async throws {
        let r = await MapRig.onBus(sequence: shapedSequence)
        let map = try #require(r.map)
        #expect(map.geometry == .smoothed)
        #expect(map.route?.source == .timetable)
        #expect(map.line?.id == "486" && map.mode == .bus, "the host resolves the official colour from these")
    }

    @Test func aLineWithNoPlacesDrawsNoLineAndNoGlyph() async throws {
        let bare = LineSequence(lineId: "486", lineName: "486", direction: "North Greenwich",
                                stations: T.busStops.map { LineStation(id: $0.id, name: $0.name) }, stationIndex: 1)
        let r = await MapRig.onBus(sequence: bare)
        let map = try #require(r.map)
        #expect(map.route == nil && map.geometry == nil && map.vehicle == nil)
        #expect(map.stops.isEmpty, "only stops with places")
        #expect(map.framing == nil && map.followPoints.isEmpty)
        #expect(r.session.current?.phase == .onBoard, "the trip itself is untouched")
    }

    @Test func pointsThatAreNotPlacesNeverReachTheMap() async throws {
        let bad: [(Double?, Double?)] = [(.nan, .nan), (0, 0), (.infinity, 0.03), (91, 0.03), (51.49, 400), (nil, nil)]
        for (lat, lon) in bad {
            // Only the boarding stop is a place: one point is no line.
            var stations = T.busStops.map { LineStation(id: $0.id, name: $0.name, lat: lat, lon: lon) }
            stations[1] = LineStation(id: "S1", name: "Stop 1", lat: T.busStops[1].lat, lon: T.busStops[1].lon)
            let seq = LineSequence(lineId: "486", lineName: "486", direction: "North Greenwich", stations: stations, stationIndex: 1,
                                   path: [[lat ?? .nan, lon ?? .nan], [lat ?? .nan, lon ?? .nan]])
            let r = await MapRig.onBus(sequence: seq)
            let map = try #require(r.map, "\(String(describing: lat)), \(String(describing: lon))")
            #expect(map.route == nil, "one point is no line: \(String(describing: lat))")
            #expect(map.vehicle == nil, "no line, no glyph")
            #expect(map.stops.map(\.stopID) == ["S1"], "only the stop with a place")
        }
    }

    @Test func aStopsPlaceIsOnTheDrawnLine() async throws {
        let r = await MapRig.onBus(sequence: shapedSequence)
        let map = try #require(r.map)
        let line = RoutePath((map.route?.value ?? []).map(\.coordinate))
        for stop in map.stops {
            let onLine = try #require(line.project(stop.point.value.coordinate))
            #expect(onLine.offset < 1, "\(stop.stopID) sits on its dot")
        }
    }

    // MARK: GPS: not asked, denied, restricted, approximate; stale; ahead of the list; off the route; clock moved

    @Test(arguments: [(LocationStatus.notDetermined, RiderAbsence.notAsked), (.denied, .denied), (.restricted, .restricted),
                      (.reducedAccuracy, .approximateOnly)])
    func withoutFullLocationThereIsNoDotAndTheGlyphIsEstimated(status: LocationStatus, absence: RiderAbsence) async throws {
        // A fix is on hand (taken before the permission changed): it is never used.
        let location = FakeLocation(status: status)
        location.put(51.4845, 0.03, accuracy: 10, at: T.t0)
        let r = await MapRig.onBus(location: location)
        let map = try #require(r.map)
        #expect(map.rider == nil && map.riderAbsence == absence)
        let v = try #require(map.vehicle)
        #expect(v.basis == .interpolated && v.source == .estimated && v.fixAge == nil, "TfL gives times, not places")
        #expect(v.asOf == map.asOf)
        #expect(map.followPoints == [v.point])
    }

    @Test func allowedButNoFixSaysSo() async throws {
        let r = await MapRig.onBus(location: FakeLocation(status: .authorized))
        let map = try #require(r.map)
        #expect(map.rider == nil && map.riderAbsence == .noFix)
        #expect(map.vehicle?.source == .estimated)
    }

    @Test func aFixThatIsNotAPlaceIsNoDot() async throws {
        let location = FakeLocation(status: .authorized)
        location.put(.nan, .nan, accuracy: 10, at: T.t0)
        let r = await MapRig.onBus(location: location)
        let map = try #require(r.map)
        #expect(map.rider == nil && map.riderAbsence == .noFix && map.vehicle?.source == .estimated)
    }

    @Test func aStaleFixIsNoDot() async throws {
        // 120 s old: past the gate's 30 s, so no dot; the rule still holds the glyph at the last good fix up to 180 s, with
        // its age said (R120: a bus standing at a stop gets no new fix).
        let held = FakeLocation(status: .authorized)
        held.put(51.4845, 0.03, accuracy: 10, at: T.t0.addingTimeInterval(-120))
        let a = await MapRig.onBus(location: held, startAt: T.t0.addingTimeInterval(-300))
        let map = try #require(a.map)
        #expect(map.rider == nil && map.riderAbsence == .stale)
        #expect(map.vehicle?.basis == .riderHeld && map.vehicle?.fixAge == 120 && map.vehicle?.source == .fromYourGPS)
        // Older than the hold: TfL places it again.
        let old = FakeLocation(status: .authorized)
        old.put(51.4845, 0.03, accuracy: 10, at: T.t0.addingTimeInterval(-200))
        let b = await MapRig.onBus(location: old, startAt: T.t0.addingTimeInterval(-300))
        #expect(b.map?.rider == nil && b.map?.riderAbsence == .stale)
        #expect(b.map?.vehicle?.source == .estimated && b.map?.vehicle?.basis == .interpolated)
    }

    /// The app has no background updates: a fix taken before the GPS (re)started says nothing of where the bus is now.
    @Test func aFixFromBeforeTheGPSStartedIsNoEvidenceOnceItIsNotFresh() async throws {
        let location = FakeLocation(status: .authorized)
        location.put(51.4845, 0.03, accuracy: 10, at: T.t0.addingTimeInterval(-20))
        let r = await MapRig.onBus(location: location)              // started at 08:05, after the fix
        let v = try #require(r.map?.vehicle)
        #expect(v.basis == .interpolated && v.source == .estimated && v.fixAge == nil)
        // The same fix, with the GPS running since before it: held at the fix, its age said.
        let running = FakeLocation(status: .authorized)
        running.put(51.4845, 0.03, accuracy: 10, at: T.t0.addingTimeInterval(-20))
        let held = await MapRig.onBus(location: running, startAt: T.t0.addingTimeInterval(-60))
        #expect(held.map?.vehicle?.basis == .riderHeld)
        // And coming back to the front restarts the evidence.
        held.session.noteForeground()
        held.session.beginPlacingMap()
        #expect(held.map?.vehicle?.basis == .interpolated)
    }

    /// A fresh fix just short of the list's next stop, at speed: the glyph is not past the stop, but what it glides to must
    /// not be either (the lead of a fresh fix would carry it ~23 m past until the next poll).
    @Test func whatTheGlyphGlidesToIsHeldAtTheListToo() async throws {
        let s2 = T.busStops[2].lat
        let location = FakeLocation(status: .authorized)
        location.latest = RiderFixGate.fix(latitude: s2 - 0.00005, longitude: 0.03, accuracy: 8, speed: 10, at: T.t0)   // ~5 m short
        let r = await MapRig.onBus(location: location)
        let map = try #require(r.map)
        let v = try #require(map.vehicle)
        let stop = try #require(map.stops.first { $0.stopID == "S2" }?.chainage)
        #expect(v.basis == .riderGPS && v.chainage < stop, "short of the list's next stop")
        #expect(v.target.upper <= stop + 0.001 && v.target.chainage <= stop + 0.001, "the glide stops at the stop too")
    }

    @Test func aFreshFixIsTheDotAndPlacesTheGlyphWithAHalo() async throws {
        let location = FakeLocation(status: .authorized)
        location.put(51.4845, 0.03, accuracy: 10, at: T.t0)
        let r = await MapRig.onBus(location: location)
        let map = try #require(r.map)
        let rider = try #require(map.rider)
        let v = try #require(map.vehicle)
        #expect(map.riderAbsence == nil)
        #expect(v.basis == .riderGPS && v.source == .fromYourGPS && v.asOf == T.t0 && v.fixAge == 0)
        #expect(metres(v.point, (51.4845, 0.03)) < 20, "the vehicle is where the rider is")
        #expect(v.heldAtList == false)
        #expect(rider.style == .halo, "within 30 m of the glyph: the dot becomes a halo (R121)")
        #expect(rider.accuracy == 10 && rider.asOf == T.t0)
        #expect(map.followPoints.count == 2)
        let heading = try #require(v.heading)
        #expect(heading < 5 || heading > 355, "northbound")
    }

    @Test func aFixHeldAtTheLastGoodPlaceSaysItsAge() async throws {
        let location = FakeLocation(status: .authorized)
        location.put(51.4845, 0.03, accuracy: 10, at: T.t0.addingTimeInterval(-20))
        let r = await MapRig.onBus(location: location, startAt: T.t0.addingTimeInterval(-300))
        let v = try #require(r.map?.vehicle)
        #expect(v.basis == .riderHeld && v.source == .fromYourGPS, "held, never carried on")
        #expect(v.asOf == T.t0.addingTimeInterval(-20) && v.fixAge == 20, "the fix's time, never \"live\"")
    }

    /// The made-up fix on the route (fixtures carry no rider GPS, brief section 8): the rider is past the stop the list
    /// says is next. The glyph never runs past the list.
    @Test func aFixAheadOfTheListHoldsTheGlyphAtTheListsNextStop() async throws {
        let location = FakeLocation(status: .authorized)
        location.put(T.busStops[3].lat, 0.03, accuracy: 10, at: T.t0)
        let r = await MapRig.onBus(location: location)
        let map = try #require(r.map)
        let list = try #require(r.session.current?.progress?.stops)
        #expect(list.first { $0.status == .next }?.id == "S2", "the list: S1 passed, S2 next")
        let v = try #require(map.vehicle)
        let s2 = try #require(map.stops.first { $0.stopID == "S2" })
        #expect(v.heldAtList)
        #expect(abs(v.chainage - (s2.chainage ?? .nan)) < 0.5)
        #expect(metres(v.point, (T.busStops[2].lat, 0.03)) < 5, "held at S2")
        #expect(v.target.chainage <= v.chainage + 0.001 && v.target.upper <= v.chainage + 0.001 && v.target.speed == 0)
        #expect(map.rider != nil, "the dot is still the rider's, where they are")
    }

    @Test func aRiderOffTheRouteGetsNoGlyphFromTheirGPSAndNoHalo() async throws {
        let location = FakeLocation(status: .authorized)
        location.put(51.4845, 0.03 + 0.0072, accuracy: 10, at: T.t0)      // ~500 m east of the road
        let r = await MapRig.onBus(location: location)
        let map = try #require(r.map)
        let v = try #require(map.vehicle)
        #expect(v.basis == .interpolated && v.source == .estimated, "a bus on another road, or the wrong vehicle: TfL places it")
        let rider = try #require(map.rider)
        #expect(rider.style == .dot && map.riderAbsence == nil)
    }

    @Test func aFixFromTheFutureIsNoEvidenceForTheGlyph() async throws {
        // Within the gate's 30 s: the dot is drawn, the glyph rule refuses a fix 10 s ahead of the phone's clock.
        let near = FakeLocation(status: .authorized)
        near.put(51.4845, 0.03, accuracy: 10, at: T.t0.addingTimeInterval(10))
        let a = await MapRig.onBus(location: near)
        #expect(a.map?.rider != nil)
        #expect(a.map?.vehicle?.basis == .interpolated && a.map?.vehicle?.source == .estimated)
        // A minute ahead (the clock was moved back): not even a dot.
        let far = FakeLocation(status: .authorized)
        far.put(51.4845, 0.03, accuracy: 10, at: T.t0.addingTimeInterval(60))
        let b = await MapRig.onBus(location: far)
        #expect(b.map?.rider == nil && b.map?.riderAbsence == .stale)
        #expect(b.map?.vehicle?.basis == .interpolated)
    }

    @Test func beforeBoardingTheComingBusIsAnEstimatedGlyphAndTheRiderAndTheLegAreOnTheMap() async throws {
        let location = FakeLocation(status: .authorized)
        location.put(51.4825, 0.03, accuracy: 10, at: T.t0)
        let rig = Rig(now: T.t0, location: location)
        let clock = rig.clock
        rig.provider.sequence = { _, _ in .fresh(T.busSequence, asOf: clock.now) }
        rig.provider.vehicle = { _, _ in .fresh(T.busCalls(from: 1, first: T.at(3)), asOf: clock.now) }
        rig.provider.arrivals = { _ in .fresh([MapRig.row], asOf: clock.now) }
        rig.session.start(TripStartRequest(plan: T.plan([T.busLeg()])))
        rig.session.beginPlacingMap()
        await rig.at(T.t0)
        let now = try #require(rig.session.current)
        // Change 266 (K18): before boarding the list shows the leg's route (every stop upcoming), and the map the same.
        let listed = try #require(now.progress?.stops, "the list shows the route before boarding")
        #expect(!now.phase.isFinished && listed.allSatisfy { $0.status == .upcoming })
        let map = try #require(rig.session.currentMap)
        // Defect V: the bus coming is drawn before boarding too (an estimate from TfL's calls), never as exact.
        let coming = try #require(map.vehicle)
        #expect(coming.source == .estimated && coming.basis == .interpolated && coming.dataAsOf != nil)
        #expect(map.rider != nil)
        #expect(map.stops.first?.isBoarding == true && map.stops.allSatisfy { $0.status == .upcoming }, "one answer on list and map")
        #expect(map.stops.map(\.stopID) == listed.map(\.id))
        #expect(map.route != nil && map.framing != nil)
    }

    // MARK: Offline, lost run, resume, handover

    @Test func offlineKeepsTheLastGoodMapWithItsAge() async throws {
        let r = await MapRig.onBus(sequence: shapedSequence)
        let good = try #require(r.map)
        r.rig.provider.vehicle = { _, _ in .offline(lastGood: nil, since: nil) }
        r.rig.provider.sequence = { _, _ in .offline(lastGood: nil, since: nil) }
        await r.at(1.5)
        let map = try #require(r.map, "offline is not a reason to lose the map")
        #expect(map.freshness.kind == .offline && map.freshness.asOf == T.t0, "its age: the last good answer")
        #expect(map.stops.map(\.stopID) == good.stops.map(\.stopID))
        #expect(map.route?.value == good.route?.value)
        #expect(map.vehicle != nil)
        #expect(map.asOf == T.at(1.5), "worked out now; the data's age is the freshness")
    }

    /// K14: `CLLocation.distance` is not repeatable while other threads call it (measured: up to 1 mm off), and the full
    /// suite always has other threads measuring. The leg's line is built once and its stops are placed on it; the map must
    /// slice that same line every time, never one measured again. Red before the fix: the sliced end moved across a vertex.
    @Test func theRouteIsTheSameOnEveryPublish() async throws {
        try await routeIsTheSameOnEveryPublish()
    }

    /// The red-first proof of K14, opt in only (`LC_DISTANCE_STRESS=1`): its busy threads make `CLLocation.distance` differ
    /// (measured: 70% of calls, up to 4.4 mm) in EVERY test running at the same time, not just this one. In the shared run
    /// it broke the 14 Oct replays' exact evidence comparison (K14b: 486 on 25 of 87 polls, Jubilee 26 of 26).
    @Test(.enabled(if: ProcessInfo.processInfo.environment["LC_DISTANCE_STRESS"] == "1",
                   "busy threads skew CLLocation.distance process-wide; set LC_DISTANCE_STRESS=1 and run it alone"))
    func theRouteIsTheSameOnEveryPublishWhileOtherThreadsMeasureDistances() async throws {
        let stop = StopFlag()
        for _ in 0..<4 {
            Thread.detachNewThread {
                let a = CLLocation(latitude: 51.48, longitude: 0.03), b = CLLocation(latitude: 51.483, longitude: 0.03)
                while !stop.isSet { _ = a.distance(from: b) }
            }
        }
        defer { stop.set() }
        try await routeIsTheSameOnEveryPublish()
    }

    private func routeIsTheSameOnEveryPublish() async throws {
        for round in 0..<20 {
            let r = await MapRig.onBus(sequence: shapedSequence)
            let good = try #require(r.map)
            r.rig.provider.vehicle = { _, _ in .offline(lastGood: nil, since: nil) }
            r.rig.provider.sequence = { _, _ in .offline(lastGood: nil, since: nil) }
            await r.at(1.5)
            let map = try #require(r.map)
            #expect(map.route?.value == good.route?.value, "round \(round): the same line, point for point")
            #expect(r.session.mapGeometryBuilds == 1)
        }
    }

    @Test func aLostRunHoldsTheGlyphAtTheListAndSaysItsStale() async throws {
        let r = await MapRig.onBus(leg: T.busLeg(walk: nil, alight: false))
        let before = try #require(r.map?.vehicle)
        #expect(r.map?.freshness.kind == .live)
        r.calls.calls = []
        for minutes in [0.5, 3, 6] {
            await r.at(minutes)
            let map = try #require(r.map)
            #expect(map.freshness.kind == .stale && map.freshness.reasonCode == TripFreshness.lostTrackReason, "lost track since")
            let v = try #require(map.vehicle, "held, not removed")
            let list = try #require(r.session.current?.progress?.stops)
            #expect(list.first { $0.status == .next }?.id == "S2", "the list holds its last good stops")
            let s2 = try #require(map.stops.first { $0.stopID == "S2" }?.chainage)
            #expect(v.chainage <= s2 + 0.001, "never past the list's next stop (\(minutes) min)")
            #expect(v.source == .estimated && v.basis == .interpolated)
            #expect(v.chainage >= before.chainage - 0.001, "never backwards")
        }
    }

    @Test func aResumedTripHasNoMapUntilTheLineLoads() async throws {
        let store = MemoryStore()
        let first = await MapRig.onBus(sequence: shapedSequence, store: store)
        #expect(first.map != nil && store.snapshot != nil)
        // Killed. The new launch has the snapshot, and nothing else yet.
        let rig = Rig(now: T.at(1), store: store)
        await rig.session.resumeIfNeeded()
        rig.session.beginPlacingMap()
        #expect(rig.session.current != nil, "the trip screen is there")
        #expect(rig.session.currentMap == nil, "no line yet: no map, and no crash")
        let clock = rig.clock
        rig.provider.sequence = { _, _ in .fresh(shapedSequence, asOf: clock.now) }
        rig.provider.vehicle = { _, _ in .fresh(T.busCalls(from: 2, first: T.at(2)), asOf: clock.now) }
        await rig.at(T.at(1))
        let map = try #require(rig.session.currentMap, "the line loaded")
        #expect(map.legIndex == 0 && map.stops.isEmpty == false && map.route != nil)
    }

    @Test func aLegHandoverMovesTheMapToTheNextLegsLineWithNoLeftoverGlyph() async throws {
        let r = await Handover.onBus()
        r.session.beginPlacingMap()
        let first = try #require(r.session.currentMap)
        #expect(first.legIndex == 0 && first.line?.id == "486" && first.vehicle != nil)
        let jubilee = LineSequence(lineId: "jubilee", lineName: "Jubilee", direction: "outbound", stations: [
            LineStation(id: "940GZZLUNGW", name: "North Greenwich", lat: 51.5005, lon: 0.0039),
            LineStation(id: "940GZZLUCGT", name: "Canning Town", lat: 51.5147, lon: 0.0082),
            LineStation(id: "940GZZLUWHM", name: "West Ham", lat: 51.5287, lon: 0.0050),
        ], stationIndex: 0)
        r.provider.sequence = { line, _ in line == "486" ? .fresh(T.busSequence, asOf: T.t0) : .fresh(jubilee, asOf: T.at(17.5)) }
        r.provider.vehicle = { id, _ in
            id == "YX61DPF" ? .fresh([T.call("S6", "Stop 6", T.at(19))], asOf: T.at(17.5)) : .refused(Reason("notFound"))
        }
        await r.at(T.at(17.5))
        #expect(r.session.current?.legIndex == 1 && r.session.current?.phase == .interchange)
        // The next leg's line has not loaded: no map at all, certainly not the bus with a glyph on it.
        #expect(r.session.currentMap == nil, "the bus's map is gone; the next leg's line is not loaded")
        await r.at(T.at(18))
        let map = try #require(r.session.currentMap, "the next leg's line loaded")
        #expect(map.legIndex == 1 && map.line?.id == "jubilee" && map.mode == .tube)
        #expect(map.vehicle == nil, "no leftover glyph")
        #expect(map.stops.map(\.stopID).first == "940GZZLUNGW" && !map.stops.contains { $0.stopID.hasPrefix("S") })
        // Change 266 (K18): before boarding the next leg the list shows its route, every stop upcoming, and the map the same.
        #expect(map.stops.allSatisfy { $0.status == .upcoming }, "the next leg's route, nothing placed on it before boarding")
        #expect(r.session.current?.progress?.stops.map(\.id) == map.stops.map(\.stopID), "one answer on list and map")
    }

    @Test func theJubileeReplayNeverPutsTheGlyphPastTheListOrAnythingNonFinite() async throws {
        let f = try #require(P6xFixture.shared, "jubilee-p6x-2026-10-14.json missing")
        let station = Station(id: "940GZZLUNGW", name: "North Greenwich Underground Station")
        let row = T.row(line: "Jubilee", mode: .tube, at: f.at(f.due), platform: "3", direction: "Eastbound", destination: f.destination,
                        vehicle: f.train)
        let plan = TripBridge.plan(station: station, departure: row, lineID: "jubilee", origin: .legacyImOnThis, now: f.at(72), id: "p6")
        let rig = Rig(now: f.at(72))
        let clock = rig.clock
        let seq = f.sequence
        rig.provider.sequence = { _, _ in .fresh(seq, asOf: clock.now) }
        rig.provider.vehicle = { _, _ in .fresh(f.calls(at: clock.now), asOf: clock.now) }
        rig.session.start(TripStartRequest(plan: plan, alreadyOnBoard: true))
        rig.session.beginPlacingMap()
        var seen = 0, withVehicle = 0
        var t = f.at(72)
        while t <= f.at(f.arrivedWestHam + 300) {
            await rig.at(t)
            if let map = rig.session.currentMap {
                seen += 1
                #expect(map.route.map { $0.value.count >= 2 } ?? true)
                #expect(map.framing.map { $0.latitudeDelta.isFinite && $0.longitudeDelta.isFinite && $0.latitudeDelta > 0 } ?? true)
                if let v = map.vehicle {
                    withVehicle += 1
                    #expect(v.chainage.isFinite && v.target.isUsable)
                    let limit = map.stops.first { $0.status == .current || $0.status == .next || $0.status == .upcoming }?.chainage
                    if let limit { #expect(v.chainage <= limit + 0.001, "past the list at \(t.timeIntervalSince(f.at(0))) s") }
                }
            }
            t = t.addingTimeInterval(15)
        }
        #expect(seen > 5 && withVehicle > 5, "the replay produced maps with a glyph: \(seen), \(withVehicle)")
    }

    // MARK: A loop repeats a stop id; a list that disagrees with the line

    private func loop(stationIndex: Int = 1) -> LineSequence {
        LineSequence(lineId: "circle", lineName: "Circle", direction: "outer", stations: [
            LineStation(id: "A", name: "Alpha", lat: 51.480, lon: 0.030), LineStation(id: "B", name: "Bravo", lat: 51.483, lon: 0.030),
            LineStation(id: "C", name: "Charlie", lat: 51.483, lon: 0.034), LineStation(id: "B", name: "Bravo", lat: 51.483, lon: 0.030),
            LineStation(id: "D", name: "Delta", lat: 51.486, lon: 0.030),
        ], stationIndex: stationIndex)
    }

    private func input(_ seq: LineSequence, list: [TripProgressStop], phase: LegPhase = .onBoard, mode: WireMode = .tube,
                       board: StopRef = StopRef(id: "B", name: "Bravo"), alight: StopRef? = StopRef(id: "D", name: "Delta"),
                       towards: String? = "Delta", departure: Date = T.t0, rider: RiderContext = .none(T.t0)) -> TripMapBuilder.Input {
        let leg = TripPlanLeg(id: "loop", mode: mode, line: LineRef(id: "circle", name: "Circle"), board: board, alight: alight,
                              towards: towards, plannedDeparture: departure, plannedArrival: departure.addingTimeInterval(600))
        return TripMapBuilder.Input(tripID: "t", legIndex: 0, leg: leg, phase: phase, sequence: seq, geometry: nil, calls: nil,
                                    lastPredicted: [:], network: RailNetwork.shared, departure: departure, listStops: list, rider: rider,
                                    freshness: TripFreshness(kind: .live, asOf: T.t0), now: T.t0)
    }

    private var loopList: [TripProgressStop] {
        [TripProgressStop(id: "B", name: "Bravo", status: .passed, isBoarding: true),
         TripProgressStop(id: "C", name: "Charlie", status: .passed),
         TripProgressStop(id: "B", name: "Bravo", status: .current),
         TripProgressStop(id: "D", name: "Delta", status: .upcoming, isAlighting: true)]
    }

    @Test func aLoopRoutesRepeatedStopIsMatchedByPositionNotById() throws {
        // Departed ten minutes ago: the estimate has run to the end of the line, past the list's current stop.
        let map = try #require(TripMapBuilder.make(input(loop(), list: loopList, departure: T.t0.addingTimeInterval(-600))))
        #expect(map.stops.map(\.stopID) == ["B", "C", "B", "D"])
        #expect(map.stops.map(\.status) == [.passed, .passed, .current, .upcoming])
        #expect(Set(map.stops.map(\.id)).count == 4, "Identifiable ids are unique though a stop id repeats")
        let v = try #require(map.vehicle)
        #expect(v.heldAtList, "the estimate ran past the list: held")
        #expect(abs(v.chainage - (map.stops[2].chainage ?? .nan)) < 0.5, "at the list's current stop, the second Bravo")
    }

    /// The broker's index may name the second Bravo; the list (and the tracker) start at the first occurrence.
    @Test func theListsAnchorWinsOverTheBrokersIndexOnALoop() throws {
        let map = try #require(TripMapBuilder.make(input(loop(stationIndex: 3), list: loopList)))
        #expect(map.stops.map(\.stopID) == ["B", "C", "B", "D"], "the leg the list shows")
        #expect(map.stops.map(\.status) == [.passed, .passed, .current, .upcoming], "the list's own statuses")
        #expect(map.stops.first?.isBoarding == true && map.stops.last?.isAlighting == true)
    }

    /// A hub boarding id the line does not name: the list is the run's calls alone and starts at the first call. The
    /// glyph still never runs past it, and a rider ahead of TfL does not draw it past that stop.
    @Test func aHubBoardingIdWithACallsOnlyListStillPairsAndClamps() throws {
        let line = LineSequence(lineId: "x", lineName: "X", direction: "", stations: [
            LineStation(id: "A", name: "Alpha", lat: 51.480, lon: 0.030), LineStation(id: "B", name: "Bravo", lat: 51.483, lon: 0.030),
            LineStation(id: "C", name: "Charlie", lat: 51.486, lon: 0.030), LineStation(id: "D", name: "Delta", lat: 51.489, lon: 0.030),
        ], stationIndex: -1)
        let list = [TripProgressStop(id: "B", name: "Bravo", status: .next), TripProgressStop(id: "C", name: "Charlie", status: .upcoming),
                    TripProgressStop(id: "D", name: "Delta", status: .upcoming, isAlighting: true)]
        // The rider's fix is already near Charlie, past the list's next stop (Bravo).
        let fix = RiderFixGate.fix(latitude: 51.4859, longitude: 0.03, accuracy: 8, at: T.t0)
        let rider = RiderContext(fix: fix, status: .authorized, now: T.t0)
        let map = try #require(TripMapBuilder.make(input(line, list: list, mode: .bus, board: StopRef(id: "HUB1", name: "Alpha"),
                                                         alight: StopRef(id: "D", name: "Delta"), towards: "Delta", rider: rider)))
        #expect(map.stops.map(\.stopID) == ["A", "B", "C", "D"])
        #expect(map.stops.map(\.status) == [nil, .next, .upcoming, .upcoming], "paired from the first call, by id")
        let v = try #require(map.vehicle)
        #expect(v.heldAtList && abs(v.chainage - (map.stops[1].chainage ?? .nan)) < 0.5, "held at Bravo")
    }

    @Test func aRowThatDisagreesWithTheLineGivesNoStatusNeverAGuess() throws {
        let list = [TripProgressStop(id: "B", name: "Bravo", status: .passed, isBoarding: true),
                    TripProgressStop(id: "X", name: "Elsewhere", status: .passed),
                    TripProgressStop(id: "B", name: "Bravo", status: .next),
                    TripProgressStop(id: "D", name: "Delta", status: .upcoming, isAlighting: true)]
        let map = try #require(TripMapBuilder.make(input(loop(), list: list)))
        #expect(map.stops.map(\.status) == [.passed, nil, .next, .upcoming])
        // A list for another line altogether: no statuses, and no clamp.
        let other = [TripProgressStop(id: "Q", name: "Q", status: .next), TripProgressStop(id: "R", name: "R", status: .upcoming)]
        let none = try #require(TripMapBuilder.make(input(loop(), list: other)))
        #expect(none.stops.allSatisfy { $0.status == nil })
        #expect(none.vehicle?.heldAtList == false)
    }

    /// A sequence that runs against the leg, before boarding (no calls to tell the way): turned round by the alighting stop
    /// when the front display names none.
    @Test func aLegAgainstTheSequencesOrderIsDrawnTheLegsWay() throws {
        let line = LineSequence(lineId: "x", lineName: "X", direction: "", stations: [
            LineStation(id: "X0", name: "West", lat: 51.50, lon: 0.00), LineStation(id: "X1", name: "Middle", lat: 51.50, lon: 0.02),
            LineStation(id: "X2", name: "East", lat: 51.50, lon: 0.04), LineStation(id: "X3", name: "Far East", lat: 51.50, lon: 0.06),
        ], stationIndex: 2)
        for towards in [nil, "Nowhere", ""] as [String?] {
            let map = try #require(TripMapBuilder.make(input(line, list: [], phase: .atStop, board: StopRef(id: "X2", name: "East"),
                                                             alight: StopRef(id: "X0", name: "West"), towards: towards)),
                                   "towards \(String(describing: towards))")
            #expect(map.stops.map(\.stopID) == ["X2", "X1", "X0"], "boarding to alighting, the way the leg goes")
            #expect(map.stops.first?.isBoarding == true && map.stops.last?.isAlighting == true)
            #expect(map.reversed)
        }
    }

    /// A replacement bus is a road vehicle to the tracker; the map uses the same limits (50 m, not rail's 100 m).
    @Test func aReplacementBusUsesTheRoadRulesLikeTheTracker() throws {
        let fix = RiderFixGate.fix(latitude: 51.4835, longitude: 0.0305, accuracy: 70, at: T.t0)
        let rider = RiderContext(fix: fix, status: .authorized, now: T.t0)
        let rail = try #require(TripMapBuilder.make(input(loop(), list: loopList, mode: .tube, rider: rider)))
        #expect(rail.vehicle?.basis == .riderGPS, "70 m is good enough for a train")
        let road = try #require(TripMapBuilder.make(input(loop(), list: loopList, mode: .replacementBus, rider: rider)))
        #expect(road.vehicle?.basis == .interpolated, "70 m is not for a bus, and a replacement bus is one")
    }

    @Test func aLinesGeometryKeyChangesWhenItsContentDoes() {
        let leg = T.busLeg()
        var other = T.busStops.map { LineStation(id: $0.id, name: $0.name, lat: $0.lat, lon: $0.lon) }
        other[3] = LineStation(id: "S3", name: "Stop 3", lat: T.busStops[3].lat + 0.0005, lon: 0.03)
        let moved = LineSequence(lineId: "486", lineName: "486", direction: "North Greenwich", stations: other, stationIndex: 1)
        #expect(TripMapBuilder.key(leg: leg, sequence: T.busSequence) == TripMapBuilder.key(leg: leg, sequence: T.busSequence))
        #expect(TripMapBuilder.key(leg: leg, sequence: T.busSequence) != TripMapBuilder.key(leg: leg, sequence: moved),
                "same count, same ends, another middle: another line")
        #expect(TripMapBuilder.key(leg: leg, sequence: T.busSequence) != TripMapBuilder.key(leg: leg, sequence: shapedSequence))
    }

    @Test func aClockMovedBackBetweenPublishesNeverBreaksTheMap() async throws {
        let r = await MapRig.onBus()
        await r.at(2)
        let later = try #require(r.map)
        await r.rig.at(T.t0.addingTimeInterval(-90))
        let back = try #require(r.map, "no crash, no lost map")
        #expect(back.asOf == T.t0.addingTimeInterval(-90) && later.asOf == T.at(2))
        #expect(back.vehicle.map { $0.chainage.isFinite } ?? true)
    }

    @Test func theMapIsDrawnOnlyForTheLegsInProgress() throws {
        for phase in LegPhase.allCases {
            let map = TripMapBuilder.make(input(loop(), list: [], phase: phase))
            let expected = [LegPhase.planned, .walking, .atStop, .boarding, .onBoard, .approaching, .interchange].contains(phase)
            #expect((map != nil) == expected, "\(phase)")
        }
    }

    // MARK: Nothing can trap

    @Test func garbageInNeverTrapsAndNeverReachesTheMap() throws {
        var seed: UInt64 = 0x9E37_79B9_7F4A_7C15
        func next() -> UInt64 { seed = seed &* 6364136223846793005 &+ 1442695040888963407; return seed >> 33 }
        func pick<E>(_ xs: [E]) -> E { xs[Int(next() % UInt64(xs.count))] }
        let lats: [Double?] = [51.48, 51.483, 51.486, 51.49, .nan, .infinity, -.infinity, 0, 91, 1e9, nil]
        let lons: [Double?] = [0.03, 0.031, 0.034, .nan, .infinity, 0, 181, -1e9, nil]
        let statuses = LocationStatus.allCases
        let phases: [LegPhase] = [.planned, .walking, .atStop, .boarding, .onBoard, .approaching, .interchange]
        let stopStatus: [StopStatus] = StopStatus.allCases
        let times: [TimeInterval] = [0, 30, -30, 600, .nan, .infinity]
        var drawn = 0
        for n in 0..<400 {
            let count = Int(next() % 9)
            let stations = (0..<count).map { i in
                LineStation(id: pick(["S\(i)", "S\(i % 3)", ""]), name: "Stop \(i)", lat: pick(lats), lon: pick(lons))
            }
            let path: [[Double]]? = next() % 3 == 0 ? nil : (0..<Int(next() % 7)).map { _ in
                next() % 5 == 0 ? [pick(lats) ?? .nan] : [pick(lats) ?? .nan, pick(lons) ?? .nan]
            }
            let seq = LineSequence(lineId: "x", lineName: "x", direction: "", stations: stations,
                                   stationIndex: Int(next() % 12) - 2, path: path)
            let calls: [VehicleCall]? = next() % 2 == 0 ? nil : stations.map {
                VehicleCall(stopId: $0.id, stopName: $0.name, expectedAt: pick([T.iso(T.at(2)), "", "garbage", T.iso(.distantPast)]))
            }
            let fix: RiderFix? = next() % 3 == 0 ? nil : RiderFixGate.fix(latitude: pick(lats) ?? .nan, longitude: pick(lons) ?? .nan,
                                                                          accuracy: pick([10, 60, -1, 0, .nan, .infinity] as [Double]),
                                                                          speed: pick([-1, 0, 5, .nan] as [Double]),
                                                                          at: T.t0.addingTimeInterval(pick(times)))
            let now = T.t0.addingTimeInterval(pick([0, 5, 400, -400] as [Double]))
            let rider = RiderContext(fix: fix, status: pick(statuses), now: now)
            let leg = TripPlanLeg(id: "g\(n)", mode: pick([.bus, .tube, .dlr, .tram, .walking, .nationalRail]),
                                  line: LineRef(id: "x", name: "x"),
                                  board: StopRef(id: pick(["S0", "S1", "S9", ""]), name: pick(["Stop 0", "Stop 1", "Nowhere"]),
                                                 latitude: pick(lats), longitude: pick(lons)),
                                  alight: next() % 3 == 0 ? nil : StopRef(id: pick(["S2", "S3", "S0", "S9"]), name: pick(["Stop 2", "Stop 3", "Zed"]),
                                                                           latitude: pick(lats), longitude: pick(lons)),
                                  towards: pick(["Stop 3", "Nowhere", ""]), plannedDeparture: next() % 4 == 0 ? nil : T.at(1))
            let list = (0..<Int(next() % 8)).map { i in
                TripProgressStop(id: pick(["S\(i)", "S1", "S2", "S3", ""]), name: "n", status: pick(stopStatus), isBoarding: i == 0,
                                 isAlighting: next() % 5 == 0)
            }
            let input = TripMapBuilder.Input(tripID: "t", legIndex: 0, leg: leg, phase: pick(phases), sequence: seq, geometry: nil,
                                             calls: calls, lastPredicted: [:], network: RailNetwork.shared, departure: pick([T.at(1), nil]), listStops: list,
                                             rider: rider, freshness: TripFreshness(kind: .live, asOf: now), now: now)
            guard let map = TripMapBuilder.make(input) else { continue }
            drawn += 1
            if let route = map.route { #expect(route.value.count >= 2) }
            if map.route == nil { #expect(map.geometry == nil && map.vehicle == nil) }
            if let f = map.framing {
                #expect(f.latitude.isFinite && f.longitude.isFinite && f.latitudeDelta.isFinite && f.longitudeDelta.isFinite)
                #expect(f.latitudeDelta > 0 && f.longitudeDelta > 0)
            }
            if let v = map.vehicle {
                #expect(v.chainage.isFinite && v.target.isUsable && (v.heading ?? 0).isFinite)
                #expect(v.fixAge.map(\.isFinite) ?? true)
            }
            if let r = map.rider { #expect(r.accuracy.isFinite && r.accuracy > 0) }
            #expect((map.rider == nil) != (map.riderAbsence == nil), "a dot or a reason, never both nor neither")
            for s in map.stops { #expect(s.chainage.map(\.isFinite) ?? true) }
            #expect(map.followPoints.count <= 2)
        }
        #expect(drawn > 50, "the generator produced maps to check (\(drawn))")
    }
}

/// Tells background threads to stop.
private final class StopFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var value = false
    var isSet: Bool { lock.withLock { value } }
    func set() { lock.withLock { value = true } }
}
