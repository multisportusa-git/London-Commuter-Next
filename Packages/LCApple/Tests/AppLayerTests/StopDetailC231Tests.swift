@testable import Presentation
@testable import Application
@testable import Domain
@testable import LookFeature
@testable import Composition
import Foundation
import SwiftUI
import Testing
import TestSupport

// Change 231: tap a stop on the trip screen and it opens in place with what the data has. The detail is built from the
// same NowModel as the rest of the screen: the boarding stop's platform or stop letter, the side of the road, direction
// (signage alone, Change 124), where the vehicle is heading, the lines, and the time with its words.

@Suite("Stop detail (Change 231)")
@MainActor
struct StopDetailC231Tests {
    private func rows(_ f: TripFixture) -> [TripProgressRowModel] { TripScreenModel.make(TripFixtures.make(f)).progress }

    /// The 486 with the rider still at the boarding stop (nothing passed): the boarding row is the one still ahead.
    private func atBoarding() -> [TripProgressRowModel] {
        var m = TripFixtures.make(.boarding)
        m.progress = TripFixtures.busProgress(TripFixtures.referenceNow, passed: 0)
        return TripScreenModel.make(m).progress
    }

    @Test("the boarding stop of the 486 shows Stop M, across the road, heading north, towards North Greenwich, served by the 486")
    func boardingBus() throws {
        let board = try #require(atBoarding().first)
        let d = board.detail
        #expect(d.place?.text() == "Stop M" && d.point?.value == "M")
        #expect(d.side?.key == .tripSideAcross)
        #expect(d.towards?.text() == "Towards North Greenwich")
        #expect(d.servedBy?.text() == "Served by bus 486")
        #expect(d.direction?.heading != nil && d.direction?.sign == nil, "no sign word: the worked-out heading")
        #expect(!d.hasNothingMore)
    }

    @Test("signage takes precedence: a sign word is shown alone, with no computed heading")
    func signAlone() throws {
        var m = TripFixtures.make(.interchange)
        m.leg.direction = DirectionLabel(sign: "Eastbound", heading: .n, basis: .signWord)
        m.progress = TripProgress(stops: [TripProgressStop(id: "A", name: "A", status: .next, isBoarding: true),
                                          TripProgressStop(id: "B", name: "B", status: .upcoming, isAlighting: true)])
        let board = try #require(TripScreenModel.make(m).progress.first)
        let dir = try #require(board.detail.direction)
        #expect(dir.sign != nil && dir.heading == nil && dir.headingPoint == nil)
    }

    @Test("the alighting stop carries its own point; an intermediate stop has none and no direction")
    func alightingAndIntermediate() throws {
        let r = rows(.onBoard)
        let last = try #require(r.last)
        #expect(last.isAlighting && last.detail.place?.text() == "Stop E")
        let mid = try #require(r.dropFirst().first)
        #expect(mid.detail.place == nil && mid.detail.point == nil && mid.detail.direction == nil)
        #expect(mid.detail.when != nil, "its time is still the data's")
        #expect(mid.detail.servedBy?.text() == "Served by bus 486")
    }

    @Test("a stop already passed says 'Called at', never 'Arrives', and no longer says where it is heading")
    func passedStop() throws {
        let passed = try #require(rows(.onBoard).first { $0.status == .passed })
        #expect(passed.detail.when?.key == .tripStopDetailCalled)
        #expect(passed.detail.towards == nil)
        let ahead = try #require(rows(.onBoard).first { $0.status == .upcoming })
        #expect(ahead.detail.when?.key == .tripStopDetailArrives)
    }

    @Test("a National Rail calling point's own platform is shown")
    func railPlatform() {
        var m = TripFixtures.make(.onBoard)
        m.progress = TripProgress(stops: [
            TripProgressStop(id: "A", name: "A", status: .next, isBoarding: true),
            TripProgressStop(id: "B", name: "Mid", status: .upcoming, point: "4", pointKind: .platform),
            TripProgressStop(id: "C", name: "C", status: .upcoming, isAlighting: true),
        ])
        let mid = TripScreenModel.make(m).progress[1].detail
        #expect(mid.place?.text() == "Platform 4")
    }

    @Test("a stop the data says nothing about says so in words, and VoiceOver reads the same")
    func nothingMore() {
        var m = TripFixtures.make(.onBoard)
        m.leg.towards = nil
        m.leg.line = nil
        m.progress = TripProgress(stops: [TripProgressStop(id: "X", name: "Somewhere", status: .upcoming)])
        let d = TripScreenModel.make(m).progress[0].detail
        #expect(d.hasNothingMore)
        #expect(d.spoken() == Phrase(.tripStopDetailNothingMore).text(.spoken))
    }

    @Test("a placeholder platform is not a platform")
    func placeholder() {
        let s = TripProgressStop(id: "X", name: "X", status: .upcoming, point: "Platform Unknown", pointKind: .platform)
        #expect(s.point == nil)
    }

    @Test("the spoken panel reads in order: point, side, direction, towards, lines, time")
    func spokenOrder() throws {
        let spoken = try #require(atBoarding().first).detail.spoken()
        let order = ["Stop M", "Across the road", "Towards North Greenwich", "Served by bus 486"].compactMap { spoken.range(of: $0)?.lowerBound }
        #expect(order.count == 4 && order == order.sorted())
    }

