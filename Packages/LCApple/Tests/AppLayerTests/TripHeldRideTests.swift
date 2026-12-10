@testable import Presentation
@testable import Application
@testable import Domain
@testable import Device
@testable import LookFeature
@testable import Composition
@testable import TestSupport
import Foundation
import Testing

// Ledger R45 (Change 125, seen on JB's phone 14 Oct 18:00-18:08): a DLR trip started from the legacy tracker at West Ham
// ("I'm on this train", no alighting stop) showed only "West Ham, passed · 18:00" for 7+ minutes on board: no next
// stop, no stops to come, no times; the boarding time stayed 18:00 (the train left 18:01:08) and the footer said
// "Timetable". The DLR has no vehicle id (a held run), so the session never asked anything once on board.
// Now the train is followed station by station from each station's arrivals (the next station and the one after),
// the line onward is shown to its destination, the departure is the live one, and every time says where it came from.

/// The Mac recorder's P4x run (`.qa/tonight-2026-10-14/P4x-mac/journey.jsonl`), compacted: Woolwich-bound arrivals at
/// the stations of the Stratford to Woolwich Arsenal branch, poll by poll. Times are seconds after `t0`.
struct P4xFixture: Decodable {
    struct Station: Decodable { let id: String; let name: String; let lat: Double; let lon: Double }
    struct Poll: Decodable { let t: Double; let rows: [[Double]] }
    let t0: String
    let destination: String
    let stations: [Station]
    let polls: [Poll]

    static let shared: P4xFixture? = {
        let url = TestFixtures.core("dlr-p4x-2026-10-14.json")
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(P4xFixture.self, from: data)
    }()

    static let westHam = "940GZZDLWHM"
    /// The recorder: the train left West Ham at 18:01:08 and reached Woolwich Arsenal at 18:17:02-18:17:18.
    static let left: Double = 131
    static let arrived: Double = 1085

    var start: Date { DepartureFormatting.date(fromISO8601: t0) ?? .distantPast }
    func at(_ s: Double) -> Date { start.addingTimeInterval(s) }
    var sequence: LineSequence {
        LineSequence(lineId: "dlr", lineName: "DLR", direction: "outbound",
                     stations: stations.map { LineStation(id: $0.id, name: $0.name, lat: $0.lat, lon: $0.lon) },
                     stationIndex: stations.firstIndex { $0.id == Self.westHam } ?? 0)
    }
    /// One station's arrivals at `t`, as the broker gives them (the last recorded poll).
    func arrivals(_ id: String, at t: Date) -> [Departure] {
        guard let i = stations.firstIndex(where: { $0.id == id }) else { return [] }
        let poll = polls.last { at($0.t) <= t } ?? polls.first
        return (poll?.rows ?? []).filter { $0.count == 2 && $0[0] == Double(i) }.map { row in
            T.row(line: "DLR", mode: .dlr, at: at(row[1]), destination: destination)
        }
    }
}

@Suite("R45: a held DLR ride is followed station by station")
@MainActor
struct TripHeldRideTests {
    /// The legacy "I'm on this train" plan from the tracker's row at 17:59:37 (due 18:00:46 then), as `TripBridge`
    /// builds it: held on West Ham, no alighting stop, the row's destination as `towards`.
    func legacyPlan(_ f: P4xFixture) -> PlannedTrip {
        let station = Station(id: P4xFixture.westHam, name: "West Ham")
        let row = T.row(line: "DLR", mode: .dlr, at: f.at(109), platform: "3", destination: f.destination)
        return TripBridge.plan(station: station, departure: row, lineID: "dlr", origin: .legacyImOnThis, now: f.at(40), id: "p4")
    }

    func rig(_ f: P4xFixture, offline: @escaping @Sendable (Date) -> Bool = { _ in false }) -> Rig {
        let rig = Rig(now: f.at(40))
        let clock = rig.clock
        let seq = f.sequence
        rig.provider.sequence = { _, _ in offline(clock.now) ? .offline(lastGood: nil, since: nil) : .fresh(seq, asOf: clock.now) }
        rig.provider.arrivals = { id in
            offline(clock.now) ? .offline(lastGood: nil, since: nil) : .fresh(f.arrivals(id, at: clock.now), asOf: clock.now)
        }
        return rig
    }

    func stops(_ rig: Rig) -> [TripProgressStop] { rig.session.current?.progress?.stops ?? [] }

