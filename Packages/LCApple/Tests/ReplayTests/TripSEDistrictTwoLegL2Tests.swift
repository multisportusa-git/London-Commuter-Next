@testable import Domain
@testable import Application
@testable import Device
@testable import Presentation
@testable import LookFeature
@testable import Composition
@testable import TestSupport
import Foundation
import Testing

// L2 replay check (2026-10-27): Southeastern Charlton → London Bridge + District Monument → Whitechapel.
// Two-leg scripted trip: rail leg (RailRunTracker, Darwin RID 202610168087720) hands over to tube leg
// (VehicleRunTracker, District train 123). Walk LBG → Monument 360 s.
// Built from recording .qa/nr-live-2026-10-16/se-wwa-lbg-0713 and g092 District fixture stops (reversed).
// No saved two-leg ride exists; this is the scripted case JB hit on 2026-10-27.

@Suite("L2R: SE Charlton→LBG + District Monument→Whitechapel two-leg replay")
@MainActor
struct TripSEDistrictTwoLegL2Tests {
    private static let rid = "202610168087720"
    private static let distTrain = "123"

    // SE calling points: scheduled at T+3..T+18.25; actual times appear as the clock passes each stop.
    nonisolated static func seCalls(now: Date) -> [RailCall] {
        func act(_ base: Date) -> String? { now >= base ? T.iso(base) : nil }
        return [
            RailCall(name: "Charlton",       crs: "CTN",
                     scheduledDeparture: T.iso(T.at(3)),  expectedDeparture: T.iso(T.at(3)),
                     actualDeparture: act(T.at(3))),
            RailCall(name: "Westcombe Park", crs: "WCB",
                     scheduledDeparture: T.iso(T.at(5)),  expectedDeparture: T.iso(T.at(5)),
                     actualDeparture: act(T.at(5))),
            RailCall(name: "Maze Hill",      crs: "MZH",
                     scheduledDeparture: T.iso(T.at(7)),  expectedDeparture: T.iso(T.at(7)),
                     actualDeparture: act(T.at(7))),
            RailCall(name: "Greenwich",      crs: "GNW",
                     scheduledDeparture: T.iso(T.at(9)),  expectedDeparture: T.iso(T.at(9)),
                     actualDeparture: act(T.at(9))),
            RailCall(name: "Deptford",       crs: "DEP",
                     scheduledDeparture: T.iso(T.at(12)), expectedDeparture: T.iso(T.at(12)),
                     actualDeparture: act(T.at(12))),
            RailCall(name: "London Bridge",  crs: "LBG",
                     scheduledArrival: T.iso(T.at(18)), expectedArrival: T.iso(T.at(18)),
                     actualArrival: act(T.at(18.25))),
        ]
    }

    // District vehicle calls: each stop drops 30 s after its scheduled departure (passed).
    nonisolated static func distCalls(now: Date) -> [VehicleCall] {
        let stops: [(String, String, Double)] = [
            ("940GZZLUMMT", "Monument Underground Station",     25),
            ("940GZZLUTWH", "Tower Hill Underground Station",   27),
            ("940GZZLUADE", "Aldgate East Underground Station", 29),
            ("940GZZLUWPL", "Whitechapel Underground Station",  31),
        ]
        return stops.compactMap { id, name, min in
            now < T.at(min + 0.5) ? T.call(id, name, T.at(min)) : nil
        }
    }

    nonisolated static let distSeq = LineSequence(
        lineId: "district", lineName: "District", direction: "Whitechapel",
        stations: [
            LineStation(id: "940GZZLUMMT", name: "Monument Underground Station",     lat: 51.5107, lon: -0.0870),
            LineStation(id: "940GZZLUTWH", name: "Tower Hill Underground Station",   lat: 51.5099, lon: -0.0765),
            LineStation(id: "940GZZLUADE", name: "Aldgate East Underground Station", lat: 51.5149, lon: -0.0726),
            LineStation(id: "940GZZLUWPL", name: "Whitechapel Underground Station",  lat: 51.5194, lon: -0.0592),
        ],
        stationIndex: 0
    )

