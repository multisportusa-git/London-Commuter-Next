@testable import Presentation
@testable import Application
@testable import Domain
@testable import Device
@testable import LookFeature
@testable import Composition
@testable import TestSupport
import Foundation
import Testing

// S3.2: the board screen model from the broker's own golden fixtures
// (written by the Go tests), so the model and the wire cannot drift apart.

@Suite("Board model")
struct BoardModelTests {
    @Test func railRowsCarryEveryParityField() throws {
        let m = model(.loaded(data(try goldenBoard("board-rail"))))
        let rows = m.rows
        #expect(rows.count == 5)

        let first = rows[0]
        #expect(first.status?.text() == "On time")
        // Worked out by the broker (8-point, from the station to the destination): italic "WB" with its arrow.
        #expect(first.direction?.sign == nil && first.direction?.text() == "WB" && first.direction?.headingPoint == .w)
        #expect(first.direction?.text(.spoken) == "heading west, worked out by the app")
        #expect(first.coaches?.text() == "12 coaches" && first.lineShort?.value == "SE")
        #expect(first.callingPoints.map(\.name.value) == ["Westcombe Park", "London Bridge", "London Cannon Street"])
        #expect(first.countdown(now: fixtureNow).text() == "3 min")

        let noEstimate = try #require(rows.first { $0.serviceId == "202610127100004" })
        #expect(noEstimate.status?.text() == "Delayed" && noEstimate.status?.text(.spoken) == "Delayed, no estimate yet")
        #expect(noEstimate.platform == nil && noEstimate.platformPhrase.text() == "-")
        #expect(noEstimate.platformPhrase.text(.spoken) == "Platform not shown yet")

        let divided = try #require(rows.first { $0.serviceId == "202610127100002" })
        #expect(divided.destination.value == "Luton & Rainham (Kent)")
        #expect(divided.vias.map(\.value) == ["via Gravesend"])
        #expect(divided.status?.text() == "Exp 08:14" && divided.isDelayed)
        #expect(divided.reason?.value.hasSuffix("near Lewisham") == true)
        #expect(divided.uncertainty?.text() == "May be delayed")

        let cancelled = try #require(rows.first { $0.isCancelled })
        #expect(cancelled.status?.text() == "Cancelled" && cancelled.reason?.value.contains("crew") == true)

        let bus = try #require(rows.first { $0.mode == .replacementBus })
        #expect(bus.replacementBus?.text() == "Replacement bus" && bus.terminus?.text() == "Starts here")

        #expect(m.messages.count == 2)
        // Every row carries a direction, official or estimated (acceptance 8).
        #expect(rows.allSatisfy { $0.direction != nil })
    }

    @Test func arrivalsTabOnlyWithTheCapability() throws {
        let d = data(try goldenBoard("board-rail"))
        #expect(model(.loaded(d)).tabs == [.departures, .platforms])
        let caps = BrokerStatus(status: "ok", apiVersion: "1", capabilities: [.arrivals, .board, .arrivalsBoard])
        #expect(model(.loaded(d), caps: caps).tabs == [.departures, .arrivals, .platforms])
        // A TfL stop never has an Arrivals tab, and an asked-for tab it lacks falls back.
        #expect(model(.loaded(d), nr: false, caps: caps, tab: .arrivals).selectedTab == .departures)
    }

    @Test func arrivalsRowsSayWhereFromAndTerminating() throws {
        let m = model(.loaded(data(try goldenBoard("board-rail-arrivals"))), tab: .departures)
        #expect(m.rows.first?.origin?.text() == "From London Cannon Street")
        #expect(m.rows.contains { $0.terminus?.text() == "Terminates here" })
    }

