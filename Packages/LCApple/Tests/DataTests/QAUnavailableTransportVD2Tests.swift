@testable import Domain
@testable import Application
@testable import Device
import Foundation
import Testing

// V-D2: the transport under the app's provider adds the named notices, so the real BrokerProvider reads them exactly as it
// reads the broker's (R208 refusal, R316 partial answer, R212 board notice), on the screens that use it.

private final class PlainTransport: HTTPTransport, @unchecked Sendable {
    private let lock = NSLock()
    private var _status = 200
    var status: Int { get { lock.withLock { _status } } set { lock.withLock { _status = newValue } } }

    static let rows = Data(#"[{"line":"DLR","mode":"dlr","platform":"1","destination":"Lewisham","expectedAt":"2026-10-16T07:05:00Z","secondsToArrive":300}]"#.utf8)
    static let board = Data(#"{"board":"departures","generatedAt":"2026-10-16T07:00:00Z","rows":[],"messages":[]}"#.utf8)

    func data(for request: URLRequest) async throws -> (Data, URLResponse) {
        let path = request.url?.path ?? ""
        let body = path.hasSuffix("/board") ? Self.board : Self.rows
        return (body, HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: ["X-API-Version": "7"])!)
    }
}

@Suite("V-D2: the QA transport adds the notices the provider reads")
struct QAUnavailableTransportVD2Tests {
    /// A whole mode named and no stop: the answer is refused with the words, as on a real failed hub (R208).
    @Test func aModeWithNoStopIsRefusedWithTheWords() async throws {
        let t = QAUnavailableTransport(base: PlainTransport(), qa: try #require(QAUnavailable("dlr")))
        guard case .refused(let r) = await provider(t).stationArrivals(stationID: "HUBWEH", modes: nil) else {
            Issue.record("the added DLR notice was not read"); return
        }
        #expect(r.detail == "DLR times unavailable")
    }

    /// A stop named too: the rows are kept, a stale "partial" answer with the words (R316).
    @Test func aNamedStopKeepsTheRows() async throws {
        let t = QAUnavailableTransport(base: PlainTransport(), qa: try #require(QAUnavailable("modes=dlr;stops=940GZZDLWHM")))
        guard case .stale(let rows, _, let because) = await provider(t).stationArrivals(stationID: "HUBWEH", modes: nil) else {
            Issue.record("not a partial answer"); return
        }
        #expect(rows.count == 1 && because.code == "partial" && because.detail == "DLR times unavailable")
    }

    /// Another station, or a call that is not a station's arrivals or board, gets the broker's answer untouched.
    @Test func otherStationsAndCallsAreUntouched() async throws {
        let t = QAUnavailableTransport(base: PlainTransport(), qa: try #require(QAUnavailable("modes=dlr;at=HUBWEH")))
        guard case .fresh = await provider(t).stationArrivals(stationID: "HUBLBG", modes: nil) else {
            Issue.record("another station's answer was changed"); return
        }
        let url = URL(string: "https://broker.invalid/v1/vehicles/123/calls")!
        let (_, response) = try await t.data(for: URLRequest(url: url))
        #expect((response as? HTTPURLResponse)?.value(forHTTPHeaderField: UnavailableModes.header) == nil)
    }

    /// Only a 200 is the broker's answer to add to; an error stays the error it was.
    @Test func anErrorIsLeftAsItCame() async throws {
        let base = PlainTransport()
        base.status = 502
        let t = QAUnavailableTransport(base: base, qa: try #require(QAUnavailable("dlr")))
        let (_, response) = try await t.data(for: URLRequest(url: URL(string: "https://broker.invalid/v1/stations/HUBWEH/arrivals")!))
        let http = try #require(response as? HTTPURLResponse)
        #expect(http.statusCode == 502 && http.value(forHTTPHeaderField: UnavailableModes.header) == nil)
    }

    /// The broker's own headers are kept beside the added ones.
    @Test func theBrokersHeadersAreKept() async throws {
        let t = QAUnavailableTransport(base: PlainTransport(), qa: try #require(QAUnavailable("modes=dlr;board=services")))
        let (_, response) = try await t.data(for: URLRequest(url: URL(string: "https://broker.invalid/v1/stations/CTN/arrivals")!))
        let http = try #require(response as? HTTPURLResponse)
        #expect(http.value(forHTTPHeaderField: "X-API-Version") == "7")
        #expect(http.value(forHTTPHeaderField: UnavailableModes.header) == "dlr")
        #expect(http.value(forHTTPHeaderField: BoardUnavailable.header) == "services")
    }

    /// The contract-2 board: the body says services are unavailable, so the board shows that words, not "No departures".
    @Test func theBoardSaysServicesUnavailable() async throws {
        let t = QAUnavailableTransport(base: PlainTransport(), qa: try #require(QAUnavailable("board=services;at=CTN")))
        let board = try await provider(t).board(BoardRequest(stationID: "CTN"))
        #expect(board.value.servicesUnavailable == true)
    }
}
