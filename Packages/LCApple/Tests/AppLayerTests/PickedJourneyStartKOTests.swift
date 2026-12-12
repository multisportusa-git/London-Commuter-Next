@testable import Domain
@testable import Application
@testable import Device
@testable import Presentation
@testable import LookFeature
@testable import Composition
@testable import TestSupport
import Foundation
import Testing

// KO / P1-B-2 (J6, 21 Oct 00:2x): Commute > Choose another journey > a 14-minute journey (00:43-00:57, 486 > N472) >
// "Use for this trip": the card then showed 28 min, departing 00:26, arriving 00:54. The pin kept only the legs, so the plan
// was rebuilt from "now" and the picked journey's times were lost. The pin now keeps the time the picked journey left, and
// the plan follows its legs from then while that is still ahead.

@Suite("KO P1-B-2: the picked journey's start is honoured")
struct PickedJourneyStartKOTests {
    let now = C237.london("08:00")

    private func route(startAt: Date?) -> CommuteSavedRoute {
        CommuteSavedRoute(legs: [.init(from: C237.home, to: C237.northGreenwich, mode: "bus", line: "486"),
                                 .init(from: C237.northGreenwich, to: C237.work, mode: "tube", line: "Jubilee")], startAt: startAt)
    }

    private func provider(_ now: Date) -> CommuteFakeProvider {
        CommuteFakeProvider(journey: { r in
            let at = now.addingTimeInterval(600)
            let ride = r.from == "CTN" ? C237.ride("486", "bus", C237.home, C237.northGreenwich, at: at, minutes: 12)
                                       : C237.ride("Jubilee", "tube", C237.northGreenwich, C237.work, at: at, minutes: 4)
            return .fresh([JourneyRoute(durationMinutes: 12, departureTime: C237.stamp(at), arrivalTime: C237.stamp(at.addingTimeInterval(720)),
                                        legs: [ride], transferNote: "")], asOf: now)
        }, arrivals: { _ in .refused(Reason("notFound")) })
    }

    private func firstLegTime(_ startAt: Date?) async -> String? {
        let p = provider(now)
        let request = CommuteScreen.PlanRequest(origin: C237.home, destination: C237.work, kind: .chosen(route(startAt: startAt)), key: "k")
        _ = await CommutePlanner(provider: p).plan(request, departing: now)
        return p.journeys.first?.time
    }

    @Test func aPickedStartStillAheadIsWhereTheFirstLegIsPlannedFrom() async {
        #expect(await firstLegTime(now.addingTimeInterval(17 * 60)) == "0817")
    }

    @Test func aPickedStartThatHasPassedFallsBackToNow() async {
        #expect(await firstLegTime(now.addingTimeInterval(-10 * 60)) == "0800")
    }

    @Test func noPickedStartIsNow() async {
        #expect(await firstLegTime(nil) == "0800")
    }

    @Test func aPickedStartAbsurdlyFarAheadIsNotTrusted() async {
        // A corrupted or hand-edited time (a day ahead) never plans a route for tomorrow.
        #expect(await firstLegTime(now.addingTimeInterval(26 * 3600)) == "0800")
    }

    @Test func theSameLegsPickedAtAnotherTimeAreAnotherPlan() {
        let a = route(startAt: now.addingTimeInterval(1020)), b = route(startAt: now.addingTimeInterval(1800))
        #expect(a.key == b.key, "the legs are the same")
        #expect(a.pinKey != b.pinKey)
        #expect(route(startAt: nil).pinKey == route(startAt: nil).key)
    }
}