    @Test func theLineOnwardWithLiveTimesAndTheRealDeparture() async throws {
        let f = try #require(P4xFixture.shared, "dlr-p4x-2026-10-14.json missing")
        let rig = rig(f)
        rig.session.start(TripStartRequest(plan: legacyPlan(f), alreadyOnBoard: true))
        var t = f.at(40)
        var sawNext: Set<String> = []
        var endedAt: Date?
        while t <= f.at(1500) {
            await rig.at(t)
            if endedAt == nil, rig.phase == .ended { endedAt = t }
            if let n = rig.session.current?.progress?.next { sawNext.insert(n.id) }
            t = t.addingTimeInterval(15)
            if t >= f.at(300), t < f.at(315) {
                // 18:03:57: the train has left West Ham (18:01:08) and is at Star Lane / Canning Town.
                let s = stops(rig)
                #expect(s.count == 8, "West Ham to Woolwich Arsenal: \(s.map(\.name))")
                #expect(s.first?.status == .passed && s.first?.isBoarding == true)
                let next = s.first { $0.status == .next }
                #expect(next != nil, "no next stop on board")
                #expect(next?.id != P4xFixture.westHam)
                #expect(next?.time?.basis == .live, "the next stop's time is the live one at that station")
                #expect(s.last?.name.hasPrefix("Woolwich Arsenal") == true)
                #expect(s.filter { $0.status == .upcoming }.allSatisfy { $0.time != nil }, "every stop to come has a time")
                // One departure: the live one (18:01:08 -> 18:01), on the vehicle and the boarding row alike.
                let dep = rig.session.current?.vehicle?.departs
                #expect(BoardFormat.clock(dep?.best ?? .distantPast) == "18:01", "departs \(String(describing: dep?.best))")
                #expect(dep?.basis == .live, "the departure is labelled \(String(describing: dep?.basis))")
                #expect(BoardFormat.clock(s.first?.time?.best ?? .distantPast) == "18:01")
                let screen = TripScreenModel.make(rig.session.current)
                #expect(screen.vehicle?.departsHonesty == nil, "departs says \(String(describing: screen.vehicle?.departsHonesty?.text()))")
                #expect(screen.footerLine(now: f.at(300))?.text() == "Live", "footer \(String(describing: screen.footerLine(now: f.at(300))?.text()))")
            }
        }
        // Followed stop by stop (the recorder's own run: Star Lane, Canning Town, ... King George V).
        #expect(sawNext.count >= 6, "next stops seen: \(sawNext.count)")
        let ended = try #require(endedAt, "the ride never ended")
        #expect(ended >= f.at(P4xFixture.arrived - 60), "ended at \(ended), before the train reached Woolwich Arsenal")
        #expect(ended <= f.at(P4xFixture.arrived + 240), "ended at \(ended), long after the train reached Woolwich Arsenal")
    }

    /// Offline for the whole ride: the stops still move on the estimate, every time says "Estimated", the footer says
    /// offline, and the ride still ends (on time alone, never early).
    @Test func offlineTheWholeWayStillShowsTheLineAndEnds() async throws {
        let f = try #require(P4xFixture.shared)
        let rig = rig(f, offline: { $0 > f.at(60) })
        rig.session.start(TripStartRequest(plan: legacyPlan(f), alreadyOnBoard: true))
        var t = f.at(40)
        var endedAt: Date?
        while t <= f.at(2400) {
            await rig.at(t)
            if endedAt == nil, rig.phase == .ended { endedAt = t }
            if t >= f.at(400), t < f.at(415) {
                let s = stops(rig)
                #expect(s.count == 8)
                #expect(s.filter { $0.status != .passed }.allSatisfy { $0.time?.basis == .estimated }, "an offline time is drawn as live")
                let m = try #require(rig.session.current)
                #expect([.offline, .offlineFromGPS].contains(m.freshness.kind), "\(m.freshness.kind)")
            }
            t = t.addingTimeInterval(15)
        }
        let ended = try #require(endedAt)
        #expect(ended > f.at(P4xFixture.arrived - 300), "ended on the estimate alone too early: \(ended)")
    }

    // MARK: Failure modes, on the tracker itself (a small line: H0 boarding .. H4 the end)

    static let line = LineSequence(lineId: "dlr", lineName: "DLR", direction: "", stations: (0..<5).map {
        LineStation(id: "H\($0)", name: "Halt \($0) DLR Station", lat: 51.5, lon: 0.01 * Double($0))
    }, stationIndex: 0)

    static func ctx(_ now: Date, sequence: LineSequence? = line, departure: Date = T.at(1), leftAt: Date? = nil) -> RunContext {
        let leg = TripPlanLeg(id: "h", mode: .dlr, line: LineRef(id: "dlr", name: "DLR"), board: StopRef(id: "H0", name: "Halt 0"),
                              alight: nil, towards: "Halt 4", plannedDeparture: departure, run: .held(boardingStopID: "H0"))
        return RunContext(now: now, leg: leg, run: leg.run, sequence: sequence, departure: departure, riding: true, leftAt: leftAt)
    }

    static func rows(_ times: [Date], destination: String = "Halt 4") -> [Departure] {
        times.map { T.row(line: "DLR", mode: .dlr, at: $0, destination: destination) }
    }

