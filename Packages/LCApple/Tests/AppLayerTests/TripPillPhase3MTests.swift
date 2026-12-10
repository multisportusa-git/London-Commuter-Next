@testable import Presentation
@testable import Application
@testable import Domain
@testable import Device
@testable import LookFeature
@testable import Composition
@testable import TestSupport
import Foundation
import Testing

// L0 phase 3, lane M, PR 2 (trip presentation): R265 (the On board pill names the direction, visually and for VoiceOver),
// R55 (an ended trip does not say "Trip ended" twice), R290 (the pill's state line may take two lines, so the age is not cut).
// Each test failed first (the PR description says how).

private let pillSource: String = {
    (try? SourceTree.read("RootOverlayViews.swift")) ?? ""
}()

@Suite("Lane M PR 2: the On board pill's direction and the ended trip (R265, R55, R290)")
@MainActor
struct TripPillPhase3MTests {
    // MARK: R265 the sentence

    @Test func aSignedDirectionIsShownAloneAndSaidAsSigned() {
        let line = TripLine(.pillOnBoard, TripLineArgs(stop: "North Greenwich", line: "486", direction: DirectionLabel(sign: "Northbound")))
        #expect(line.isComplete)
        #expect(line.text(.full) == "On board \u{00B7} 486 to North Greenwich \u{00B7} Northbound")
        #expect(line.text(.spoken).contains("Northbound, as signed"))
        #expect(!line.text(.spoken).contains("worked out"))
        #expect(line.runs(.full).contains { $0.style == .sign && $0.text.contains("Northbound") })
        #expect(!line.runs(.full).contains { $0.style == .computed }, "never both")
    }

    @Test func aWorkedOutDirectionIsTheBoundAndSaidAsWorkedOut() {
        let d = DirectionLabel(heading: .n, basis: .endpoints)
        let line = TripLine(.pillOnBoard, TripLineArgs(stop: "North Greenwich", line: "486", direction: d))
        #expect(line.text(.full) == "On board \u{00B7} 486 to North Greenwich \u{00B7} NB")
        #expect(line.text(.spoken).contains("heading north, worked out by the app"))
        #expect(line.runs(.full).contains { $0.style == .computed && $0.point == .n }, "italic, with the needle turned to north")
    }

    @Test func theTowardsFormCarriesTheDirectionToo() {
        let line = TripLine(.pillOnBoardTowards, TripLineArgs(line: "486", towards: "North Greenwich", direction: DirectionLabel(heading: .ne, basis: .endpoints)))
        #expect(line.isComplete && line.text(.full) == "On board \u{00B7} 486 towards North Greenwich \u{00B7} NEB")
        #expect(line.text(.short).contains("NEB") && line.text(.spoken).contains("north-east"))
    }

    @Test func withNoDirectionThePillSaysWhatItAlwaysDid() {
        let a = TripLine(.pillOnBoard, TripLineArgs(stop: "North Greenwich", line: "486"))
        #expect(a.text(.full) == "On board \u{00B7} 486 to North Greenwich")
        let empty = TripLine(.pillOnBoard, TripLineArgs(stop: "North Greenwich", line: "486", direction: DirectionLabel()))
        #expect(empty.isComplete && empty.text(.full) == a.text(.full), "an empty label is no label, and never a raw {direction}")
        let unknown = TripLine(.pillOnBoard, TripLineArgs(stop: "North Greenwich", line: "486", direction: DirectionLabel(heading: .unknown)))
        #expect(unknown.isComplete && unknown.text(.full) == a.text(.full))
    }

    @Test func theNewSentencesHaveAllThreeVariants() {
        for key in [CopyKey.tripPillOnBoardDirection, .tripPillOnBoardTowardsDirection, .tripEndedState] {
            let full = key.text(.full), short = key.text(.short), spoken = key.text(.spoken)
            #expect(full != key.rawValue && short != key.rawValue && spoken != key.rawValue, "\(key.rawValue): words, not a raw key")
            #expect(short != full, "\(key.rawValue): a short form of its own")
        }
        #expect(CopyKey.tripPillOnBoardDirection.placeholders(.spoken).contains("direction"))
    }

    // MARK: R265 the pill the engine builds

    @Test func theEnginesPillNamesTheLegsDirection() async throws {
        let r = BrokerRig()
        try r.sequence("486", T.busSequence)
        try r.vehicle("YX61DPF", T.busCalls(from: 2, first: T.at(1)))
        r.session.start(TripStartRequest(plan: T.plan([T.busLeg(walk: nil)]), alreadyOnBoard: true))
        await r.at(T.t0)
        await r.at(T.at(0.5))
        let now = try #require(r.now)
        let pill = try #require(OnBoardPillPresentation.make(now, at: T.at(0.5)))
        #expect(pill.title.hasSuffix("\u{00B7} NB"), "the leg's worked-out bound: \(pill.title)")
        #expect(pill.spokenTitle.contains("heading north, worked out by the app"), "VoiceOver: \(pill.spokenTitle)")
        #expect(pill.accessibilityLabel.hasPrefix(pill.spokenTitle))
        #expect(pill.titleLine.runs(.full).contains { $0.style == .computed }, "the view draws the runs")
    }

    @Test func aSignedLegsPillShowsTheSignAlone() async throws {
        let r = BrokerRig()
        try r.sequence("486", T.busSequence)
        try r.vehicle("YX61DPF", T.busCalls(from: 2, first: T.at(1)))
        var leg = T.busLeg(walk: nil)
        leg.direction = DirectionLabel(sign: "Northbound", heading: .n, basis: .stopBearing, bearing: 0)
        r.session.start(TripStartRequest(plan: T.plan([leg]), alreadyOnBoard: true))
        await r.at(T.t0)
        await r.at(T.at(0.5))
        let pill = try #require(OnBoardPillPresentation.make(try #require(r.now), at: T.at(0.5)))
        #expect(pill.title.hasSuffix("\u{00B7} Northbound") && !pill.title.contains("NB"), "\(pill.title)")
        #expect(pill.spokenTitle.contains("Northbound, as signed"))
    }

    // MARK: R55

    @Test func anEndedTripSaysItOnceInTheInstructionAndOnceDifferentlyInTheFooter() throws {
        let m = TripScreenModel.make(TripFixtures.make(.ended))
        let instruction = m.now.instruction.text()
        let state = try #require(m.stateLine(now: TripFixtures.referenceNow))
        #expect(instruction == "Trip ended")
        #expect(state.text() != instruction, "R55: the same two words twice on an otherwise empty page")
        #expect(state.key == .tripEndedState)
        #expect(m.footerLine(now: TripFixtures.referenceNow)?.key == .tripEndedState, "the footer still says something (never \"Live\")")
        #expect(state.text(.spoken) != instruction)
    }

    @Test func aClosedTripIsUnchanged() throws {
        let m = TripScreenModel.make(TripFixtures.make(.abandoned))
        #expect(m.stateLine(now: TripFixtures.referenceNow)?.key == .tripAbandoned)
    }

    // MARK: R290

    @Test func thePillsStateLineMayTakeTwoLinesSoTheAgeIsNotCut() throws {
        try #require(!pillSource.isEmpty, "RootOverlayViews.swift read")
        let line = try #require(pillSource.split(separator: "\n").first { $0.contains("Text(state)") }, "the state line's Text")
        #expect(line.contains(".lineLimit(2)") && !line.contains(".lineLimit(1)"), "\(line)")
        #expect(pillSource.contains("TripSentence(pill.titleLine"), "the title is drawn from its runs: the bound in italics, then the needle")
    }
}
