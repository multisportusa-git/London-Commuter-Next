@testable import Presentation
@testable import Application
@testable import Domain
@testable import Device
@testable import LookFeature
@testable import Composition
@testable import TestSupport
import Foundation
import Testing

// Ledger R49 (Change 125, seen on JB's phone 14 Oct 19:07-19:11): Jubilee train 336, a trip started on board from the
// legacy tracker (no alighting stop), was a short-working to West Ham (the line goes on to Stratford). It terminated
// at 19:07:30 and TfL dropped it; at 19:11 the trip screen still said "West Ham, next · 19:07" and "Stratford, to
// come" with the footer "Live · Updated 6 s", and the trip would have stayed on board for the 3-hour bound.
// Now: the run's own destination (the front display) is its terminus when the line's sequence has it, so the trip ends
// there (two fresh empty answers with that call due, R36); a run that vanished anywhere else is shown honestly ("Lost
// track of this train since 19:07", the stops marked not live) and the leg ends once its last call is long past.

/// The Mac recorder's P6x run (`.qa/tonight-2026-10-14/P6x-mac/journey.jsonl`), compacted: train 336's calls poll by
/// poll, the Jubilee line's stations. Times are seconds after `t0`.
struct P6xFixture: Decodable {
    struct Station: Decodable { let id: String; let name: String; let lat: Double; let lon: Double }
    struct Call: Decodable {
        let id: String, name: String, t: Double
        init(from decoder: Decoder) throws {
            var c = try decoder.unkeyedContainer()
            id = try c.decode(String.self)
            name = try c.decode(String.self)
            t = try c.decode(Double.self)
        }
    }
    struct Poll: Decodable { let t: Double; let calls: [Call] }
    let t0: String
    let train: String
    let destination: String
    let due: Double
    let arrivedWestHam: Double
    let stations: [Station]
    let polls: [Poll]

    static let shared: P6xFixture? = {
        let url = TestFixtures.core("jubilee-p6x-2026-10-14.json")
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(P6xFixture.self, from: data)
    }()

    var start: Date { DepartureFormatting.date(fromISO8601: t0) ?? .distantPast }
    func at(_ s: Double) -> Date { start.addingTimeInterval(s) }
    var sequence: LineSequence {
        LineSequence(lineId: "jubilee", lineName: "Jubilee", direction: "outbound",
                     stations: stations.map { LineStation(id: $0.id, name: $0.name, lat: $0.lat, lon: $0.lon) },
                     stationIndex: stations.firstIndex { $0.id == "940GZZLUNGW" } ?? 0)
    }
    /// The calls TfL gave at `t`: the last recorded poll; after the train reached West Ham (and the recording ended),
    /// none (TfL dropped it).
    func calls(at t: Date) -> [VehicleCall] {
        guard t < at(arrivedWestHam + 13) else { return [] }
        let poll = polls.last { at($0.t) <= t } ?? polls.first
        return (poll?.calls ?? []).map { VehicleCall(stopId: $0.id, stopName: $0.name, expectedAt: T.iso(at($0.t))) }
    }
}

@Suite("R49: a run that terminated short or vanished is honest and ends")
@MainActor
struct TripLostRunTests {
    // MARK: The phone case, replayed

    /// The legacy "I'm on this train" plan from the tracker's row (no alighting stop, the row's destination as
    /// `towards`, run key tube line + train number with no terminus), exactly as `TripBridge` builds it.
    func legacyPlan(_ f: P6xFixture) -> PlannedTrip {
        let station = Station(id: "940GZZLUNGW", name: "North Greenwich Underground Station")
        let row = T.row(line: "Jubilee", mode: .tube, at: f.at(f.due), platform: "3", direction: "Eastbound",
                        destination: f.destination, vehicle: f.train)
        return TripBridge.plan(station: station, departure: row, lineID: "jubilee", origin: .legacyImOnThis, now: f.at(72), id: "p6")
    }

