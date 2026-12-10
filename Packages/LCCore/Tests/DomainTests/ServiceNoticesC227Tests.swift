@testable import Domain
import Foundation
import Testing

// Change 227: the notices a screen shows for the user's rides, from the broker's line statuses (contract 2 adds each
// status's affected stops and the line's ordered routes), and the user's collapse choices.

private let diversion380 = "WOODLAND TERRACE, SE7: Route 380 is on diversion in both directions until 17:00 on Friday 30 October due to an unsafe structure. Buses are diverted via Artillery Place, Hillreach, Littleheath and Charlton Park Road, missing the stops from Red Barracks Road to Charlton Lane in both directions."

private let districtEast = ["EBY", "ECM", "ACT", "CWP", "TNG", "STB", "RVP", "HSD", "BSC", "ECT"]
private let districtRoutes = [LineRouteWire(direction: "inbound", stops: districtEast),
                              LineRouteWire(direction: "outbound", stops: districtEast.reversed())]
private let closure = ServiceNoticeWire(severity: 5, severityDescription: "Part Closure",
                                        text: "DISTRICT LINE: no service between Turnham Green and Ealing Broadway. Replacement buses operate.",
                                        affectedStops: ["TNG", "CWP", "ACT", "ECM", "EBY"])

private func status(_ id: String, name: String? = nil, severity: Int = 0, desc: String = "Special Service",
                    reason: String? = nil, good: Bool = false, notices: [ServiceNoticeWire]? = nil,
                    routes: [LineRouteWire]? = nil) -> LineStatusWire {
    LineStatusWire(lineId: id, lineName: name ?? id, severity: severity, severityDescription: desc, reason: reason,
                   isGoodService: good, notices: notices, routes: routes)
}

private func leg(_ line: String?, mode: String = "tube", from: String? = nil, to: String? = nil, stopIds: [String]? = nil) -> JourneyLeg {
    var l = JourneyLeg(label: line ?? "Walk", color: "", mode: mode)
    l.lineId = line
    l.fromId = from
    l.toId = to
    l.stopIds = stopIds
    return l
}

@Suite("C227: the notices shown for the user's rides")
struct ServiceNoticesC227Tests {
    // MARK: Rides from legs

    @Test func ridesComeFromTheLegsInOrder() {
        let legs = [leg("Walk", mode: "walking", from: "x", to: "y"),
                    leg("District", from: "HSD", to: "ECT", stopIds: ["BSC", "ECT"]),
                    leg("380", mode: "bus", from: "490001345A", to: "490010146N"),
                    leg(nil, from: "a"), leg("a/b", from: "a")]
        let rides = ServiceNotices.rides(for: legs)
        #expect(rides.map(\.lineID) == ["district", "380"])
        #expect(rides.first?.ride == NoticeRide(boarding: "HSD", alighting: "ECT", ridden: ["BSC", "ECT"]))
        #expect(rides.last?.ride == NoticeRide(boarding: "490001345A", alighting: "490010146N", ridden: []))
        // No boarding stop: the line is still ridden, its place unknown.
        let unplaced = ServiceNotices.rides(for: [leg("380", mode: "bus")])
        #expect(unplaced.count == 1 && unplaced[0].ride == nil)
    }

    // MARK: Which notices

    @Test func theDivertedBusIsInFrontAndExpanded() {
        // R39's case: the 380's whole route is diverted; TfL names no single place.
        let s = status("380", reason: diversion380,
                       notices: [ServiceNoticeWire(severity: 0, severityDescription: "Special Service", text: diversion380,
                                                   affectedStops: ["490001345A", "490010146N"], wholeRoute: true)])
        let shown = ServiceNotices.shown(.statuses([s]), rides: [.init(lineID: "380", ride: NoticeRide(boarding: "490001345A"))])
        #expect(shown.count == 1)
        #expect(shown.first?.display == .expanded)
        #expect(shown.first?.headline.hasPrefix("WOODLAND TERRACE, SE7: Route 380 is on diversion") == true)
        #expect(shown.first?.headline.hasSuffix("unsafe structure.") == true)
        #expect(shown.first?.detail == diversion380)
        #expect(shown.first?.status == "Special Service")
    }