    @Test func seCharltonToLbgThenDistrictMonumentToWhitechapel() async {
        let location = FakeLocation(status: .authorized)
        let rig = Rig(now: T.t0, location: location)
        let clock = rig.clock

        let seLeg = TripPlanLeg(
            id: "se-ctn-lbg", mode: .nationalRail,
            line: LineRef(id: "southeastern", name: "Southeastern"),
            board: StopRef(id: "CTN", name: "Charlton", point: "2", pointKind: .platform,
                          latitude: 51.4876, longitude: 0.0232),
            alight: StopRef(id: "LBG", name: "London Bridge", point: "3", pointKind: .platform),
            towards: "London Cannon Street",
            plannedDeparture: T.at(3), plannedArrival: T.at(18.25),
            walkSeconds: 0, run: .rail(rid: Self.rid)
        )
        let distLeg = TripPlanLeg(
            id: "dist-mmt-wpl", mode: .tube,
            line: LineRef(id: "district", name: "District"),
            board: StopRef(id: "940GZZLUMMT", name: "Monument Underground Station",
                           latitude: 51.5107, longitude: -0.0870),
            alight: StopRef(id: "940GZZLUWPL", name: "Whitechapel Underground Station",
                            latitude: 51.5194, longitude: -0.0592),
            towards: "Whitechapel",
            plannedDeparture: T.at(25), plannedArrival: T.at(33),
            walkSeconds: 360, run: .tube(line: "district", train: Self.distTrain)
        )

        let expectedRid = Self.rid
        let expectedDistTrain = Self.distTrain
        rig.provider.rail = { rid in
            guard rid == expectedRid else { return .refused(Reason("wrong rid")) }
            return .fresh(Self.seCalls(now: clock.now), asOf: clock.now)
        }
        rig.provider.vehicle = { vid, _ in
            guard vid == expectedDistTrain else { return .refused(Reason("wrong vehicle")) }
            return .fresh(Self.distCalls(now: clock.now), asOf: clock.now)
        }
        rig.provider.sequence = { line, _ in
            guard line == "district" else { return .refused(Reason("no seq for \(line)")) }
            return .fresh(Self.distSeq, asOf: clock.now)
        }
        rig.provider.arrivals = { id in
            let now = clock.now
            switch id {
            case "CTN":
                return .fresh([T.row(line: "Southeastern", mode: .nationalRail, at: T.at(3),
                                     destination: "London Cannon Street", service: expectedRid)], asOf: now)
            case "940GZZLUMMT":
                return .fresh([T.row(line: "District", mode: .tube, at: T.at(25),
                                     destination: "Whitechapel", vehicle: expectedDistTrain)], asOf: now)
            default:
                return .fresh([], asOf: now)
            }
        }

        rig.session.start(TripStartRequest(plan: PlannedTrip(
            id: "se-dist-l2", legs: [seLeg, distLeg], origin: .planner, createdAt: T.t0
        )))

        var phases: [LegPhase] = []
        var t = T.t0
        let end = T.at(36)
        while t <= end {
            // Place the rider at the current leg's boarding stop while pre-boarding so the engine
            // auto-boards when the run leaves (nearStopAt / distance check in runLeft).
            if let eng = rig.session.engine, eng.phase.isPreBoard {
                let (lat, lon) = eng.legIndex == 0 ? (51.4876, 0.0232) : (51.5107, -0.0870)
                location.put(lat, lon, at: t)
            }
            await rig.at(t)
            if let p = rig.phase, phases.last != p { phases.append(p) }
            t = t.addingTimeInterval(20)
        }

        let arrivedAt = rig.store.snapshot?.arrivedAt ?? rig.session.engine?.arrivedAt
        #expect(phases.contains(.onBoard),     "SE leg never reached onBoard: \(phases)")
        #expect(phases.contains(.interchange), "no interchange after SE leg arrived: \(phases)")
        #expect(phases.last == .arrived,       "did not arrive at Whitechapel: \(phases)")
        if let arrived = arrivedAt {
            // Whitechapel is the last District stop at T+31; planned arrival T+33 adds 2 min buffer.
            // The tracker reports arrival at T+31 (last predicted time), so assert against T+31.
            #expect(abs(arrived.timeIntervalSince(T.at(31))) < 120,
                    "arrived Δ=\(Int(arrived.timeIntervalSince(T.at(31))))s vs expected T+31")
        } else {
            Issue.record("no arrivedAt recorded; phases: \(phases)")
        }
        let interIdx = phases.firstIndex(of: .interchange) ?? Int.max
        let arrIdx   = phases.lastIndex(of: .arrived)     ?? -1
        #expect(interIdx < arrIdx, "interchange must precede final arrived: \(phases)")
    }
}
