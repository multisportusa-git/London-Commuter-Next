@testable import Domain
import Foundation
import Testing

// Change 227: which lines a board and a trip ride, as TfL's line ids, and the legacy Commute card's safety patch (a
// caution about a part of the line the plan doesn't ride is left off).

private func row(_ line: String, _ mode: String, op: String? = nil) throws -> BoardRowWire {
    var o: [String: Any] = ["line": line, "mode": mode, "platform": "", "destination": "X", "expectedAt": "2026-10-17T08:00:00Z",
                            "scheduledAt": "2026-10-17T08:00:00Z", "secondsToArrive": 60]
    if let op { o["operator"] = op }
    return try JSONDecoder().decode(BoardRowWire.self, from: JSONSerialization.data(withJSONObject: o))
}

@Suite("C227: the rides behind a screen's notices")
struct ServiceNoticeRidesC227Tests {
    @Test func boardRowsNameTfLsLineIds() {
        let id = ServiceNotices.boardLineID
        #expect(id("380", "bus", nil) == "380")
        #expect(id("N89", "bus", nil) == "n89")
        #expect(id("Hammersmith & City", "tube", nil) == "hammersmith-city")
        #expect(id("Waterloo & City", "tube", nil) == "waterloo-city")
        #expect(id("District", "tube", nil) == "district")
        #expect(id("Elizabeth line", "elizabeth-line", nil) == "elizabeth")
        #expect(id("DLR", "dlr", nil) == "dlr")
        #expect(id("Tram", "tram", nil) == "tram")
        #expect(id("Lioness", "overground", nil) == "lioness")
        // TfL retired "london-overground" (2024): its lines have their own ids.
        #expect(id("London Overground", "overground", nil) == nil)
        #expect(id("Southeastern", "national-rail", "Southeastern") == "southeastern")
        #expect(id("x", "national-rail", "Great Western Railway") == "great-western-railway")
        // Darwin's operator names TfL spells otherwise (TfL Line/Mode/national-rail, 17 Oct 2026).
        #expect(id("x", "national-rail", "LNER") == "london-north-eastern-railway")
        #expect(id("x", "national-rail", "Northern") == "northern-rail")
        #expect(id("x", "national-rail", "Elizabeth Line") == "elizabeth")
        #expect(id("x", "national-rail", "West Midlands Railway") == "west-midlands-trains")
        #expect(id("x", "national-rail", "London Northwestern Railway") == "west-midlands-trains")
        #expect(id("x", "national-rail", "London Overground") == nil)
        #expect(id("x", "national-rail", "c2c") == "c2c")
        #expect(id("x", "national-rail", nil) == nil)
        #expect(id("BUS", "replacement-bus", nil) == nil)
        #expect(id("", "bus", nil) == nil)
        #expect(id("a/b", "bus", nil) == nil)
    }

    @Test func onlyNationalRailRowsAreFlaggedAsRailBoardRides() throws {
        let rows = [try row("Southeastern", "national-rail", op: "Southeastern"), try row("380", "bus"), try row("District", "tube")]
        let rides = ServiceNotices.boardRides(rows, stopID: "CTN")
        #expect(rides.map(\.onNationalRailBoard) == [true, false, false])
        // A trip's rides are never flagged.
        let leg = TripPlanLeg(id: "0", mode: .nationalRail, line: LineRef(id: "SE", name: "Southeastern"),
                              board: StopRef(id: "CTN", name: "Charlton"), alight: nil)
        #expect(ServiceNotices.rides(for: [leg]).map(\.onNationalRailBoard) == [false])
    }

    @Test func aBoardRidesEachLineOnceFromItsStop() throws {
        let rows = [try row("486", "bus"), try row("380", "bus"), try row("486", "bus"), try row("BUS", "replacement-bus")]
        let rides = ServiceNotices.boardRides(rows, stopID: "490010146N")
        #expect(rides.map(\.lineID) == ["486", "380"])
        #expect(rides.allSatisfy { $0.ride == NoticeRide(boarding: "490010146N") })
        #expect(ServiceNotices.boardRides(rows, stopID: " ").allSatisfy { $0.ride == nil })
        let many = try (1...30).map { try row(String($0), "bus") }
        #expect(ServiceNotices.boardRides(many, stopID: "x").count == 20)
        #expect(ServiceNotices.boardRides([], stopID: "x").isEmpty)
    }

