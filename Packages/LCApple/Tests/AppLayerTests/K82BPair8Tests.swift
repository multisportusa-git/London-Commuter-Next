@testable import Presentation
@testable import Application
@testable import Domain
@testable import Device
@testable import LookFeature
@testable import Composition
@testable import TestSupport
import Foundation
import Testing

// K82B: the pair-8 defects found on JB's phone at build 53 (Traveler x Convoy). Each test failed first.
// T-1 the End-trip question under the Traveler sheet, T-2 a rail trip with no map, A-1 the board's destination at text size S,
// B-1 two identical notices that only differ by operator.

@Suite("K82B: pair-8 defects")
@MainActor
struct K82BPair8Tests {
    // MARK: M0-P8-T-1 (P2)

    /// The question scrolls into view ONCE, after layout, and never against the rider: a drag, the question going away or the
    /// screen leaving cancels it.
    @Test("T-1: one scroll to the question, cancelled by a drag, by dismissal or by leaving")
    func questionScrollPlan() {
        var plan = QuestionScrollPlan()
        #expect(plan.take() == nil, "nothing asked: nothing scrolled")
        plan.request(.tripNow)
        #expect(plan.take() == .tripNow)
        #expect(plan.take() == nil, "once")
        plan.request(.tripNow); plan.userScrolled()
        #expect(plan.take() == nil, "the rider dragged: the page is theirs")
        plan.request(.tripNow); plan.request(nil)
        #expect(plan.take() == nil, "the question was answered before the layout settled")
        plan.request(.tripNow); plan.cancel()
        #expect(plan.take() == nil, "the screen left")
        plan.request(.tripNow); plan.request(.tripNow)
        #expect(plan.take() == .tripNow)
        #expect(plan.take() == nil, "two requests, one scroll")
    }

    /// onAppear defers its request one run-loop turn; if the screen left in between, that late request must not re-arm a scroll.
    @Test("T-1: a request arriving after the screen left arms nothing; appearing again re-enables")
    func lateRequestAfterLeaving() {
        var plan = QuestionScrollPlan()
        plan.appear()
        plan.leave()
        plan.request(.tripNow)
        #expect(plan.take() == nil, "the deferred onAppear request ran after onDisappear")
        plan.appear()
        plan.request(.tripNow)
        #expect(plan.take() == .tripNow)
    }

    // MARK: M0-P8-T-2 (P3)

    private static func railLeg(withAlight: Bool) -> TripPlanLeg {
        TripPlanLeg(id: "leg-1", mode: .nationalRail, line: LineRef(id: "SE", name: "Southeastern"),
                    board: StopRef(id: "CTN", name: "Charlton", point: "2", pointKind: .platform, latitude: 51.4864, longitude: 0.0318),
                    alight: withAlight ? StopRef(id: "WWA", name: "Woolwich Arsenal", latitude: 51.4891, longitude: 0.0692) : nil,
                    towards: "London Cannon Street")
    }

    @Test("T-2: a rail leg's own stops make its line (board and alight, in order)")
    func railLegSequence() throws {
        let seq = try #require(TripMapBuilder.legSequence(Self.railLeg(withAlight: true)))
        #expect(seq.stations.map(\.id) == ["CTN", "WWA"])
        #expect(seq.stations.allSatisfy { $0.lat != nil && $0.lon != nil })
    }

    @Test("T-2: a rail leg with only a boarding stop still gets that stop; no coordinates, no sequence")
    func railLegBoardOnlyAndNoCoordinates() throws {
        let boardOnly = try #require(TripMapBuilder.legSequence(Self.railLeg(withAlight: false)))
        #expect(boardOnly.stations.map(\.id) == ["CTN"])
        var bare = Self.railLeg(withAlight: false)
        bare.board = StopRef(id: "CTN", name: "Charlton")
        #expect(TripMapBuilder.legSequence(bare) == nil, "no place to draw: nothing invented")
    }

