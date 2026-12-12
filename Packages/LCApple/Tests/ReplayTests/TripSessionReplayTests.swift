@testable import Domain
@testable import Application
@testable import Device
@testable import Presentation
@testable import LookFeature
@testable import Composition
@testable import TestSupport
import Foundation
import Testing

// PR-A3 acceptance: JB's 14 Oct trip legs, recorded by the live-journey harness (Change 101,
// `CommuterCoreTests/Fixtures/live-journey-2026-10-14.json`), played through TripSession poll by poll. Each leg must
// walk the phases in order and arrive when TfL said; the tracker's evidence must be exactly what the harness's
// pipeline gives (PredictionSmoother(.motion) → lastPredicted → RouteTrack), so TripSession adds no regression to the
// harness's known-issue list (that list is untouched: the DLR's arrival stays cycle 2, D5).

@Suite("TripSession: 14 Oct harness legs replayed")
@MainActor
struct TripSessionReplayTests {
    /// Plays one leg; returns the distinct phases in order, the arrival time and the evidence mismatches.
    func play(_ leg: HarnessFixture.Leg, run: RunKey, lineName: String, towards: String, extra: TimeInterval = 120,
              walk: Double? = nil, atStopFrom: Date? = nil,
              boardRow: @escaping @Sendable (Date) -> Departure?) async -> (phases: [LegPhase], arrived: Date?, mismatches: Int, compared: Int, firstMismatch: String?) {
        let seq = leg.sequence
        let mode = WireMode(wire: leg.mode)
        let plan = TripPlanLeg(id: "leg-\(leg.name)", mode: mode, line: LineRef(id: leg.lineId, name: lineName),
                               board: leg.stop(leg.board), alight: leg.stop(leg.alight), towards: towards,
                               plannedDeparture: HarnessFixture.date(leg.due), plannedArrival: leg.arrived.map(HarnessFixture.date),
                               walkSeconds: walk, run: run)
        let first = HarnessFixture.date(leg.polls[0].t)
        // The rider stands at the boarding stop (a still phone: a fresh fix there on every poll) from `atStopFrom`.
        let location = FakeLocation(status: .authorized)
        let standFrom = atStopFrom ?? first
        let rig = Rig(now: first, location: location)
        let clock = rig.clock
        rig.provider.sequence = { _, _ in .fresh(seq, asOf: clock.now) }
        rig.provider.vehicle = { _, _ in .fresh(leg.calls(at: clock.now), asOf: clock.now) }
        rig.provider.arrivals = { id in
            let now = clock.now
            if id == leg.board { return .fresh(boardRow(now).map { [$0] } ?? [], asOf: now) }
            // The next station's board (held DLR): the train's call there, if listed.
            let rows = leg.calls(at: now).filter { $0.stopId == id }.map { c in
                T.row(line: lineName, mode: mode, at: HarnessFixture.date(c.expectedAt), destination: towards)
            }
            return .fresh(rows, asOf: now)
        }
        rig.session.start(TripStartRequest(plan: PlannedTrip(id: "replay-\(leg.name)", legs: [plan], origin: .planner, createdAt: first)))

        var smoother = PredictionSmoother(mode: leg.mode, policy: .motion)
        var last: [String: Date] = [:]
        var phases: [LegPhase] = []
        var mismatches = 0, compared = 0
        var firstMismatch: String?
        let times = leg.polls.map { HarnessFixture.date($0.t) }
        let end = (times.last ?? first).addingTimeInterval(extra)
        var ticks = times
        var t = (times.last ?? first)
        while t < end { t = t.addingTimeInterval(20); ticks.append(t) }
        for t in ticks {
            let fetchedCalls = rig.session.engine.map { !$0.needs(now: t).filter { if case .vehicleCalls = $0 { true } else { false } }.isEmpty } ?? false
            if t >= standFrom, rig.session.engine?.phase.isPreBoard ?? true, let lat = plan.board.latitude, let lon = plan.board.longitude {
                location.put(lat, lon, at: t)
            } else if t < standFrom {
                location.latest = nil
            }
            await rig.at(t)
            if let p = rig.phase, phases.last != p { phases.append(p) }
            // The harness's evidence pipeline over the same polls.
            if fetchedCalls {
                let smoothed = smoother.ingest(leg.calls(at: t))
                for c in smoothed { if let d = DepartureFormatting.date(fromISO8601: c.expectedAt) { last[c.stopId] = d } }
                guard let engine = rig.session.engine, !engine.isFinished, let mine = engine.live.reading?.evidence else { continue }
                let dep = Departure(line: leg.lineId, mode: leg.mode, platform: "", direction: "", destination: towards,
                                    expectedAt: (engine.memory.departure ?? plan.plannedDeparture).map(T.iso) ?? "", scheduledAt: "",
                                    secondsToArrive: 0, operatorName: nil, status: nil)
                let theirs = RouteTrack(sequence: seq, calls: smoothed, lastPredicted: last, departure: dep, monitoredId: leg.board,
                                        monitoredName: plan.board.name, isBus: mode == .bus, now: t).target
                compared += 1
                if let why = evidenceDifference(theirs, mine) {
                    mismatches += 1
                    if firstMismatch == nil { firstMismatch = "poll \(t): harness vs session \(why)" }
                }
            }
        }
        let arrivedAt = rig.store.snapshot?.arrivedAt ?? rig.session.engine?.arrivedAt
        return (phases, arrivedAt, mismatches, compared, firstMismatch)
    }

