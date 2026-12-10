@testable import Presentation
@testable import Application
@testable import Domain
@testable import Device
@testable import LookFeature
@testable import Composition
@testable import TestSupport
import Foundation
import Testing

// Change 151 (ledger R90, JB's phone 15 Oct 06:00-06:19, build 30 `ec62754+`, `-labs newTrip`): tram 2543 from Arena
// (departing 06:04:17) to East Croydon. The start was right (the run is the Mac recorder's pick, sign "Westbound", the
// departure live), but after the first stop the trip went freshness stale / "estimated" and fell behind the real tram:
// 06:14:38 "next Sandilands" while 2543 was past it (TfL: Sandilands 06:12:45, Lebanon Road 06:14:45), and 06:18:34
// "East Croydon, next" while the Mac recorder had the arrival at 06:17:13.
// Cause: `TrackerKind.of` sent a tram run (`.tramFleetNumber`) to the DLR "held" tracker, which knows nothing of the
// fleet number: it follows a train by matching times in the next stations' boards, and where a board gives it no match
// it passes the stop on an estimate three minutes late (HeldRunTracker.passByTime). The Mac recorder follows the tram
// by its fleet number, with TfL's own predictions for that vehicle at every stop ahead. TfL's `Vehicle/{id}/Arrivals`
// answers for a tram fleet number too (checked live 15 Oct: Vehicle/2554/Arrivals, 200, 17 stops, 14 KB), and the broker's
// `/v1/vehicles/{id}/calls` already serves it: the tram is followed like a bus, and falls back to the boards (R53)
// only if its calls are refused.

/// The Mac recorder's NPm1 run (`.qa/tonight-2026-10-14/morning/NPm1-mac/journey.jsonl`), compacted: the predictions for
/// tram 2543 at each stop ahead, poll by poll. Times are seconds after `t0` (06:00:00 London).
struct NPm1Fixture: Decodable {
    struct Station: Decodable { let id: String; let name: String; let lat: Double; let lon: Double }
    struct Poll: Decodable { let t: Double; let rows: [[Double]] }
    let t0: String
    let vehicle: String
    let destination: String
    let stations: [Station]
    let polls: [Poll]

    static let shared: NPm1Fixture? = {
        let url = TestFixtures.core("tram-npm1-2026-10-15.json")
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(NPm1Fixture.self, from: data)
    }()

    static let arena = "940GZZCRARA"
    static let sandilands = "940GZZCRSAN"
    static let lebanonRoad = "940GZZCRLEB"
    static let eastCroydon = "940GZZCRECR"
    /// The recorder: left Arena 06:04:17, reached East Croydon 06:17:13 (its last prediction for it).
    static let left: Double = 257
    static let arrived: Double = 1033

    var start: Date { DepartureFormatting.date(fromISO8601: t0) ?? .distantPast }
    func at(_ s: Double) -> Date { start.addingTimeInterval(s) }
    func station(_ id: String) -> Station? { stations.first { $0.id == id } }
    var sequence: LineSequence {
        LineSequence(lineId: "tram", lineName: "Tram", direction: "outbound",
                     stations: stations.map { LineStation(id: $0.id, name: $0.name, lat: $0.lat, lon: $0.lon) },
                     stationIndex: stations.firstIndex { $0.id == Self.arena } ?? 0)
    }

    private func poll(_ t: Date) -> Poll? { polls.last { at($0.t) <= t } ?? polls.first }

    /// The recorder's poll at `t`: the tram's predictions at every stop ahead, soonest first (what the broker's
    /// `/v1/vehicles/{id}/calls` gives for it). A call at a stop the line does not list there is a stray, as TfL has them.
    func calls(at t: Date, strays: [VehicleCall] = []) -> [VehicleCall] {
        let rows = (poll(t)?.rows ?? []).sorted { $0[1] < $1[1] }
        var out: [VehicleCall] = rows.map { r in
            let s = stations[Int(r[0])]
            return T.call(s.id, s.name, at(r[1]))
        }
        // Strays sit after the list's second call, with calls before and after them (when it has that many).
        if out.count > 3 { out.insert(contentsOf: strays, at: 2) }
        return out
    }

