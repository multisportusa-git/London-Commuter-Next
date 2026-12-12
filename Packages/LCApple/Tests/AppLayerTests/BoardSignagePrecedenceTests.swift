@testable import Presentation
@testable import Application
@testable import Domain
@testable import LookFeature
@testable import Composition
@testable import TestSupport
import Foundation
import Testing

// JB's decisions of 14 Oct (evening), binding. These use only API that existed at a151e38, and each failed there.
//
// A. "THE OFFICIAL SIGNAGE OR TFL DESCRIPTOR TAKES PRECEDENT; IF THERE IS NO OFFICIAL SIGNAGE OR TFL DESCRIPTOR,
//    THEN AND ONLY THEN RENDER A CALCULATED CARDINAL DIRECTION." A sign word is shown alone; the italic bound
//    abbreviation and its arrow appear only when there is no sign word. A bus stop's "towards X" flag is official
//    signage too (JB, "Flag only"): it is shown alone, with no worked-out heading after it.
// C. A bus-only board's hint speaks of buses and stops.
// D. Trams stop at stops.

@Suite("Signage takes precedence over the worked-out direction (JB, 14 Oct)")
struct SignagePrecedenceTests {
    @Test func aSignWordIsShownAloneWithNoAbbreviationOrArrow() throws {
        let d = TripDirectionModel(DirectionLabel(sign: "Eastbound", heading: .n, basis: .endpoints))
        #expect(d.heading == nil && d.headingPoint == nil, "the sign takes precedence: no NB, no arrow")
        #expect(d.text() == "Eastbound")
        #expect(d.spoken() == "Eastbound, as signed")
    }

    /// A sign phrase built by a caller (a bus stop's "towards" flag) with a heading too: the model still drops the heading
    /// and the arrow, so no template can draw both (moved here from the Line tests, where it was a model check).
    @Test func aSignAndAHeadingNeverCoexistInTheModel() {
        let both = TripDirectionModel(sign: Phrase(.tripDirectionSign, text: ["sign": "Eastbound"]), headingPoint: .n)
        #expect(both.sign != nil && both.heading == nil && both.headingPoint == nil)
    }

