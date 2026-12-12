import Domain
import Foundation
import Testing

// V-D2 (K39 lane KC, JB 20 Oct 21:2x): the broker's unavailable notices (R208 X-Unavailable-Modes, R316 X-Unavailable-Stops,
// R212 X-Board-Unavailable and the /board body's servicesUnavailable) cannot be made to happen on the live broker. A DEBUG
// launch argument names them, and the app's own transport adds them to the answers it names: no broker change, no deploy.

@Suite("V-D2: -qaUnavailable reads what to add")
struct QAUnavailableParseTests {
    @Test func theFullFormNamesEachPart() throws {
        let qa = try #require(QAUnavailable("modes=dlr,national-rail;stops=940GZZDLCGT,490000077E;board=services;at=HUBCHX,CTN"))
        #expect(qa.modes == ["dlr", "national-rail"])
        #expect(qa.stops == ["940GZZDLCGT", "490000077E"])
        #expect(qa.board == .services)
        #expect(qa.stations == ["HUBCHX", "CTN"])
    }

    @Test func aBareListIsTheModes() throws {
        let qa = try #require(QAUnavailable("DLR"))
        #expect(qa.modes == ["dlr"] && qa.stops.isEmpty && qa.board == nil && qa.stations.isEmpty)
    }

    @Test func replacementBusIsABoardNotice() throws {
        #expect(try #require(QAUnavailable("board=replacement-bus")).board == .replacementBus)
    }

    /// Nothing usable: no fault at all, so the app runs exactly as without the argument (never a crash).
    @Test(arguments: [nil, "", " ", ";;", "board=nonsense", "colour=red", "modes=", "stops=" + String(repeating: "x", count: 65)])
    func nothingUsableIsNoFault(_ raw: String?) {
        #expect(QAUnavailable(raw) == nil, "\(raw ?? "nil")")
    }

    @Test func theLaunchArgumentReachesIt() throws {
        let qa = try #require(QAUnavailable(launch: DebugLaunch(arguments: ["app", "-qaUnavailable", "modes=bus;stops=490000077E"])))
        #expect(qa.modes == ["bus"] && qa.stops == ["490000077E"])
        #expect(QAUnavailable(launch: DebugLaunch(arguments: ["app"])) == nil)
    }
}

@Suite("V-D2: which answers get the notices, and how")
struct QAUnavailableApplyTests {
    @Test func onlyStationArrivalsAndBoardsAtTheNamedStations() throws {
        let any = try #require(QAUnavailable("dlr"))
        #expect(any.applies(toPath: "/v1/stations/HUBWEH/arrivals"))
        #expect(any.applies(toPath: "/v1/stations/CTN/board"))
        #expect(!any.applies(toPath: "/v1/vehicles/123/calls"))
        #expect(!any.applies(toPath: "/v1/stations/search"))
        #expect(!any.applies(toPath: "/v1/journey"))
        let one = try #require(QAUnavailable("modes=dlr;at=HUBWEH"))
        #expect(one.applies(toPath: "/v1/stations/HUBWEH/arrivals"))
        #expect(!one.applies(toPath: "/v1/stations/HUBLBG/arrivals"), "another station keeps the real answer")
    }

    /// The broker's own value first, then the added ones it does not already name; any other header is the broker's.
    @Test func theHeadersAddToWhatTheBrokerSaid() throws {
        let qa = try #require(QAUnavailable("modes=dlr,tube;stops=940GZZDLCGT;board=services"))
        #expect(qa.value(UnavailableModes.header, real: nil) == "dlr,tube")
        #expect(qa.value(UnavailableModes.header, real: "tube") == "tube,dlr")
        #expect(qa.value(UnavailableStops.header, real: nil) == "940GZZDLCGT")
        #expect(qa.value(BoardUnavailable.header, real: nil) == "services")
        #expect(qa.value("X-API-Version", real: "7") == "7")
        let modesOnly = try #require(QAUnavailable("dlr"))
        #expect(modesOnly.value(UnavailableStops.header, real: nil) == nil, "nothing added that was not asked for")
        #expect(modesOnly.value(BoardUnavailable.header, real: "replacement-bus") == "replacement-bus")
    }

    /// What the app then reads from them: the words a rider sees.
    @Test func theWordsTheAppShows() throws {
        let qa = try #require(QAUnavailable("modes=dlr;board=services"))
        let modes = UnavailableModes.notice(UnavailableModes.missing(UnavailableModes.parse(qa.value(UnavailableModes.header, real: nil)), asked: nil))
        #expect(modes == "DLR times unavailable")
        #expect(BoardUnavailable.joined(BoardUnavailable.parse(qa.value(BoardUnavailable.header, real: nil)), modes)
                == "National Rail has no board for this station right now; DLR times unavailable")
    }

    /// The contract-2 board: `servicesUnavailable: true` added to the body's object; anything else is left as it came.
    @Test func theBoardBodySaysServicesUnavailable() throws {
        let qa = try #require(QAUnavailable("board=services"))
        let body = Data(#"{"board":"departures","rows":[],"messages":[]}"#.utf8)
        let out = try #require(try JSONSerialization.jsonObject(with: qa.boardBody(body)) as? [String: Any])
        #expect(out["servicesUnavailable"] as? Bool == true)
        #expect(out["board"] as? String == "departures")
        let notObject = Data("[1,2]".utf8)
        #expect(qa.boardBody(notObject) == notObject)
        #expect(try #require(QAUnavailable("dlr")).boardBody(body) == body, "no board notice asked for: the body is the broker's")
    }
}