    static func fresh(_ byStation: [String: [Departure]], _ now: Date) -> RunEvidence {
        .arrivals(byStation.mapValues { .fresh($0, asOf: now) })
    }

    /// Duplicated rows (QAFault duplicate-dlr), another destination's train first, a row with an unreadable time: one
    /// train, ours, never two and never the wrong one.
    @Test func duplicatesOtherDestinationsAndBadTimesNeverMislead() {
        var t = HeldRunTracker()
        let now = T.at(1.5)
        let bad = Departure(line: "DLR", mode: "dlr", platform: "", direction: "", destination: "Halt 4", expectedAt: "not a time",
                            scheduledAt: "", secondsToArrive: 0, operatorName: nil, status: nil)
        let h1 = Self.rows([T.at(2.5)], destination: "Elsewhere") + Self.rows([T.at(3), T.at(3)]) + [bad]
        let r = t.read(Self.fresh(["H0": [], "H1": h1], now), Self.ctx(now, leftAt: T.at(1)))
        let next = r.stops.first { $0.status == .next }
        #expect(next?.id == "H1")
        #expect(next?.time?.expected == T.at(3) && next?.time?.basis == .live)
        #expect(r.stops.map(\.id) == ["H0", "H1", "H2", "H3", "H4"])
        #expect(r.liveMatch)
    }

    /// One answer without the row never moves the train on; two in a row (its time come) do.
    @Test func oneMissingAnswerIsNotPassing() {
        var t = HeldRunTracker()
        _ = t.read(Self.fresh(["H1": Self.rows([T.at(3)])], T.at(2)), Self.ctx(T.at(2), leftAt: T.at(1)))
        var r = t.read(Self.fresh(["H1": []], T.at(3)), Self.ctx(T.at(3), leftAt: T.at(1)))
        #expect(r.stops.first { $0.status == .next }?.id == "H1")
        _ = t.read(Self.fresh(["H1": Self.rows([T.at(3)])], T.at(3.2)), Self.ctx(T.at(3.2), leftAt: T.at(1)))
        r = t.read(Self.fresh(["H1": []], T.at(3.4)), Self.ctx(T.at(3.4), leftAt: T.at(1)))
        #expect(r.stops.first { $0.status == .next }?.id == "H1", "a row back in between restarts the count")
        r = t.read(Self.fresh(["H1": []], T.at(3.6)), Self.ctx(T.at(3.6), leftAt: T.at(1)))
        #expect(r.stops.first { $0.status == .next }?.id == "H2")
        #expect(r.stops[1].time?.expected == T.at(3) && r.stops[1].status == .passed)
    }

    /// A clock moved back never passes a station or ends the ride; no answers at all (refused, offline) and no
    /// sequence never trap: the stops move on the estimate only, and only well after it. A NaN departure draws nothing.
    @Test func clockBackNoAnswersNoSequence() {
        var t = HeldRunTracker()
        var r = t.read(.arrivals([:]), Self.ctx(T.at(-60), leftAt: T.at(1)))
        #expect(r.stops.first { $0.status == .next }?.id == "H1" && !r.endOfRun)
        r = t.read(.arrivals(["H1": .refused(Reason("x")), "H2": .offline(lastGood: nil, since: nil)]), Self.ctx(T.at(3), leftAt: T.at(1)))
        #expect(r.stops.first { $0.status == .next }?.id == "H1", "passed before its estimate + margin")
        #expect(r.stops.filter { $0.status != .passed }.allSatisfy { $0.time?.basis == .estimated })
        r = t.read(.arrivals([:]), Self.ctx(T.at(30), leftAt: T.at(1)))
        #expect(r.endOfRun, "on time alone, the end of the line long past")
        #expect(HeldRunTracker().watch(Self.ctx(T.at(5), sequence: nil)) == ["H0"])
        var u = HeldRunTracker()
        let bare = u.read(.none, Self.ctx(T.at(5), sequence: nil))
        #expect(bare.stops.count == 1 && !bare.endOfRun, "no line: no end of the line claimed")
        var w = HeldRunTracker()
        let nan = w.read(.none, Self.ctx(T.at(5), departure: Date(timeIntervalSinceReferenceDate: .nan)))
        #expect(nan.stops.isEmpty)
    }

    /// The end of the ride is never passed on time alone early: a station TfL never lists (a terminus) waits for its
    /// estimate plus `endByTime`.
    @Test func theEndIsNeverEarly() {
        var t = HeldRunTracker()
        let r = t.read(.arrivals([:]), Self.ctx(T.at(13.5), leftAt: T.at(1)))
        #expect(!r.endOfRun, "H4's estimate is +9 min; ended at +13.5")
        #expect(t.watch(Self.ctx(T.at(13.5), leftAt: T.at(1))).count <= HeldRunTracker.watched)
    }
}
