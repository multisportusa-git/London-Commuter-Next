@testable import Presentation
@testable import Application
@testable import Domain
@testable import Device
@testable import LookFeature
@testable import Composition
@testable import TestSupport
import Foundation
import Testing

// Change 179 (R163, P2; A's Ansight phone check of Change 167, 15 Oct 23:08): a 380 row on the new Board at Nadine
// Street Stop L said "Belmarsh · towards Woolwich Or Queen Elizabeth Hospital" (the stop flag, as signed); tapping it
// opened the trip screen with "Belmarsh" and no direction at all. The trip was built from the row's `Departure`, whose
// `direction` is empty for a bus, so the flag (and the broker's worked-out heading) never reached the trip.
// The rule (CLAUDE.md, Change 124): every destination carries its direction; official signage (a platform's sign word,
// a bus stop flag's "towards …") alone in regular type, else the worked-out bound in italics + arrow; VoiceOver says
// which. Now the row's own direction travels with the open request into the trip's leg. The flag is display only: it
// is never the `sign` the run matcher compares with a row's direction word.

private func wire(_ json: String) throws -> BoardWire { try JSONDecoder().decode(BoardWire.self, from: Data(json.utf8)) }

/// The flag as drawn: TfL sends "Woolwich Or Queen Elizabeth Hospital", and the joining word is lower case (R184).
private let flagPlace = "Woolwich or Queen Elizabeth Hospital"
private let flagAsTfLSendsIt = "Woolwich Or Queen Elizabeth Hospital"