    /// One stop's board at `t`: tram 2543 as the recorded poll had it, and (`behind`) a second Wimbledon tram that many
    /// seconds after it, as a stop's board lists the trams behind (the recorder followed only 2543).
    func arrivals(_ id: String, at t: Date, behind: Double? = nil) -> [Departure] {
        guard let i = stations.firstIndex(where: { $0.id == id }) else { return [] }
        let own = (poll(t)?.rows ?? []).filter { $0.count == 2 && $0[0] == Double(i) }.map { $0[1] }
        func row(_ s: Double, _ v: String) -> Departure {
            T.row(line: "Tram", mode: .tram, at: at(s), platform: "Westbound Platform", direction: "Westbound",
                  destination: destination, vehicle: v)
        }
        var rows = own.map { row($0, vehicle) }
        if let behind { rows += own.map { row($0 + behind, "2540") } }
        return rows
    }
}

@Suite("Change 151 (R90): a tram is followed by its fleet number")
@MainActor
struct TripTramFollowTests {
    typealias F = NPm1Fixture

    func arenaStation(_ f: F) -> Station {
        let s = f.station(F.arena)
        return Station(id: F.arena, name: "Arena", lat: s?.lat ?? 51.4, lon: s?.lon ?? -0.05)
    }

    func arenaRow(_ f: F, at seconds: Double = 257) -> Departure {
        T.row(line: "Tram", mode: .tram, at: f.at(seconds), platform: "Westbound Platform", direction: "Westbound",
              destination: f.destination, vehicle: f.vehicle)
    }

    /// "I'm on this train" at Arena at 06:01:03, on the board's row for 2543 (due 06:04:17), as `TripBridge` builds it.
    func plan(_ f: F, alightAtEastCroydon: Bool = false) -> PlannedTrip {
        var p = TripBridge.plan(station: arenaStation(f), departure: arenaRow(f), lineID: "tram", origin: .legacyImOnThis,
                                now: f.at(63), id: "npm1")
        if alightAtEastCroydon, let s = f.station(F.eastCroydon) {
            p.legs[0].alight = StopRef(id: s.id, name: "East Croydon", point: nil, pointKind: .platform, latitude: s.lat, longitude: s.lon)
        }
        return p
    }

    /// A session fed from the recorder's answers: the tram's calls, and (if `boards`) the stops' boards.
    func rig(_ f: F, boards: Bool = false, vehicle: (@Sendable (Date) -> FetchResult<[VehicleCall]>)? = nil,
             strays: [VehicleCall] = []) -> Rig {
        let rig = Rig(now: f.at(63))
        let clock = rig.clock
        let seq = f.sequence
        rig.provider.sequence = { _, _ in .fresh(seq, asOf: clock.now) }
        rig.provider.vehicle = { v, line in
            if let vehicle { return vehicle(clock.now) }
            return v == f.vehicle && line.lowercased() == "tram" ? .fresh(f.calls(at: clock.now, strays: strays), asOf: clock.now) : .refused(Reason("notFound"))
        }
        if boards { rig.provider.arrivals = { id in .fresh(f.arrivals(id, at: clock.now, behind: 360), asOf: clock.now) } }
        return rig
    }

    func stop(_ rig: Rig, _ id: String) -> TripProgressStop? { rig.session.current?.progress?.stops.first { $0.id == id } }

    // MARK: Which tracker

    /// The tram's run is followed by the vehicle's own calls (the bus path), never the DLR's station-board matching.
    @Test func aTramRunIsFollowedByItsVehicleCalls() throws {
        let f = try #require(F.shared)
        let leg = try #require(plan(f).legs.first)
        #expect(leg.run?.kind == .tramFleetNumber)
        #expect(TrackerKind.of(leg, run: leg.run) == .vehicle, "a tram run was followed by \(TrackerKind.of(leg, run: leg.run))")
        // The others are as they were: the DLR has no vehicle id (held), a river bus is not proven on TfL's vehicle feed.
        let river = TripPlanLeg(id: "r", mode: .riverBus, line: LineRef(id: "rb1", name: "RB1"), board: StopRef(id: "9300", name: "Pier"), alight: nil,
                                run: .river(line: "rb1", trip: "9015450000108605"))
        #expect(TrackerKind.of(river, run: river.run) == .held)
        let dlr = TripPlanLeg(id: "d", mode: .dlr, line: LineRef(id: "dlr", name: "DLR"), board: StopRef(id: "940GZZDLWHM", name: "West Ham"), alight: nil,
                              run: .held(boardingStopID: "940GZZDLWHM"))
        #expect(TrackerKind.of(dlr, run: dlr.run) == .held)
    }

