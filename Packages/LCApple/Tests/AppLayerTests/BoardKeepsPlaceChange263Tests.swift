@testable import Presentation
@testable import Application
@testable import Domain
@testable import Device
import Foundation
import Testing

@testable import LookFeature
@testable import Composition
@testable import TestSupport

// Change 263 (K17, phone check PC2, 19 Oct): the new Board jumped back near the top about a poll after a rider had scrolled
// to the bottom of Nadine Street's bus board (Green Park with a platform filter did the same). Two causes:
//
//  1. The service notices (a slot above the board) and the filter chips arrive after the first board, and rows come and go
//     above the rider. A ScrollView keeps its offset, not what is on screen, so the page grew above the rider and slid
//     their place away. Every row now reports where it sits (`chassisScrollAnchor`) and the keeper puts the offset back so
//     the row at the rider's top edge stays exactly there (`ScrollAnchorKeeper`, the pure rule, tested here).
//  2. A row with no service id and no real vehicle (a tube "000", every DLR train) has an id that carries its `scheduledAt`
//     (R150: a tap on a train that moved on never opens the next one), which for TfL is the expected arrival and moves on
//     every poll. Such a row had nothing stable to hold the rider's place by. The place key (`BoardRowIdentity.scrollKey`,
//     `BoardRowModel.anchorID`) is its line and destination, "#n" for repeats in board order; the id is unchanged.
//
// Failure modes and where each is tested: the place key drifts between polls (the first three tests); a notice, filter row or
// rows arrive or leave above the rider (`aNoticeArrivingAboveKeepsTheRider...`, `rowsLeavingAbove...`); rider at the top
// (`atTheTopNothingIsHeld`); the held row leaves (`theHeldRowLeaves...`); the rider scrolls by other means than a drag
// (`scrollingReHoldsWhatIsAtTheEdge`); a shrink past the page's top (`theCorrectionNeverGoesAboveTheTop`); every board
// template draws its rows as anchors (`everyBoardRowSiteReportsItsPlace`).

private func wire(_ json: String) throws -> BoardWire { try JSONDecoder().decode(BoardWire.self, from: Data(json.utf8)) }

