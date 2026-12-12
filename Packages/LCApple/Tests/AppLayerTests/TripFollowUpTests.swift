@testable import Presentation
@testable import Application
@testable import Domain
@testable import Device
@testable import LookFeature
@testable import Composition
@testable import TestSupport
import Foundation
import Testing

// Change 127: follow-ups from the Change 125 final review and the wiring handoff, each with the test that failed first.

@Suite("Change 127: unreadable or impossible planned times never end or pin a leg")
@MainActor
struct TripFollowUpTests {
    typealias H = TripHeldRideTests

    /// A held leg with an alighting stop whose planned arrival is unreadable or impossible (a bad plan): the 30-min backstop
    /// never counts from it. Before the fix, -infinity ended the leg on the first answer ("now > -inf"), with the rider
    /// still on board; NaN and +infinity silently disabled the backstop. The leg runs on and still ends.
    @Test func aBadPlannedArrivalNeitherEndsNorPinsAHeldLeg() async {
        // Non-finite, then finite but wrong (epoch 0, the distant past, before the planned departure).
        let before = T.at(-30).timeIntervalSinceReferenceDate
        for bad in [Double.nan, .infinity, -.infinity, Date(timeIntervalSince1970: 0).timeIntervalSinceReferenceDate,
                    Date.distantPast.timeIntervalSinceReferenceDate, before] {
            let rig = Rig()
            let clock = rig.clock
            let line = H.line
            rig.provider.sequence = { _, _ in .fresh(line, asOf: clock.now) }
            rig.provider.arrivals = { _ in
                let soon = clock.now.addingTimeInterval(60)
                return .fresh([T.row(line: "DLR", mode: .dlr, at: soon, destination: "Halt 4")], asOf: clock.now)
            }
            var leg = TripPlanLeg(id: "h", mode: .dlr, line: LineRef(id: "dlr", name: "DLR"), board: StopRef(id: "H0", name: "Halt 0"),
                                  alight: StopRef(id: "H4", name: "Halt 4"), towards: "Halt 4", plannedDeparture: T.at(1),
                                  run: .held(boardingStopID: "H0"))
            // Set after init: the leg's own guard drops it (see below); the engine's check is the second guard.
            leg.plannedArrival = Date(timeIntervalSinceReferenceDate: bad)
            rig.session.start(TripStartRequest(plan: T.plan([leg]), alreadyOnBoard: true))
            var t = T.at(1)
            var finishedAt: Date?
            while t <= T.at(120), finishedAt == nil {
                await rig.at(t)
                if let p = rig.phase, p.isFinished { finishedAt = t }
                t = t.addingTimeInterval(15)
            }
            #expect(finishedAt.map { $0 > T.at(5) } ?? false,
                    "planned arrival \(bad): leg finished at \(String(describing: finishedAt)) (at once, or never)")
            if rig.phase == .arrived {
                #expect(rig.session.current?.legArrival?.basis != .live, "an arrival nobody saw is drawn as live")
            }
        }
    }

    /// The plan's own firewall: a leg built with an unreadable planned time has none (so no bound, connection check or
    /// "Leg N of M" time is drawn from it); finite times are kept as given.
    @Test func aLegDropsUnreadablePlannedTimes() {
        for bad in [Double.nan, .infinity, -.infinity] {
            let d = Date(timeIntervalSinceReferenceDate: bad)
            let leg = TripPlanLeg(id: "x", mode: .bus, line: nil, board: StopRef(id: "A", name: "A"), alight: nil,
                                  plannedDeparture: d, plannedArrival: d)
            #expect(leg.plannedDeparture == nil && leg.plannedArrival == nil, "\(bad) kept as a planned time")
            var set = leg
            set.plannedDeparture = d
            set.plannedArrival = d
            #expect(set.plannedDeparture == nil && set.plannedArrival == nil, "\(bad) kept when set after init")
        }
        let ok = TripPlanLeg(id: "x", mode: .bus, line: nil, board: StopRef(id: "A", name: "A"), alight: nil,
                             plannedDeparture: T.at(1), plannedArrival: T.at(9))
        #expect(ok.plannedDeparture == T.at(1) && ok.plannedArrival == T.at(9))
    }
}
