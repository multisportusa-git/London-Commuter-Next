@testable import Presentation
@testable import Application
@testable import Domain
@testable import Device
@testable import LookFeature
@testable import Composition
@testable import TestSupport
import Foundation
import Testing
@testable import ThemeWireframe

// Ledger R44 (Change 125, seen on JB's phone 14 Oct, Change 122 check): on the trip screen "End trip" (`.requestClose`)
// changed nothing visible while the screen was open: the "End this trip?" question lived only in the On board pill,
// which shows after Back (and not at all before boarding). Now the trip screen asks it itself, with the pill's own
// words and answers (End trip / Keep tracking); locked, nothing responds.

@Suite("R44: End trip asks on the trip screen")
@MainActor
struct TripEndConfirmTests {
    func onBoard() -> Rig {
        let rig = Rig()
        rig.session.start(TripStartRequest(plan: T.plan([T.busLeg(walk: nil, alight: false)]), alreadyOnBoard: true))
        return rig
    }

    @Test func endTripAsksOnTheScreen() throws {
        let rig = onBoard()
        let before = TripScreenModel.make(rig.session.current)
        #expect(before.now.actions.contains(.end))
        rig.session.send(.requestClose)
        let after = TripScreenModel.make(rig.session.current)
        #expect(after.now != before.now, "End trip changed nothing on the trip screen")
        #expect(!after.now.actions.contains(.end), "End trip is still offered while asking")
        #expect(after.spoken(.tripNow, now: T.t0).contains("End this trip?"), "the question isn't said: \(after.spoken(.tripNow, now: T.t0))")
        #expect(rig.session.current?.phase == .onBoard, "asking is not ending")
    }

    /// Before boarding there is no pill at all: the question must be on the screen or nowhere.
    @Test func beforeBoardingTheQuestionIsOnTheScreen() {
        let rig = Rig()
        rig.session.start(TripStartRequest(plan: T.plan([T.busLeg(walk: 0)])))
        #expect(rig.session.current?.phase == .atStop && rig.session.current?.pill == nil)
        rig.session.send(.requestClose)
        let s = TripScreenModel.make(rig.session.current)
        #expect(s.spoken(.tripNow, now: T.t0).contains("End this trip?"))
        #expect(s.now.actions == [.confirmEnd, .keep])
    }

    /// The pill's words and answers; "Keep tracking" puts the screen back; "End trip" ends the trip for every surface.
    @Test func theAnswersWork() {
        let rig = onBoard()
        rig.session.send(.requestClose)
        let asking = TripScreenModel.make(rig.session.current)
        #expect(asking.now.question?.text() == "End this trip?")
        #expect(asking.now.actions == [.confirmEnd, .keep])
        #expect(asking.now.actions.map { $0.title.text() } == ["End trip", "Keep tracking"])
        #expect(asking.now.actions.map(\.intent) == [.trip(.confirmClose), .trip(.cancelClose)])
        #expect(rig.session.current?.pill?.isConfirmingClose == true, "the pill asks the same question")
        // The Chassis layout and Wireframe draw it.
        #expect(TripFields.now(asking.now).contains { $0.name == .prompt && $0.text == "End this trip?" })
        rig.session.send(.cancelClose)
        let kept = TripScreenModel.make(rig.session.current)
        #expect(kept.now.question == nil && kept.now.actions.contains(.end))
        rig.session.send(.requestClose)
        rig.session.send(.confirmClose)
        #expect(rig.session.current == nil, "ended for every surface")
    }

    /// A finished trip never asks; a snapshot without the field (an older build) decodes as not asking.
    @Test func finishedNeverAsksAndOldSnapshotsDecode() throws {
        var m = TripFixtures.make(.ended)
        m.isConfirmingClose = true
        #expect(TripScreenModel.make(m).now.question == nil)
        let data = try TripSnapshot.encoder().encode(TripFixtures.make(.onBoard))
        var json = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        json["isConfirmingClose"] = nil
        let old = try JSONSerialization.data(withJSONObject: json)
        #expect(NowModel.decode(old)?.isConfirmingClose == false)
        json["isConfirmingClose"] = "garbage"
        #expect(NowModel.decode(try JSONSerialization.data(withJSONObject: json))?.isConfirmingClose == false)
    }
}
