@testable import Domain
@testable import Application
@testable import Device
@testable import Presentation
@testable import LookFeature
@testable import Composition
@testable import TestSupport
import Foundation
import Testing

// L2 defect A (phone, build 50b31515, 25 Oct): on the West Ham board (`HUBWEH`, replayed corpus), a tap on a row whose
// line is "Central" or "Jubilee" opened nothing (no trip, no question, no message), while the same rows renamed
// "Hammersmith & City" opened a trip. The bisect on the phone changed only the row's line name (status/L2-A-diagnosis.md,
// corpora x3/x7/x9). The first suite feeds those exact board bodies through the real provider over `ReplayTransport`, the
// `BoardStore` and the trip bridge: every row tap reaches `onOpenDeparture`, and the request starts a trip (or asks first),
// whatever the line. So the tap was lost before the store: in the Commuter template the row's plain-style Button had no
// content shape, so only its drawn text and line plate took a touch. The row's middle (where a finger, or WDA's tap at the
// element's centre, lands) is blank beside a short plate ("Central", 102 pt) and covered by a long one ("Hammersmith &
// City", 259 pt, phone WDA trees). The second suite holds every board row skin to a whole-row hit area.

enum L2ARows {
    static func row(_ line: String, _ destination: String, _ at: String, _ seconds: Int, _ vehicle: String) -> String {
        #"{"line":"\#(line)","mode":"tube","platform":"","direction":"","destination":"\#(destination)","expectedAt":"\#(at)","scheduledAt":"\#(at)","secondsToArrive":\#(seconds),"vehicleId":"\#(vehicle)"}"#
    }

    static func board(_ rows: [String]) -> String {
        #"{"board":"departures","generatedAt":"2026-10-13T15:26:31Z","rows":["# + rows.joined(separator: ",") + "]}"
    }

    /// x7: the Jubilee rows with the line renamed "Central" (as recorded, line field edited only).
    static func central(_ line: String = "Central") -> String {
        board([row(line, "Stanmore Underground Station", "2026-10-13T15:21:18Z", 0, "350"),
               row(line, "Stanmore Underground Station", "2026-10-13T15:30:18Z", 181, "ZZ00ZZZ")])
    }

    /// The H&C corpus board as recorded at West Ham.
    static let hammersmith = board([
        row("Hammersmith & City", "Barking Underground Station", "2026-10-13T15:29:26Z", 129, "270"),
        row("Hammersmith & City", "Barking Underground Station", "2026-10-13T15:38:26Z", 669, "ZZ00ZZZ"),
    ])

    /// x9: one H&C row and one Central row on the same board.
    static let mixed = board([
        row("Hammersmith & City", "Barking Underground Station", "2026-10-13T15:29:26Z", 129, "270"),
        row("Central", "Stanmore Underground Station", "2026-10-13T15:30:18Z", 181, "ZZ00ZZZ"),
    ])

    static let recordedAt = DepartureFormatting.date(fromISO8601: "2026-10-13T15:26:31Z") ?? .distantPast

    /// The app's own provider over the recorded answer, as `-replay` builds it.
    static func provider(board json: String) -> BrokerProvider {
        let replay = ReplayTransport([
            ReplayTransport.Recording(path: "/v1/stations/HUBWEH/board", json: json),
            ReplayTransport.Recording(path: "/v1/lines/status",
                                      json: #"[{"lineId":"hammersmith & city","lineName":"Hammersmith & City","severity":10,"severityDescription":"Good Service","reason":"","isGoodService":true}]"#),
        ])
        let base = URL(string: "https://broker.test") ?? URL(fileURLWithPath: "/")
        return BrokerProvider(endpoint: BrokerEndpoint(baseURL: base, apiKeyHeader: "X-Test", apiKey: "test"), transport: replay,
                              now: { recordedAt })
    }

    /// What `ContentView.openBoardDeparture` passes as the line id (`LineColors.tflLineID`, app target).
    static func lineID(_ name: String) -> String? {
        ["central": "central", "jubilee": "jubilee", "hammersmith & city": "hammersmith-city"][name.lowercased()]
    }
}

@MainActor
private func waitUntil(_ condition: () -> Bool, sourceLocation: SourceLocation = #_sourceLocation) async throws {
    for _ in 0..<2000 where !condition() { try await Task.sleep(for: .milliseconds(5)) }
    if !condition() { Issue.record("timed out after 10 s", sourceLocation: sourceLocation) }
}

@MainActor
@Suite struct BoardRowTapLineNameL2ATests {
    /// The board as the app makes it for `-qaBoardId HUBWEH -qaBoardName "West Ham" -qaBoardMode tube`.
    func board(_ json: String) -> BoardStore {
        let p = L2ARows.provider(board: json)
        return BoardStore(hub: BoardFeedHub(provider: p, now: { Date() }), provider: p, stationID: "HUBWEH", stationName: "West Ham", modes: "tube", gazetteer: StationGazetteer.bundled, now: { Date() })
    }

