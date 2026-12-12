@testable import Presentation
@testable import Application
@testable import Domain
@testable import Device
@testable import LookFeature
@testable import Composition
@testable import TestSupport
import Foundation
import Testing

// Change 138 (ledger R61-R63; P13, JB's phone 14 Oct 23:30-23:51, build 30, `-labs newBoard,newTrip`): a DLR "held"
// ride West Ham to Woolwich Arsenal started from the legacy tracker ("I'm on this train"). The Mac recorder followed the
// same train: it left West Ham 23:34:04 and reached Woolwich Arsenal 23:44:24.
// - R61: after the train arrived, "Woolwich Arsenal, next" showed the clock (23:45 at 23:45 ... 23:50 at 23:50): the
//   terminus estimate was floored at `now`. It is now a fixed estimate (the last station's time plus a stretch).
// - R62: the trip header said "DLR" with no direction (TfL signs no DLR platform): the worked-out bound is shown.
// - R63: "West Ham, passed 23:32" though the train left 23:34: the row slipped later after its first time and was
//   dropped as "the next train", so the stale prediction was taken as the departure, as a live fact.

/// The Mac recorder's P13 run, compacted like `P4xFixture` (`dlr-p13-2026-10-14.json`; seconds after 23:30:00 London).
struct P13Fixture: Decodable {
    struct Station: Decodable { let id: String; let name: String; let lat: Double; let lon: Double }
    struct Poll: Decodable { let t: Double; let rows: [[Double]] }
    let t0: String
    let destination: String
    let stations: [Station]
    let polls: [Poll]

    static let shared: P13Fixture? = {
        let url = TestFixtures.core("dlr-p13-2026-10-14.json")
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(P13Fixture.self, from: data)
    }()

    static let westHam = "940GZZDLWHM"
    static let kingGeorgeV = "940GZZDLKGV"
    static let woolwich = "940GZZDLWLA"
    /// The recorder: left West Ham 23:34:04, reached Woolwich Arsenal 23:44:24.
    static let left: Double = 244
    static let arrived: Double = 864

    var start: Date { DepartureFormatting.date(fromISO8601: t0) ?? .distantPast }
    func at(_ s: Double) -> Date { start.addingTimeInterval(s) }
    var sequence: LineSequence {
        LineSequence(lineId: "dlr", lineName: "DLR", direction: "outbound",
                     stations: stations.map { LineStation(id: $0.id, name: $0.name, lat: $0.lat, lon: $0.lon) },
                     stationIndex: stations.firstIndex { $0.id == Self.westHam } ?? 0)
    }
    func arrivals(_ id: String, at t: Date) -> [Departure] {
        guard let i = stations.firstIndex(where: { $0.id == id }) else { return [] }
        let poll = polls.last { at($0.t) <= t } ?? polls.first
        return (poll?.rows ?? []).filter { $0.count == 2 && $0[0] == Double(i) }.map { row in
            T.row(line: "DLR", mode: .dlr, at: at(row[1]), platform: "3", destination: destination)
        }
    }
}

@Suite("Change 138: DLR held ride (R61 fixed terminus estimate, R62 worked-out direction, R63 observed departure)")
@MainActor
struct TripDLRHeldRideTests {
    /// The phone's plan: "I'm on this train" at 23:30:48 on the tracker's row due 23:32:25, as `TripBridge` builds it.
    func legacyPlan(_ f: P13Fixture) -> PlannedTrip {
        let station = Station(id: P13Fixture.westHam, name: "West Ham", lat: 51.527894, lon: 0.004482)
        let row = T.row(line: "DLR", mode: .dlr, at: f.at(145), platform: "3", destination: f.destination)
        return TripBridge.plan(station: station, departure: row, lineID: "dlr", origin: .legacyImOnThis, now: f.at(48), id: "p13")
    }

    func rig(_ f: P13Fixture) -> Rig {
        let rig = Rig(now: f.at(48))
        let clock = rig.clock
        let seq = f.sequence
        rig.provider.sequence = { _, _ in .fresh(seq, asOf: clock.now) }
        rig.provider.arrivals = { id in .fresh(f.arrivals(id, at: clock.now), asOf: clock.now) }
        return rig
    }