/// The phone case: the 380 to Belmarsh at Nadine Street Stop L, the stop flag naming other places.
private func nadine380Board() throws -> BoardWire {
    try wire(#"{"board":"departures","generatedAt":"2026-10-15T22:08:00Z","rows":[{"line":"380","mode":"bus","platform":"L","destination":"Belmarsh","expectedAt":"2026-10-15T22:12:00Z","scheduledAt":"2026-10-15T22:12:00Z","secondsToArrive":240,"vehicleId":"LX11AVP","stopLetter":"L","towards":"\#(flagAsTfLSendsIt)","directionLabel":{"sign":null,"heading":"NE","headingBasis":"destination","bearingDeg":48}}],"messages":[]}"#)
}

private let nadine = Station(id: "490010146L", name: "Nadine Street", lat: 51.4846, lon: 0.0390)

@MainActor
private func waitFor(_ condition: () -> Bool, sourceLocation: SourceLocation = #_sourceLocation) async throws {
    for _ in 0..<2000 where !condition() { try await Task.sleep(for: .milliseconds(5)) }
    if !condition() { Issue.record("waitFor timed out after 10 s", sourceLocation: sourceLocation) }
}

@MainActor
private func opened(_ board: BoardWire, id: String, name: String) async throws -> (BoardRowModel, BoardOpenRequest) {
    let p = StubProvider(boards: [.departures: board], caps: .baseline)
    let s = BoardStore(hub: BoardFeedHub(provider: p, now: { Date() }), provider: p, stationID: id, stationName: name, modes: nil, gazetteer: StationGazetteer.bundled, now: { Date() })
    var got: [BoardOpenRequest] = []
    s.onOpenDeparture = { got.append($0) }
    s.start()
    try await waitFor { !s.model.rows.isEmpty }
    let row = try #require(s.model.rows.first)
    s.send(row.tapIntent)
    s.stop()
    return (row, try #require(got.first))
}

@Suite("R163: a stop flag is official signage, display only")
struct DirectionLabelFlagTests {
    @Test func aFlagIsShownAloneInRegularTypeAndSpokenAsSigned() {
        let label = DirectionLabel(sign: nil, heading: .ne, basis: .endpoints, flag: flagPlace)
        #expect(!label.isEmpty)
        #expect(!label.showsComputedHeading, "signage takes precedence: no bound, no arrow")
        let m = TripDirectionModel(label)
        #expect(m.text() == "towards \(flagPlace)")
        #expect(m.text(.spoken) == "towards \(flagPlace), as signed")
        #expect(m.heading == nil && m.headingPoint == nil)
        #expect(label.argument?.text(.full) == "towards \(flagPlace)")
        #expect(label.argument?.text(.spoken) == "towards \(flagPlace), as signed")
    }

    @Test func aSignWordWinsOverAFlag() {
        let label = DirectionLabel(sign: "Eastbound", heading: .e, basis: .signWord, flag: flagPlace)
        #expect(TripDirectionModel(label).text() == "Eastbound")
        #expect(label.argument?.text(.spoken) == "Eastbound, as signed")
    }

    @Test func aPlaceholderFlagIsNoFlag() {
        for raw in [nil, "", "null", "  "] as [String?] {
            let label = DirectionLabel(sign: nil, heading: .w, basis: .endpoints, flag: raw)
            #expect(label.flag == nil && label.showsComputedHeading, "\(String(describing: raw))")
        }
    }

    @Test func theFlagSurvivesARelaunchAndAnOlderSaveHasNone() throws {
        let label = DirectionLabel(sign: nil, heading: .ne, basis: .endpoints, flag: flagPlace)
        let back = try JSONDecoder().decode(DirectionLabel.self, from: JSONEncoder().encode(label))
        #expect(back == label)
        let old = try JSONDecoder().decode(DirectionLabel.self, from: Data(#"{"heading":"w","basis":"endpoints"}"#.utf8))
        #expect(old.flag == nil && old.heading == .w)
        let wrongType = try JSONDecoder().decode(DirectionLabel.self, from: Data(#"{"heading":"w","basis":"endpoints","flag":7}"#.utf8))
        #expect(wrongType.flag == nil && wrongType.heading == .w)
    }

}

@Suite("R163: the row's direction never changes how the run is matched")
@MainActor
struct TripDirectionMatchingTests {
    /// A DLR row: TfL's platform word is in `direction`; the broker leaves the label unsigned on purpose (heading only).
    private func dlrBoard() throws -> BoardWire {
        try wire(#"{"board":"departures","generatedAt":"2026-10-15T22:08:00Z","rows":[{"line":"DLR","mode":"dlr","platform":"Westbound - Platform 1","direction":"Westbound","destination":"Bank","expectedAt":"2026-10-15T22:12:00Z","scheduledAt":"2026-10-15T22:12:00Z","secondsToArrive":240,"directionLabel":{"sign":null,"heading":"W","headingBasis":"destination","bearingDeg":270}}],"messages":[]}"#)
    }

    @Test func aDLRTripKeepsTheDeparturesSignWordForMatching() async throws {
        // Review of Change 179: the row's heading-only label must not replace the departure's own sign word, which the
        // run matcher (short-workings), the alighting reconcile and the line-direction guess read.
        let (_, request) = try await opened(try dlrBoard(), id: "940GZZDLWIA", name: "Woolwich Arsenal")
        let plan = TripBridge.plan(station: Station(id: "940GZZDLWIA", name: "Woolwich Arsenal"), departure: request.departure,
                                   lineID: "dlr", origin: .newBoard, now: T.t0, id: "dlr", direction: request.direction)
        #expect(plan.legs.first?.direction?.sign == "Westbound")
    }

    @Test func theFlagLeavesRunMatchingExactlyAsWithoutIt() async throws {
        let (_, request) = try await opened(try nadine380Board(), id: nadine.id, name: nadine.name)
        let withFlag = try #require(TripBridge.plan(station: nadine, departure: request.departure, lineID: "380", origin: .newBoard,
                                                    now: T.t0, id: "a", direction: request.direction).legs.first)
        var without = withFlag
        without.direction = nil
        #expect(withFlag.direction?.flag == flagPlace && withFlag.direction?.sign == nil)
        let rows = [
            T.row(line: "380", mode: .bus, at: T.at(4), destination: "Belmarsh", vehicle: "LX11AVP"),
            T.row(line: "380", mode: .bus, at: T.at(9), destination: "Woolwich", vehicle: "LX11AAA"),
            T.row(line: "380", mode: .bus, at: T.at(9), direction: "outbound", destination: "Lewisham", vehicle: "LX11BBB"),
            T.row(line: "380", mode: .bus, at: T.at(9), direction: "Woolwich Or Queen Elizabeth Hospital", destination: "Lewisham"),
        ]
        for r in rows {
            #expect(RunMatcher.goesTheLegsWay(r, leg: withFlag) == RunMatcher.goesTheLegsWay(r, leg: without), "\(r.destination)")
        }
        #expect(RunMatcher.goesTheLegsWay(rows[0], leg: withFlag))
    }

    @Test func aMultiLegTripKeepsTheRoutesHeadingUnlessTheRowIsSigned() throws {
        // Review of Change 179: the route leg's heading (boarding stop to the rider's own stop) is not replaced by a
        // heading-only row label (boarding stop to the vehicle's terminus); signage from the row still wins.
        let headingOnly = DirectionLabel(sign: nil, heading: .s, basis: .endpoints)
        let route = MultiLeg.route()
        let base = try #require(TripBridge.plan(station: MultiLeg.stop1, departure: MultiLeg.row, lineID: "486", origin: .newBoard,
                                                now: T.t0, id: "m0", route: route, context: nil).legs.first)
        let kept = try #require(TripBridge.plan(station: MultiLeg.stop1, departure: MultiLeg.row, lineID: "486", origin: .newBoard,
                                                now: T.t0, id: "m1", route: route, context: nil, direction: headingOnly).legs.first)
        #expect(kept.direction == base.direction, "\(String(describing: kept.direction)) vs \(String(describing: base.direction))")
        let flagged = DirectionLabel(sign: nil, heading: .s, basis: .endpoints, flag: "North Greenwich Or Charlton")
        let signed = try #require(TripBridge.plan(station: MultiLeg.stop1, departure: MultiLeg.row, lineID: "486", origin: .newBoard,
                                                  now: T.t0, id: "m2", route: route, context: nil, direction: flagged).legs.first)
        #expect(signed.direction?.flag == "North Greenwich or Charlton")
    }
}