    @Test(arguments: [L2ARows.central(), L2ARows.central("Jubilee"), L2ARows.hammersmith, L2ARows.mixed])
    func everyRowTapReachesTheOpenHandler(json: String) async throws {
        let s = board(json)
        var opened: [BoardOpenRequest] = []
        s.onOpenDeparture = { opened.append($0) }
        s.start()
        try await waitUntil { s.model.rows.count == 2 }
        let ids = s.model.rows.map(\.id)
        for (n, id) in ids.enumerated() {
            s.send(.openRow(id: id))
            #expect(opened.count == n + 1, "tap on \(id) reached nothing (rows \(ids))")
        }
        s.stop()
    }

    @Test(arguments: [L2ARows.central(), L2ARows.central("Jubilee"), L2ARows.hammersmith, L2ARows.mixed])
    func everyRowTapStartsATripThroughTheBridge(json: String) async throws {
        let s = board(json)
        let session = ScriptedTripSession()
        let root = TripRoot(session: { session }, lock: AppLock(locked: false), isEnabled: { true }, now: { Date() })
        var outcomes: [TripBridgeOutcome] = []
        s.onOpenDeparture = { r in
            outcomes.append(root.bridge.trackFromBoard(station: Station(id: r.stationID, name: r.stationName), departure: r.departure,
                                                       lineID: L2ARows.lineID(r.departure.line), direction: r.direction))
            session.end()
            root.dismissStartFailed()
        }
        s.start()
        try await waitUntil { s.model.rows.count == 2 }
        for row in s.model.rows { s.send(.openRow(id: row.id)) }
        #expect(outcomes == [.started, .started], "rows \(s.model.rows.map(\.id))")
        #expect(session.started.map { $0.plan.legs.count } == [1, 1])
        s.stop()
    }

    /// x9: an H&C trip running; a tap on the Central row asks "End this trip?" first, as a tap on the H&C row does.
    @Test func aRunningTripIsAskedAboutForEveryRow() async throws {
        let s = board(L2ARows.mixed)
        let session = ScriptedTripSession(TripFixtures.make(.onBoard))
        let root = TripRoot(session: { session }, lock: AppLock(locked: false), isEnabled: { true }, now: { Date() })
        var outcomes: [String: TripBridgeOutcome] = [:]
        s.onOpenDeparture = { r in
            outcomes[r.departure.line] = root.bridge.trackFromBoard(
                station: Station(id: r.stationID, name: r.stationName), departure: r.departure,
                lineID: L2ARows.lineID(r.departure.line), direction: r.direction)
            root.keepCurrentTrip()
        }
        s.start()
        try await waitUntil { s.model.rows.count == 2 }
        for row in s.model.rows { s.send(.openRow(id: row.id)) }
        #expect(outcomes["Central"] == .awaitingReplacementConfirm, "\(outcomes)")
        #expect(outcomes["Hammersmith & City"] == .awaitingReplacementConfirm, "\(outcomes)")
        s.stop()
    }
}

/// L2-A: a departure row is tappable across its whole width and height in every skin, never only where it draws text or
/// a line plate (a plain-style Button takes touches only on its label's drawn content unless the label has a content
/// shape; a row with a short line name then had a dead middle).
@Suite struct BoardRowWholeRowHitAreaL2ATests {
    /// Every package source (v4: the kit's Sources) that opens a row from a Button (`Button { ... r.tapIntent) }`), found,
    /// not listed, by its path under its package's Sources.
    static func rowButtonFiles() throws -> [String] {
        var found: [String] = []
        for url in try SourceTree.kitSwiftFiles() {
            let text = try String(contentsOf: url, encoding: .utf8)
            if text.contains("send(r.tapIntent) } label:") { found.append(SourceTree.targetRelative(url)) }
        }
        return found.sorted()
    }

    @Test func everyRowButtonsLabelIsHittableAcrossTheRow() throws {
        let files = try Self.rowButtonFiles()
        #expect(Set(files).isSuperset(of: ["TemplateCommuter/CommuterBoardSkins.swift", "TemplateLine/LineBoardScreen.swift",
                                           "ThemeWireframe/ThemeWireframe.swift"]), "\(files)")
        for f in files {
            let text = try SourceTree.read(f)
            var rest = Substring(text)
            while let open = rest.range(of: "send(r.tapIntent) } label:") {
                // The label runs from the action to the Button's own style.
                let after = rest[open.upperBound...]
                let end = after.range(of: ".buttonStyle(")?.lowerBound ?? after.endIndex
                let label = after[..<end]
                #expect(label.contains(".contentShape(Rectangle())"), "\(f): a row Button's label has no whole-row content shape")
                rest = after[end...]
            }
        }
    }
}