private func row(_ line: String, mode: String, dest: String, at: String, vehicle: String? = nil, platform: String = "Southbound - Platform 2") -> String {
    let v = vehicle.map { #","vehicleId":"\#($0)""# } ?? ""
    return #"{"line":"\#(line)","mode":"\#(mode)","platform":"\#(platform)","destination":"\#(dest)","expectedAt":"\#(at)","scheduledAt":"\#(at)","secondsToArrive":300\#(v)}"#
}

private func board(_ rows: [String]) throws -> BoardWire {
    try wire(#"{"board":"departures","generatedAt":"2026-10-19T13:36:00Z","rows":["# + rows.joined(separator: ",") + #"],"messages":[]}"#)
}

private func ids(_ b: BoardWire) -> [String] { BoardRowIdentity.keyed(b.rows).map(\.id) }
private func keys(_ b: BoardWire) -> [String] { BoardRowIdentity.scrollKeys(b.rows) }

@Suite struct BoardRowIdsAcrossPollsChange263Tests {
    @Test func aTubeRowWithNoVehicleKeepsItsPlaceKeyWhenTfLMovesItsTime() throws {
        // TfL's scheduledAt is its expected arrival: twenty seconds later on the next poll.
        let first = try board([row("Metropolitan", mode: "tube", dest: "Baker Street", at: "2026-10-19T13:41:10Z", vehicle: "000"),
                               row("Metropolitan", mode: "tube", dest: "Aldgate", at: "2026-10-19T13:50:00Z", vehicle: "000")])
        let next = try board([row("Metropolitan", mode: "tube", dest: "Baker Street", at: "2026-10-19T13:41:30Z", vehicle: "000"),
                              row("Metropolitan", mode: "tube", dest: "Aldgate", at: "2026-10-19T13:50:20Z", vehicle: "000")])
        #expect(keys(first) == keys(next))
        #expect(Set(keys(first)).count == 2)
        // The row id still names the departure exactly (R150: a tap on a train that moved on never opens the next one).
        #expect(ids(first) != ids(next))
    }

    @Test func aDLRRowWithNoIdsKeepsItsPlaceKeyAcrossPolls() throws {
        let first = try board([row("DLR", mode: "dlr", dest: "Bank", at: "2026-10-19T13:41:00Z", platform: "1")])
        let next = try board([row("DLR", mode: "dlr", dest: "Bank", at: "2026-10-19T13:41:25Z", platform: "1")])
        #expect(keys(first) == keys(next))
    }

    @Test func repeatsToOneDestinationStayDistinctAndStableInBoardOrder() throws {
        func poll(_ shift: Int) throws -> BoardWire {
            try board((0..<3).map { n in
                row("Jubilee", mode: "tube", dest: "Stratford", at: String(format: "2026-10-19T13:%02d:%02dZ", 40 + n, 10 + shift), vehicle: "000")
            })
        }
        let first = keys(try poll(0)), next = keys(try poll(15))
        #expect(Set(first).count == 3)
        #expect(first == next)
    }

    @Test func aBusKeepsItsKeyByItsVehicle() throws {
        let first = try board([row("486", mode: "bus", dest: "North Greenwich", at: "2026-10-19T13:49:00Z", vehicle: "LTZ1234", platform: "M")])
        let next = try board([row("486", mode: "bus", dest: "North Greenwich", at: "2026-10-19T13:49:40Z", vehicle: "LTZ1234", platform: "M")])
        #expect(keys(first) == keys(next))
        #expect(ids(first) == ids(next))
    }
}

@Suite("Change 263: the board model's place keys across a refresh")
@MainActor
struct BoardModelPlaceKeysChange263Tests {
    @Test func theModelsRowsKeepTheirAnchorIDsWhileTheirIdsMoveWithTheTime() async throws {
        func dlr(_ dest: String, _ at: String) -> String {
            #"{"line":"DLR","mode":"dlr","platform":"3","destination":"\#(dest)","expectedAt":"\#(at)","scheduledAt":"\#(at)","secondsToArrive":300}"#
        }
        let p = StubProvider(boards: [.departures: try board([dlr("Stratford International", "2026-10-12T07:05:00Z"), dlr("Woolwich Arsenal", "2026-10-12T07:10:00Z")])], caps: .baseline)
        let s = BoardStore(hub: BoardFeedHub(provider: p, now: { Date() }), provider: p, stationID: "940GZZDLWHM", stationName: "West Ham", modes: nil, gazetteer: StationGazetteer.bundled, now: { Date() })
        s.start()
        for _ in 0..<2000 where s.model.rows.count != 2 { try await Task.sleep(for: .milliseconds(5)) }
        let before = s.model.rows
        #expect(before.count == 2)
        await p.replaceBoard(.departures, try board([dlr("Stratford International", "2026-10-12T07:05:30Z"), dlr("Woolwich Arsenal", "2026-10-12T07:10:30Z")]))
        await s.refresh()
        for _ in 0..<2000 where s.model.rows.first?.id == before.first?.id { try await Task.sleep(for: .milliseconds(5)) }
        let after = s.model.rows
        #expect(after.map(\.anchorID) == before.map(\.anchorID))
        #expect(Set(after.map(\.anchorID)).count == 2 && after.allSatisfy { !$0.anchorID.isEmpty })
        #expect(after.map(\.id) != before.map(\.id)) // R150's ids are untouched
        s.stop()
    }
}

@Suite struct ScrollAnchorKeeperChange263Tests {
    /// A board of five rows, 100 pt each, starting at 400 (header, tabs and the "now" node above them).
    private func fiveRows(shiftedBy dy: CGFloat = 0) -> [ScrollAnchorRow] {
        (0..<5).map { ScrollAnchorRow(id: "r\($0)", minY: 400 + CGFloat($0) * 100 + dy, maxY: 500 + CGFloat($0) * 100 + dy) }
    }

    @Test func aNoticeArrivingAboveKeepsTheRiderWhereTheyWere() {
        // PC2: scrolled to the bottom of a short board; then three notice cards (640 pt) and a filter row (110 pt) arrive above.
        var k = ScrollAnchorKeeper()
        #expect(k.layout(fiveRows(), offset: 0) == nil)
        k.scrolled(to: 450) // r0 is cut by the edge; the first whole row is r1 (top 500): gap 50
        #expect(k.hold?.id == "r1" && k.hold?.gap == 50)
        let corrected = k.layout(fiveRows(shiftedBy: 750), offset: 450)
        #expect(corrected == 1200)   // r1 is now at 1250: 1250 - 50
        // After it, the rider is holding the same row at the same place.
        #expect(k.hold?.id == "r1" && k.hold?.gap == 50)
    }

    @Test func rowsLeavingAboveMoveTheOffsetUpByTheirHeight() {
        var k = ScrollAnchorKeeper()
        _ = k.layout(fiveRows(), offset: 0)
        k.scrolled(to: 600) // r2 (600) at the edge, gap 0
        let after = (2..<5).map { ScrollAnchorRow(id: "r\($0)", minY: 400 + CGFloat($0 - 2) * 100, maxY: 500 + CGFloat($0 - 2) * 100) }
        #expect(k.layout(after, offset: 600) == 400) // r2 moved to 400
    }

    @Test func rowsArrivingBelowOrNothingChangingDoNotMoveTheRider() {
        var k = ScrollAnchorKeeper()
        _ = k.layout(fiveRows(), offset: 0)
        k.scrolled(to: 500)
        #expect(k.layout(fiveRows(), offset: 500) == nil)
        let more = fiveRows() + [ScrollAnchorRow(id: "r5", minY: 900, maxY: 1000)]
        #expect(k.layout(more, offset: 500) == nil)
    }

    @Test func atTheTopNothingIsHeld() {
        var k = ScrollAnchorKeeper()
        _ = k.layout(fiveRows(), offset: 0)
        #expect(k.hold == nil)
        // A notice arriving while the rider is at the top simply appears: no correction.
        #expect(k.layout(fiveRows(shiftedBy: 640), offset: 0) == nil)
        k.scrolled(to: 0.5)
        #expect(k.hold == nil)
    }

    @Test func theHeldRowLeavesAndTheNextOneTakesItsPlace() {
        var k = ScrollAnchorKeeper()
        _ = k.layout(fiveRows(), offset: 0)
        k.scrolled(to: 640) // r3 (700) at 60 below the edge
        #expect(k.hold?.id == "r3" && k.hold?.gap == 60)
        // r3 leaves the board; r4 moves up into its place.
        let after = [0, 1, 2, 4].enumerated().map { ScrollAnchorRow(id: "r\($0.element)", minY: 400 + CGFloat($0.offset) * 100, maxY: 500 + CGFloat($0.offset) * 100) }
        // r4 is at 700, where r3 was: the rider's 60 pt gap holds without moving anything.
        #expect(k.layout(after, offset: 640) == nil)
        #expect(k.hold?.id == "r4" && k.hold?.gap == 60)
    }

    @Test func theLastRowLeavesAndThePreviousOneIsTheNearestPlace() {
        var k = ScrollAnchorKeeper()
        _ = k.layout(fiveRows(), offset: 0)
        k.scrolled(to: 800) // r4 (800) at the edge
        #expect(k.hold?.id == "r4")
        let after = Array(fiveRows().prefix(4))
        // r3 (700...800) is the nearest: its bottom is where r4's top was.
        #expect(k.layout(after, offset: 800) == nil)
        #expect(k.hold?.id == "r3")
    }

    @Test func aRiderBelowEveryRowHoldsTheLastOne() {
        // The footer is all that is on screen: every row is above the edge.
        var k = ScrollAnchorKeeper()
        _ = k.layout(fiveRows(), offset: 0)
        k.scrolled(to: 950)
        #expect(k.hold?.id == "r4" && k.hold?.gap == -150)
        #expect(k.layout(fiveRows(shiftedBy: 300), offset: 950) == 1250)
    }

    @Test func aRowCutByTheEdgeIsSkippedForTheNextWholeOne() {
        var k = ScrollAnchorKeeper()
        _ = k.layout(fiveRows(), offset: 0)
        k.scrolled(to: 430) // r0 (400...500) is cut by the edge
        #expect(k.hold?.id == "r1" && k.hold?.gap == 70)
    }

    @Test func scrollingReHoldsWhatIsAtTheEdge() {
        // A status-bar tap, VoiceOver or a drag: the rider is somewhere else now, and a later layout must not pull them back.
        var k = ScrollAnchorKeeper()
        _ = k.layout(fiveRows(), offset: 0)
        k.scrolled(to: 700)
        k.scrolled(to: 0)
        #expect(k.hold == nil)
        #expect(k.layout(fiveRows(shiftedBy: 200), offset: 0) == nil)
    }

    @Test func theCorrectionNeverGoesAboveTheTop() {
        var k = ScrollAnchorKeeper()
        _ = k.layout(fiveRows(), offset: 0)
        k.scrolled(to: 420)
        // Everything above shrinks by 900 (more than the offset): the page's top is as far as it goes.
        #expect(k.layout(fiveRows(shiftedBy: -900), offset: 420) == 0)
    }

    @Test func nothingLeftToHoldDoesNothing() {
        var k = ScrollAnchorKeeper()
        _ = k.layout(fiveRows(), offset: 0)
        k.scrolled(to: 600)
        #expect(k.layout([ScrollAnchorRow(id: "x", minY: 400, maxY: 500)], offset: 600) == nil)
        #expect(k.layout([], offset: 600) == nil)
    }
}

@Suite struct BoardRowAnchorSitesChange263Tests {
    private static func source(_ path: String) throws -> String {
        try SourceTree.read((path as NSString).lastPathComponent)  // v4 named a path under the kit's Sources
    }

    @Test func everyBoardRowSiteReportsItsPlace() throws {
        // The Line rail (every piece), the Commuter rows and platform groups (Wayfinder, Convoy and Grid draw them) and the
        // Wireframe test skin. The Traveler template arranges the theme's own slots, so it is covered by these.
        let line = try Self.source("TemplateLine/LineBoardScreen.swift")
        #expect(line.contains(".chassisScrollAnchor(piece.anchorID)"))
        let commuter = try Self.source("TemplateCommuter/CommuterBoardSkins.swift")
        #expect(commuter.contains(".chassisScrollAnchor(r.anchorID)"))
        #expect(commuter.contains(#".chassisScrollAnchor("platform-\(g.id)")"#))
        let wireframe = try Self.source("ThemeWireframe/ThemeWireframe.swift")
        #expect(wireframe.contains(".chassisScrollAnchor(r.anchorID)"))
        #expect(wireframe.contains(#".chassisScrollAnchor("platform-\(g.id)")"#))
    }

    @Test func theChassisScrollWatchesTheAnchors() throws {
        let hosts = try Self.source("CommuterChassis/Theme/ScreenHosts.swift")
        #expect(hosts.contains("ChassisScrollAnchorKey"))
        #expect(hosts.contains(".coordinateSpace(.named(ChassisScrollSpace.name))"))
    }
}
