@testable import Domain
@testable import Application
@testable import Device
import Foundation
import Testing
import TestSupport

// R208 (P1, 16 Oct audit L4-1): `/arrivals` on a hub answered 200 with a whole mode missing when one child station or
// the hub's National Rail part failed; only `/board` carried "DLR times unavailable". The broker now names the failed
// modes in `X-Unavailable-Modes`. The new app's trip calls treat an answer missing a mode they asked for as a failure
// (the last good answer with its age, else refused with the words), never as a complete list; legacy Stations and
// Nearby say "DLR times unavailable".

/// Answers every request with `rows` and the header it holds now.
private final class HeaderTransport: HTTPTransport, @unchecked Sendable {
    private let lock = NSLock()
    private var _unavailable: String?
    var unavailable: String? {
        get { lock.withLock { _unavailable } }
        set { lock.withLock { _unavailable = newValue } }
    }

    static let rows = Data(#"[{"line":"Jubilee","mode":"tube","platform":"1","destination":"Stratford","expectedAt":"2026-10-16T07:05:00Z","secondsToArrive":300}]"#.utf8)

    func data(for request: URLRequest) async throws -> (Data, URLResponse) {
        var headers: [String: String] = [:]
        if let unavailable { headers["X-Unavailable-Modes"] = unavailable }
        return (Self.rows, HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: headers)!)
    }
}

@Suite("Arrivals missing a mode say so (R208)")
struct UnavailableModesR208Tests {
    @Test func anAnswerMissingAnAskedModeIsNotAFreshList() async {
        let t = HeaderTransport()
        t.unavailable = "dlr"
        let p = provider(t)
        guard case .refused(let r) = await p.stationArrivals(stationID: "HUBWEH", modes: nil) else {
            Issue.record("a list missing DLR was read as complete"); return
        }
        #expect(r.code == "partial")
        #expect(r.detail == "DLR times unavailable")
    }

    @Test func itFallsBackOnTheLastGoodAnswerWithItsAge() async {
        let t = HeaderTransport()
        let clock = TestClock()
        let p = provider(t, clock: clock)
        guard case .fresh = await p.stationArrivals(stationID: "HUBWEH", modes: "tube,dlr") else { Issue.record("first"); return }
        clock.advance(30)
        t.unavailable = "dlr"
        guard case .stale(let rows, _, let because) = await p.stationArrivals(stationID: "HUBWEH", modes: "tube,dlr") else {
            Issue.record("not the last good answer"); return
        }
        #expect(rows.count == 1)
        #expect(because.code == "partial")
    }

    /// Review: a partial answer is never stored, so a whole answer straight after it (within the time-to-live) is fresh.
    @Test func aWholeAnswerAfterAPartialOneIsFresh() async {
        let t = HeaderTransport()
        let p = provider(t)
        t.unavailable = "dlr"
        guard case .refused = await p.stationArrivals(stationID: "HUBWEH", modes: nil) else { Issue.record("partial"); return }
        t.unavailable = nil
        guard case .fresh = await p.stationArrivals(stationID: "HUBWEH", modes: nil) else { Issue.record("not fresh"); return }
    }

    @Test func aFailedModeNotAskedForLeavesTheAnswerWhole() async {
        let t = HeaderTransport()
        t.unavailable = "dlr"
        guard case .fresh = await provider(t).stationArrivals(stationID: "HUBWEH", modes: "tube") else {
            Issue.record("the tube answer is complete"); return
        }
        t.unavailable = "national-rail"
        guard case .refused(let r) = await provider(t).stationArrivals(stationID: "HUBWEH", modes: "dlr,rail") else {
            Issue.record("rail was asked for"); return
        }
        #expect(r.detail == "National Rail times unavailable")
        t.unavailable = " , "
        guard case .fresh = await provider(t).stationArrivals(stationID: "HUBWEH", modes: nil) else {
            Issue.record("a blank header names nothing"); return
        }
    }

    @Test func theRule() {
        #expect(UnavailableModes.parse("dlr, National-Rail,dlr,,") == ["dlr", "national-rail"])
        #expect(UnavailableModes.parse(nil).isEmpty)
        #expect(UnavailableModes.missing(["dlr", "national-rail"], asked: nil) == ["dlr", "national-rail"])
        #expect(UnavailableModes.missing(["dlr", "national-rail"], asked: "") == ["dlr", "national-rail"])
        #expect(UnavailableModes.missing(["dlr", "national-rail"], asked: "tube,rail") == ["national-rail"])
        #expect(UnavailableModes.missing(["dlr"], asked: "tube").isEmpty)
        #expect(UnavailableModes.notice(["dlr"]) == "DLR times unavailable")
        #expect(UnavailableModes.notice(["dlr", "national-rail"]) == "DLR and National Rail times unavailable")
        #expect(UnavailableModes.notice(["tube", "dlr", "tram"]) == "Tube, DLR and Tram times unavailable")
        #expect(UnavailableModes.notice([]) == nil)
    }

    /// The legacy screens are in the app target, which `swift test` does not compile: their wiring is checked in the
    /// source (the app build compiles it).
    @Test func theLegacyBoardsSayWhatIsMissing() throws {
        func source(_ file: String) throws -> String { try SourceTree.read(file) }
        let client = try source("BrokerClient.swift")
        #expect(client.contains("UnavailableModes.header"), "the client reads the header")
        #expect(client.contains("func fetchArrivalsReport("))
        let stations = try source("ContentView.swift")
        #expect(stations.contains("fetchArrivalsReport(for: station.id"), "Stations reads which modes are missing")
        #expect(stations.contains("unavailableNotice"), "and shows it")
        let nearby = try source("NearbyView.swift")
        #expect(nearby.contains("fetchArrivalsReport(for: station.id"), "Nearby reads which modes are missing")
        #expect(nearby.contains("unavailableNotice"), "and shows it")
        // Review: the Watch never gets a list missing a mode as if whole: the phone does not push it, and the Watch's
        // own fetch says what is missing (its last board stays, with its age).
        #expect(stations.contains("if report.unavailableNotice == nil"), "Stations does not push a partial board to the Watch")
        let watch = try source("PhoneConnectivityManager.swift")
        #expect(watch.contains("fetchArrivalsReport(for: stationID"), "the Watch fetch reads which modes are missing")
        #expect(watch.contains("throw WatchRelay.Failure(notice)"), "and says so")
        let leaveBy = try source("LeaveByBoardView.swift")
        #expect(leaveBy.contains("fetchArrivalsReport(for: (boarding ?? station).id"), "Leave-by reads which modes are missing")
        #expect(leaveBy.contains("if let notice = model.unavailableNotice"), "and shows it")
    }
}