    @Test func aClosureBehindTheUserIsCollapsedAndOneBeyondIsHidden() {
        let s = status("district", name: "District", severity: 5, desc: "Part Closure", notices: [closure], routes: districtRoutes)
        // Eastbound Hammersmith → Earl's Court: the closure is behind.
        let east = ServiceNotices.shown(.statuses([s]), rides: [.init(lineID: "district", ride: NoticeRide(boarding: "HSD", alighting: "ECT"))])
        #expect(east.map(\.display) == [.collapsed])
        // Westbound Earl's Court → Hammersmith: it is past the alighting stop.
        let west = ServiceNotices.shown(.statuses([s]), rides: [.init(lineID: "district", ride: NoticeRide(boarding: "ECT", alighting: "HSD"))])
        #expect(west.isEmpty)
        // Westbound to Ealing Broadway: in front.
        let through = ServiceNotices.shown(.statuses([s]), rides: [.init(lineID: "district", ride: NoticeRide(boarding: "ECT", alighting: "EBY"))])
        #expect(through.map(\.display) == [.expanded])
    }

    @Test func aLineNotRiddenIsLeftOut() {
        let s = status("jubilee", reason: "Severe delays.", notices: [ServiceNoticeWire(severity: 6, text: "Severe delays.")])
        #expect(ServiceNotices.shown(.statuses([s]), rides: [.init(lineID: "380", ride: nil)]).isEmpty)
    }

    @Test func goodServiceShowsNothing() {
        let s = status("380", severity: 10, desc: "Good Service", good: true)
        #expect(ServiceNotices.shown(.statuses([s]), rides: [.init(lineID: "380", ride: nil)]).isEmpty)
        // A notice with a no-problem severity (10 Good Service, 18 No Issues, 19 Information) is not shown either.
        let info = status("380", severity: 10, desc: "Good Service", good: true, notices: [ServiceNoticeWire(severity: 19, text: "Information."),
                                           ServiceNoticeWire(severity: 18, text: "No issues."),
                                           ServiceNoticeWire(severity: 10, text: "Good service.")])
        #expect(ServiceNotices.shown(.statuses([info]), rides: [.init(lineID: "380", ride: nil)]).isEmpty)
    }

    @Test func anOlderBrokerWithoutNoticesStillShowsTheLineStatusInFront() {
        let s = status("380", reason: diversion380)
        let shown = ServiceNotices.shown(.statuses([s]), rides: [.init(lineID: "380", ride: NoticeRide(boarding: "X"))])
        #expect(shown.map(\.display) == [.expanded])
        #expect(shown.first?.detail == diversion380)
        // An empty notices list on a line that isn't good: the same.
        let empty = status("380", reason: diversion380, notices: [])
        #expect(ServiceNotices.shown(.statuses([empty]), rides: [.init(lineID: "380", ride: nil)]).count == 1)
    }

