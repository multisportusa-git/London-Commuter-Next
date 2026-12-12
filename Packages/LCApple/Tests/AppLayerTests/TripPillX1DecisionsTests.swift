@testable import Presentation
@testable import Application
@testable import Domain
@testable import Device
@testable import LookFeature
@testable import Composition
@testable import TestSupport
import Foundation
import Testing

// X1 (JB, 20 Oct 08:42, decisions 1, 2, 3 on the show-me board):
// 1. "TRIP PILL -> OPTION A": direction LAST: "On board · 486 to North Greenwich · NB ▲".
// 2. "THE VERBAGE OF THE ACTUAL SIGN THE USER IS LOOKING AT TAKES PRECEDENCE": a bus stop flag ("towards Charlton") is shown
//    ALONE, regular type, no computed bound; the italic bound + needle only when nothing is signed.
// 3. The ended trip's footer says exactly "Trip ended, app has stopped following this trip".
// Failure modes: X1-1 the direction moves ahead of the destination; X1-2 a flag is drawn with a worked-out bound beside it,
// or in italics; X1-3 VoiceOver says the flag is worked out; X1-4 the ended footer keeps the old words; X1-5 the ended
// footer repeats the instruction word for word (R55); X1-6 the new words show a raw key in a variant.

@Suite("X1: the On board pill's direction last, a signed flag alone, the ended footer's words (JB decisions 1-3)")
@MainActor
struct TripPillX1DecisionsTests {
    static let flag = DirectionLabel(heading: .n, basis: .stopBearing, bearing: 0, flag: "Charlton")

    // MARK: Decision 1: direction last

    @Test func theDirectionIsTheLastThingInThePill() {
        let worked = TripLine(.pillOnBoard, TripLineArgs(stop: "North Greenwich", line: "486", direction: DirectionLabel(heading: .n, basis: .endpoints)))
        #expect(worked.text(.full) == "On board \u{00B7} 486 to North Greenwich \u{00B7} NB")
        #expect(worked.runs(.full).last?.style == .computed, "the bound closes the sentence, with its needle")
        let signed = TripLine(.pillOnBoard, TripLineArgs(stop: "North Greenwich", line: "486", direction: DirectionLabel(sign: "Northbound")))
        #expect(signed.text(.full).hasSuffix("486 to North Greenwich \u{00B7} Northbound"))
        #expect(signed.runs(.full).last?.style == .sign)
        let spoken = worked.text(.spoken)
        #expect(spoken.range(of: "to North Greenwich")!.upperBound <= spoken.range(of: "heading north")!.lowerBound, "VoiceOver: destination, then direction")
    }

    @Test func theTowardsFormAlsoEndsOnTheDirection() {
        let line = TripLine(.pillOnBoardTowards, TripLineArgs(line: "486", towards: "North Greenwich", direction: DirectionLabel(heading: .ne, basis: .endpoints)))
        #expect(line.text(.full) == "On board \u{00B7} 486 towards North Greenwich \u{00B7} NEB")
        #expect(line.runs(.full).last?.style == .computed)
    }

    // MARK: Decision 2: the flag alone

    @Test func aBusStopFlagIsShownAloneInRegularTypeWithNoWorkedOutBound() {
        let line = TripLine(.pillOnBoard, TripLineArgs(stop: "North Greenwich", line: "486", direction: Self.flag))
        #expect(line.isComplete)
        #expect(line.text(.full) == "On board \u{00B7} 486 to North Greenwich \u{00B7} towards Charlton", "\(line.text(.full))")
        #expect(!line.text(.full).contains("NB"), "X1-2: no computed bound beside a sign")
        #expect(line.runs(.full).last?.style == .sign && line.runs(.full).last?.text == "towards Charlton")
        #expect(!line.runs(.full).contains { $0.style == .computed || $0.point != nil }, "no italic, no needle")
    }

    @Test func theFlagIsSaidAsSignedNeverAsWorkedOut() {
        let line = TripLine(.pillOnBoard, TripLineArgs(stop: "North Greenwich", line: "486", direction: Self.flag))
        #expect(line.text(.spoken).contains("towards Charlton, as signed"), "\(line.text(.spoken))")
        #expect(!line.text(.spoken).contains("worked out"))
    }

