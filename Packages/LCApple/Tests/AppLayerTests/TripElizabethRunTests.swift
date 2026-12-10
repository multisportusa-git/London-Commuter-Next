@testable import Presentation
@testable import Application
@testable import Domain
@testable import Device
@testable import LookFeature
@testable import Composition
@testable import TestSupport
import Foundation
import Testing

// Ledger R53 (Change 134, night testing 14 Oct 22:31): an Elizabeth line trip Woolwich -> Abbey Wood started from the
// legacy tracker ("I'm on this train" -> "I'm on it anyway") showed only "Couldn't reach TfL" for over a minute, while
// the Woolwich board and the tracker were live. The run key was a Darwin RID (right: TfL's Elizabeth vehicleId is the
// RID), but the trip asked the broker's National Rail path (`/v1/rail/services/{rid}/calls`, Darwin boards found by
// stop NAME) with the stop IDS, so the broker answered 502 every poll; the screen blamed TfL, and nothing fell back.
// Now: Overground and Elizabeth runs are followed by TfL's own calls for the vehicle (the RID), National Rail asks by
// stop names, a refused run says it can't be followed (never "Couldn't reach TfL" when TfL was reached), and a run
// refused poll after poll falls back to the stations' arrivals.

enum Eliz {
    static let rid = "202610146737734"
    static let woolwich = Station(id: "910GWOLWXR", name: "Woolwich")
    static let sequence = LineSequence(
        lineId: "elizabeth", lineName: "Elizabeth line", direction: "outbound",
        stations: [LineStation(id: "910GCUSTMHS", name: "Custom House", lat: 51.5095, lon: 0.0276),
                   LineStation(id: "910GWOLWXR", name: "Woolwich", lat: 51.4917, lon: 0.0714),
                   LineStation(id: "910GABWDXR", name: "Abbey Wood", lat: 51.4910, lon: 0.1214)],
        stationIndex: 1)

    /// The tracker's row, exactly as the legacy board had it (TfL's vehicleId is the Darwin RID; no serviceId).
    static func row(mode: WireMode, line: String) -> Departure {
        T.row(line: line, mode: mode, at: T.at(-1), platform: "B", direction: "Eastbound", destination: "Abbey Wood", vehicle: rid)
    }

    /// "I'm on it anyway" through `TripBridge`, as on the phone.
    @MainActor static func plan(mode: WireMode = .elizabethLine) -> PlannedTrip {
        let (line, id) = mode == .overground ? ("Mildmay", "mildmay") : ("Elizabeth line", "elizabeth")
        return TripBridge.plan(station: woolwich, departure: row(mode: mode, line: line), lineID: id, origin: .legacyImOnThis,
                               now: T.t0, id: "r53")
    }

    static let calls = [T.call("910GABWDXR", "Abbey Wood", T.at(4))]
}