    @Test func aTripRidesItsLegs() {
        let bus = TripPlanLeg(id: "1", mode: .bus, line: LineRef(id: "380", name: "380"),
                              board: StopRef(id: "490001345A", name: "Woolwich Dockyard"), alight: StopRef(id: "490010146N", name: "Nadine Street"))
        let train = TripPlanLeg(id: "0", mode: .nationalRail, line: LineRef(id: "SE", name: "Southeastern"),
                                board: StopRef(id: "CTN", name: "Charlton"), alight: StopRef(id: "WWD", name: "Woolwich Dockyard"))
        let walk = TripPlanLeg(id: "w", mode: .walking, line: nil, board: StopRef(id: "a", name: "a"), alight: nil)
        let open = TripPlanLeg(id: "2", mode: .bus, line: LineRef(id: "486", name: "486"), board: StopRef(id: "", name: "?"), alight: nil)
        let rides = ServiceNotices.rides(for: [train, walk, bus, open])
        // National Rail by the operator's name (TfL's id), not its code.
        #expect(rides.map(\.lineID) == ["southeastern", "380", "486"])
        #expect(rides[1].ride == NoticeRide(boarding: "490001345A", alighting: "490010146N"))
        #expect(rides[2].ride == nil)
    }

    // MARK: Legacy safety patch

    private func leg(_ from: String, _ to: String) -> JourneyLeg {
        var l = JourneyLeg(label: "District", color: "", mode: "tube")
        l.lineId = "district"
        l.lineName = "District"
        l.fromId = from
        l.toId = to
        return l
    }

    private let district = LineStatusWire(
        lineId: "district", lineName: "District", severity: 5, severityDescription: "Part Closure", reason: "Closure.", isGoodService: false,
        notices: [ServiceNoticeWire(severity: 5, severityDescription: "Part Closure", text: "No service Turnham Green to Ealing Broadway.",
                                    affectedStops: ["TNG", "EBY"])],
        routes: [LineRouteWire(direction: "inbound", stops: ["EBY", "TNG", "HSD", "ECT"]),
                 LineRouteWire(direction: "outbound", stops: ["ECT", "HSD", "TNG", "EBY"])])

    @Test func theLegacyCardLeavesOffACautionPastTheAlightingStop() {
        // Westbound Earl's Court → Hammersmith: the closure is further west.
        #expect(LegCaution.cautions(for: [leg("ECT", "HSD")], answer: .statuses([district])).isEmpty)
    }

    @Test func theLegacyCardKeepsACautionInFrontOrBehind() {
        let through = LegCaution.cautions(for: [leg("ECT", "EBY")], answer: .statuses([district]))
        #expect(through == [.line(name: "District", status: "Part Closure", reason: "No service Turnham Green to Ealing Broadway.")])
        // Behind (eastbound from Hammersmith): no collapsed form on the legacy card, so it shows.
        #expect(LegCaution.cautions(for: [leg("HSD", "ECT")], answer: .statuses([district])).count == 1)
    }

    @Test func theLegacyCardKeepsACautionItCannotPlace() {
        // Review 1 F1: stops the routes don't hold are never a reason to drop the caution.
        let odd = LineStatusWire(lineId: "district", lineName: "District", severity: 5, severityDescription: "Part Closure",
                                 reason: "Closure.", isGoodService: false,
                                 notices: [ServiceNoticeWire(severity: 5, severityDescription: "Part Closure", text: "Closure.",
                                                             affectedStops: ["HUBXYZ"])],
                                 routes: district.routes)
        #expect(LegCaution.cautions(for: [leg("ECT", "HSD")], answer: .statuses([odd])).count == 1)
    }

    @Test func theLegacyCardWithoutNoticesIsUnchanged() {
        let old = LineStatusWire(lineId: "district", lineName: "District", severity: 5, severityDescription: "Part Closure",
                                 reason: "Closure.", isGoodService: false)
        #expect(LegCaution.cautions(for: [leg("ECT", "HSD")], answer: .statuses([old]))
                == [.line(name: "District", status: "Part Closure", reason: "Closure.")])
        // Notices listed empty on a line that isn't good: the line's own status, as before.
        let empty = LineStatusWire(lineId: "district", lineName: "District", severity: 5, severityDescription: "Part Closure",
                                   reason: "Closure.", isGoodService: false, notices: [])
        #expect(LegCaution.cautions(for: [leg("ECT", "HSD")], answer: .statuses([empty]))
                == [.line(name: "District", status: "Part Closure", reason: "Closure.")])
    }
}
