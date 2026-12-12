@testable import Presentation
@testable import Application
@testable import Domain
@testable import LookFeature
@testable import Composition
@testable import TestSupport
import Foundation
import Testing

// Review of board-stop-and-direction (14 Oct): each test failed on 422fc97.

@Suite("Board review fixes: pier berths, replacement-bus BUS, the label's sign")
struct BoardReviewFixesTests {
    /// TfL names a river pier's berth by the trip's direction ("outbound"): that is no pier and is never shown.
    @Test func aPiersInboundOrOutboundBerthIsNeverShown() throws {
        for berth in ["outbound", "Inbound", "OUTBOUND"] {
            let m = try busBoard(#"""
            {"line":"RB1","mode":"river-bus","platform":"\#(berth)","destination":"Embankment Pier",
             "expectedAt":"2026-10-12T07:04:00Z","scheduledAt":"2026-10-12T07:04:00Z","secondsToArrive":240},
            {"line":"RB1","mode":"river-bus","platform":"\#(berth)","destination":"Barking Riverside Pier",
             "expectedAt":"2026-10-12T07:09:00Z","scheduledAt":"2026-10-12T07:09:00Z","secondsToArrive":540}
            """#)
            let r = try #require(m.rows.first)
            #expect(r.platform == nil, "berth \(berth) shown as the pier")
            #expect(r.platformPhrase.text() == "-")
            let spoken = r.spokenLabel(now: fixtureNow, source: Phrase(.providerTfL)).lowercased()
            #expect(!spoken.contains("inbound") && !spoken.contains("outbound"), "\(spoken)")
            #expect(!m.filters.contains { if case .platform = $0 { true } else { false } })
        }
    }

    /// Darwin gives a rail replacement bus the "platform" BUS: no stop letter, and it does not make a station's
    /// Platforms tab "Platforms & stops".
    @Test func aReplacementBusOnBUSIsNoStopLetter() throws {
        let m = try busBoard(#"""
        {"line":"Southeastern","mode":"national-rail","platform":"1","destination":"London Cannon Street",
         "expectedAt":"2026-10-12T07:04:00Z","scheduledAt":"2026-10-12T07:04:00Z","secondsToArrive":240,"serviceId":"A"},
        {"line":"Southeastern","mode":"national-rail","platform":"2","destination":"Dartford",
         "expectedAt":"2026-10-12T07:06:00Z","scheduledAt":"2026-10-12T07:06:00Z","secondsToArrive":360,"serviceId":"B"},
        {"line":"Southeastern","mode":"replacement-bus","platform":"BUS","destination":"Gravesend",
         "expectedAt":"2026-10-12T07:08:00Z","scheduledAt":"2026-10-12T07:08:00Z","secondsToArrive":480,"serviceId":"C"}
        """#)
        let bus = try #require(m.rows.first { $0.mode == .replacementBus })
        #expect(bus.platform == nil && bus.platformPhrase.text() == "-", "\(bus.platformPhrase.text())")
        #expect(m.points == .platforms)
        #expect(m.tabPhrase(.platforms).text() == "Platforms" && m.pointColumnPhrase.text(.short) == "Pl")
        #expect(!m.filters.contains(.platform("BUS")))
    }

    /// When the broker sends a `directionLabel`, its sign (null for DLR, Overground, Elizabeth line) is the sign:
    /// the older `direction` field is not read back in.
    @Test func theLabelsSignIsTheSignWhenALabelIsSent() throws {
        let unsigned = DirectionLabel.board(direction: "Eastbound", estimate: nil,
                                            label: BoardDirectionLabelWire(sign: nil, heading: "SE", headingBasis: "destination", bearingDeg: 133))
        #expect(unsigned?.sign == nil && unsigned?.heading == .se)
        // No label (a broker older than Change 105): the older field is all there is.
        #expect(DirectionLabel.board(direction: "Eastbound", estimate: nil, label: nil)?.sign == "Eastbound")
        let r = try #require(try busBoard(#"""
        {"line":"DLR","mode":"dlr","platform":"3","direction":"Eastbound","destination":"Woolwich Arsenal DLR Station",
         "expectedAt":"2026-10-12T07:03:00Z","scheduledAt":"2026-10-12T07:03:00Z","secondsToArrive":180,
         "directionLabel":{"sign":null,"heading":"SE","headingBasis":"destination","bearingDeg":133}}
        """#).rows.first)
        #expect(r.direction?.sign == nil && r.direction?.text() == "SEB")
    }
}