    func leg(_ name: String) throws -> HarnessFixture.Leg {
        let f = try #require(HarnessFixture.shared, "live-journey-2026-10-14.json missing")
        return try #require(f.legs.first { $0.name == name })
    }

    @Test func the486WalksEveryPhaseAndArrivesWhenTfLSaid() async throws {
        let leg = try leg("486")
        let r = await play(leg, run: .bus(line: "486", registration: "YX61DPF", direction: nil, terminus: leg.alight),
                           lineName: "486", towards: "North Greenwich") { now in
            leg.calls(at: now).first { $0.stopId == leg.board }.map {
                T.row(line: "486", mode: .bus, at: HarnessFixture.date($0.expectedAt), platform: "M", vehicle: "YX61DPF")
            }
        }
        #expect(r.phases == [.atStop, .boarding, .onBoard, .approaching, .arrived], "\(r.phases)")
        let arrived = try #require(r.arrived)
        #expect(abs(arrived.timeIntervalSince(HarnessFixture.date(leg.arrived ?? ""))) < 120, "arrived \(arrived)")
        #expect(r.compared > 20 && r.mismatches == 0, "evidence differs from the harness on \(r.mismatches) of \(r.compared) polls; first: \(r.firstMismatch ?? "-")")
    }

    /// Started from the plan, before leaving: leave by, walk, at the stop (a fix there), then the ride.
    @Test func the486FromBeforeLeavingHome() async throws {
        let leg = try leg("486")
        let r = await play(leg, run: .bus(line: "486", registration: "YX61DPF", direction: nil, terminus: leg.alight),
                           lineName: "486", towards: "North Greenwich", walk: 240,
                           atStopFrom: HarnessFixture.date("2026-10-14T07:11:00Z")) { now in
            leg.calls(at: now).first { $0.stopId == leg.board }.map {
                T.row(line: "486", mode: .bus, at: HarnessFixture.date($0.expectedAt), platform: "M", vehicle: "YX61DPF")
            }
        }
        #expect(r.phases == [.planned, .walking, .atStop, .boarding, .onBoard, .approaching, .arrived], "\(r.phases)")
    }

    @Test func theJubileeWalksEveryPhaseAndArrivesWhenTfLSaid() async throws {
        let leg = try leg("jubilee")
        let r = await play(leg, run: .tube(line: "jubilee", train: "361"), lineName: "Jubilee", towards: "Stratford") { now in
            leg.calls(at: now).first { $0.stopId == leg.board }.map {
                T.row(line: "Jubilee", mode: .tube, at: HarnessFixture.date($0.expectedAt), platform: "3", direction: "Eastbound",
                      destination: "Stratford", vehicle: "361")
            }
        }
        #expect(r.phases == [.atStop, .boarding, .onBoard, .approaching, .arrived], "\(r.phases)")
        let arrived = try #require(r.arrived)
        #expect(abs(arrived.timeIntervalSince(HarnessFixture.date(leg.arrived ?? ""))) < 120, "arrived \(arrived)")
        #expect(r.compared > 10 && r.mismatches == 0, "evidence differs from the harness on \(r.mismatches) of \(r.compared) polls; first: \(r.firstMismatch ?? "-")")
    }

    /// The DLR has no vehicle id: held on the planned train at West Ham until its prediction is gone (two polls; a
    /// row listed minutes past its own time is TfL lagging) and it has been seen at Star Lane; then an honest
    /// estimate to Woolwich Arsenal.
    @Test func theDLRIsHeldThenReleasedAndArrivesOnAnEstimate() async throws {
        let leg = try leg("dlr")
        let r = await play(leg, run: .held(boardingStopID: leg.board), lineName: "DLR", towards: "Woolwich Arsenal", extra: 600) { now in
            leg.calls(at: now).first { $0.stopId == leg.board }.map {
                T.row(line: "DLR", mode: .dlr, at: HarnessFixture.date($0.expectedAt), platform: "3", destination: "Woolwich Arsenal")
            }
        }
        #expect(r.phases == [.atStop, .boarding, .onBoard, .approaching, .arrived], "\(r.phases)")
        #expect(r.compared == 0, "a held run has no vehicle calls")
    }

    @Test func theDLRArrivalIsLabelledAnEstimate() async throws {
        let leg = try leg("dlr")
        let seq = leg.sequence
        let rig = Rig(now: HarnessFixture.date("2026-10-14T07:55:00Z"))
        rig.provider.sequence = { _, _ in .fresh(seq, asOf: T.t0) }
        let plan = TripPlanLeg(id: "dlr", mode: .dlr, line: LineRef(id: "dlr", name: "DLR"), board: leg.stop(leg.board), alight: leg.stop(leg.alight),
                               towards: "Woolwich Arsenal", plannedDeparture: HarnessFixture.date("2026-10-14T07:50:40Z"),
                               run: .held(boardingStopID: leg.board))
        rig.session.start(TripStartRequest(plan: T.plan([plan]), alreadyOnBoard: true))
        await rig.at(HarnessFixture.date("2026-10-14T07:56:00Z"))
        let m = try #require(rig.session.current)
        #expect(m.phase == .onBoard)
        #expect(m.legArrival?.basis == .estimated, "a held DLR's arrival is an estimate, never shown as live")
        #expect(m.progress?.stops.first?.isBoarding == true && m.progress?.stops.last?.isAlighting == true)
        #expect(m.instruction.text().hasPrefix("Ride to Woolwich Arsenal"))
    }
}
