import Foundation
import Testing
import TestSupport

// R245 and R280 (L0 phase 3, lane D). The app target is not compiled by `swift test`: both rules are checked in its source.
// R245: only two of the legacy BrokerClient's requests set a timeout; the rest waited the system's 60 s on a dead network
// while the Commute, Leave-by and Board screens showed a spinner. R280: RideRecorder's line count was written on its
// queue and read raw.

@Suite("Legacy client timeouts and the ride recorder's count (R245, R280)")
struct LegacyClientTimeoutsR245Tests {
    private func source(_ file: String) throws -> String {
        try SourceTree.read(file)
    }

    @Test func everyRequestTheClientBuildsHasATimeout() throws {
        let lines = try source("BrokerClient.swift").components(separatedBy: "\n")
        var missing: [Int] = []
        for (i, line) in lines.enumerated() where line.contains("URLRequest(url:") {
            let window = lines[i..<min(i + 8, lines.count)]
            if !window.contains(where: { $0.contains("timeoutInterval") }) { missing.append(i + 1) }
        }
        #expect(missing.isEmpty, "requests with no timeout, at lines \(missing)")
    }

    @Test func theTimeoutIsOneNamedValue() throws {
        let client = try source("BrokerClient.swift")
        #expect(client.contains("static let requestTimeout: TimeInterval = 15"))
    }

    @Test(.disabled("v4 dead code: v4's RideRecorder.eventCount (RideRecorder.swift:114) is read by nothing in v4 but this test; the port drops it"))
    func theRideCountIsReadOnItsQueue() throws {
        let recorder = try source("RideRecorder.swift")
        #expect(recorder.contains("var eventCount: Int { queue.sync { _eventCount } }"))
        #expect(recorder.contains("queue.sync { _eventCount = 0 }"), "the reset goes through the queue too")
        #expect(recorder.contains("queue.async { self._eventCount += 1 }"))
    }
}
