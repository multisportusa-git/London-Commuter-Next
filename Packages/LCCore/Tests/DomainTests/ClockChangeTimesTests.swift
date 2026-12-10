import Foundation
import Testing
import SourceTreeSupport
@testable import Domain

// R209 / R251 (Change 208). On Sun 25 Oct 2026 the hour 01:00-01:59 happens twice. An offset-less London time in it
// is read as the instant nearest a reference (now), the same rule as the broker (internal/londontime), which now
// sends planner times as UTC ("...Z") and Darwin times with their offset.

nonisolated(unsafe) private let iso = ISO8601DateFormatter()
private func utc(_ s: String) -> Date { iso.date(from: s)! }

@Suite("Clock change: offset-less times nearest now (R209, R251)")
struct ClockChangeTimesTests {
    @Test func theRepeatedHourIsReadNearTheReference() {
        // M3-2: at 01:10 GMT a leg at 01:20 is ten minutes ahead, not fifty minutes ago.
        #expect(DepartureFormatting.date(fromISO8601: "2026-10-25T01:20:00", near: utc("2026-10-25T01:10:00Z"))
                == utc("2026-10-25T01:20:00Z"))
        // At 01:10 BST (00:10Z) it is the BST one.
        #expect(DepartureFormatting.date(fromISO8601: "2026-10-25T01:20:00", near: utc("2026-10-25T00:10:00Z"))
                == utc("2026-10-25T00:20:00Z"))
        // Outside the repeated hour the reference changes nothing.
        #expect(DepartureFormatting.date(fromISO8601: "2026-10-25T02:20:00", near: utc("2026-10-25T00:10:00Z"))
                == utc("2026-10-25T02:20:00Z"))
        #expect(DepartureFormatting.date(fromISO8601: "2026-10-14T08:13:00", near: utc("2030-01-01T00:00:00Z"))
                == utc("2026-10-14T07:13:00Z"))
        // A time with an offset is exact whatever the reference.
        #expect(DepartureFormatting.date(fromISO8601: "2026-10-25T01:20:00+01:00", near: utc("2026-10-25T01:10:00Z"))
                == utc("2026-10-25T00:20:00Z"))
    }

    @Test func theSkippedHourStillParses() throws {
        // 28 Mar 2027: 01:30 never happens; it still parses, within the hour, and never crashes or drops a row.
        let skipped = try #require(DepartureFormatting.date(fromISO8601: "2027-03-28T01:30:00", near: utc("2027-03-28T01:00:00Z")))
        #expect(abs(skipped.timeIntervalSince(utc("2027-03-28T01:30:00Z"))) <= 3600)
    }

    /// The repo root, from this file (Tests/CommuterCoreTests/…).
    private func repoFile(_ path: String) throws -> String {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        return try String(contentsOf: root.appendingPathComponent(path), encoding: .utf8)
    }

    @Test func thePlannerClientAsksForUTCTimes() throws {
        // Review 1, finding 1: the app's planner client (legacy BrokerClient, no contract 2) must opt in to UTC
        // planner times with X-Client-Times: utc, the same header the broker reads (internal/contract).
        // R-INT (10 Dec): app files found by name in LC Next (v4 read them by repo path).
        let client = try SourceTree.read("BrokerClient.swift")
        let start = try #require(client.range(of: "func fetchJourneyRoutes("))
        let body = client[start.upperBound...].prefix(4000)
        #expect(body.contains("forHTTPHeaderField: BrokerContract.clientTimesHeader"))
        let contract = try SourceTree.read("BrokerContract.swift")
        #expect(contract.contains(#"clientTimesHeader = "X-Client-Times""#) && contract.contains(#"clientTimesUTC = "utc""#))
    }

    /// v4's monorepo held the broker; LC Next does not (the broker gets its own repo, J14), so its half of the check waits there.
    @Test(.disabled("J14: the broker's own repo holds internal/contract/contract.go; not in the LC Next tree"))
    func theBrokerReadsTheSameHeader() throws {
        let broker = try repoFile("internal/contract/contract.go")
        #expect(broker.contains(#"TimesHeader = "X-Client-Times""#) && broker.contains(#""utc")"#))
    }

    /// A night bus planned by the broker after R251 (`X-Client-Times: utc`): its times are UTC. The two tests below
    /// pin that wire's use (they would pass before the fix too, as ISO-8601 always parsed); the failing-first tests
    /// are the broker's (internal/planner/r251_test.go) and the opt-in above.
    private func nightBus(at departure: String, arriving arrival: String) -> TripPlan {
        TripPlan(routes: [JourneyRoute(durationMinutes: 25, departureTime: departure, arrivalTime: arrival, legs: [
            JourneyLeg(label: "N1", color: "#DC241F", mode: "bus", from: "Nadine Street", to: "Charlton",
                       departureTime: departure, arrivalTime: arrival, lineName: "N1", directions: ["Thamesmead"],
                       fromId: "490010146L"),
        ], transferNote: "no changes", fare: nil)])
    }

    @Test func thePlannedFallbackInTheSecondPass() {
        // M3-2's failing-first case: now 01:10Z, the N1 at 01:20 GMT. Leave-by says "next on your plan: 01:20".
        let plan = nightBus(at: "2026-10-25T01:20:00Z", arriving: "2026-10-25T01:45:00Z")
        #expect(plan.routes[0].plannedBoarding == utc("2026-10-25T01:20:00Z"))
        guard case .planned(let line, let when) = LeaveBy.fallback(rows: [], plan: plan, hasDestination: true,
                                                                   now: utc("2026-10-25T01:10:00Z")) else {
            Issue.record("the hero should say NEXT ON YOUR PLAN with a time")
            return
        }
        #expect(line == "N1" && when == utc("2026-10-25T01:20:00Z"))
    }

    @Test func aRideAcrossTheChangeIsTwentyFiveMinutes() throws {
        // 01:50 BST to 01:15 GMT, as the broker now sends it.
        let route = nightBus(at: "2026-10-25T00:50:00Z", arriving: "2026-10-25T01:15:00Z").routes[0]
        let start = try #require(route.legs[0].departureTime.flatMap(DepartureFormatting.date(fromISO8601:)))
        let end = try #require(route.legs[0].arrivalTime.flatMap(DepartureFormatting.date(fromISO8601:)))
        #expect(end.timeIntervalSince(start) == 25 * 60)
    }
}