    @Test func theShortWorkingToWestHamEndsThereNotAtStratfordOrAfterThreeHours() async throws {
        let f = try #require(P6xFixture.shared, "jubilee-p6x-2026-10-14.json missing")
        let seq = f.sequence
        let rig = Rig(now: f.at(72))
        let clock = rig.clock
        rig.provider.sequence = { _, _ in .fresh(seq, asOf: clock.now) }
        rig.provider.vehicle = { _, _ in .fresh(f.calls(at: clock.now), asOf: clock.now) }
        rig.session.start(TripStartRequest(plan: legacyPlan(f), alreadyOnBoard: true))
        let arrived = f.at(f.arrivedWestHam)
        var endedAt: Date?
        var t = f.at(72)
        while t <= f.at(f.arrivedWestHam + 300) {
            await rig.at(t)
            if endedAt == nil, rig.phase == .ended { endedAt = t }
            if t < arrived {
                #expect(rig.phase == .onBoard, "ended at \(t) before the train reached West Ham")
                // The line onward ends at the train's own destination: never "Stratford, to come".
                let names = rig.session.current?.progress?.stops.map(\.name) ?? []
                #expect(!names.contains { $0.hasPrefix("Stratford") }, "the short-working runs on to Stratford: \(names)")
            }
            t = t.addingTimeInterval(15)
        }
        let ended = try #require(endedAt, "still \(String(describing: rig.phase)) 5 min after the train terminated (the phone: on board at 19:11)")
        #expect(ended.timeIntervalSince(arrived) <= 90, "ended \(ended.timeIntervalSince(arrived)) s after the train terminated")
        #expect(rig.session.current?.instruction.text() == "Trip ended")
    }

    // MARK: Honest while it is lost

    func onBoardWithNoAlightingStop(_ r: BrokerRig) {
        r.session.start(TripStartRequest(plan: T.plan([T.busLeg(walk: nil, alight: false)]), alreadyOnBoard: true))
    }

    func screen(_ r: BrokerRig) -> TripScreenModel { TripScreenModel.make(r.now) }

    /// One fresh empty answer: the kept stops are not live and the footer says since when the run has been lost (it
    /// used to say "Live · Updated 6 s" because the empty answer itself was fresh).
    @Test func aVanishedRunIsNeverShownAsLive() async throws {
        let r = BrokerRig()
        try r.sequence("486", T.busSequence)
        try r.vehicle("YX61DPF", T.busCalls(from: 2, first: T.at(1)))
        onBoardWithNoAlightingStop(r)
        await r.at(T.t0)
        #expect(r.now?.freshness.kind == .live)
        #expect(screen(r).footerLine(now: T.t0)?.text() == "Live")
        try r.vehicle("YX61DPF", [])
        await r.at(T.at(0.5))
        let m = try #require(r.now)
        #expect(m.phase == .onBoard)
        #expect(m.freshness.kind != .live, "a run with no calls left is shown as live")
        #expect(m.freshness.asOf == T.t0, "lost since the last answer that had calls")
        let s = screen(r)
        #expect(s.footerLine(now: T.at(4))?.text() == "Lost track of this bus since 08:05")
        #expect(s.footerLine(now: T.at(4))?.text(.spoken).contains("last known") == true)
        #expect(s.updated(now: T.at(4)) == nil, "no \"Updated 6 s\" while the run is lost")
        let rows = s.progress.filter { $0.status != .passed }
        #expect(!rows.isEmpty && rows.allSatisfy { $0.honesty != nil }, "a kept stop's time is drawn as live")
    }