    @Test("T-2: the trip session publishes a map for a rail trip")
    func railTripHasAMap() async throws {
        let rig = Rig(now: T.t0, location: FakeLocation(status: .denied))
        rig.session.start(TripStartRequest(plan: T.plan([Self.railLeg(withAlight: true)])))
        rig.session.beginPlacingMap()
        await rig.at(T.t0)
        let map = try #require(rig.session.currentMap, "a rail trip drew no map")
        #expect(map.stops.count == 2)
    }

    // T2 (JB 27 Oct commute): on a from-leg chord, the rider's own GPS is evidence, not a guess, so on board it places a
    // "your position" glyph; only a TfL-timed (interpolated) position stays suppressed on such a chord. The no-guessed-
    // glyph case lives in TripMapOnBoardGlyphTests.nrOnBoardWithoutGPSDrawsNoGuessedGlyphOnTheChord. Here, with a good
    // GPS fix on board, the glyph must appear.
    @Test("T-2: on a rail chord the rider's GPS draws a 'your position' glyph, and a lone stop is framed with a real span")
    func railChordGlyphFromGPSAndLoneStopIsFramed() async throws {
        // Far from any shipped track, so the line is a chord.
        var leg = Self.railLeg(withAlight: true)
        leg.board = StopRef(id: "AAA", name: "Nowhere A", latitude: 52.0, longitude: -1.0)
        leg.alight = StopRef(id: "BBB", name: "Nowhere B", latitude: 52.02, longitude: -1.0)
        let location = FakeLocation(status: .authorized)
        location.put(52.01, -1.0, at: T.t0)
        let rig = Rig(now: T.t0, location: location)
        rig.session.start(TripStartRequest(plan: T.plan([leg]), alreadyOnBoard: true))
        rig.session.beginPlacingMap()
        await rig.at(T.t0)
        let map = try #require(rig.session.currentMap)
        #expect(map.geometry == .chords, "\(String(describing: map.geometry))")
        let vehicle = try #require(map.vehicle, "on board, the rider's own GPS places the glyph even on a chord")
        #expect(vehicle.basis == .riderGPS && vehicle.source == .fromYourGPS, "it is the rider's position, never a guess")

        let lone = Rig(now: T.t0, location: FakeLocation(status: .denied))
        lone.session.start(TripStartRequest(plan: T.plan([Self.railLeg(withAlight: false)])))
        lone.session.beginPlacingMap()
        await lone.at(T.t0)
        let m = try #require(lone.session.currentMap)
        #expect(m.stops.count == 1 && m.route == nil && m.vehicle == nil)
        let f = try #require(m.framing)
        #expect(f.latitudeDelta > 0.001 && f.longitudeDelta > 0.001, "a one-point region must still have a span: \(f)")
    }

    // MARK: M0-P8-A-1 (P3)

    // A-1 is a drawn test: BoardStopColumnKB2Tests.aLongDestinationWrapsInsteadOfBeingCutAtColumnSizes.

    // MARK: M0-P8-B-1 (P3)

    @Test("B-1: a link-only notice names its operator on screen")
    func operatorShown() throws {
        let link = "https://www.nationalrail.co.uk/service-disruptions/x/"
        func notice(_ id: String, _ name: String) throws -> ShownNotice {
            let s = LineStatusWire(lineId: id, lineName: name, severity: 0, severityDescription: "Special Service", reason: link,
                                   isGoodService: false, notices: [ServiceNoticeWire(severity: 0, severityDescription: "Special Service", text: link)])
            return try #require(ServiceNotices.shown(.statuses([s]), rides: [.init(lineID: id, ride: NoticeRide(boarding: "CTN"), onNationalRailBoard: true)]).first)
        }
        let a = ServiceNoticeRowText(try notice("southeastern", "Southeastern"), expanded: false)
        let b = ServiceNoticeRowText(try notice("thameslink", "Thameslink"), expanded: false)
        #expect(a.headline == b.headline, "the words are the same")
        #expect(a.operatorName == "Southeastern" && b.operatorName == "Thameslink")
        let words = ShownNotice(id: "x", lineID: "x", lineName: "X", status: "S", headline: "Lines are blocked.", detail: nil, display: .collapsed)
        #expect(ServiceNoticeRowText(words, expanded: false).operatorName == nil, "a notice with its own words needs no name")
    }
}