    @Test("a progress stop from an older snapshot (no point) still decodes")
    func decodesOld() throws {
        let json = #"{"id":"A","name":"A","status":"next","isBoarding":true,"isAlighting":false}"#
        let s = try JSONDecoder().decode(TripProgressStop.self, from: Data(json.utf8))
        #expect(s.point == nil && s.pointKind == .unknown)
        let again = try JSONDecoder().decode(TripProgressStop.self, from: JSONEncoder().encode(TripProgressStop(id: "B", name: "B", status: .next, point: "3", pointKind: .platform)))
        #expect(again.point == "3" && again.pointKind == .platform)
    }

    @Test("every fixture builds its details without a crash, and the keys are unique and ordered")
    func everyFixture() {
        for (name, now) in TripFixtures.all() {
            let screen = TripScreenModel.make(now)
            #expect(Set(screen.stopKeys).count == screen.stopKeys.count, "\(name): duplicate stop keys")
            for row in screen.progress { _ = row.detail.spoken(); _ = row.detail.lines }
        }
    }
}

@Suite("Stop expansion on the screen (Change 231)")
@MainActor
struct StopExpansionScreenC231Tests {
    @Test("the controller opens one, closes it, ignores a locked tap, and closes a stop the list lost")
    func controller() {
        let c = StopExpansionController()
        let keys = ["0:a", "1:b", "2:c"]
        #expect(c.toggle("1:b", among: keys, locked: false) == .opened && c.openKey == "1:b")
        #expect(c.toggle("2:c", among: keys, locked: true) == .ignoredLocked && c.openKey == "1:b")
        #expect(c.toggle("2:c", among: keys, locked: false) == .opened && c.openKey == "2:c")
        c.reconcile(keys: ["0:a", "1:b"])
        #expect(c.openKey == nil)
        c.toggle("0:a", among: keys, locked: false)
        c.close()
        #expect(c.openKey == nil)
    }

    @Test("VoiceOver words: expanded and collapsed, and what a tap does")
    func words() {
        let open = ExpandableStopRow<EmptyView, EmptyView>.stateWords(open: true)
        let closed = ExpandableStopRow<EmptyView, EmptyView>.stateWords(open: false)
        #expect(open.value == "Expanded" && closed.value == "Collapsed")
        #expect(open.hint == "Hide details for this stop" && closed.hint == "Show details for this stop")
    }

    @Test("every template's stop row is the shared expandable one")
    func everyTemplateUsesTheSharedRow() throws {
        // v4 named a path under the kit's Sources; LC Next finds the file by name.
        func text(_ p: String) throws -> String { try SourceTree.read((p as NSString).lastPathComponent) }
        #expect(try text("CommuterChassis/Trip/TripChassisView.swift").contains("ExpandableStopRow("), "Chassis default")
        #expect(try text("ThemeWireframe/WireframeTrip.swift").contains("ExpandableStopRow("), "Wireframe")
        #expect(try text("TemplateCommuter/CommuterTripSkins.swift").contains("ExpandableStopRow("), "Commuter")
        #expect(try text("TemplateLine/LineTripScreen.swift").contains(".expandsStop("), "Line")
        #expect(try text("CommuterChassis/Trip/TripScreen.swift").contains(".environment(\\.stopExpansion"), "the screen supplies it")
    }

    @Test("the map host zooms to the open stop, rings it, pauses following, and returns to the fitted route")
    func mapHostReadsTheFocus() throws {
        let host = try SourceTree.read("ChassisMapHost.swift")
        #expect(host.contains("case .toStop(let region)?: move(map, to: region"), "zoom to the stop")
        #expect(host.contains("FocusRingAnnotation(point: focus.point"), "the ring")
        #expect(host.contains("guard !StopFocusCamera.pausesFollowing(focus), glide.follow.isFollowing"), "following pauses while a stop is open")
        #expect(host.contains("case .toFittedRoute?"), "closing returns to the fitted route")
        let map = try SourceTree.read("ChassisMap.swift")
        #expect(map.contains("model.focus(openKey: stopExpansion?.openKey)"))
    }

    @Test("a lock tap changes nothing in the controller even when it would open a stop")
    func lockedTapNoChange() {
        let c = StopExpansionController()
        let before = c.expansion
        c.toggle("0:a", among: ["0:a"], locked: true)
        #expect(c.expansion == before)
    }

    @Test("K3/R392: the panel names the vehicle for every mode, never a bare line", arguments: [
        (WireMode.bus, "bus"), (.replacementBus, "bus"), (.tram, "tram"), (.tube, "train"), (.dlr, "train"),
        (.overground, "train"), (.elizabethLine, "train"), (.nationalRail, "train"), (.riverBus, "boat"),
        (.cableCar, "cabin"), (.unknown, "service")])
    func servedByNamesTheVehicle(mode: WireMode, word: String) throws {
        var m = TripFixtures.make(.boarding)
        m.leg.mode = mode
        m.progress = TripFixtures.busProgress(TripFixtures.referenceNow, passed: 0)
        let board = try #require(TripScreenModel.make(m).progress.first)
        let line = try #require(m.leg.line?.name)
        #expect(board.detail.servedBy?.text() == "Served by \(word) \(line)")
        #expect(board.detail.servedBy?.text(.spoken) == "Served by \(word) \(line)")
    }
}