    /// Calls coming back: live again; offline while lost: still lost (offline is not an answer), with its age.
    @Test func lostThenFoundThenOffline() async throws {
        let r = BrokerRig()
        try r.sequence("486", T.busSequence)
        try r.vehicle("YX61DPF", T.busCalls(from: 2, first: T.at(1)))
        onBoardWithNoAlightingStop(r)
        await r.at(T.t0)
        try r.vehicle("YX61DPF", [])
        await r.at(T.at(0.5))
        #expect(r.now?.freshness.kind == .stale)
        try r.vehicle("YX61DPF", T.busCalls(from: 2, first: T.at(1.5)))
        await r.at(T.at(1))
        #expect(r.now?.freshness.kind == .live, "found again: live")
        #expect(screen(r).footerLine(now: T.at(1))?.text() == "Live")
        try r.vehicle("YX61DPF", [])
        await r.at(T.at(1.5))
        #expect(r.now?.freshness.asOf == T.at(1))
        r.faults.fault = .offline
        await r.at(T.at(2))
        let m = try #require(r.now)
        #expect(m.phase == .onBoard)
        #expect(m.freshness.kind != .live)
        #expect(m.progress?.stops.isEmpty == false, "offline dropped the kept stops")
        let line = screen(r).footerLine(now: T.at(2))?.text() ?? ""
        #expect(line.contains("08:06"), "offline while lost keeps the age: \(line)")
    }

    // MARK: Ends

    /// A run dropped mid-route (its last calls ended at S4, before the line's end) no longer stays on board for the
    /// 3-hour bound: once that last call is `lostRunEnd` past, with two fresh empty answers in a row, the leg ends
    /// ("Trip ended": no arrival is claimed).
    @Test func aRunThatVanishedMidRouteEndsOnceItsLastCallIsLongPast() async throws {
        let r = BrokerRig()
        try r.sequence("486", T.busSequence)
        try r.vehicle("YX61DPF", T.busCalls(from: 0, first: T.at(5), through: 4))
        onBoardWithNoAlightingStop(r)
        await r.at(T.t0)
        try r.vehicle("YX61DPF", [])
        // S4 was due at +13 min.
        for m in [0.5, 1, 10, 20, 22.5] { await r.at(T.at(m)) }
        #expect(r.now?.phase == .onBoard, "ended before the last call was long past")
        await r.at(T.at(23.5))
        #expect(r.now?.phase == .ended, "still on board 10 min after the run's last call (the phone: 3 h)")
        #expect(r.now?.instruction.text() == "Trip ended")
        #expect(r.now?.legArrival == nil, "no arrival is claimed")
    }

    /// One empty answer past the long-past point is not enough (R36: never one answer); an offline poll never counts.
    @Test func longPastStillNeedsTwoFreshEmptyAnswers() async throws {
        let r = BrokerRig()
        try r.sequence("486", T.busSequence)
        try r.vehicle("YX61DPF", T.busCalls(from: 0, first: T.at(5), through: 4))
        onBoardWithNoAlightingStop(r)
        await r.at(T.t0)
        r.faults.fault = .offline
        for m in [10, 20, 30] { await r.at(T.at(Double(m))) }
        #expect(r.now?.phase == .onBoard, "offline answers ended the leg")
        r.faults.fault = nil
        try r.vehicle("YX61DPF", [])
        await r.at(T.at(31))
        #expect(r.now?.phase == .onBoard, "one fresh empty answer ended the leg")
        await r.at(T.at(31.5))
        #expect(r.now?.phase == .ended)
    }

    /// The clock moving backwards (a manual change, a time-zone glitch) never ends a lost run early.
    @Test func aClockGoingBackwardsDoesNotEndIt() async throws {
        let r = BrokerRig()
        try r.sequence("486", T.busSequence)
        try r.vehicle("YX61DPF", T.busCalls(from: 0, first: T.at(5), through: 4))
        onBoardWithNoAlightingStop(r)
        await r.at(T.t0)
        try r.vehicle("YX61DPF", [])
        await r.at(T.at(1))
        await r.at(T.at(-30))
        await r.at(T.at(-29))
        #expect(r.now?.phase == .onBoard)
    }