    /// The pre-board board lookup finds the tram's own row by its fleet number (the key a tram row offers).
    @Test func aTramRowIsFoundByItsFleetNumberOnTheBoard() throws {
        let f = try #require(F.shared)
        let leg = try #require(plan(f).legs.first)
        let ours = arenaRow(f)
        let behind = T.row(line: "Tram", mode: .tram, at: f.at(257 + 280), platform: "Westbound Platform", direction: "Westbound",
                           destination: f.destination, vehicle: "2533")
        let found = RunMatcher.find([behind, ours], leg: leg, run: leg.run, near: f.at(257), notBefore: f.at(0))
        #expect(found?.vehicleId == "2543", "found \(String(describing: found?.vehicleId)); a tram run's row was never recognised")
        #expect(RunMatcher.key(for: ours, leg: leg, rows: [ours]).isSameRun(leg.run ?? .held(boardingStopID: "")))
    }

    // MARK: The ride

    /// The whole ride, replayed poll by poll from the recorder's predictions for 2543 (and no station board at all): live
    /// the whole way, the next stop the one TfL listed next, never an estimate.
    @Test func replayFollowsTheTramLiveByItsCalls() async throws {
        let f = try #require(F.shared, "tram-npm1-2026-10-15.json missing")
        let rig = rig(f)
        rig.session.start(TripStartRequest(plan: plan(f), alreadyOnBoard: true))
        var t = f.at(63)
        var onBoardPolls = 0, estimatedPolls = 0, wrongNext = 0, notLive = 0
        while t <= f.at(F.arrived - 40) {
            await rig.at(t)
            if rig.phase == .onBoard, t >= f.at(F.left + 60), let poll = f.polls.last(where: { f.at($0.t) <= t }),
               let first = poll.rows.min(by: { $0[1] < $1[1] }), let next = rig.session.current?.progress?.stops.first(where: { $0.status == .next }) {
                onBoardPolls += 1
                if next.time?.basis != .live { estimatedPolls += 1 }
                if rig.session.current?.freshness.kind != .live { notLive += 1 }
                if next.id != f.stations[Int(first[0])].id { wrongNext += 1 }
            }
            t = t.addingTimeInterval(20)
        }
        #expect(onBoardPolls > 20, "only \(onBoardPolls) polls on board")
        #expect(estimatedPolls == 0, "\(estimatedPolls) of \(onBoardPolls) polls showed an estimated next stop")
        #expect(notLive == 0, "\(notLive) of \(onBoardPolls) polls were not Live")
        #expect(wrongNext <= 1, "\(wrongNext) of \(onBoardPolls) polls named a next stop other than TfL's first call")
    }

    /// 06:14:26 (the phone's snapshot 0614): Sandilands (06:12:45) is passed and Lebanon Road (06:14:45) is next, live,
    /// the footer "Live". The phone said "next Sandilands", estimated.
    @Test func atFourteenMinutesTheNextStopIsLebanonRoadAndLive() async throws {
        let f = try #require(F.shared)
        let rig = rig(f)
        rig.session.start(TripStartRequest(plan: plan(f), alreadyOnBoard: true))
        var t = f.at(63)
        while t <= f.at(866) { await rig.at(t); t = t.addingTimeInterval(20) }
        let sand = try #require(stop(rig, F.sandilands))
        let leb = try #require(stop(rig, F.lebanonRoad))
        #expect(sand.status == .passed, "Sandilands \(sand.status)")
        #expect(leb.status == .next, "Lebanon Road \(leb.status)")
        #expect(leb.time?.basis == .live, "Lebanon Road time \(String(describing: leb.time?.basis))")
        #expect(rig.session.current?.freshness.kind == .live, "freshness \(String(describing: rig.session.current?.freshness))")
        #expect(TripScreenModel.make(try #require(rig.session.current)).footerLine(now: t)?.text() == "Live")
    }

