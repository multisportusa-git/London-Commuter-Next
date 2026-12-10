@testable import Domain
@testable import Application
@testable import Device
import Foundation
import Testing

// R316 (L0 phase 3, lane D). The broker names, besides the failed modes, the TfL stop ids whose arrivals failed
// (`X-Unavailable-Stops`). One failed stop of a hub made the new app refuse the whole answer, discarding the stops that
// answered: it keeps their rows now (a stale answer, "partial", with the words), and never stores them as a good answer.

private final class StopsTransport: HTTPTransport, @unchecked Sendable {
    private let lock = NSLock()
    private var _modes: String?, _stops: String?, _body: Data
    init(body: Data = StopsTransport.rows) { _body = body }
    var modes: String? { get { lock.withLock { _modes } } set { lock.withLock { _modes = newValue } } }
    var stops: String? { get { lock.withLock { _stops } } set { lock.withLock { _stops = newValue } } }

    static let rows = Data(#"[{"line":"Jubilee","mode":"tube","platform":"1","destination":"Stratford","expectedAt":"2026-10-16T07:05:00Z","secondsToArrive":300}]"#.utf8)

    func data(for request: URLRequest) async throws -> (Data, URLResponse) {
        var headers: [String: String] = [:]
        if let modes { headers["X-Unavailable-Modes"] = modes }
        if let stops { headers["X-Unavailable-Stops"] = stops }
        let body = lock.withLock { _body }
        return (body, HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: headers)!)
    }
}

@Suite("A failed stop keeps the stops that answered (R316)")
struct UnavailableStopsR316Tests {
    /// F1: one of two bus stops failed: the rows of the other stay, with the words, and it is not a fresh answer.
    @Test func theRowsOfTheStopsThatAnsweredAreKeptWithTheWords() async {
        let t = StopsTransport()
        t.modes = "bus"
        t.stops = "490000077E"
        guard case .stale(let rows, _, let because) = await provider(t).stationArrivals(stationID: "490G00007", modes: nil) else {
            Issue.record("the stop that answered was discarded"); return
        }
        #expect(rows.count == 1)
        #expect(because.code == "partial")
        #expect(because.detail == "Bus times unavailable")
    }

    /// F2: never stored as a good answer: a whole answer straight after is fresh, and a later failure does not fall back on it.
    @Test func aPartialAnswerIsNeverStoredAsGood() async {
        let t = StopsTransport()
        let p = provider(t)
        t.modes = "bus"
        t.stops = "490000077E"
        _ = await p.stationArrivals(stationID: "490G00007", modes: nil)
        t.modes = nil
        t.stops = nil
        guard case .fresh = await p.stationArrivals(stationID: "490G00007", modes: nil) else { Issue.record("not fresh"); return }
    }

    /// F3: with no stops header (a mode failed whole, or an older broker) the answer is still refused as before (R208).
    @Test func aFailedModeWithNoStopsNamedIsStillRefused() async {
        let t = StopsTransport()
        t.modes = "dlr"
        guard case .refused(let r) = await provider(t).stationArrivals(stationID: "HUBWEH", modes: nil) else {
            Issue.record("a list missing DLR was read as complete"); return
        }
        #expect(r.code == "partial")
    }

    /// F4: nothing answered (the asked mode's stops all failed, no rows): refused, never an empty list.
    @Test func ifNoStopAnsweredItIsRefusedNeverEmpty() async {
        let t = StopsTransport(body: Data("[]".utf8))
        t.modes = "bus"
        t.stops = "490000077E,490000077F"
        guard case .refused(let r) = await provider(t).stationArrivals(stationID: "490G00007", modes: nil) else {
            Issue.record("an empty list from failed stops"); return
        }
        #expect(r.code == "partial")
    }

    /// F5: the failed mode is not one the call asked for: the answer is whole (R208's rule, unchanged).
    @Test func aFailedStopOfAModeNotAskedForLeavesTheAnswerFresh() async {
        let t = StopsTransport()
        t.modes = "dlr"
        t.stops = "940GZZDLWLA"
        guard case .fresh = await provider(t).stationArrivals(stationID: "HUBWEH", modes: "tube") else {
            Issue.record("the tube answer is complete"); return
        }
    }

    @Test func theStopsRule() {
        #expect(UnavailableStops.parse(" 490000077E,490000077F ,,490000077E") == ["490000077E", "490000077F"])
        #expect(UnavailableStops.parse(nil).isEmpty)
        #expect(UnavailableStops.parse("  ").isEmpty)
        #expect(UnavailableStops.parse(String(repeating: "x", count: 200)).isEmpty, "an id is not a paragraph")
    }
}