    /// `towards` that names no station on the line (a bus's "Blackheath Village Or North Greenwich", a placeholder),
    /// or the boarding stop itself, is not a terminus: the line's end is.
    @Test func aTowardsThatIsNoStationIsNotATerminus() {
        let seq = T.busSequence
        var order: [String: Int] = [:]
        for (i, s) in seq.stations.enumerated() { order[s.id] = i }
        var leg = T.busLeg(alight: false)
        leg.towards = "Blackheath Village Or North Greenwich"
        #expect(VehicleRunTracker.towardsIndex(leg, sequence: seq, dir: 1) == nil)
        leg.towards = "Stop 1"
        #expect(VehicleRunTracker.towardsIndex(leg, sequence: seq, dir: 1) == nil, "the boarding stop is not the end")
        leg.towards = "Stop 0"
        #expect(VehicleRunTracker.towardsIndex(leg, sequence: seq, dir: 1) == nil, "behind the rider is not the end")
        leg.towards = "Stop 4"
        #expect(VehicleRunTracker.towardsIndex(leg, sequence: seq, dir: 1) == 4)
        leg.towards = ""
        #expect(VehicleRunTracker.towardsIndex(leg, sequence: seq, dir: 1) == nil)
        #expect(VehicleRunTracker.towardsIndex(leg, sequence: nil, dir: 1) == nil)
    }

    // MARK: R134 (Change 167): an on-time arrival at the run's last listed call is an arrival, never "lost track"

    /// The alighting stop (Stop 5) is the run's last listed call and the next stop; TfL drops it as the bus gets there.
    func lastCallRig(dueAt due: Double) -> Rig {
        let rig = Rig()
        let clock = rig.clock
        rig.provider.sequence = { _, _ in .fresh(T.busSequence, asOf: clock.now) }
        rig.provider.vehicle = { _, _ in
            let t = clock.now
            return .fresh(t < T.at(due + 0.1) ? [T.call("S5", "Stop 5", T.at(due))] : [], asOf: t)
        }
        rig.session.start(TripStartRequest(plan: T.plan([T.busLeg(walk: nil)]), alreadyOnBoard: true))
        return rig
    }

    @Test func anOnTimeArrivalAtTheLastListedCallEndsArrivedNotLostTrack() async throws {
        let rig = lastCallRig(dueAt: 0.3)
        await rig.at(T.t0)
        #expect(rig.phase == .approaching, "the alighting stop is next")
        // The first answer after TfL drops the stop: the bus is arriving, not lost.
        await rig.at(T.at(0.4))
        let mid = try #require(rig.session.current)
        #expect(mid.phase == .approaching)
        #expect(mid.freshness.reasonCode != TripFreshness.lostTrackReason, "the vehicle is arriving at the stop: \(mid.freshness)")
        // The second: arrived. The finished trip does not keep "Lost track of this bus since ...".
        await rig.at(T.at(0.5))
        let done = try #require(rig.session.current)
        #expect(done.phase == .arrived)
        #expect(done.freshness.reasonCode != TripFreshness.lostTrackReason, "freshness: \(done.freshness)")
        #expect(done.freshness.kind != .stale, "freshness: \(done.freshness)")
        #expect(done.legArrival?.expected != nil)
        #expect(TripScreenModel.make(done).footerLine(now: T.at(0.5))?.text().contains("Lost track") != true)
    }