@Suite("R163: the board row's direction, one rule for the row and the trip")
struct BoardRowShownDirectionTests {
    @Test func aBusStopFlagThatNamesOtherPlacesIsTheDirection() throws {
        let r = try #require(try nadine380Board().rows.first)
        let label = try #require(r.shownDirection(destination: "Belmarsh"))
        #expect(label.flag == flagPlace && label.sign == nil && !label.showsComputedHeading)
        #expect(label.heading == .ne, "the worked-out heading is kept (for tracking), not drawn")
    }

    @Test func aFlagThatOnlyRepeatsTheDestinationGivesWayToTheHeading() throws {
        // board-bus: the 422 "towards North Greenwich" to North Greenwich; the estimate says Westbound.
        let r = try #require(try goldenBoard("board-bus").rows.first)
        let label = try #require(r.shownDirection(destination: "North Greenwich"))
        #expect(label.flag == nil && label.showsComputedHeading && label.heading == .w)
    }

    @Test func theBoardRowDrawsExactlyTheTripsWords() throws {
        for (board, nr) in [(try nadine380Board(), false), (try goldenBoard("board-bus"), false), (try goldenBoard("board-tfl"), false),
                            (try goldenBoard("board-hub"), false), (try goldenBoard("board-rail"), true)] {
            let rows = model(.loaded(data(board, source: nr ? .liveNationalRail : .liveTfL)), nr: nr).rows
            let keyed = BoardRowIdentity.keyed(board.rows)
            #expect(rows.count == keyed.count)
            for (row, k) in zip(rows, keyed) {
                let viaTrip = k.row.shownDirection(destination: row.destination.value).map(TripDirectionModel.init).flatMap { $0.isEmpty ? nil : $0 }
                #expect(row.direction == viaTrip, "\(row.id): board \(String(describing: row.direction?.text())) trip \(String(describing: viaTrip?.text()))")
            }
        }
    }
}