    /// The trip asks the broker for the tram's own calls, filtered by TfL's line name, and never needs a board once on board.
    @Test func theSessionAsksForTheVehicleCallsOfTheFleetNumber() async throws {
        let f = try #require(F.shared)
        let rig = rig(f)
        rig.session.start(TripStartRequest(plan: plan(f), alreadyOnBoard: true))
        await rig.at(f.at(63))
        await rig.at(f.at(83))
        #expect(rig.provider.log.contains("vehicle:2543:Tram"), "asked: \(Set(rig.provider.log))")
        #expect(!rig.provider.log.contains { $0.hasPrefix("arrivals:") }, "a station board was asked for: \(Set(rig.provider.log))")
    }

    /// With East Croydon as the alighting stop, the arrival comes when its call is gone and near its last prediction
    /// (the recorder: 06:17:13), not minutes late.
    @Test func arrivesAtEastCroydonNearTheRecordedTime() async throws {
        let f = try #require(F.shared)
        let rig = rig(f)
        rig.session.start(TripStartRequest(plan: plan(f, alightAtEastCroydon: true), alreadyOnBoard: true))
        var t = f.at(63)
        var arrivedSeen: Date?
        while t <= f.at(1200) {
            await rig.at(t)
            if arrivedSeen == nil, rig.phase == .arrived || rig.phase == .ended { arrivedSeen = t }
            t = t.addingTimeInterval(20)
        }
        let seen = try #require(arrivedSeen, "the ride never arrived")
        #expect(seen >= f.at(F.arrived - 100) && seen <= f.at(F.arrived + 60), "arrived at +\(seen.timeIntervalSince(f.at(0))) s; the recorder 1033 s")
    }

    /// Review of a3c29ea: a stray in the second place must not teach the list the wrong way; the leg's direction is given.
    @Test func aStraySecondInTheListIsDroppedWhenTheLegsWayIsKnown() throws {
        let f = try #require(F.shared)
        var order: [String: Int] = [:]
        for (i, s) in f.sequence.stations.enumerated() { order[s.id] = i }
        let t = f.at(100)
        let calls = [T.call("940GZZCRARA", "Arena", t), T.call("940GZZCRHAR", "Harrington Road", t.addingTimeInterval(30)),
                     T.call("940GZZCRWOD", "Woodside", t.addingTimeInterval(60)), T.call("940GZZCRBLA", "Blackhorse Lane", t.addingTimeInterval(120))]
        #expect(VehicleRunTracker.withoutStrays(calls, order: order, way: 1).map(\.stopId) == ["940GZZCRARA", "940GZZCRWOD", "940GZZCRBLA"])
    }

    // MARK: Failure modes

    /// Review of a3c29ea: TfL's omitting cache leaves East Croydon out of every answer from the start (the recorder saw
    /// it missing at 27-154 s and 194 s, with George Street and later stops listed). The alighting stop was never listed,
    /// so it has no prediction to be near: the tram is not "passed" it. Omitted until 06:07 (420 s), the ride still
    /// arrives only once East Croydon is listed and then gone near its time, never at 06:05.
    @Test func aStopTheCacheNeverListedIsNeverPassedByItsAbsence() async throws {
        let f = try #require(F.shared)
        let rig = rig(f, vehicle: { now in
            var calls = f.calls(at: now)
            if now < f.at(420), let ecr = calls.first(where: { $0.stopId == F.eastCroydon }) {
                // The omitting cache: East Croydon out, George Street (two minutes on) listed after Lebanon Road.
                let georgeStreet = T.call("940GZZCRCEN", "George Street", (DepartureFormatting.date(fromISO8601: ecr.expectedAt) ?? now).addingTimeInterval(120))
                calls = calls.filter { $0.stopId != F.eastCroydon } + [georgeStreet]
            }
            return .fresh(calls, asOf: now)
        })
        rig.session.start(TripStartRequest(plan: plan(f, alightAtEastCroydon: true), alreadyOnBoard: true))
        var t = f.at(63)
        while t <= f.at(600) {
            await rig.at(t)
            #expect(rig.phase != .arrived && rig.phase != .ended, "arrived at +\(t.timeIntervalSince(f.at(0))) s with East Croydon never listed; the recorder 1033 s")
            if rig.phase == .arrived || rig.phase == .ended { break }
            t = t.addingTimeInterval(20)
        }
    }

