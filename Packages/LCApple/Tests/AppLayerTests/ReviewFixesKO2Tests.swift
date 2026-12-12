@testable import Domain
@testable import Application
@testable import Device
@testable import Presentation
@testable import LookFeature
@testable import Composition
@testable import TestSupport
import Foundation
import Testing

// KO2 / review of PR #411 (21 Oct): finding 1 (pinKey must not trap on a finite but out-of-range saved start, R16),
// finding 2 (an old saved pin decodes: the new field is optional, checked in the source), finding 3 (startFresh deletes
// only the QA trip file, whoever calls it).

@Suite("KO2 review: a corrupt saved pick start never traps the plan key")
struct PinKeyOutOfRangeReviewKO2Tests {
    let now = C237.london("08:00")

    private func route(startAt: Date?) -> CommuteSavedRoute {
        CommuteSavedRoute(legs: [.init(from: C237.home, to: C237.northGreenwich, mode: "bus", line: "486"),
                                 .init(from: C237.northGreenwich, to: C237.work, mode: "tube", line: "Jubilee")], startAt: startAt)
    }

    @Test func aFiniteButAbsurdStartKeepsAKeyAndPlansFromNow() async {
        for absurd in [1e300, -1e300, Double.greatestFiniteMagnitude, 1e19] {
            let r = route(startAt: Date(timeIntervalSince1970: absurd))
            #expect(r.pinKey.hasPrefix(r.key), "the key is built without a trap for \(absurd)")
            let p = CommuteFakeProvider(journey: { q in
                let at = now.addingTimeInterval(600)
                let ride = q.from == "CTN" ? C237.ride("486", "bus", C237.home, C237.northGreenwich, at: at, minutes: 12)
                                           : C237.ride("Jubilee", "tube", C237.northGreenwich, C237.work, at: at, minutes: 4)
                return .fresh([JourneyRoute(durationMinutes: 12, departureTime: C237.stamp(at), arrivalTime: C237.stamp(at.addingTimeInterval(720)),
                                            legs: [ride], transferNote: "")], asOf: now)
            }, arrivals: { _ in .refused(Reason("notFound")) })
            let request = CommuteScreen.PlanRequest(origin: C237.home, destination: C237.work, kind: .chosen(r), key: "k")
            _ = await CommutePlanner(provider: p).plan(request, departing: now)
            #expect(p.journeys.first?.time == "0800")
        }
    }

    @Test func nanAndInfinityAreStillTheBareKey() {
        for bad in [Double.nan, Double.infinity, -Double.infinity] {
            let r = route(startAt: Date(timeIntervalSince1970: bad))
            #expect(r.pinKey == r.key)
        }
    }
}

@Suite("KO2 review: startFresh only ever deletes the QA trip file")
struct StartFreshQAFileOnlyReviewKO2Tests {
    private func store(named name: String) -> FileTripSnapshotStore {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("ko2-\(UUID().uuidString)", isDirectory: true)
        let s = FileTripSnapshotStore(url: dir.appendingPathComponent("Trip/\(name)"))
        s.save(Data("trip".utf8))
        return s
    }

    @Test func theRidersTripFileSurvivesAQALaunchEvenIfAStoreForItIsHandedIn() {
        let rider = store(named: "trip-snapshot.json")
        rider.startFresh(for: DebugLaunch(arguments: ["app", "-qaTab", "board"]))
        #expect(rider.load() != nil)
    }

    @Test func theQAFileIsStillRemoved() {
        let qa = store(named: "trip-snapshot-qa.json")
        qa.startFresh(for: DebugLaunch(arguments: ["app", "-qaTab", "board"]))
        #expect(qa.load() == nil)
    }
}

@Suite("KO2 review: an old saved pin still decodes (source)")
struct OldPinDecodesReviewKO2Tests {
    @Test func pinnedJourneyStartAtIsOptionalWithADefault() throws {
        let s = try SourceTree.read("CommuteStore.swift")
        // Synthesized Codable decodes a missing optional key as nil, so a pin saved before this field existed still loads.
        #expect(s.contains("var startAt: Date? = nil"))
        #expect(!s.contains("var startAt: Date\n"))
    }
}