@Suite("R53: an Elizabeth line or Overground run is followed by TfL; a refused run is honest and falls back")
@MainActor
struct TripElizabethRunTests {
    func screen(_ r: BrokerRig) -> TripScreenModel { TripScreenModel.make(r.now) }
    func paths(_ r: BrokerRig) -> [String] { r.replay.requests.compactMap { $0.url?.path } }
    func query(_ r: BrokerRig, _ pathPart: String, _ name: String) -> String? {
        guard let url = r.replay.requests.compactMap(\.url).last(where: { $0.path.contains(pathPart) }) else { return nil }
        return URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == name }?.value ?? ""
    }

    // MARK: (1) The run's calls come from TfL for a TfL-run RID

    /// The phone case: the broker's National Rail path answers 502 for this RID (as it did all evening); TfL's calls
    /// for the vehicle answer. The trip must be live from TfL and never ask the National Rail path.
    @Test(arguments: [WireMode.elizabethLine, .overground])
    func aTfLRailRunIsFollowedByTfLsVehicleCallsNotDarwin(mode: WireMode) async throws {
        let r = BrokerRig()
        try r.sequence(mode == .overground ? "mildmay" : "elizabeth", Eliz.sequence)
        try r.vehicle(Eliz.rid, Eliz.calls)
        r.replay.record(ReplayTransport.Recording(path: "v1/rail/services/\(Eliz.rid)/calls", status: 502, json: "train not found on boards"))
        let plan = Eliz.plan(mode: mode)
        #expect(plan.legs.first?.run?.kind == .darwinRID, "the RID stays the run's identity (data spike: the sources join on it)")
        r.session.start(TripStartRequest(plan: plan, alreadyOnBoard: true))
        await r.at(T.t0)
        await r.at(T.at(0.25))
        #expect(!paths(r).contains { $0.contains("/rail/services/") }, "a TfL-run train was asked for on the National Rail path: \(paths(r))")
        #expect(paths(r).contains("/v1/vehicles/\(Eliz.rid)/calls"), "TfL's calls for the vehicle were never asked: \(paths(r))")
        // The broker filters vehicle calls by TfL's line NAME ("Elizabeth line"): a RID is unique, so no line filter.
        #expect(query(r, "/vehicles/", "line") == "", "the line filter would drop every call: \(query(r, "/vehicles/", "line") ?? "nil")")
        let m = try #require(r.now)
        #expect(m.freshness.kind == .live, "\(m.freshness)")
        #expect(screen(r).footerLine(now: T.at(0.25))?.text() == "Live")
        #expect(m.progress?.stops.contains { $0.name == "Abbey Wood" } == true)
    }

    @Test func theTrackerForARunFollowsItsSourceNotItsKeyKind() {
        let leg = Eliz.plan().legs[0]
        #expect(TrackerKind.of(leg, run: leg.run) == .vehicle, "Elizabeth line: TfL's calls by vehicle id")
        let og = Eliz.plan(mode: .overground).legs[0]
        #expect(TrackerKind.of(og, run: og.run) == .vehicle, "Overground: TfL's calls by vehicle id")
        let nr = Rail.leg()
        #expect(TrackerKind.of(nr, run: .rail(rid: Rail.rid)) == .rail, "National Rail: Darwin")
        // A resumed R53 snapshot (run = darwinRID, mode elizabeth-line) is followed by TfL too.
        #expect(TrackerKind.of(leg, run: RunKey(kind: .darwinRID, mode: .elizabethLine, line: "elizabeth", vehicle: Eliz.rid)) == .vehicle)
    }

    /// National Rail: the broker finds the train on the boards of the stops it names, by station NAME (CRSForName). The
    /// trip sent the stop ids ("WWA|CTN"), which name no station.
    @Test func aNationalRailRunAsksForItsTrainByStopNames() async throws {
        let r = BrokerRig()
        try r.arrivals("WWA", [Rail.row(Rail.rid, scheduled: T.at(10))])
        try r.rail(Rail.rid, Rail.calls(dep: T.at(10)))
        var leg = Rail.leg()
        leg.run = .rail(rid: Rail.rid)
        r.session.start(TripStartRequest(plan: T.plan([leg])))
        await r.at(T.t0)
        #expect(query(r, "/rail/services/", "stops") == "Woolwich Arsenal|Charlton")
    }

    // MARK: (2) The reason shown is the real one

    func onBoardBus(_ r: BrokerRig, alight: Bool = false) {
        r.session.start(TripStartRequest(plan: T.plan([T.busLeg(walk: nil, alight: alight, departure: T.at(-1), arrival: T.at(7))]),
                                         alreadyOnBoard: true))
    }

    /// The broker answered "no such vehicle" (TfL was reached): never "Couldn't reach TfL".
    @Test func aRefusedRunSaysItCannotBeFollowedNotThatTfLWasUnreachable() async throws {
        let r = BrokerRig()
        try r.sequence("486", T.busSequence)
        r.replay.record(ReplayTransport.Recording(path: "v1/vehicles/YX61DPF/calls", status: 404, json: "not found"))
        onBoardBus(r)
        await r.at(T.t0)
        let line = screen(r).footerLine(now: T.t0)
        #expect(line?.text() == "Can't follow this bus live", "\(line?.text() ?? "nil")")
        #expect(line?.text(.short).isEmpty == false && line?.text(.spoken).contains("not live") == true)
    }

    /// A 5xx is the broker failing to reach the provider: that one may say so, naming the provider asked.
    @Test func anUnreachableProviderStillSaysSoAndNamesTheRightOne() async throws {
        let r = BrokerRig()
        try r.sequence("486", T.busSequence)
        r.replay.record(ReplayTransport.Recording(path: "v1/vehicles/YX61DPF/calls", status: 502, json: "upstream"))
        onBoardBus(r)
        await r.at(T.t0)
        #expect(screen(r).footerLine(now: T.t0)?.text() == "Couldn't reach TfL")

        let n = BrokerRig()
        n.replay.record(ReplayTransport.Recording(path: "v1/rail/services/\(Rail.rid)/calls", status: 502, json: "upstream"))
        var leg = Rail.leg()
        leg.run = .rail(rid: Rail.rid)
        n.session.start(TripStartRequest(plan: T.plan([leg]), alreadyOnBoard: true))
        await n.at(T.t0)
        #expect(screen(n).footerLine(now: T.t0)?.text() == "Couldn't reach National Rail")
    }

    // MARK: A run that can never be followed never sits blank

    /// The run's calls are refused poll after poll and never answered: the trip follows the train station by station
    /// from the arrivals ahead (the held path), and is live when it sees it there.
    @Test func aRunRefusedEveryPollFallsBackToTheStationsArrivals() async throws {
        let r = BrokerRig()
        try r.sequence("486", T.busSequence)
        r.replay.record(ReplayTransport.Recording(path: "v1/vehicles/YX61DPF/calls", status: 404, json: "not found"))
        func bus(_ minutes: Double) -> Departure { T.row(line: "486", mode: .bus, at: T.at(minutes), destination: "North Greenwich", vehicle: "YX61DPF") }
        try r.arrivals("S1", [bus(0.75)])
        try r.arrivals("S2", [bus(2.75)])
        try r.arrivals("S3", [bus(4.75)])
        onBoardBus(r, alight: true)
        var t = 0.0, sawLive = false
        while t <= 4 {
            await r.at(T.at(t))
            let m = try #require(r.now)
            // One refused answer never decides (the first poll has nothing to show); the second falls back.
            if t >= 0.25 { #expect(m.progress?.stops.isEmpty == false, "a blank trip at +\(t) min") }
            #expect(screen(r).footerLine(now: T.at(t))?.text() != "Couldn't reach TfL", "TfL was reached at +\(t) min")
            if m.freshness.kind == .live { sawLive = true }
            t += 0.25
        }
        #expect(paths(r).contains("/v1/stations/S2/arrivals"), "no fallback to the stations ahead: \(paths(r))")
        #expect(sawLive, "never live, though the bus was seen at the stations ahead")
        // Meanwhile the run's own calls are asked again once a minute, not every poll.
        let asked = paths(r).filter { $0 == "/v1/vehicles/YX61DPF/calls" }.count
        #expect(asked >= 3 && asked <= 6, "the refused run's calls were asked \(asked) times in 17 polls")
    }

    /// Refused, and the stations ahead have nothing either: the footer says plainly the train can't be followed.
    @Test func aRunWithNothingToFallBackOnSaysSoPlainly() async throws {
        let r = BrokerRig()
        try r.sequence("486", T.busSequence)
        r.replay.record(ReplayTransport.Recording(path: "v1/vehicles/YX61DPF/calls", status: 404, json: "not found"))
        onBoardBus(r, alight: true)
        for s in [0, 0.25, 0.5, 0.75] { await r.at(T.at(s)) }
        let m = try #require(r.now)
        #expect(m.phase == .onBoard)
        #expect(m.progress?.stops.isEmpty == false, "a blank trip")
        #expect(screen(r).footerLine(now: T.at(0.75))?.text() == "Can't follow this bus live")
    }

    /// The fallback is not for ever: the run's calls are asked again now and then, and a fresh answer takes over.
    @Test func aRunThatComesBackIsFollowedAgain() async throws {
        let r = BrokerRig()
        try r.sequence("486", T.busSequence)
        r.replay.record(ReplayTransport.Recording(path: "v1/vehicles/YX61DPF/calls", status: 404, json: "not found"))
        onBoardBus(r, alight: true)
        for s in [0, 0.25, 0.5] { await r.at(T.at(s)) }
        try r.vehicle("YX61DPF", T.busCalls(from: 2, first: T.at(2)))
        var t = 0.75
        while t <= 3, r.now?.freshness.kind != .live { await r.at(T.at(t)); t += 0.25 }
        #expect(r.now?.freshness.kind == .live, "the run's calls came back and were never asked again")
        #expect(screen(r).footerLine(now: T.at(t))?.text() == "Live")
    }

    // MARK: Review (Change 134): the fallback never ends a ride early

    /// "I'm on this train" on a Southeastern row (no alighting stop), its calls refused every poll for an hour. National
    /// Rail has no line sequence, so there is no station-by-station route to fall back on: the ride must keep the rail
    /// tracker's bound (`maxUnknownLeg`), never the held ride's 45 minutes ("Trip ended" mid-ride).
    @Test(arguments: [502, 404])
    func aLongNationalRailRideRefusedEveryPollIsStillRunningAt50Minutes(status: Int) async throws {
        let r = BrokerRig()
        r.replay.record(ReplayTransport.Recording(path: "v1/rail/services/\(Rail.rid)/calls", status: status, json: "not found on boards"))
        let station = Station(id: "WWA", name: "Woolwich Arsenal")
        let row = Rail.row(Rail.rid, scheduled: T.at(-1))
        let plan = TripBridge.plan(station: station, departure: row, lineID: nil, origin: .legacyImOnThis, now: T.t0, id: "nr60")
        r.session.start(TripStartRequest(plan: plan, alreadyOnBoard: true))
        var t = 0.0
        while t <= 50 {
            await r.at(T.at(t))
            t += 1
        }
        let m = try #require(r.now)
        #expect(m.phase == .onBoard, "a 60-min ride ended at +\(t) min: \(m.phase)")
        #expect(!paths(r).contains { $0.contains("/v1/stations/") && $0.hasSuffix("/arrivals") && !$0.contains("WWA") },
                "fell back with no route: \(Set(paths(r)))")
    }

    /// Relaunched mid-ride (R46: the saved stops are shown), then a TfL blip: the broker answers 502 with nothing in
    /// the cache. An unreachable provider is not a refused run: the resumed ride keeps its tracker and the stops the
    /// rider last saw, and never swaps them for an empty station-by-station guess.
    @Test func aResumedRideThroughATfLBlipKeepsItsStops() async throws {
        let first = BrokerRig()
        try first.sequence("486", T.busSequence)
        try first.vehicle("YX61DPF", T.busCalls(from: 2, first: T.at(1)))
        first.session.start(TripStartRequest(plan: T.plan([T.busLeg(walk: nil, departure: T.at(-1), arrival: T.at(9))]), alreadyOnBoard: true))
        await first.at(T.t0)
        await first.at(T.at(0.5))
        let before = try #require(first.store.snapshot?.lastNow?.progress?.stops)
        #expect(!before.isEmpty)

        let r = BrokerRig(now: T.at(1), store: MemoryStore(first.store.contents))
        try r.sequence("486", T.busSequence)
        r.replay.record(ReplayTransport.Recording(path: "v1/vehicles/YX61DPF/calls", status: 502, json: "upstream"))
        await r.session.resumeIfNeeded()
        for s in [1.0, 1.25, 1.5] { await r.at(T.at(s)) }
        let m = try #require(r.now)
        #expect(m.phase == .onBoard)
        #expect(m.progress?.stops.map(\.id) == before.map(\.id), "the saved stops were dropped")
        #expect(m.progress?.stops.map(\.status) == before.map(\.status), "the saved stops were replaced by a guess")
        #expect(!paths(r).contains { $0.hasPrefix("/v1/stations/S") }, "a TfL blip made the run 'unfollowable': \(paths(r))")
    }

    /// On board a National Rail train: once it has left, the boarding stop's board no longer lists it, so the broker
    /// must be told the stops still ahead (from the last reading, as legacy `JourneyView` does), with the boarding stop
    /// as `passed`; asking for the boarding and alighting stops only never finds the train again.
    @Test func anOnBoardNationalRailRunAsksForTheStopsStillAhead() async throws {
        let r = BrokerRig()
        try r.rail(Rail.rid, Rail.calls(dep: T.at(-1), departed: true))
        var leg = Rail.leg()
        leg.run = .rail(rid: Rail.rid)
        leg.plannedDeparture = T.at(-1)
        leg.plannedArrival = T.at(4)
        r.session.start(TripStartRequest(plan: T.plan([leg]), alreadyOnBoard: true))
        await r.at(T.t0)
        let shown = r.now?.progress?.stops.map { "\($0.name):\($0.status)" } ?? []
        await r.at(T.at(0.5))
        let stops = query(r, "/rail/services/", "stops") ?? ""
        #expect(stops.hasPrefix("Woolwich Dockyard"), "asked for \(stops) after the train left (shown \(shown))")
        #expect(!stops.contains("Woolwich Arsenal"), "the stop it has left: \(stops)")
        #expect(stops.contains("Charlton"))
        #expect(query(r, "/rail/services/", "passed") == "Woolwich Arsenal")
    }
}
