@testable import Presentation
@testable import Application
@testable import Domain
@testable import Device
@testable import LookFeature
@testable import Composition
@testable import TestSupport
import Foundation
import SwiftUI
import Testing

// Change 167, R89 (renderers, Back, lock): a tap on a departure row follows the vehicle (every skin sends
// `BoardRowModel.tapIntent`), the small "Stops" control only expands the row, a trip started from a new-Board row that
// the rider leaves with Back before boarding ends (no session, no pill), and while the app is locked neither responds.

@MainActor
private func lockedRoot(_ session: ScriptedTripSession, locked: Bool = false) -> TripRoot {
    TripRoot(session: { session }, lock: AppLock(locked: locked), isEnabled: { true }, now: { Date() })
}

private let nadine = Station(id: "490010146N", name: "Nadine Street", lat: 51.4846, lon: 0.0390)

private func busRow() -> Departure {
    Departure(line: "486", mode: "bus", platform: "M", direction: "Northbound", destination: "North Greenwich",
              expectedAt: "2026-10-14T08:13:00Z", scheduledAt: "2026-10-14T08:12:00Z", secondsToArrive: 480,
              operatorName: nil, status: nil, vehicleId: "YX61DPF", serviceId: nil)
}

@Suite("R89: row tap and Stops")
@MainActor
struct BoardRowTapTests {
    @Test func aTapOpensTheRowsOwnVehicle() throws {
        let rail = model(.loaded(data(try goldenBoard("board-rail")))).rows
        #expect(rail.map(\.tapIntent) == rail.map { Intent.openRow(id: $0.id) })
        let hub = model(.loaded(data(try goldenBoard("board-hub"), source: .liveTfL)), nr: false).rows
        #expect(hub.allSatisfy { $0.tapIntent == .openRow(id: $0.id) }, "a DLR row too: it is followed by the held tracker")
    }

    @Test func stopsOnlyExpandsAndOnlyForARowWithCallingPoints() throws {
        let rows = model(.loaded(data(try goldenBoard("board-rail")))).rows
        let withCalls = try #require(rows.first { !$0.callingPoints.isEmpty })
        #expect(StopsControl.isShown(for: withCalls) && StopsControl.intent(for: withCalls) == .selectRow(id: withCalls.id))
        #expect(rows.filter { $0.callingPoints.isEmpty }.allSatisfy { !StopsControl.isShown(for: $0) })
        #expect(StopsControl.spokenLabel(expanded: false) == "Show calling points")
        #expect(StopsControl.spokenLabel(expanded: true) == "Hide calling points")
        #expect(Phrase(.boardStops).text(.short) == "Stops")
    }

    @Test func tappingTheRowOpensAndStopsOnlyExpands() async throws {
        let p = StubProvider(boards: [.departures: try goldenBoard("board-rail")], caps: .baseline)
        let s = BoardStore(hub: BoardFeedHub(provider: p, now: { Date() }), provider: p, stationID: "CTN", stationName: "Charlton", modes: nil, gazetteer: StationGazetteer.bundled, now: { Date() })
        var opened: [BoardOpenRequest] = []
        s.onOpenDeparture = { opened.append($0) }
        s.start()
        for _ in 0..<2000 where s.model.rows.count != 5 { try await Task.sleep(for: .milliseconds(5)) }
        let row = try #require(s.model.rows.first { !$0.callingPoints.isEmpty })

        s.send(StopsControl.intent(for: row))
        #expect(s.model.expandedRowID == row.id && opened.isEmpty, "Stops expands the calling points and starts nothing")
        s.send(StopsControl.intent(for: row))
        #expect(s.model.expandedRowID == nil && opened.isEmpty)

        s.send(row.tapIntent)
        #expect(opened.count == 1 && opened.first?.departure.serviceId == row.serviceId)
        #expect(s.model.expandedRowID == nil, "a tap follows; it does not also expand")
        s.stop()
    }

