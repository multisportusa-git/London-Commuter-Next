@testable import Presentation
@testable import Application
@testable import Domain
@testable import Device
@testable import LookFeature
@testable import Composition
@testable import TestSupport
import Foundation
import Testing

// Change 167, R89 (app layer): a departure row on the new Board tab can open its vehicle. Every renderer sends
// `.selectRow` on a tap; a row also carries the intent that opens it (`openIntent`), and the store resolves that
// intent against the CURRENT departures board only (exact serviceId, or exact line + vehicleId), builds the
// Departure and hands it to `onOpenDeparture`. Anything else (no match, loading, failed, arrivals, no callback)
// does nothing. The bridge entry starts the trip from the board, not yet on board, with origin `.newBoard`.

extension StubProvider {
    func replaceBoard(_ kind: BoardKind, _ board: BoardWire) { boards[kind] = board }
}

private func wire(_ json: String) throws -> BoardWire { try JSONDecoder().decode(BoardWire.self, from: Data(json.utf8)) }

/// Two tube rows of the same line and vehicle (the "#1" id), plus a third.
private func duplicateTubeBoard() throws -> BoardWire {
    func row(_ vehicle: String, _ dest: String, _ at: String) -> String {
        #"{"line":"Jubilee","mode":"tube","platform":"Westbound - Platform 1","destination":"\#(dest)","expectedAt":"\#(at)","scheduledAt":"\#(at)","secondsToArrive":120,"vehicleId":"\#(vehicle)"}"#
    }
    return try wire(#"{"board":"departures","generatedAt":"2026-10-12T07:00:00Z","rows":["#
        + [row("312", "Stanmore", "2026-10-12T07:05:00Z"), row("312", "Wembley Park", "2026-10-12T07:09:00Z"),
           row("330", "Stratford", "2026-10-12T07:07:00Z")].joined(separator: ",") + #"],"messages":[]}"#)
}

@MainActor
private func waitFor(_ condition: () -> Bool, sourceLocation: SourceLocation = #_sourceLocation) async throws {
    for _ in 0..<2000 where !condition() { try await Task.sleep(for: .milliseconds(5)) }
    if !condition() { Issue.record("waitFor timed out after 10 s", sourceLocation: sourceLocation) }
}

@MainActor
private func store(_ p: StubProvider, id: String = "CTN", name: String = "Charlton") -> BoardStore {
    BoardStore(hub: BoardFeedHub(provider: p, now: { Date() }), provider: p, stationID: id, stationName: name, modes: nil, gazetteer: StationGazetteer.bundled, now: { Date() })
}

private let arrivalsCaps = BrokerStatus(status: "ok", apiVersion: "1", capabilities: [.arrivals, .board, .arrivalsBoard])

@Suite("R89: row tap intent")
struct BoardRowOpenIntentTests {
    @Test func everyRowSendsItsOwnIdToBeOpened() throws {
        // Service rows, vehicle rows, and rows with neither (a DLR train): one tap intent, the row's own id.
        for (name, nr) in [("board-rail", true), ("board-tfl", false), ("board-bus", false), ("board-hub", false)] {
            let rows = model(.loaded(data(try goldenBoard(name), source: nr ? .liveNationalRail : .liveTfL)), nr: nr).rows
            #expect(!rows.isEmpty && rows.allSatisfy { $0.tapIntent == .openRow(id: $0.id) }, "\(name)")
        }
        let dup = model(.loaded(data(try duplicateTubeBoard(), source: .liveTfL)), nr: false).rows
        #expect(dup.map(\.tapIntent) == [.openRow(id: "Jubilee/312"), .openRow(id: "Jubilee/312#1"), .openRow(id: "Jubilee/330")])
    }
}

@Suite("R89: shared row identity")
struct BoardRowIdentityTests {
    @Test func theBuilderAndTheLookupAgreeOnEveryId() throws {
        for name in ["board-rail", "board-tfl", "board-hub", "board-bus"] {
            let d = data(try goldenBoard(name))
            #expect(BoardRowIdentity.keyed(d.board.rows).map(\.id) == model(.loaded(d)).rows.map(\.id), "\(name)")
        }
        let dup = data(try duplicateTubeBoard(), source: .liveTfL)
        let keyed = BoardRowIdentity.keyed(dup.board.rows)
        #expect(keyed.map(\.id) == ["Jubilee/312", "Jubilee/312#1", "Jubilee/330"])
        #expect(keyed.map(\.id) == model(.loaded(dup), nr: false).rows.map(\.id))
        #expect(keyed[1].row.destination == "Wembley Park")
    }

    @Test func aRowTheBoardCannotReadIsNotKeyedAndDoesNotShiftTheNumbers() throws {
        let b = try wire(#"{"board":"departures","generatedAt":"2026-10-12T07:00:00Z","rows":[{"line":"Jubilee","mode":"tube","platform":"","destination":"A","expectedAt":"","scheduledAt":"","secondsToArrive":0,"vehicleId":"312"},{"line":"Jubilee","mode":"tube","platform":"","destination":"B","expectedAt":"2026-10-12T07:05:00Z","scheduledAt":"2026-10-12T07:05:00Z","secondsToArrive":300,"vehicleId":"312"}],"messages":[]}"#)
        let d = data(b, source: .liveTfL)
        #expect(BoardRowIdentity.keyed(d.board.rows).map(\.id) == ["Jubilee/312"])
        #expect(model(.loaded(d), nr: false).rows.map(\.id) == ["Jubilee/312"])
    }

    @Test func theDepartureComesFromOneMapping() throws {
        let d = data(try goldenBoard("board-rail"))
        let viaRow = d.board.rows.map(\.departure)
        #expect(viaRow.map(\.serviceId) == d.watchDepartures.map(\.serviceId))
        #expect(viaRow.map(\.destination) == d.watchDepartures.map(\.destination))
        #expect(viaRow.map(\.expectedAt) == d.watchDepartures.map(\.expectedAt))
    }
}

@Suite("R89: board store opens a departure")
@MainActor
struct BoardOpenDepartureTests {
    @Test func openServiceOnARailRowOpensThatService() async throws {
        let p = StubProvider(boards: [.departures: try goldenBoard("board-rail")], caps: .baseline)
        let s = store(p)
        var opened: [BoardOpenRequest] = []
        s.onOpenDeparture = { opened.append($0) }
        s.start()
        try await waitFor { s.model.rows.count == 5 }
        s.send(.openService(serviceId: "202610127100002"))
        #expect(opened.count == 1)
        let r = try #require(opened.first)
        #expect(r.departure.serviceId == "202610127100002" && r.departure.line == "Thameslink")
        #expect(!r.departure.destination.isEmpty && r.departure.mode == "national-rail")
        #expect(r.stationID == "CTN" && r.stationName == "Charlton")
        #expect(s.model.expandedRowID == nil, "opening is not a selection")
        s.stop()
    }

    @Test func openRouteOnATubeRowOpensThatVehicle() async throws {
        let p = StubProvider(boards: [.departures: try goldenBoard("board-tfl")], caps: .baseline)
        let s = store(p, id: "940GZZLUWYP", name: "Wembley Park")
        var opened: [BoardOpenRequest] = []
        s.onOpenDeparture = { opened.append($0) }
        s.start()
        try await waitFor { s.model.rows.count == 3 }
        let row = try #require(s.model.rows.first { $0.vehicleId == "312" })
        s.send(.openRoute(line: row.line.value, vehicleId: row.vehicleId))
        #expect(opened.count == 1 && opened.first?.departure.vehicleId == "312" && opened.first?.departure.line == "Jubilee")
        #expect(opened.first?.departure.mode == "tube" && opened.first?.stationID == "940GZZLUWYP")
        s.stop()
    }

    @Test func openRouteOnABusRowOpensThatBus() async throws {
        let p = StubProvider(boards: [.departures: try goldenBoard("board-bus")], caps: .baseline)
        let s = store(p, id: "490000159B", name: "Charlton Church Lane")
        var opened: [BoardOpenRequest] = []
        s.onOpenDeparture = { opened.append($0) }
        s.start()
        try await waitFor { s.model.rows.count == 1 }
        s.send(.openRoute(line: "422", vehicleId: "LJ15JWK"))
        #expect(opened.first?.departure.vehicleId == "LJ15JWK" && opened.first?.departure.mode == "bus" && opened.first?.departure.platform == "B")
        s.stop()
    }

    @Test func onlyAnExactMatchOpens() async throws {
        let p = StubProvider(boards: [.departures: try goldenBoard("board-tfl")], caps: .baseline)
        let s = store(p, id: "940GZZLUWYP", name: "Wembley Park")
        var opened: [BoardOpenRequest] = []
        s.onOpenDeparture = { opened.append($0) }
        s.start()
        try await waitFor { s.model.rows.count == 3 }
        s.send(.openRoute(line: "Jubilee", vehicleId: "31")) // a prefix of 312
        s.send(.openRoute(line: "jubilee", vehicleId: "312")) // wrong case
        s.send(.openRoute(line: "Central", vehicleId: "312")) // another line
        s.send(.openRoute(line: "Jubilee", vehicleId: nil)) // nothing to follow
        s.send(.openRoute(line: "Jubilee", vehicleId: "999"))
        s.send(.openService(serviceId: "312"))
        s.send(.openService(serviceId: ""))
        #expect(opened.isEmpty)
        s.stop()
    }

    @Test func aServicePrefixIsNotAMatch() async throws {
        let p = StubProvider(boards: [.departures: try goldenBoard("board-rail")], caps: .baseline)
        let s = store(p)
        var opened: [BoardOpenRequest] = []
        s.onOpenDeparture = { opened.append($0) }
        s.start()
        try await waitFor { s.model.rows.count == 5 }
        s.send(.openService(serviceId: "20261012710000"))
        s.send(.openService(serviceId: "202610127100002 "))
        #expect(opened.isEmpty)
        s.stop()
    }

    @Test func duplicateIdsResolveToTheRightRawRow() async throws {
        let p = StubProvider(boards: [.departures: try duplicateTubeBoard()], caps: .baseline)
        let s = store(p, id: "940GZZLUWYP", name: "Wembley Park")
        var opened: [BoardOpenRequest] = []
        s.onOpenDeparture = { opened.append($0) }
        s.start()
        try await waitFor { s.model.rows.count == 3 }
        #expect(s.model.rows.map(\.id) == ["Jubilee/312", "Jubilee/312#1", "Jubilee/330"])
        // The row's own id: the repeat is the second row (Wembley Park), whatever is expanded, never the first.
        s.send(s.model.rows[1].tapIntent)
        #expect(opened.last?.departure.destination == "Wembley Park" && opened.count == 1)
        s.send(s.model.rows[0].tapIntent)
        #expect(opened.last?.departure.destination == "Stanmore" && opened.count == 2)
        s.send(.selectRow(id: "Jubilee/312"))
        s.send(.openRow(id: "Jubilee/312#1"))
        #expect(opened.last?.departure.destination == "Wembley Park" && opened.count == 3, "an open first row does not win over the tapped second")
        s.send(.openRow(id: "Jubilee/330"))
        #expect(opened.last?.departure.destination == "Stratford" && opened.count == 4)
        s.stop()
    }

    @Test func aRowWithNeitherIdOpensThatExactRow() async throws {
        let p = StubProvider(boards: [.departures: try goldenBoard("board-hub")], caps: .baseline)
        let s = store(p, id: "940GZZDLWHM", name: "West Ham")
        var opened: [BoardOpenRequest] = []
        s.onOpenDeparture = { opened.append($0) }
        s.start()
        try await waitFor { s.model.rows.count == 36 }
        let dlr = s.model.rows.filter { $0.mode == .dlr }
        #expect(dlr.count > 1 && dlr.allSatisfy { $0.serviceId == nil && $0.vehicleId == nil })
        let last = try #require(dlr.last)
        s.send(last.tapIntent)
        #expect(opened.count == 1 && opened.first?.departure.mode == "dlr" && opened.first?.departure.vehicleId == nil)
        #expect(opened.first?.departure.scheduledAt.isEmpty == false)
        s.stop()
    }

    @Test func aTubeTrainNumbered000IsItsOwnRowNeverAnotherZeroTrain() async throws {
        func row(_ dest: String, _ at: String) -> String {
            #"{"line":"Metropolitan","mode":"tube","platform":"Southbound - Platform 2","destination":"\#(dest)","expectedAt":"\#(at)","scheduledAt":"\#(at)","secondsToArrive":300,"vehicleId":"000"}"#
        }
        let board = try wire(#"{"board":"departures","generatedAt":"2026-10-12T07:00:00Z","rows":["#
            + [row("Baker Street", "2026-10-12T07:05:00Z"), row("Aldgate", "2026-10-12T07:20:00Z")].joined(separator: ",") + #"],"messages":[]}"#)
        let p = StubProvider(boards: [.departures: board], caps: .baseline)
        let s = store(p, id: "940GZZLUNWH", name: "Northwood Hills")
        var opened: [BoardOpenRequest] = []
        s.onOpenDeparture = { opened.append($0) }
        s.start()
        try await waitFor { s.model.rows.count == 2 }
        #expect(s.model.rows[0].id != s.model.rows[1].id)
        s.send(s.model.rows[1].tapIntent)
        #expect(opened.last?.departure.destination == "Aldgate" && opened.last?.departure.vehicleId == nil)
        s.send(s.model.rows[0].tapIntent)
        #expect(opened.last?.departure.destination == "Baker Street" && opened.count == 2)
        // "000" names no train: a vehicle intent for it matches nothing.
        s.send(.openRoute(line: "Metropolitan", vehicleId: "000"))
        #expect(opened.count == 2)
        s.stop()
    }

    @Test func openRowOnTheArrivalsTabOnlyExpands() async throws {
        let p = StubProvider(boards: [.departures: try goldenBoard("board-rail"), .arrivals: try goldenBoard("board-rail-arrivals")], caps: arrivalsCaps)
        let s = store(p)
        var opened: [BoardOpenRequest] = []
        s.onOpenDeparture = { opened.append($0) }
        s.start()
        try await waitFor { s.model.rows.count == 5 && s.model.tabs.contains(.arrivals) }
        s.send(.selectTab(.arrivals))
        try await waitFor { s.model.rows.contains { $0.origin != nil } }
        let row = try #require(s.model.rows.first)
        s.send(row.tapIntent)
        #expect(opened.isEmpty && s.model.expandedRowID == row.id, "an arrival is expanded, never opened")
        s.stop()
    }

    @Test func openRowWithNoHandlerExpands() async throws {
        let p = StubProvider(boards: [.departures: try goldenBoard("board-rail")], caps: .baseline)
        let s = store(p)
        s.start()
        try await waitFor { s.model.rows.count == 5 }
        let row = try #require(s.model.rows.first)
        s.send(row.tapIntent)
        #expect(s.model.expandedRowID == row.id)
        s.stop()
    }

    @Test func openRowForARowThatIsGoneDoesNothing() async throws {
        let p = StubProvider(boards: [.departures: try goldenBoard("board-rail")], caps: .baseline)
        let s = store(p)
        var opened: [BoardOpenRequest] = []
        s.onOpenDeparture = { opened.append($0) }
        s.start()
        try await waitFor { s.model.rows.count == 5 }
        s.send(.openRow(id: "202610127100099"))
        s.send(.openRow(id: ""))
        #expect(opened.isEmpty && s.model.expandedRowID == nil)
        s.stop()
    }

    @Test func aRowGoneAfterARefreshDoesNotOpen() async throws {
        let p = StubProvider(boards: [.departures: try goldenBoard("board-rail")], caps: .baseline)
        let s = store(p)
        var opened: [BoardOpenRequest] = []
        s.onOpenDeparture = { opened.append($0) }
        s.start()
        try await waitFor { s.model.rows.count == 5 }
        s.send(.openService(serviceId: "202610127100003"))
        #expect(opened.count == 1)

        // The next board no longer lists that service.
        await p.replaceBoard(.departures, try goldenBoard("board-bus")) // a different, shorter board
        await s.refresh()
        try await waitFor { s.model.rows.count == 1 }
        s.send(.openService(serviceId: "202610127100003"))
        #expect(opened.count == 1, "the service is no longer on the current board")
        s.stop()
    }

    @Test func theArrivalsTabNeverOpens() async throws {
        let p = StubProvider(boards: [.departures: try goldenBoard("board-rail"), .arrivals: try goldenBoard("board-rail-arrivals")], caps: arrivalsCaps)
        let s = store(p)
        var opened: [BoardOpenRequest] = []
        s.onOpenDeparture = { opened.append($0) }
        s.start()
        try await waitFor { s.model.rows.count == 5 && s.model.tabs.contains(.arrivals) }
        s.send(.selectTab(.arrivals))
        try await waitFor { s.model.rows.contains { $0.origin != nil } }
        s.send(.openService(serviceId: "202610127100006")) // an arrival
        s.send(.openService(serviceId: "202610127100001")) // a departure, but this is the arrivals tab
        #expect(opened.isEmpty)
        s.send(.selectTab(.departures))
        try await waitFor { s.model.rows.count == 5 && s.model.selectedTab == .departures }
        s.send(.openService(serviceId: "202610127100001"))
        #expect(opened.count == 1)
        s.stop()
    }

    @Test func aLoadingBoardDoesNotOpen() async throws {
        let p = StubProvider(boards: [.departures: try goldenBoard("board-rail")], caps: .baseline)
        let s = store(p) // never started: still loading
        var opened: [BoardOpenRequest] = []
        s.onOpenDeparture = { opened.append($0) }
        s.send(.openService(serviceId: "202610127100001"))
        #expect(opened.isEmpty)
    }

    @Test func aFailedBoardDoesNotOpen() async throws {
        let p = StubProvider(boards: [:], caps: .baseline) // every board request throws notFound
        let s = store(p)
        var opened: [BoardOpenRequest] = []
        s.onOpenDeparture = { opened.append($0) }
        s.start()
        try await waitFor { if case .failed = s.model.content { true } else { false } }
        s.send(.openService(serviceId: "202610127100001"))
        s.send(.openRoute(line: "Jubilee", vehicleId: "312"))
        #expect(opened.isEmpty)
        s.stop()
    }

    @Test func noCallbackIsNotACrash() async throws {
        let p = StubProvider(boards: [.departures: try goldenBoard("board-rail")], caps: .baseline)
        let s = store(p)
        s.start()
        try await waitFor { s.model.rows.count == 5 }
        s.send(.openService(serviceId: "202610127100001"))
        s.send(.openRoute(line: "Jubilee", vehicleId: "312"))
        #expect(s.model.rows.count == 5)
        s.stop()
    }

    @Test func selectRowStillOnlyExpands() async throws {
        let p = StubProvider(boards: [.departures: try goldenBoard("board-rail")], caps: .baseline)
        let s = store(p)
        var opened: [BoardOpenRequest] = []
        s.onOpenDeparture = { opened.append($0) }
        s.start()
        try await waitFor { s.model.rows.count == 5 }
        s.send(.selectRow(id: "202610127100001"))
        #expect(s.model.expandedRowID == "202610127100001" && opened.isEmpty)
        s.stop()
    }
}

// MARK: The bridge entry

@MainActor
private func makeRoot(_ session: (any TripSessionProviding)?, on: Bool = true, locked: Bool = false) -> TripRoot {
    TripRoot(session: { session }, lock: AppLock(locked: locked), isEnabled: { on }, now: { Date() })
}

@MainActor
private func boardDeparture() -> Departure {
    Departure(line: "486", mode: "bus", platform: "M", direction: "Northbound", destination: "North Greenwich",
              expectedAt: "2026-10-14T08:13:00Z", scheduledAt: "2026-10-14T08:12:00Z", secondsToArrive: 480,
              operatorName: nil, status: nil, vehicleId: "YX61DPF", serviceId: nil)
}

@Suite("R89: new-board bridge entry")
@MainActor
struct BoardTripBridgeTests {
    let station = Station(id: "490010146N", name: "Nadine Street", lat: 51.4846, lon: 0.0390)

    @Test func startsNotOnBoardWithOriginNewBoardAndOpensTheTrip() {
        let session = ScriptedTripSession()
        let root = makeRoot(session)
        let outcome = root.bridge.trackFromBoard(station: station, departure: boardDeparture(), lineID: "486")
        #expect(outcome == .started && outcome.replacesLegacy)
        let request = session.started.first
        #expect(session.started.count == 1 && request?.alreadyOnBoard == false && request?.plan.origin == .newBoard)
        #expect(request?.plan.legs.first?.line == LineRef(id: "486", name: "486") && request?.plan.legs.first?.board.id == "490010146N")
        #expect(root.isTripOpen)
    }

    @Test func legacyTrackKeepsItsOrigin() {
        let session = ScriptedTripSession()
        let root = makeRoot(session)
        _ = root.bridge.track(station: station, departure: boardDeparture(), lineID: "486")
        #expect(session.started.first?.plan.origin == .legacyTrack)
    }

    @Test func unavailableWhenTheBridgeIsOffOrUnwired() {
        let off = ScriptedTripSession()
        #expect(makeRoot(off, on: false).bridge.trackFromBoard(station: station, departure: boardDeparture()) == .unavailable)
        #expect(off.started.isEmpty)
        #expect(makeRoot(nil).bridge.trackFromBoard(station: station, departure: boardDeparture()) == .unavailable)
    }

    @Test func lockedMeansNothingHappens() {
        let session = ScriptedTripSession()
        let root = makeRoot(session, locked: true)
        let outcome = root.bridge.trackFromBoard(station: station, departure: boardDeparture())
        #expect(outcome == .ignoredWhileLocked && session.started.isEmpty && !root.isTripOpen)
    }

    @Test func aRunningTripIsAskedAboutFirst() {
        let session = ScriptedTripSession(TripFixtures.make(.onBoard))
        let root = makeRoot(session)
        let outcome = root.bridge.trackFromBoard(station: station, departure: boardDeparture())
        #expect(outcome == .awaitingReplacementConfirm && session.started.isEmpty && root.pendingStart != nil)
    }
}

@Suite("R89: rows with no vehicle id start a held trip")
@MainActor
struct BoardHeldTripTests {
    @Test func aDlrRowFromTheBoardStartsAHeldTrip() throws {
        let dlrRow = try #require(try goldenBoard("board-hub").rows.first { $0.mode == "dlr" })
        let d = dlrRow.departure
        #expect(d.vehicleId == nil && d.serviceId == nil)
        let session = ScriptedTripSession()
        let root = TripRoot(session: { session }, lock: AppLock(locked: false), isEnabled: { true }, now: { Date() })
        let west = Station(id: "940GZZDLWHM", name: "West Ham", lat: 51.5284, lon: 0.0055)
        #expect(root.bridge.trackFromBoard(station: west, departure: d, lineID: nil) == .started)
        let leg = try #require(session.started.first?.plan.legs.first)
        #expect(session.started.first?.plan.origin == .newBoard && session.started.first?.alreadyOnBoard == false)
        #expect(leg.run?.kind == .held && leg.run?.boardingStopID == "940GZZDLWHM")
    }

    @Test func aTube000RowFromTheBoardStartsATripWithNoTrainKey() throws {
        let b = try wire(#"{"board":"departures","generatedAt":"2026-10-12T07:00:00Z","rows":[{"line":"Metropolitan","mode":"tube","platform":"Southbound - Platform 2","destination":"Baker Street","expectedAt":"2026-10-12T07:05:00Z","scheduledAt":"2026-10-12T07:05:00Z","secondsToArrive":300,"vehicleId":"000"}],"messages":[]}"#)
        let tubeRow = try #require(b.rows.first)
        let d = tubeRow.departure
        #expect(d.vehicleId == nil, "000 is no train number (R127)")
        let session = ScriptedTripSession()
        let root = TripRoot(session: { session }, lock: AppLock(locked: false), isEnabled: { true }, now: { Date() })
        let nwh = Station(id: "940GZZLUNWH", name: "Northwood Hills", lat: 51.600572, lon: -0.409464)
        #expect(root.bridge.trackFromBoard(station: nwh, departure: d, lineID: "metropolitan") == .started)
        let leg = try #require(session.started.first?.plan.legs.first)
        #expect(leg.run == nil, "the held tracker follows its own train by the board's times (Change 162)")
        #expect(session.started.first?.plan.origin == .newBoard)
    }
}
