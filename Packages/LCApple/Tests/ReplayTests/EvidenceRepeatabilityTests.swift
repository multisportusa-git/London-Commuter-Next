@testable import Domain
import CoreLocation
@testable import TestSupport
import Foundation
import Testing

// Change 260 (lane R2): `the486WalksEveryPhaseAndArrivesWhenTfLSaid` failed once in the K19 gate (953e9068) with "evidence
// differs from the harness on 1 of 87 polls" while snapshot suites ran in parallel. Both sides call `RouteTrack` with the
// same sequence, calls and clock; the clock is injected, so the only thing left that depends on load is
// `CLLocation.distance`, which is not repeatable while other threads call it (K14, ab30b04b: up to 1 mm). It feeds the path's
// cumulative metres and the 0.5 m `dedupe`, so a pair of points at the edge keeps or loses a vertex and the geometry (and
// every chainage on it) differs between two builds of the same route. The same inputs must give the same evidence.

@Suite("Replay harness: the same inputs give the same evidence while other threads measure distances")
struct EvidenceRepeatabilityTests {
    private final class Stop: @unchecked Sendable {
        private let lock = NSLock()
        private var value = false
        var isSet: Bool { lock.withLock { value } }
        func set() { lock.withLock { value = true } }
    }

    /// Four threads call `CLLocation.distance` flat out (as the full suite does), until the returned flag is set.
    private func busyThreads() -> Stop {
        let stop = Stop()
        for _ in 0..<4 {
            Thread.detachNewThread {
                let a = CLLocation(latitude: 51.48, longitude: 0.03), b = CLLocation(latitude: 51.483, longitude: 0.03)
                while !stop.isSet { _ = a.distance(from: b) }
            }
        }
        return stop
    }

    @Test func theMetresBetweenTwoPlacesAreTheSameOnEveryCall() {
        let stop = busyThreads()
        defer { stop.set() }
        let a = Coordinate(latitude: 51.4871, longitude: 0.0312), b = Coordinate(latitude: 51.4874, longitude: 0.0318)
        let first = RoutePath.metres(a, b)
        var other: [Double] = []
        for _ in 0..<20_000 { let m = RoutePath.metres(a, b); if m != first { other.append(m) } }
        #expect(other.isEmpty, "\(other.count) of 20000 calls differ from \(first), e.g. \(other.first.map { "\($0)" } ?? "-")")
    }

    @Test func theSameRouteTrackInputsGiveTheSameEvidenceWhileOtherThreadsMeasure() throws {
        let f = try #require(HarnessFixture.shared, "live-journey-2026-10-14.json missing")
        let leg = try #require(f.legs.first { $0.name == "486" })
        let seq = leg.sequence
        let stop = busyThreads()
        defer { stop.set() }
        var bad: [String] = []
        var compared = 0
        for round in 0..<3 {
            var last: [String: Date] = [:]
            for poll in leg.polls {
                let t = HarnessFixture.date(poll.t)
                let calls = leg.calls(at: t)
                for c in calls { last[c.stopId] = HarnessFixture.date(c.expectedAt) }
                let dep = Departure(line: leg.lineId, mode: leg.mode, platform: "", direction: "", destination: "North Greenwich",
                                    expectedAt: "", scheduledAt: "", secondsToArrive: 0, operatorName: nil, status: nil)
                func build() -> MotionTarget? {
                    RouteTrack(sequence: seq, calls: calls, lastPredicted: last, departure: dep, monitoredId: leg.board,
                               monitoredName: leg.stop(leg.board).name, isBus: true, now: t).target
                }
                let a = build(), b = build()
                compared += 1
                if let why = evidenceDifference(a, b) { bad.append("round \(round) poll \(poll.t): \(why)") }
            }
        }
        #expect(compared > 100)
        #expect(bad.isEmpty, "\(bad.count) of \(compared) differ; first: \(bad.first ?? "-")")
    }
}