    @Test func everySkinSendsTheRowsTapIntent() throws {
        // The four renderers share `tapIntent` and `StopsControl`; none sends `.selectRow` for a row tap by itself.
        let sources = SourceTree.package("LCApple").appendingPathComponent("Sources")   // rk: shared locator
        // The list is found, not written out, so a new theme or template cannot slip past (Change 156: Grid's skin
        // was missed by a fixed list). A file draws departure rows if it loops over `m.rows` or sends a row intent.
        let known = ["Presentation/Board/BoardChassisView.swift", "TemplateCommuter/CommuterBoardSkins.swift",
                     "ThemeWireframe/ThemeWireframe.swift", "TemplateLine/LineBoardScreen.swift"]
        let dirs = try FileManager.default.contentsOfDirectory(atPath: sources.path)
            .filter { $0.hasPrefix("Theme") || $0.hasPrefix("Template") }
        var found = Set(["Presentation/Board/BoardChassisView.swift"])
        for d in dirs {
            let walk = FileManager.default.enumerator(atPath: sources.appendingPathComponent(d).path)
            while let rel = walk?.nextObject() as? String {
                guard rel.hasSuffix(".swift") else { continue }
                let text = try String(contentsOf: sources.appendingPathComponent(d).appendingPathComponent(rel), encoding: .utf8)
                if text.contains("ForEach(m.rows)") || text.contains("tapIntent") || text.contains("send(.selectRow(") {
                    found.insert("\(d)/\(rel)")
                }
            }
        }
        #expect(found.isSuperset(of: known), "row skins not found: \(Set(known).subtracting(found).sorted())")
        for f in found.sorted() {
            let text = try String(contentsOf: sources.appendingPathComponent(f), encoding: .utf8)
            #expect(text.contains("tapIntent"), "\(f) does not send the row's tap intent")
            #expect(text.contains("StopsControl("), "\(f) has no Stops control")
            #expect(!text.contains("send(.selectRow(id: r.id))"), "\(f) still sends selectRow for a row tap")
        }
    }
}

@Suite("R89: Stops tap target")
@MainActor
struct StopsTapTargetTests {
    @Test func theTapTargetIsAtLeast44By44() throws {
        let row = try #require(model(.loaded(data(try goldenBoard("board-rail")))).rows.first { !$0.callingPoints.isEmpty })
        for expanded in [false, true] {
            let control = StopsControl(row: row, expanded: expanded, font: .footnote, color: .primary, send: { _ in })
            var size = CGSize.zero
            ImageRenderer(content: control).render { s, _ in size = s }
            #expect(size.width >= 44 && size.height >= 44, "expanded \(expanded): \(size)")
        }
    }
}

@Suite("R89: Back before I'm on, and the lock")
@MainActor
struct BoardTripBackAndLockTests {
    @Test func backBeforeBoardingEndsATripStartedFromTheBoard() {
        let session = ScriptedTripSession()
        let root = lockedRoot(session)
        #expect(root.bridge.trackFromBoard(station: nadine, departure: busRow(), lineID: "486") == .started)
        #expect(root.isTripOpen && session.current?.phase == .atStop)
        root.closeTripScreen()
        #expect(session.endCalls == 1 && session.current == nil, "nothing left following the vehicle")
        #expect(!root.isTripOpen && root.pillPresentation == nil && !root.suppressesLegacyTracking)
    }

    @Test func leavingWithoutBackEndsItToo() {
        let session = ScriptedTripSession()
        let root = lockedRoot(session)
        _ = root.bridge.trackFromBoard(station: nadine, departure: busRow(), lineID: "486")
        root.riderLeftTrip() // a tab switch, or the screen going away
        #expect(session.endCalls == 1 && session.current == nil && root.pillPresentation == nil && !root.isTripOpen)
        root.riderLeftTrip()
        root.closeTripScreen()
        #expect(session.endCalls == 1, "ending twice is a no-op")
    }

    @Test func leavingWithoutBackKeepsATripOnBoardOrFromAnotherOrigin() {
        let onBoard = ScriptedTripSession()
        let a = lockedRoot(onBoard)
        _ = a.bridge.trackFromBoard(station: nadine, departure: busRow(), lineID: "486")
        onBoard.current = TripFixtures.make(.onBoard)
        a.riderLeftTrip()
        #expect(onBoard.endCalls == 0 && onBoard.current != nil)

        let legacy = ScriptedTripSession()
        let b = lockedRoot(legacy)
        _ = b.bridge.track(station: nadine, departure: busRow(), lineID: "486")
        b.riderLeftTrip()
        #expect(legacy.endCalls == 0 && legacy.current != nil)
    }

    @Test func leavingWithoutBackWhileLockedDoesNothing() {
        let session = ScriptedTripSession()
        let root = lockedRoot(session)
        _ = root.bridge.trackFromBoard(station: nadine, departure: busRow(), lineID: "486")
        root.lock.lock()
        root.riderLeftTrip()
        #expect(session.endCalls == 0 && session.current != nil)
        root.lock.unlock()
        root.riderLeftTrip()
        #expect(session.endCalls == 1)
    }

    @Test func theDismissIntentLeavesTheSameWay() {
        let session = ScriptedTripSession()
        let root = lockedRoot(session)
        _ = root.bridge.trackFromBoard(station: nadine, departure: busRow(), lineID: "486")
        #expect(root.send(.dismiss))
        #expect(session.endCalls == 1 && session.current == nil && root.pillPresentation == nil)
    }