    /// The whole ride, replayed poll by poll from the recorder's answers.
    @Test func p13ReplayFixedTerminusObservedDepartureAndDirection() async throws {
        let f = try #require(P13Fixture.shared, "dlr-p13-2026-10-14.json missing")
        let rig = rig(f)
        rig.session.start(TripStartRequest(plan: legacyPlan(f), alreadyOnBoard: true))
        var t = f.at(48)
        var endedAt: Date?
        var terminusShown: [Date: Date] = [:]
        var sawDirection = false
        while t <= f.at(1500), endedAt == nil {
            await rig.at(t)
            if rig.phase == .ended { endedAt = t; break }
            let m = try #require(rig.session.current)
            // R62: DLR platforms are unsigned: the bound worked out from West Ham to Woolwich Arsenal, never a sign.
            if let d = m.vehicle?.direction, d.showsComputedHeading {
                sawDirection = true
                #expect(d.sign == nil, "a sign word was invented: \(String(describing: d.sign))")
                #expect(d.heading == .se, "West Ham to Woolwich Arsenal is south-east: \(String(describing: d.heading))")
                let screen = TripScreenModel.make(m)
                #expect(screen.header?.direction?.headingPoint == .se, "header direction \(String(describing: screen.header?.direction))")
                #expect(screen.header?.direction?.sign == nil)
            }
            let stops = m.progress?.stops ?? []
            // R63: once past West Ham, its time is the train's observed departure (23:34), live.
            if t >= f.at(P13Fixture.left + 60), let wh = stops.first, wh.status == .passed {
                #expect(BoardFormat.clock(wh.time?.best ?? .distantPast) == "23:34", "West Ham passed \(String(describing: wh.time?.best))")
                #expect(wh.time?.basis == .live)
            }
            // R61: with King George V passed, the terminus time is one fixed estimate however the clock moves.
            if let kgv = stops.first(where: { $0.id == P13Fixture.kingGeorgeV }), kgv.status == .passed,
               let wla = stops.first(where: { $0.id == P13Fixture.woolwich }), wla.status == .next, let e = wla.time?.expected {
                terminusShown[t] = e
                #expect(wla.time?.basis == .estimated, "the terminus time is drawn as \(String(describing: wla.time?.basis))")
            }
            t = t.addingTimeInterval(20)
        }
        #expect(sawDirection, "the DLR trip never showed a direction")
        #expect(terminusShown.count >= 5, "the terminus was next only \(terminusShown.count) polls")
        #expect(Set(terminusShown.values).count == 1, "the terminus time moved with the clock: \(Set(terminusShown.values).sorted())")
        // Not checked here: how near the estimate is to the real arrival. At Canning Town two Woolwich trains a minute
        // apart (the Stratford and Bank branches merge) let the tracker slip to the one behind in this replay, on the old
        // code as on the new (reported with Change 138; out of its scope).
        if let e = terminusShown.values.first {
            let ended = try #require(endedAt, "the ride never ended")
            // Change 125's end rule kept: the estimate plus `endByTime`.
            #expect(ended >= e.addingTimeInterval(HeldRunTracker.endByTime), "ended \(ended) before its estimate + 5 min")
            #expect(ended <= e.addingTimeInterval(HeldRunTracker.endByTime + 40), "ended \(ended) long after its estimate + 5 min")
        }
    }

    // MARK: On the tracker itself (the Halt line of `TripHeldRideTests`: H0 boarding .. H4 the end)

    typealias H = TripHeldRideTests