@Suite("R163: a row opened on the new Board starts a trip that carries its direction")
@MainActor
struct TripDirectionFromBoardTests {
    @Test func theOpenRequestCarriesTheRowsDirection() async throws {
        let (row, request) = try await opened(try nadine380Board(), id: nadine.id, name: nadine.name)
        #expect(row.direction?.text() == "towards \(flagPlace)")
        #expect(request.direction?.flag == flagPlace)
        let (busRow, busRequest) = try await opened(try goldenBoard("board-bus"), id: "490000159B", name: "Charlton Church Lane")
        #expect(busRow.direction?.headingPoint == .w)
        #expect(busRequest.direction?.heading == .w && busRequest.direction?.showsComputedHeading == true)
    }

    @Test func theTripsLegHasTheRowsDirection() async throws {
        let (_, request) = try await opened(try nadine380Board(), id: nadine.id, name: nadine.name)
        let plan = TripBridge.plan(station: nadine, departure: request.departure, lineID: "380", origin: .newBoard,
                                   now: T.t0, id: "r163", direction: request.direction)
        let leg = try #require(plan.legs.first)
        #expect(leg.direction?.flag == flagPlace && leg.direction?.sign == nil)
        #expect(leg.towards == "Belmarsh")
    }

    @Test func withoutARowDirectionTheDepartureWordStillCounts() throws {
        // The legacy Track path (no board row): the row's sign word, as before.
        let d = T.row(line: "Jubilee", mode: .tube, at: T.at(1), platform: "3", direction: "Eastbound", destination: "Stratford", vehicle: "312")
        let plan = TripBridge.plan(station: Station(id: "940GZZLUNGW", name: "North Greenwich"), departure: d, lineID: "jubilee",
                                   origin: .legacyTrack, now: T.t0, id: "old", direction: nil)
        #expect(plan.legs.first?.direction?.sign == "Eastbound")
    }

    @Test func theTripScreenShowsAndSpeaksTheFlag() async throws {
        let (_, request) = try await opened(try nadine380Board(), id: nadine.id, name: nadine.name)
        let rig = Rig(now: T.t0)
        rig.session.start(TripStartRequest(plan: TripBridge.plan(station: nadine, departure: request.departure, lineID: "380",
                                                                 origin: .newBoard, now: T.t0, id: "r163", direction: request.direction),
                                           alreadyOnBoard: false))
        await rig.at(T.at(1))
        let s = TripScreenModel.make(rig.session.current)
        let header = try #require(s.header)
        #expect(header.direction?.text() == "towards \(flagPlace)", "\(String(describing: header.direction?.text()))")
        #expect(header.direction?.headingPoint == nil)
        #expect(s.spoken(.tripHeader, now: T.at(1)).contains("towards \(flagPlace), as signed"), "\(s.spoken(.tripHeader, now: T.at(1)))")
    }

    @Test func aWorkedOutHeadingReachesTheTripScreenWithItsArrow() async throws {
        let (_, request) = try await opened(try goldenBoard("board-bus"), id: "490000159B", name: "Charlton Church Lane")
        let rig = Rig(now: T.t0)
        rig.session.start(TripStartRequest(plan: TripBridge.plan(station: Station(id: "490000159B", name: "Charlton Church Lane"),
                                                                 departure: request.departure, lineID: "422", origin: .newBoard,
                                                                 now: T.t0, id: "r163w", direction: request.direction),
                                           alreadyOnBoard: false))
        await rig.at(T.at(1))
        let s = TripScreenModel.make(rig.session.current)
        #expect(s.header?.direction?.text() == "WB" && s.header?.direction?.headingPoint == .w)
        #expect(s.spoken(.tripHeader, now: T.at(1)).contains("heading west, worked out by the app"))
    }
}