    @Test func tflDirectionsOfficialOrEstimated() throws {
        let m = model(.loaded(data(try goldenBoard("board-tfl"), source: .liveTfL)), nr: false)
        // The sign word as printed (regular); with no sign, the broker's worked-out heading (italic "NB").
        #expect(m.rows.map { $0.direction?.text() } == ["Eastbound", "Westbound", "NB"])
        #expect(m.rows.map { $0.direction?.headingPoint } == [nil, nil, .n])
        // TfL gives predictions, not a timetable: no "On time" is invented.
        #expect(m.rows.allSatisfy { $0.status == nil && !$0.isDelayed })
        let label = m.rows[0].spokenLabel(now: fixtureNow, source: try #require(m.sourceLine(now: fixtureNow)))
        #expect(label.contains("in ") || label.contains("Due"))
        #expect(m.sourceLine(now: fixtureNow)?.text() == "Live · TfL · 30\u{00A0}s\u{00A0}ago", "the data's age, never the clock (R43)")
        #expect(m.messages.first?.value.contains("lift") == true)
    }

    @Test func filtersAndPlatformGroups() throws {
        let m = model(.loaded(data(try goldenBoard("board-rail"))))
        #expect(m.filters == [.all, .platform("1"), .platform("2"), .operatorName("Southeastern"), .operatorName("Thameslink")])
        #expect(model(.loaded(data(try goldenBoard("board-rail"))), filter: .platform("2")).rows.count == 1)
        #expect(m.platformGroups.map(\.platform.value) == ["1", "2", "-"])
        #expect(m.platformGroups[0].heading.text() == "Platform 1 · next: London Cannon Street")
        #expect(m.platformGroups[0].direction?.text() == "WB" && m.platformGroups[0].direction?.headingPoint == .w)
        #expect(m.platformGroups[0].spoken() == "Platform 1, next train to London Cannon Street, heading west, worked out by the app")
    }

    @Test func statesSayWhatIsWrong() throws {
        let d = data(try goldenBoard("board-rail"))
        #expect(model(.loading).stateLine(now: fixtureNow)?.text() == "Loading…")

        let live = model(.loaded(d))
        #expect(live.stateLine(now: fixtureNow) == nil)
        #expect(live.updated(now: fixtureNow)?.text() == "Updated 30\u{00A0}s")
        #expect(live.updated(now: fixtureNow)?.text(.spoken) == "Updated 30 seconds ago")

        let stale = model(.stale(d, age: .seconds(120)))
        #expect(stale.stateLine(now: fixtureNow.addingTimeInterval(90))?.text() == "Updated 2\u{00A0}min\u{00A0}ago")
        #expect(stale.rows.count == 5) // old data stays, marked

        let offline = model(.offline(lastGood: d, since: fetched))
        #expect(offline.stateLine(now: fixtureNow)?.text() == "Offline · last updated 08:00")
        #expect(offline.rows.count == 5 && offline.sourceLine(now: fixtureNow) == nil)

        #expect(model(.failed(Reason("upstream"))).stateLine(now: fixtureNow)?.text() == "Couldn't reach National Rail")
        // Offline with nothing ever loaded: no "last updated" time is claimed.
        #expect(model(.offline(lastGood: nil, since: fetched)).stateLine(now: fixtureNow)?.text() == "Offline · nothing loaded yet")
        #expect(model(.failed(Reason("upstream")), nr: false).stateLine(now: fixtureNow)?.text() == "Couldn't reach TfL")
    }

    @Test func servicesUnavailableAndEmpty() throws {
        let json = #"{"board":"departures","generatedAt":"2026-10-12T08:00:00+01:00","rows":[],"messages":[],"servicesUnavailable":true}"#
        let none = try JSONDecoder().decode(BoardWire.self, from: Data(json.utf8))
        #expect(model(.loaded(data(none))).stateLine(now: fixtureNow)?.text() == "No National Rail information for this station right now")
        let emptyJSON = #"{"board":"departures","generatedAt":"2026-10-12T08:00:00+01:00","rows":[],"messages":[]}"#
        let empty = try JSONDecoder().decode(BoardWire.self, from: Data(emptyJSON.utf8))
        #expect(model(.loaded(data(empty))).stateLine(now: fixtureNow)?.text() == "No departures in the next hour")
    }

    @Test func platformChangeShows() throws {
        // The fixture's first row is at platform 1, so the change it shows is the one that moved it to 1.
        let change = PlatformChange(from: "4", to: "1", seenAt: fetched)
        let m = model(.loaded(data(try goldenBoard("board-rail"), changes: ["202610127100001": change])))
        #expect(m.rows[0].platformChange?.text() == "Now platform 1")
        #expect(m.rows[0].platformChange?.text(.spoken) == "Platform changed to 1")
    }

    // R27 review 1, finding 1: the feed keeps a seen change through a blank poll (memory), but the board draws "Now
    // platform 5" only while the row itself says 5. On a blank row (Darwin withdrew it) it is not drawn as a fact.
    @Test func aKeptChangeIsDrawnOnlyWhileTheRowSaysThatPlatform() throws {
        let board = try goldenBoard("board-rail")
        let blankRow = "202610127100004" // platform "" in the fixture
        let atOne = "202610127100001"    // platform "1"
        let m = model(.loaded(data(board, changes: [
            blankRow: PlatformChange(from: "4", to: "5", seenAt: fetched),
            atOne: PlatformChange(from: "4", to: "5", seenAt: fetched),
        ])))
        let blank = try #require(m.rows.first { $0.serviceId == blankRow })
        #expect(blank.platformChange == nil, "a blank platform drawn as 'Now platform 5'")
        let other = try #require(m.rows.first { $0.serviceId == atOne })
        #expect(other.platformChange == nil, "a row at platform 1 drawn as 'Now platform 5'")
        let back = model(.loaded(data(board, changes: [atOne: PlatformChange(from: "4", to: "1", seenAt: fetched)])))
        #expect(back.rows.first { $0.serviceId == atOne }?.platformChange?.text() == "Now platform 1")
    }

    // Acceptance 4: one row read as time, destination + direction, platform, status, source.
    @Test func voiceOverReadsAWholeRow() throws {
        let m = model(.loaded(data(try goldenBoard("board-rail"))))
        let label = m.rows[0].spokenLabel(now: fixtureNow, source: try #require(m.sourceLine(now: fixtureNow)))
        #expect(label == "08:04, London Cannon Street heading west, worked out by the app, Platform 1, On time, Live from National Rail, data from 30 seconds ago")
        // An open row also reads its calling points.
        let open = m.rows[0].spokenLabel(now: fixtureNow, source: try #require(m.sourceLine(now: fixtureNow)), expanded: true)
        #expect(open.hasSuffix("Calling at Westcombe Park, London Bridge, London Cannon Street"))
    }

    @Test func countdownSaysDueUnderAMinute() throws {
        let row = model(.loaded(data(try goldenBoard("board-rail")))).rows[0]
        #expect(row.countdown(now: row.scheduled.value.addingTimeInterval(-30)).text() == "Due")
        #expect(row.countdown(now: row.scheduled.value.addingTimeInterval(-30)).text(.spoken) == "Due now")
    }

    @Test func watchGetsTheSameRows() throws {
        let d = data(try goldenBoard("board-rail"))
        let w = d.watchDepartures
        #expect(w.count == 5 && w[0].destination == "London Cannon Street" && w[0].serviceId == "202610127100001")
        // No estimate: the Watch shows the timetabled time, as /arrivals always did.
        #expect(w[1].expectedAt == w[1].scheduledAt)
    }
}

@Suite("Labs flags")
@MainActor
struct LabsFlagsTests {
    @Test func launchArgumentTurnsOnWithoutSaving() throws {
        let defaults = try #require(UserDefaults(suiteName: "labs-test-\(UUID())"))
        let flags = LabsFlags(defaults: defaults, launch: DebugLaunch(arguments: ["app", "-labs", "newBoard,newTrip"]))
        #expect(flags.isOn(.newBoard) && flags.isOn(.newTrip) && !flags.isOn(.newPlanner))
        #expect(defaults.stringArray(forKey: "labs.flags") == nil)
        let plain = LabsFlags(defaults: defaults, launch: DebugLaunch(arguments: ["app"]))
        #expect(plain.isOn(.newBoard) && plain.isOn(.newTrip), "Change 222: New Board and New Trip are on by default")
        plain.set(.newBoard, on: true)
        #expect(plain.isOn(.newBoard) && defaults.stringArray(forKey: "labs.flags") == ["newBoard"])
        plain.set(.newBoard, on: false)
        #expect(!plain.isOn(.newBoard))
    }
}

@Suite("Board store")
@MainActor
struct BoardStoreTests {
    /// Waits up to 10 s for `condition`, and fails loudly if it never holds (ledger R34: a 2 s silent give-up
    /// made these tests fail at random on a busy Mac).
    func waitFor(_ condition: () -> Bool, sourceLocation: SourceLocation = #_sourceLocation) async throws {
        for _ in 0..<2000 where !condition() { try await Task.sleep(for: .milliseconds(5)) }
        if !condition() { Issue.record("waitFor timed out after 10 s", sourceLocation: sourceLocation) }
    }

    @Test func liveBoardTabsFiltersAndRows() async throws {
        let caps = BrokerStatus(status: "ok", apiVersion: "1", capabilities: [.arrivals, .board, .arrivalsBoard])
        let p = StubProvider(boards: [.departures: try goldenBoard("board-rail"), .arrivals: try goldenBoard("board-rail-arrivals")], caps: caps)
        let store = BoardStore(hub: BoardFeedHub(provider: p, now: { Date() }), provider: p, stationID: "CTN", stationName: "Charlton", modes: nil, gazetteer: StationGazetteer.bundled, now: { Date() })
        var watched: [String] = []
        store.onLiveBoard = { _, name in watched.append(name) }
        store.start()
        try await waitFor { store.model.rows.count == 5 && store.model.tabs.contains(.arrivals) }
        #expect(store.model.rows.count == 5 && watched == ["Charlton"])
        #expect(store.model.tabs == [.departures, .arrivals, .platforms])

        store.send(.setFilter(.platform("2")))
        #expect(store.model.rows.count == 1)
        store.send(.selectRow(id: "202610127100001"))
        #expect(store.model.expandedRowID == nil) // filtered out
        store.send(.setFilter(.all))
        store.send(.selectRow(id: "202610127100001"))
        #expect(store.model.expandedRowID == "202610127100001")
        store.send(.selectRow(id: "202610127100001"))
        #expect(store.model.expandedRowID == nil)

        store.send(.selectTab(.arrivals))
        try await waitFor { store.model.rows.contains { $0.origin != nil } }
        #expect(store.model.selectedTab == .arrivals && store.model.rows.count == 2)
        #expect(await p.requests.contains { $0.kind == .arrivals })
        // The Watch is sent departures only, never an arrivals board.
        #expect(watched == ["Charlton"])
        store.stop()
    }

    @Test func arrivalsTabIgnoredWithoutTheCapability() async throws {
        let p = StubProvider(boards: [.departures: try goldenBoard("board-rail")], caps: .baseline)
        let store = BoardStore(hub: BoardFeedHub(provider: p, now: { Date() }), provider: p, stationID: "CTN", stationName: "Charlton", modes: nil, gazetteer: StationGazetteer.bundled, now: { Date() })
        store.start()
        try await waitFor { store.model.rows.count == 5 }
        store.send(.selectTab(.arrivals))
        #expect(store.model.selectedTab == .departures && store.model.rows.count == 5)
        #expect(await !p.requests.contains { $0.kind == .arrivals })
        store.stop()
    }

    @Test func searchGoesUp() {
        let p = StubProvider(boards: [:], caps: .baseline)
        let store = BoardStore(hub: BoardFeedHub(provider: p, now: { Date() }), provider: p, stationID: "CTN", stationName: "Charlton", modes: nil, gazetteer: StationGazetteer.bundled, now: { Date() })
        var searched = false
        store.onSearch = { searched = true }
        store.send(.search)
        #expect(searched)
    }
}

// R24 (cycle 1 PR-A2): a time with no UTC offset is London local time; a board whose every row is unreadable is an
// error, never "No departures in the next hour".
@Suite("Board model: unreadable rows (R24)")
struct BoardUnreadableRowsTests {
    private func wire(_ rows: [String]) throws -> BoardWire {
        let json = #"{"board":"departures","generatedAt":"2026-10-14T08:00:00+01:00","rows":[\#(rows.joined(separator: ","))],"messages":[]}"#
        return try JSONDecoder().decode(BoardWire.self, from: Data(json.utf8))
    }

    private func row(scheduled: String, expected: String = "") -> String {
        #"{"line":"Thameslink","mode":"national-rail","platform":"2","destination":"Luton","expectedAt":"\#(expected)","scheduledAt":"\#(scheduled)","secondsToArrive":240,"status":"Delayed","serviceId":"S1"}"#
    }

    @Test func aTimeWithNoOffsetKeepsTheRow() throws {
        let b = try wire([row(scheduled: "2026-10-14T08:13:00", expected: "2026-10-14T08:15:00")])
        let m = model(.loaded(data(b)))
        let only = try #require(m.rows.first)
        #expect(m.rows.count == 1 && only.status?.text() == "Exp 08:15")
    }

    @Test func aRowWithOnlyAnExpectedTimeIsKept() throws {
        let m = model(.loaded(data(try wire([row(scheduled: "", expected: "2026-10-14T08:15:00+01:00")]))))
        #expect(m.rows.count == 1)
    }

    @Test func aBoardWhoseEveryRowIsUnreadableIsNotEmpty() throws {
        let b = try wire([row(scheduled: "half past eight"), row(scheduled: "")])
        let m = model(.loaded(data(b)))
        guard case .failed = m.content else { Issue.record("read as \(m.content)"); return }
        #expect(m.stateLine(now: fixtureNow)?.text() != "No departures in the next hour")
    }

    @Test func aGenuinelyEmptyBoardStillSaysSo() throws {
        let m = model(.loaded(data(try wire([]))))
        #expect(m.stateLine(now: fixtureNow)?.text() == "No departures in the next hour")
    }

    // KJ / P1-C-1: a board the broker could not answer for this stop (`stopStatus: "noSource"`, e.g. a TfL 910G id for a rail
    // station asked without contract 2) is never "No departures in the next hour" (a wrong answer shown as right).
    @Test func aStopWithNoSourceIsNeverNoDepartures() throws {
        let json = #"{"board":"departures","generatedAt":"2026-10-12T08:00:00+01:00","rows":[],"messages":[],"stopStatus":"noSource"}"#
        let b = try JSONDecoder().decode(BoardWire.self, from: Data(json.utf8))
        #expect(b.stopStatus == "noSource")
        let m = model(.loaded(data(b)))
        #expect(m.rows.isEmpty)
        #expect(m.stateLine(now: fixtureNow)?.text() == "Can't show departures for this stop")
        #expect(m.stateLine(now: fixtureNow)?.text() != "No departures in the next hour")
        // The same answer from an arrivals board.
        let arr = try JSONDecoder().decode(BoardWire.self, from: Data(json.replacingOccurrences(of: "\"departures\"", with: "\"arrivals\"").utf8))
        #expect(model(.loaded(data(arr))).stateLine(now: fixtureNow)?.text() == "Can't show departures for this stop")
    }

    @Test func aLiveEmptyBoardWithAStopStatusStillSaysNoDepartures() throws {
        let json = #"{"board":"departures","generatedAt":"2026-10-12T08:00:00+01:00","rows":[],"messages":[],"stopStatus":"live","servedAs":"CTN","missingModes":[]}"#
        let b = try JSONDecoder().decode(BoardWire.self, from: Data(json.utf8))
        #expect(b.stopStatus == "live" && b.servedAs == "CTN")
        #expect(model(.loaded(data(b))).stateLine(now: fixtureNow)?.text() == "No departures in the next hour")
    }

    @Test func aBadStopStatusIsReadAsAbsent() throws {
        let json = #"{"board":"departures","generatedAt":"2026-10-12T08:00:00+01:00","rows":[],"messages":[],"stopStatus":7,"servedAs":[1],"missingModes":"x"}"#
        let b = try JSONDecoder().decode(BoardWire.self, from: Data(json.utf8))
        #expect(b.stopStatus == nil && b.servedAs == nil && b.missingModes == nil)
    }

    // A noSource board that still carries rows shows the rows (the broker had something).
    @Test func noSourceWithRowsStillShowsTheRows() throws {
        let json = try String(contentsOf: TestFixtures.core("broker/board-rail.json"), encoding: .utf8)
        let patched = json.replacingOccurrences(of: "{", with: #"{"stopStatus":"noSource","#, range: json.range(of: "{"))
        let b = try JSONDecoder().decode(BoardWire.self, from: Data(patched.utf8))
        #expect(model(.loaded(data(b))).rows.count == 5)
    }

    // KJ2 (review finding 2): a 910G board under contract 2 can be "live" and empty while the broker lists a mode it could not
    // get an answer for (the Darwin call failed, or there is no rail key). The empty list is not the whole answer.
    @Test func aLiveEmptyBoardWithAMissingModeIsNeverNoDepartures() throws {
        let json = #"{"board":"departures","generatedAt":"2026-10-12T08:00:00+01:00","rows":[],"messages":[],"stopStatus":"live","servedAs":"CRY","missingModes":["national-rail"]}"#
        let b = try JSONDecoder().decode(BoardWire.self, from: Data(json.utf8))
        let line = model(.loaded(data(b))).stateLine(now: fixtureNow)?.text()
        #expect(line != "No departures in the next hour")
        #expect(line == "Can't show departures for this stop")
    }

    // Rows that did arrive are shown even when a mode is missing.
    @Test func aMissingModeWithRowsStillShowsTheRows() throws {
        let json = try String(contentsOf: TestFixtures.core("broker/board-rail.json"), encoding: .utf8)
        let patched = json.replacingOccurrences(of: "{", with: #"{"missingModes":["bus"],"#, range: json.range(of: "{"))
        let b = try JSONDecoder().decode(BoardWire.self, from: Data(patched.utf8))
        #expect(model(.loaded(data(b))).rows.count == 5)
    }

    // KJ2 (review finding 3): a compact surface that uses the short wording must not read as an empty board.
    @Test func theNoSourceShortWordingCannotBeReadAsAnEmptyBoard() {
        let short = CopyKey.stateStopNoSource.text(.short)
        #expect(!short.lowercased().contains("departures"), "\(short)")
        #expect(short == "Can't show times")
    }
}