    /// A non-terminus alight (replay g080, Circle 216 to St James's Park, 14 Oct 22:15): the line goes on beyond the alighting stop
    /// but the train's calls end at it; it stays listed a little past its time, then TfL drops it. Arrived, never "lost track".
    @Test func anArrivalAtAMidLineAlightingStopIsNotLostTrack() async throws {
        let rig = Rig()
        let clock = rig.clock
        rig.provider.sequence = { _, _ in .fresh(T.busSequence, asOf: clock.now) }
        rig.provider.vehicle = { _, _ in
            let t = clock.now
            if t < T.at(1.0) { return .fresh(T.busCalls(from: 1, first: T.at(0.5), through: 3), asOf: t) }
            if t < T.at(2.0) { return .fresh([T.call("S2", "Stop 2", T.at(1.5)), T.call("S3", "Stop 3", T.at(2.5))], asOf: t)  }
            if t < T.at(2.7) { return .fresh([T.call("S3", "Stop 3", T.at(2.5))], asOf: t) }
            return .fresh([], asOf: t)
        }
        let leg = TripPlanLeg(id: "tube", mode: .tube, line: LineRef(id: "circle", name: "Circle"),
                              board: StopRef(id: "S1", name: "Stop 1", point: "1", pointKind: .platform),
                              alight: StopRef(id: "S3", name: "Stop 3"), towards: "Stop 6", plannedDeparture: T.at(0.5),
                              run: .tube(line: "circle", train: "216"))
        rig.session.start(TripStartRequest(plan: T.plan([leg]), alreadyOnBoard: true))
        for m in [0.0, 0.5, 1.5, 2.4, 2.6] {
            await rig.at(T.at(m))
            #expect(rig.phase != .arrived, "arrived at \(m) before the train was due")
        }
        // TfL has dropped the stop the train was reaching: the first empty answer is the train arriving, not lost.
        await rig.at(T.at(2.8))
        let mid = try #require(rig.session.current)
        #expect(mid.freshness.reasonCode != TripFreshness.lostTrackReason, "freshness: \(mid.freshness)")
        await rig.at(T.at(3.0))
        let done = try #require(rig.session.current)
        #expect(done.phase == .arrived)
        #expect(done.freshness.reasonCode != TripFreshness.lostTrackReason, "freshness: \(done.freshness)")
        #expect(done.freshness.kind != .stale, "freshness: \(done.freshness)")
    }

    /// Control: the alighting stop is still ahead (not next) and the run vanishes mid-ride: lost track, as today.
    @Test func aRunThatVanishesWithTheAlightingStopStillAheadIsStillLost() async throws {
        let rig = Rig()
        let clock = rig.clock
        rig.provider.sequence = { _, _ in .fresh(T.busSequence, asOf: clock.now) }
        rig.provider.vehicle = { _, _ in
            let t = clock.now
            return .fresh(t < T.at(0.4) ? T.busCalls(from: 2, first: T.at(1), through: 5) : [], asOf: t)
        }
        rig.session.start(TripStartRequest(plan: T.plan([T.busLeg(walk: nil)]), alreadyOnBoard: true))
        await rig.at(T.t0)
        for m in [0.5, 0.6, 0.7] {
            await rig.at(T.at(m))
            let n = try #require(rig.session.current)
            #expect(n.phase == .onBoard, "arrived at \(m) with the stop still 6 minutes away")
            #expect(n.freshness.kind == .stale && n.freshness.reasonCode == TripFreshness.lostTrackReason, "freshness at \(m): \(n.freshness)")
        }
    }

    /// Control: the alighting stop is next but not due for minutes: one empty answer is still a lost run.
    @Test func aRunThatVanishesBeforeTheNextStopIsDueIsStillLost() async throws {
        let rig = lastCallRig(dueAt: 8)
        await rig.at(T.t0)
        // Re-script: TfL drops the bus well before it is due.
        let clock = rig.clock
        rig.provider.vehicle = { _, _ in .fresh([], asOf: clock.now) }
        await rig.at(T.at(0.5))
        let n = try #require(rig.session.current)
        #expect(n.freshness.kind == .stale && n.freshness.reasonCode == TripFreshness.lostTrackReason, "freshness: \(n.freshness)")
    }

    /// A known alighting stop: an empty answer mid-ride keeps the last good stops (it used to mark every stop passed).
    @Test func anEmptyAnswerWithAnAlightingStopKeepsTheStops() async throws {
        let r = BrokerRig()
        try r.sequence("486", T.busSequence)
        try r.vehicle("YX61DPF", T.busCalls(from: 2, first: T.at(1)))
        r.session.start(TripStartRequest(plan: T.plan([T.busLeg(walk: nil)]), alreadyOnBoard: true))
        await r.at(T.t0)
        let before = try #require(r.now?.progress?.stops)
        try r.vehicle("YX61DPF", [])
        await r.at(T.at(0.5))
        let after = try #require(r.now?.progress?.stops)
        #expect(after.map(\.status) == before.map(\.status), "\(after.map(\.status))")
        #expect(r.now?.phase == .onBoard)
        #expect(r.now?.freshness.kind != .live)
    }
}