    /// The Circle line at Victoria: its platform sign says Eastbound while the train runs another way round the loop.
    /// The sign is what the rider sees, so only the sign is shown.
    @Test func aLoopLineShowsOnlyItsSignWordEvenWhenTheWorkedOutHeadingDisagrees() throws {
        let circle = try #require(try busBoard(#"""
        {"line":"Circle","mode":"tube","platform":"1","direction":"Eastbound","destination":"Edgware Road (Circle Line) Underground Station",
         "expectedAt":"2026-10-12T07:03:00Z","scheduledAt":"2026-10-12T07:03:00Z","secondsToArrive":180,"vehicleId":"201",
         "directionLabel":{"sign":"Eastbound","heading":"NW","headingBasis":"destination","bearingDeg":315}}
        """#).rows.first)
        #expect(circle.direction?.text() == "Eastbound" && circle.direction?.headingPoint == nil)
        let spoken = circle.spokenLabel(now: fixtureNow, source: Phrase(.providerTfL))
        #expect(spoken.contains("Eastbound, as signed") && !spoken.contains("worked out"), "\(spoken)")
    }

    @Test func theJubileeRowIsJustEastbound() throws {
        let r = try #require(try busBoard(jubileeEastbound).rows.first)
        #expect(r.direction?.text() == "Eastbound" && r.direction?.headingPoint == nil)
    }

    @Test func withNoSignWordTheWorkedOutDirectionIsShown() throws {
        let d = TripDirectionModel(DirectionLabel(heading: .n, basis: .endpoints))
        #expect(d.text() == "NB" && d.headingPoint == .n)
        #expect(d.spoken() == "heading north, worked out by the app")
    }

    /// JB, 14 Oct ("Flag only"): a bus stop's "towards" flag is official signage too. The flag alone, regular type;
    /// no worked-out abbreviation, no arrow (the Nadine Street stop M render case).
    @Test func aBusStopsTowardsFlagIsShownAlone() throws {
        let r = try #require(try busBoard(nadine486).rows.first)
        #expect(r.direction?.text() == "towards Charlton" && r.direction?.heading == nil && r.direction?.headingPoint == nil)
        #expect(r.direction?.spoken() == "towards Charlton, as signed")
        let spoken = r.spokenLabel(now: fixtureNow, source: Phrase(.providerTfL))
        #expect(spoken.contains("towards Charlton, as signed") && !spoken.contains("worked out"), "\(spoken)")
    }

    /// Neither a sign word nor a flag: then and only then the worked-out direction.
    @Test func aBusRowWithNoFlagGetsTheWorkedOutHeading() throws {
        let r = try #require(try busBoard(nadine486.replacingOccurrences(of: #""towards":"Charlton""#, with: #""towards":null"#)).rows.first)
        #expect(r.direction?.text() == "NWB" && r.direction?.headingPoint == .nw)
    }

    /// Trip sentences follow the same rule: "Eastbound · NB" is now "Eastbound".
    @Test func aTripSentenceWithASignHasNoAbbreviation() {
        let label = DirectionLabel(sign: "Eastbound", heading: .n, basis: .endpoints)
        #expect(label.headingArgument == nil)
        #expect(label.argument?.text(.full) == "Eastbound")
    }
}

@Suite("A bus-only board speaks of buses and stops; trams stop at stops (JB, 14 Oct)")
struct BusAndTramWordingTests {
    @Test func aBusOnlyBoardsHintIsAboutABus() throws {
        let m = try busBoard(nadine486 + "," + nadine380)
        // TfL rows have no calling points: the hint never names a Stops control that is not there.
        #expect(m.hint?.text() == "Tap a bus to follow it" && m.hint?.key == .boardHintBusFollow)
        #expect(m.hint?.text(.spoken) == "Double-tap a bus to follow it")
    }

    @Test func aHubKeepsTheTrainHint() throws {
        let m = try busBoard(jubileeEastbound + "," + nadine486)
        #expect(m.hint?.text() == "Tap a train to follow it" && m.hint?.key == .boardHintFollow)
    }

    @Test func aBoardWithCallingPointsSaysStopsInTheHint() throws {
        let m = model(.loaded(data(try goldenBoard("board-rail"))))
        #expect(m.rows.contains { !$0.callingPoints.isEmpty })
        #expect(m.hint?.key == .boardHint && m.hint?.text() == "Tap a train to follow it · Stops for calling points")
        #expect(m.hint?.text(.spoken) == "Double-tap a train to follow it. Use Stops for its calling points")
    }

    /// The header shows a bus only when every row is a bus; a hub, a station's replacement buses or an empty board
    /// keep the train.
    @Test func onlyABusOnlyBoardIsABusStop() throws {
        #expect(try busBoard(nadine486 + "," + nadine380).servesOnlyBuses)
        #expect(try !busBoard(jubileeEastbound + "," + nadine486).servesOnlyBuses)
        let replacement = try busBoard(#"""
        {"line":"Southeastern","mode":"replacement-bus","platform":"","destination":"Dartford",
         "expectedAt":"2026-10-12T07:04:00Z","scheduledAt":"2026-10-12T07:04:00Z","secondsToArrive":240}
        """#)
        #expect(!replacement.servesOnlyBuses && replacement.hint?.text() == "Tap a train to follow it")
        let empty = try JSONDecoder().decode(BoardWire.self, from: Data(#"{"board":"departures","generatedAt":"x","messages":[],"rows":[]}"#.utf8))
        let m = model(.loaded(data(empty, source: .liveTfL)), nr: false)
        #expect(!m.servesOnlyBuses)
    }

    @Test @MainActor func aTramRowSaysStop() throws {
        let r = try #require(try busBoard(#"""
        {"line":"Tram","mode":"tram","platform":"2","destination":"Wimbledon","expectedAt":"2026-10-12T07:04:00Z",
         "scheduledAt":"2026-10-12T07:04:00Z","secondsToArrive":240,"vehicleId":"2551"}
        """#).rows.first)
        #expect(r.platformPhrase.text() == "Stop 2")
        #expect(TripBridge.pointKind(.tram) == .stopLetter)
    }
}