    @Test func noReasonShowsTheLineAndStatus() {
        let s = status("380", name: "380", reason: nil, notices: [ServiceNoticeWire(severity: 0, severityDescription: "Special Service")])
        let shown = ServiceNotices.shown(.statuses([s]), rides: [.init(lineID: "380", ride: nil)])
        #expect(shown.first?.headline == "380: Special Service")
        #expect(shown.first?.detail == nil)
        // Nothing readable at all: the status is unknown, never good.
        let bare = LineStatusWire(lineId: "380")
        #expect(ServiceNotices.shown(.statuses([bare]), rides: [.init(lineID: "380", ride: nil)]).first?.headline
                == "380: Service status unknown")
    }

    @Test func aLineRiddenTwiceGetsItsMostProminentDisplayOnce() {
        let s = status("district", severity: 5, desc: "Part Closure", notices: [closure], routes: districtRoutes)
        let rides: [ServiceNotices.Ride] = [.init(lineID: "district", ride: NoticeRide(boarding: "HSD", alighting: "ECT")),
                                            .init(lineID: "district", ride: NoticeRide(boarding: "ECT", alighting: "EBY"))]
        #expect(ServiceNotices.shown(.statuses([s]), rides: rides).map(\.display) == [.expanded])
    }

    @Test func noticesFollowTheOrderRidden() {
        let a = status("southeastern", reason: "Engineering works.")
        let b = status("380", reason: diversion380)
        let shown = ServiceNotices.shown(.statuses([b, a]), rides: [.init(lineID: "southeastern", ride: nil), .init(lineID: "380", ride: nil)])
        #expect(shown.map(\.lineID) == ["southeastern", "380"])
    }

    @Test func twoStatusesWithTheSameWordsShowOnce() {
        let n = ServiceNoticeWire(severity: 6, text: "Severe delays.")
        let s = status("district", notices: [n, n])
        #expect(ServiceNotices.shown(.statuses([s]), rides: [.init(lineID: "district", ride: nil)]).count == 1)
    }

    @Test func lineIdsMatchWhateverTheirCase() {
        let s = status("District", reason: "Severe delays.")
        #expect(ServiceNotices.shown(.statuses([s]), rides: [.init(lineID: "DISTRICT", ride: nil)]).count == 1)
    }

    @Test func theDelayEvidenceReachesTheRule() {
        let s = status("district", severity: 5, desc: "Part Closure", notices: [closure], routes: districtRoutes)
        let ride = NoticeRide(boarding: "HSD", alighting: "ECT")
        #expect(ServiceNotices.shown(.statuses([s]), rides: [.init(lineID: "district", ride: ride, delayMinutesAtStop: 2)]).isEmpty)
        #expect(ServiceNotices.shown(.statuses([s]), rides: [.init(lineID: "district", ride: ride, delayMinutesAtStop: 7)]).count == 1)
    }

    // MARK: Operator-wide National Rail notice on a board (JB, 17 Oct)

    // JB: "that deserves only a warning and the operator can expand into the message if they wish".
    private let operatorWide = status("southeastern", reason: "https://www.nationalrail.co.uk/service-disruptions/example/",
                                      notices: [ServiceNoticeWire(severity: 0, severityDescription: "Special Service",
                                                                  text: "Southeastern: reduced service. Check before you travel.")])

    @Test func anOperatorWideNoticeOnABoardIsCollapsed() {
        let board = ServiceNotices.Ride(lineID: "southeastern", ride: NoticeRide(boarding: "CTN"), onNationalRailBoard: true)
        #expect(ServiceNotices.shown(.statuses([operatorWide]), rides: [board]).map(\.display) == [.collapsed])
    }

    @Test func theSameNoticeOnATripIsStillInFront() {
        let trip = ServiceNotices.Ride(lineID: "southeastern", ride: NoticeRide(boarding: "CTN", alighting: "WWD"))
        #expect(ServiceNotices.shown(.statuses([operatorWide]), rides: [trip]).map(\.display) == [.expanded])
    }

    @Test func onlyTheNoStopsCaseIsCollapsedOnARailBoard() {
        // A notice that names stops is placed like any other; a whole-route one (a bus diversion) stays in front.
        let named = status("southeastern", notices: [ServiceNoticeWire(severity: 5, text: "Closed.", affectedStops: ["CTN"])],
                           routes: [LineRouteWire(direction: "inbound", stops: ["CTN", "WWD"])])
        let board = ServiceNotices.Ride(lineID: "southeastern", ride: NoticeRide(boarding: "CTN"), onNationalRailBoard: true)
        #expect(ServiceNotices.shown(.statuses([named]), rides: [board]).map(\.display) == [.expanded])
        let whole = status("southeastern", notices: [ServiceNoticeWire(severity: 0, text: "Diverted.", wholeRoute: true)])
        #expect(ServiceNotices.shown(.statuses([whole]), rides: [board]).map(\.display) == [.expanded])
    }

    @Test func aBusDiversionOnABoardStaysExpanded() {
        let bus380 = status("380", reason: diversion380, notices: [ServiceNoticeWire(severity: 0, text: diversion380, wholeRoute: true)])
        let board = ServiceNotices.Ride(lineID: "380", ride: NoticeRide(boarding: "490001345A"))
        #expect(ServiceNotices.shown(.statuses([bus380]), rides: [board]).map(\.display) == [.expanded])
    }

    // MARK: Could not check, not available

    @Test func couldNotCheckIsSaidOnce() {
        let shown = ServiceNotices.shown(.couldNotCheck, rides: [.init(lineID: "380", ride: nil), .init(lineID: "486", ride: nil)])
        #expect(shown.count == 1)
        #expect(shown.first?.kind == .unchecked)
        #expect(shown.first?.id == ServiceNotices.uncheckedID)
        #expect(shown.first?.display == .collapsed)
        #expect(shown.first?.detail == nil)
    }

    @Test func nothingIsClaimedWithoutRidesOrFromAnOlderBroker() {
        #expect(ServiceNotices.shown(.couldNotCheck, rides: []).isEmpty)
        #expect(ServiceNotices.shown(.notAvailable, rides: [.init(lineID: "380", ride: nil)]).isEmpty)
        #expect(ServiceNotices.shown(.statuses([]), rides: [.init(lineID: "380", ride: nil)]).isEmpty)
    }

    // MARK: Headline and id

    @Test func theHeadlineIsTheFirstLine() {
        #expect(ServiceNotices.headline("Line one\nLine two") == "Line one")
        #expect(ServiceNotices.headline("Buses are diverted. Use route 53.") == "Buses are diverted.")
        // An abbreviation is not a sentence end.
        #expect(ServiceNotices.headline("Buses miss St. Mary's Church. Use route 53.") == "Buses miss St. Mary's Church.")
        #expect(ServiceNotices.headline("  Short  ") == "Short")
        let long = String(repeating: "word ", count: 60)
        let h = ServiceNotices.headline(long)
        #expect(h.count <= 141 && h.hasSuffix("…"))
        #expect(!h.dropLast().hasSuffix(" "))
        #expect(ServiceNotices.headline("") == "")
    }

    @Test func theIdIsStableAndChangesWithTheWords() {
        let a = ServiceNotices.noticeID(lineID: "380", severity: 0, text: diversion380)
        #expect(a == ServiceNotices.noticeID(lineID: "380", severity: 0, text: diversion380))
        #expect(a.hasPrefix("380:"))
        #expect(a != ServiceNotices.noticeID(lineID: "380", severity: 0, text: diversion380 + " Updated."))
        #expect(a != ServiceNotices.noticeID(lineID: "486", severity: 0, text: diversion380))
        #expect(a != ServiceNotices.noticeID(lineID: "380", severity: 6, text: diversion380))
        // FNV-1a 64 of "380|0|x", fixed so a saved choice survives an app update.
        #expect(ServiceNotices.noticeID(lineID: "380", severity: 0, text: "x") == "380:" + fnv("380|0|x"))
        #expect(ServiceNotices.noticeID(lineID: "380", severity: nil, text: "x") == "380:" + fnv("380||x"))
    }

    // MARK: Wire

    @Test func theContract2AnswerDecodesAndABadNoticeIsDropped() throws {
        let json = """
        [{"lineId":"district","lineName":"District","severity":5,"severityDescription":"Part Closure","reason":"r",
          "isGoodService":false,
          "notices":[{"severity":5,"severityDescription":"Part Closure","text":"t","affectedStops":["TNG"],"wholeRoute":false},
                     {"severity":"five"}, 7, {"text":"only text"}],
          "routes":[{"direction":"inbound","stops":["A","B"]}, "junk", {"stops":null}]},
         {"lineId":"380"}]
        """
        let lines = try JSONDecoder().decode([LineStatusWire].self, from: Data(json.utf8))
        #expect(lines.count == 2)
        #expect(lines[0].notices?.count == 2)
        #expect(lines[0].notices?.first?.affectedStops == ["TNG"])
        #expect(lines[0].notices?.last?.text == "only text")
        #expect(lines[0].routes?.count == 2)
        #expect(lines[0].routes?.first?.stops == ["A", "B"])
        #expect(lines[1].notices == nil && lines[1].routes == nil)
        // The older answer (Change 196) still decodes as before.
        let old = try JSONDecoder().decode([LineStatusWire].self, from: Data(#"[{"lineId":"380","severity":0,"reason":"x","isGoodService":false}]"#.utf8))
        #expect(old.first?.reason == "x" && old.first?.notices == nil)
        // A wrong type in an optional field is that field missing, not the line lost.
        let odd = try JSONDecoder().decode([LineStatusWire].self, from: Data(#"[{"lineId":"380","severity":"bad","notices":"bad"}]"#.utf8))
        #expect(odd.first?.severity == nil && odd.first?.notices == nil)
    }

    @Test func aLegsStopIdsDecode() throws {
        let leg = try JSONDecoder().decode(JourneyLeg.self, from: Data(#"{"label":"380","color":"","stopIds":["a",""]}"#.utf8))
        #expect(leg.stopIds == ["a", ""])
        let old = try JSONDecoder().decode(JourneyLeg.self, from: Data(#"{"label":"380","color":""}"#.utf8))
        #expect(old.stopIds == nil)
    }

    // MARK: Collapse memory

    private func notice(_ id: String, _ display: NoticeDisplay) -> ShownNotice {
        ShownNotice(id: id, lineID: "380", lineName: "380", status: "Special Service", headline: "h", detail: "d", display: display)
    }

    @Test func theRuleDecidesUntilTheUserChooses() {
        var m = NoticeDisclosureMemory()
        #expect(m.isExpanded(notice("a", .expanded)))
        #expect(!m.isExpanded(notice("b", .collapsed)))
        m.set("a", expanded: false)
        m.set("b", expanded: true)
        #expect(!m.isExpanded(notice("a", .expanded)))
        #expect(m.isExpanded(notice("b", .collapsed)))
        #expect(m.isExpanded(notice("c", .expanded)))
    }

    @Test func aChangedTextStartsFromTheRuleAgain() {
        var m = NoticeDisclosureMemory()
        let before = ServiceNotices.noticeID(lineID: "380", severity: 0, text: "Diverted.")
        let after = ServiceNotices.noticeID(lineID: "380", severity: 0, text: "Diverted until Friday.")
        m.set(before, expanded: false)
        #expect(!m.isExpanded(notice(before, .expanded)))
        #expect(m.isExpanded(notice(after, .expanded)))
    }

    @Test func theMemoryIsBounded() {
        var m = NoticeDisclosureMemory()
        for i in 0...NoticeDisclosureMemory.capacity { m.set("n\(i)", expanded: true) }
        #expect(m.choices.count == NoticeDisclosureMemory.capacity)
        #expect(!m.isExpanded(notice("n0", .collapsed)))  // the oldest went
        #expect(m.isExpanded(notice("n1", .collapsed)))
        // Choosing again makes a choice the newest.
        m.set("n1", expanded: false)
        m.set("extra", expanded: true)
        #expect(!m.isExpanded(notice("n1", .expanded)))
        #expect(!m.isExpanded(notice("n2", .collapsed)))  // n2 went instead
        #expect(m.order.count == m.choices.count)
    }

    @Test func theMemorySurvivesARestartAndBadDataIsNoChoices() throws {
        var m = NoticeDisclosureMemory()
        m.set("a", expanded: false)
        let back = NoticeDisclosureMemory.decode(m.encoded())
        #expect(back == m)
        #expect(NoticeDisclosureMemory.decode(nil) == NoticeDisclosureMemory())
        #expect(NoticeDisclosureMemory.decode(Data("garbage".utf8)) == NoticeDisclosureMemory())
        // Tampered: choices without order, duplicate order entries, more than the capacity.
        let ids = (0..<150).map { "t\($0)" }
        let raw: [String: Any] = ["choices": Dictionary(uniqueKeysWithValues: ids.map { ($0, true) }).merging(["orphan": true]) { a, _ in a },
                                  "order": ids + ids]
        let tampered = NoticeDisclosureMemory.decode(try JSONSerialization.data(withJSONObject: raw))
        #expect(tampered.order.count == NoticeDisclosureMemory.capacity)
        #expect(Set(tampered.order) == Set(tampered.choices.keys))
        #expect(tampered.choices["orphan"] == nil)
    }
}

/// Reference FNV-1a 64, written out separately from the app's.
private func fnv(_ s: String) -> String {
    var h: UInt64 = 0xcbf2_9ce4_8422_2325
    for b in s.utf8 { h = (h ^ UInt64(b)) &* 0x0000_0100_0000_01b3 }
    return String(format: "%016llx", h)
}