    @Test func backAfterImOnKeepsTheTrip() {
        let session = ScriptedTripSession()
        let root = lockedRoot(session)
        _ = root.bridge.trackFromBoard(station: nadine, departure: busRow(), lineID: "486")
        session.current = TripFixtures.make(.onBoard) // the rider said "I'm on"
        root.closeTripScreen()
        #expect(session.endCalls == 0 && session.current != nil && !root.isTripOpen)
        #expect(root.pillPresentation != nil, "on board: the pill takes over, exactly as today")
        // Leaving a second time, or coming back later, still keeps it.
        _ = root.send(.trip(.openTrip))
        root.closeTripScreen()
        #expect(session.endCalls == 0 && session.current != nil)
    }

    /// Re-review of #221: leaving while on board must not use up the rule. Tap a row → "I'm on" → Back → reopen from the
    /// pill → Undo (not on board again) → Back: the trip must end, not run on with no screen and no pill.
    @Test func undoAfterImOnThenBackStillEndsABoardStartedTrip() {
        let session = ScriptedTripSession()
        let root = lockedRoot(session)
        _ = root.bridge.trackFromBoard(station: nadine, departure: busRow(), lineID: "486")
        session.current = TripFixtures.make(.onBoard) // "I'm on"
        root.closeTripScreen()
        #expect(session.endCalls == 0 && session.current != nil, "on board: Back keeps it")
        _ = root.send(.trip(.openTrip)) // back in from the pill
        session.current = TripFixtures.make(.atStop) // Undo: not on board any more
        root.closeTripScreen()
        #expect(session.endCalls == 1 && session.current == nil, "Back before boarding again ends it")
        #expect(root.pillPresentation == nil && !root.isTripOpen, "nothing lingers: no pill, no screen")
    }

    @Test func legacyOriginsBehaveAsToday() {
        for track in [true, false] {
            let session = ScriptedTripSession()
            let root = lockedRoot(session)
            if track {
                _ = root.bridge.track(station: nadine, departure: busRow(), lineID: "486")
            } else {
                _ = root.bridge.imOnThis(station: nadine, departure: busRow(), lineID: "486")
            }
            root.closeTripScreen()
            #expect(session.endCalls == 0 && session.current != nil, "legacy origin, track: \(track)")
        }
    }

    @Test func aLaterLegacyStartIsNotEndedByAnEarlierBoardStart() {
        let session = ScriptedTripSession()
        let root = lockedRoot(session)
        _ = root.bridge.trackFromBoard(station: nadine, departure: busRow(), lineID: "486")
        session.current = nil // gone by itself
        _ = root.bridge.track(station: nadine, departure: busRow(), lineID: "486")
        root.closeTripScreen()
        #expect(session.endCalls == 0 && session.current != nil)
    }

    @Test func backWhileLockedDoesNothing() {
        let session = ScriptedTripSession()
        let root = lockedRoot(session)
        _ = root.bridge.trackFromBoard(station: nadine, departure: busRow(), lineID: "486")
        root.lock.lock()
        root.closeTripScreen()
        #expect(session.endCalls == 0 && session.current != nil && root.isTripOpen)
        #expect(!root.send(.dismiss))
    }

    @Test func lockedMeansTheRowAndStopsDoNotRespond() async throws {
        let p = StubProvider(boards: [.departures: try goldenBoard("board-rail")], caps: .baseline)
        let s = BoardStore(hub: BoardFeedHub(provider: p, now: { Date() }), provider: p, stationID: "CTN", stationName: "Charlton", modes: nil, gazetteer: StationGazetteer.bundled, now: { Date() })
        var opened: [BoardOpenRequest] = []
        s.onOpenDeparture = { opened.append($0) }
        var locked = true
        s.isLocked = { locked }
        s.start()
        for _ in 0..<2000 where s.model.rows.count != 5 { try await Task.sleep(for: .milliseconds(5)) }
        let row = try #require(s.model.rows.first { !$0.callingPoints.isEmpty })

        s.send(row.tapIntent)
        s.send(StopsControl.intent(for: row))
        s.send(.openService(serviceId: row.serviceId ?? ""))
        #expect(opened.isEmpty && s.model.expandedRowID == nil, "locked: only scrolling and the hold respond")

        locked = false
        s.send(row.tapIntent)
        s.send(StopsControl.intent(for: row))
        #expect(opened.count == 1 && s.model.expandedRowID == row.id)
        s.stop()
    }

    @Test func theBridgeStartsNothingWhileLocked() {
        let session = ScriptedTripSession()
        let root = lockedRoot(session, locked: true)
        #expect(root.bridge.trackFromBoard(station: nadine, departure: busRow()) == .ignoredWhileLocked)
        #expect(session.started.isEmpty && !root.isTripOpen)
    }
}