    @Test func aSignWordBeatsTheFlagAndBothBeatTheBound() {
        let both = DirectionLabel(sign: "Northbound", heading: .n, basis: .stopBearing, flag: "Charlton")
        let line = TripLine(.pillOnBoard, TripLineArgs(stop: "North Greenwich", line: "486", direction: both))
        #expect(line.text(.full) == "On board \u{00B7} 486 to North Greenwich \u{00B7} Northbound", "one sign, alone: \(line.text(.full))")
        #expect(!line.runs(.full).contains { $0.style == .computed })
    }

    @Test func theEnginesPillShowsTheLegsFlagAlone() async throws {
        let r = BrokerRig()
        try r.sequence("486", T.busSequence)
        try r.vehicle("YX61DPF", T.busCalls(from: 2, first: T.at(1)))
        var leg = T.busLeg(walk: nil)
        leg.direction = Self.flag
        r.session.start(TripStartRequest(plan: T.plan([leg]), alreadyOnBoard: true))
        await r.at(T.t0)
        await r.at(T.at(0.5))
        let pill = try #require(OnBoardPillPresentation.make(try #require(r.now), at: T.at(0.5)))
        #expect(pill.title.hasSuffix("\u{00B7} towards Charlton") && !pill.title.contains("NB"), "\(pill.title)")
        #expect(pill.spokenTitle.contains("towards Charlton, as signed"), "\(pill.spokenTitle)")
        #expect(!pill.titleLine.runs(.full).contains { $0.style == .computed })
    }

    // MARK: Decision 3: the ended footer

    @Test func theEndedFooterSaysExactlyJBsWords() throws {
        let words = "Trip ended, app has stopped following this trip"
        #expect(CopyKey.tripEndedState.text(.full) == words)
        #expect(CopyKey.tripEndedState.text(.spoken) == words)
        let m = TripScreenModel.make(TripFixtures.make(.ended))
        let state = try #require(m.stateLine(now: TripFixtures.referenceNow))
        #expect(state.text() == words && state.text(.spoken) == words)
        #expect(m.footerLine(now: TripFixtures.referenceNow)?.text() == words)
    }

    @Test func theEndedFooterIsNotTheInstructionRepeated() throws {
        let m = TripScreenModel.make(TripFixtures.make(.ended))
        #expect(m.now.instruction.text() == "Trip ended")
        #expect(try #require(m.stateLine(now: TripFixtures.referenceNow)).text() != m.now.instruction.text(), "R55")
        let short = CopyKey.tripEndedState.text(.short)
        #expect(short != CopyKey.tripEndedState.rawValue && !short.isEmpty, "X1-6: a short form, never a raw key")
    }

    // MARK: P9 FAIL (K31, 20 Oct): the phone's QA fixture path

    /// On the phone (`-qaTripPhase onBoard`) the pill said "On board \u{00B7} 486 to North Greenwich" with no bound while the trip header
    /// of the same fixture showed "NB". The fixture session built its pill without the leg's direction (X1-7).
    @Test func theQAFixtureThePhoneOpensShowsTheBoundInThePill() throws {
        let session = FixtureTripSession(TripFixture(qaPhase: .onBoard), now: TripFixtures.referenceNow)
        let now = try #require(session.current)
        let pill = try #require(OnBoardPillPresentation.make(now, at: TripFixtures.referenceNow))
        #expect(pill.title == "On board \u{00B7} 486 to North Greenwich \u{00B7} NB", "\(pill.title)")
        #expect(pill.spokenTitle.contains("heading north, worked out by the app"), "\(pill.spokenTitle)")
        #expect(pill.titleLine.runs(.full).last?.style == .computed)
    }

    @Test func everyFixturePillOfALegNamesThatLegsDirection() throws {
        var checked = 0
        for f in TripFixture.allCases {
            let m = TripFixtures.make(f)
            guard let pill = m.pill, pill.legIndex == m.legIndex, pill.handsOverTo == nil,
                  pill.title.kind == .pillOnBoard || pill.title.kind == .pillOnBoardTowards,
                  let direction = m.leg.direction?.argument?.text(.full) else { continue }
            checked += 1
            #expect(pill.title.text(.full).hasSuffix("\u{00B7} \(direction)"), "\(f.rawValue): \(pill.title.text(.full)) lacks \(direction)")
        }
        #expect(checked >= 4, "the loop covered the fixture pills (\(checked))")
    }
}