    /// R61: offline the whole way, the stops pass on their estimates; the next stop's time (the terminus's at the end)
    /// is that estimate, labelled as one, and never the clock.
    @Test func aClockPastAnEstimateNeverMovesIt() {
        var t = HeldRunTracker()
        var shown: [Date] = []
        for minute in [10.5, 11.5, 12.5, 13.5] {
            let r = t.read(.arrivals([:]), H.ctx(T.at(minute), leftAt: T.at(1)))
            let next = r.stops.first { $0.status == .next }
            #expect(next?.id == "H4", "at +\(minute): next \(String(describing: next?.id))")
            #expect(next?.time?.basis == .estimated)
            if let e = next?.time?.expected { shown.append(e) }
        }
        #expect(shown.count == 4 && Set(shown).count == 1, "the terminus time rolled with the clock: \(shown)")
        #expect(shown.first == T.at(9), "H3 passed on its estimate (+7) plus one stretch: \(String(describing: shown.first))")
        // Mid-ride too: H3's estimate (+7) is in the past at +8.5 and is still +7, never "now".
        var u = HeldRunTracker()
        let mid = u.read(.arrivals([:]), H.ctx(T.at(8.5), leftAt: T.at(1)))
        let next = mid.stops.first { $0.status == .next }
        #expect(next?.id == "H3" && next?.time?.expected == T.at(7), "mid-ride estimate \(String(describing: next?.time?.expected))")
        #expect(mid.stops.map { $0.time?.expected ?? .distantPast } == mid.stops.map { $0.time?.expected ?? .distantPast }.sorted(),
                "times out of order")
    }

    /// R63: the boarding row slipped a minute later after its first time, still listed and not yet due: it is the same
    /// train, and the departure is the time it was last listed before it went (observed), live.
    @Test func theBoardingStopPassesAtItsObservedDeparture() {
        var t = HeldRunTracker()
        let ctx = { (now: Date) in H.ctx(now) }
        _ = t.read(H.fresh(["H0": H.rows([T.at(1)]), "H1": H.rows([T.at(3)])], T.at(0.5)), ctx(T.at(0.5)))
        // Its time has come; TfL now says a minute later (the train behind is 8 min away).
        _ = t.read(H.fresh(["H0": H.rows([T.at(2), T.at(9)]), "H1": H.rows([T.at(4)])], T.at(1.2)), ctx(T.at(1.2)))
        var r = t.read(H.fresh(["H0": H.rows([T.at(2), T.at(9)]), "H1": H.rows([T.at(4)])], T.at(1.5)), ctx(T.at(1.5)))
        #expect(!r.leftBoarding, "passed while its row was still listed, not yet due")
        _ = t.read(H.fresh(["H0": H.rows([T.at(9)]), "H1": H.rows([T.at(4)])], T.at(2.3)), ctx(T.at(2.3)))
        r = t.read(H.fresh(["H0": H.rows([T.at(9)]), "H1": H.rows([T.at(4)])], T.at(2.6)), ctx(T.at(2.6)))
        #expect(r.leftBoarding)
        #expect(r.leftAt == T.at(2), "left at \(String(describing: r.leftAt)), not the slipped row's time")
        #expect(r.stops.first?.time?.expected == T.at(2) && r.stops.first?.time?.basis == .live)
    }

    /// R63: a station passed on time alone (no answer saw the train go) says so: an estimate, never a live fact, even
    /// when a live time was seen there earlier.
    @Test func passedOnTimeAloneIsAnEstimate() {
        var t = HeldRunTracker()
        _ = t.read(H.fresh(["H0": H.rows([T.at(1)]), "H1": H.rows([T.at(3)])], T.at(0.5)), H.ctx(T.at(0.5)))
        let off: RunEvidence = .arrivals(["H0": .offline(lastGood: nil, since: nil), "H1": .offline(lastGood: nil, since: nil)])
        let r = t.read(off, H.ctx(T.at(4.5)))
        #expect(r.leftBoarding)
        #expect(r.stops.first?.time?.expected == T.at(1))
        #expect(r.stops.first?.time?.basis == .estimated, "passed on time alone is drawn as \(String(describing: r.stops.first?.time?.basis))")
    }

    // MARK: Review (Change 138): the train behind moves between polls, and answers alternate between two TfL caches

    /// The train behind was listed at +4.5; it is now +3.95 (it moved 33 s). Nearer the train behind than ours (+3), the
    /// row is that train, never ours running late: H1 is passed, not held on +3.95 as live.
    @Test func aTrainBehindThatMovedIsNeverTakenForOursRunningLate() {
        var t = HeldRunTracker()
        _ = t.read(H.fresh(["H1": H.rows([T.at(3), T.at(4.5)])], T.at(2)), H.ctx(T.at(2), leftAt: T.at(1)))
        var r = t.read(H.fresh(["H1": H.rows([T.at(3.95)])], T.at(3.2)), H.ctx(T.at(3.2), leftAt: T.at(1)))
        #expect(r.stops[1].time?.expected != T.at(3.95), "the train behind was taken for ours: \(String(describing: r.stops[1].time?.expected))")
        r = t.read(H.fresh(["H1": H.rows([T.at(3.95)])], T.at(3.5)), H.ctx(T.at(3.5), leftAt: T.at(1)))
        #expect(r.stops.first { $0.status == .next }?.id == "H2", "H1 held on the train behind")
        #expect(r.stops[1].status == .passed && r.stops[1].time?.expected == T.at(3))
    }

    /// The last answer came from the other TfL cache, without the train behind; the one before listed it (+4.5). Both
    /// count: +4.4 is that train, never ours.
    @Test func theTrainBehindListedTwoAnswersAgoStillCounts() {
        var t = HeldRunTracker()
        _ = t.read(H.fresh(["H1": H.rows([T.at(3), T.at(4.5)])], T.at(2)), H.ctx(T.at(2), leftAt: T.at(1)))
        _ = t.read(H.fresh(["H1": H.rows([T.at(3)])], T.at(2.6)), H.ctx(T.at(2.6), leftAt: T.at(1)))
        _ = t.read(H.fresh(["H1": H.rows([T.at(4.4)])], T.at(3.2)), H.ctx(T.at(3.2), leftAt: T.at(1)))
        let r = t.read(H.fresh(["H1": H.rows([T.at(4.4)])], T.at(3.5)), H.ctx(T.at(3.5), leftAt: T.at(1)))
        #expect(r.stops.first { $0.status == .next }?.id == "H2", "H1 held on the train behind: \(String(describing: r.stops[1].time?.expected))")
        #expect(r.stops[1].time?.expected == T.at(3))
    }

    /// The header and the vehicle slot say the same: the boarding row's sign wins over a worked-out bound, in both (never
    /// the sign in one and the bound in the other).
    @Test func theRowsSignWinsInTheHeaderToo() async throws {
        let f = try #require(P13Fixture.shared)
        let rig = Rig(now: f.at(48))
        let clock = rig.clock
        let seq = f.sequence
        rig.provider.sequence = { _, _ in .fresh(seq, asOf: clock.now) }
        let signed = T.row(line: "DLR", mode: .dlr, at: f.at(145), platform: "3", direction: "Eastbound", destination: f.destination)
        rig.provider.arrivals = { id in .fresh(id == P13Fixture.westHam ? [signed] : [], asOf: clock.now) }
        let station = Station(id: P13Fixture.westHam, name: "West Ham", lat: 51.527894, lon: 0.004482)
        let unsigned = T.row(line: "DLR", mode: .dlr, at: f.at(145), platform: "3", destination: f.destination)
        let plan = TripBridge.plan(station: station, departure: unsigned, lineID: "dlr", origin: .legacyTrack, now: f.at(48), id: "sign")
        rig.session.start(TripStartRequest(plan: plan, alreadyOnBoard: false))
        await rig.at(f.at(48))
        await rig.at(f.at(68))
        let m = try #require(rig.session.current)
        #expect(m.vehicle?.direction?.sign == "Eastbound", "vehicle \(String(describing: m.vehicle?.direction))")
        let screen = TripScreenModel.make(m)
        #expect(screen.header?.direction?.sign != nil, "header \(String(describing: screen.header?.direction))")
        #expect(screen.header?.direction?.headingPoint == nil, "the header drew a worked-out bound beside the sign")
        #expect(screen.header?.direction == screen.vehicle?.direction)
    }
}