    /// A stray call in the middle of the list (TfL listed Elmers End between Sandilands and Lebanon Road for a Wimbledon
    /// tram, seen live 15 Oct) neither ends the run there nor makes the later stops vanish.
    @Test(arguments: [["940GZZCRELM", "Elmers End"], ["940GZZCRHAR", "Harrington Road"]])
    func aStrayCallInTheListDoesNotCutTheRun(stray: [String]) async throws {
        // Off the line (Elmers End) and on it but behind the tram (Harrington Road, before Arena).
        let f = try #require(F.shared)
        let rig = rig(f, strays: [T.call(stray[0], stray[1], f.at(780 + 90))])
        rig.session.start(TripStartRequest(plan: plan(f, alightAtEastCroydon: true), alreadyOnBoard: true))
        var t = f.at(63)
        while t <= f.at(700) { await rig.at(t); t = t.addingTimeInterval(20) }
        let ecr = try #require(stop(rig, F.eastCroydon))
        #expect(ecr.time?.basis == .live, "East Croydon time \(String(describing: ecr.time?.basis))")
        #expect(rig.session.current?.issues.contains { $0.kind == .curtailed } != true, "the run was cut short at the stray call")
        #expect(rig.session.current?.freshness.kind == .live, "\(String(describing: rig.session.current?.freshness))")
    }

    /// TfL has no calls for this tram (404, refused poll after poll): the trip falls back to the stops' boards, as an
    /// Elizabeth line run does (R53), and keeps following the tram there. A regression guard, not a failing-first test:
    /// the held tracker already did this before the change (it is the path a refused tram now takes).
    @Test func aRefusedTramFallsBackToTheBoardsAndStillFollows() async throws {
        let f = try #require(F.shared)
        let rig = rig(f, boards: true, vehicle: { _ in .refused(Reason("notFound")) })
        rig.session.start(TripStartRequest(plan: plan(f), alreadyOnBoard: true))
        var t = f.at(63)
        var liveStops = 0
        while t <= f.at(866) {
            await rig.at(t)
            if t >= f.at(F.left + 120), let next = rig.session.current?.progress?.stops.first(where: { $0.status == .next }), next.time?.basis == .live { liveStops += 1 }
            t = t.addingTimeInterval(20)
        }
        #expect(liveStops > 15, "the fallback followed the tram live in only \(liveStops) polls")
        let leb = try #require(stop(rig, F.lebanonRoad))
        #expect(leb.status == .next, "Lebanon Road \(leb.status)")
    }

    /// The broker unreachable (a 5xx) for a while: the last good answer stays, its age shown, never an invented position.
    @Test func anUnreachableBrokerKeepsTheLastGoodAnswer() async throws {
        let f = try #require(F.shared)
        let rig = rig(f, vehicle: { now in
            now >= f.at(400) && now < f.at(560) ? .offline(lastGood: nil, since: nil) : .fresh(f.calls(at: now), asOf: now)
        })
        rig.session.start(TripStartRequest(plan: plan(f), alreadyOnBoard: true))
        var t = f.at(63)
        var duringOutage: NowModel?
        while t <= f.at(700) {
            await rig.at(t)
            if t >= f.at(500), t <= f.at(520) { duringOutage = rig.session.current }
            t = t.addingTimeInterval(20)
        }
        let m = try #require(duringOutage)
        #expect(m.freshness.kind != .live, "an outage was shown as Live: \(m.freshness)")
        #expect(m.progress?.stops.contains { $0.status == .passed } == true, "the stops seen were dropped")
        #expect(rig.session.current?.freshness.kind == .live, "no recovery: \(String(describing: rig.session.current?.freshness))")
    }
}
