@testable import Presentation
@testable import Application
@testable import Domain
@testable import LookFeature
@testable import Composition
@testable import TestSupport
import Foundation
import Testing

// JB's two defects on the new Station Board (14 Oct, Nadine Street, 486/380 rows; audit B7, C1):
// 1. a bus row said "Platform M": at a bus stop it is "Stop M";
// 2. no row at a bus stop carried a direction: the broker's `directionLabel` (sign word + worked-out heading) was
//    never read, and TfL leaves a bus's destination id empty, so the older `directionEstimate` is empty too.
// These tests use only API the board had before the fix, and each failed on it (origin/main fcf6723).

@Suite("Board: Stop M, not Platform M (defect 1)")
struct BoardStopLetterTests {
    @Test func aBusRowSaysStopNotPlatform() throws {
        let r = try #require(try busBoard(nadine486).rows.first)
        #expect(r.platformPhrase.text() == "Stop M")
        #expect(r.platformPhrase.text(.short) == "Stop M")
        #expect(r.platformPhrase.text(.spoken) == "Stop M")
        let spoken = r.spokenLabel(now: fixtureNow, source: Phrase(.providerTfL))
        #expect(spoken.contains("Stop M") && !spoken.contains("Platform"), "VoiceOver read: \(spoken)")
    }

    @Test func aBusStopsGroupAndPlatformViewSayStop() throws {
        let m = try busBoard(nadine486 + "," + nadine380)
        let g = try #require(m.platformGroups.first)
        #expect(g.heading.text().hasPrefix("Stop M"), "group heading: \(g.heading.text())")
        #expect(!g.heading.text(.spoken).contains("Platform"))
        #expect(m.platformView("M")?.title.text() == "Stop M")
    }

    @Test func aBusWithNoLetterIsNotAPlatformNotShown() throws {
        let noLetter = nadine486.replacingOccurrences(of: #""platform":"M""#, with: #""platform":"null""#)
            .replacingOccurrences(of: #""stopLetter":"M""#, with: #""stopLetter":null"#)
        let r = try #require(try busBoard(noLetter).rows.first)
        #expect(r.platformPhrase.text() == "-")
        #expect(r.platformPhrase.text(.spoken) == "Stop not shown yet")
    }

    /// A hub: each row is labelled by its own mode.
    @Test func aHubLabelsEachRowByItsOwnMode() throws {
        let m = try busBoard(jubileeEastbound + "," + nadine486)
        #expect(m.rows.map { $0.platformPhrase.text() } == ["Platform 2", "Stop M"])
        #expect(m.rows.map { $0.platformPhrase.text(.spoken) } == ["Platform 2", "Stop M"])
    }

    @Test func aReplacementBusIsAStopToo() throws {
        let r = try #require(try busBoard(#"""
        {"line":"Southeastern","mode":"replacement-bus","platform":"B","destination":"Dartford",
         "expectedAt":"2026-10-12T07:04:00Z","scheduledAt":"2026-10-12T07:04:00Z","secondsToArrive":240}
        """#).rows.first)
        #expect(r.platformPhrase.text() == "Stop B")
    }
}

@Suite("Board: every destination carries its direction (defect 2)")
struct BoardRowDirectionTests {
    private func spoken(_ rows: String) throws -> [String] {
        try busBoard(rows).rows.map { $0.spokenLabel(now: fixtureNow, source: Phrase(.providerTfL)) }
    }

    /// With no flag on the stop (neither a sign word nor a flag), the broker's worked-out heading.
    @Test func aBusRowCarriesTheBrokersHeading() throws {
        let s = try spoken(nadine486.replacingOccurrences(of: #""towards":"Charlton""#, with: #""towards":null"#) + "," + nadine380.replacingOccurrences(of: #""towards":"Charlton""#, with: #""towards":null"#))
        #expect(s[0].contains("heading north-west, worked out by the app"), "486: \(s[0])")
        #expect(s[1].contains("heading south-west, worked out by the app"), "380: \(s[1])")
    }

    /// The flag is the stop's official sign: said as signed, and alone (JB, 14 Oct, "Flag only").
    @Test func theStopFlagsTowardsIsTheSignAndStandsAlone() throws {
        let s = try #require(try spoken(nadine486).first)
        #expect(s.contains("towards Charlton, as signed") && !s.contains("worked out"), "\(s)")
    }

    /// The sign takes precedence (JB, 14 Oct): the platform's word alone, said as signed.
    @Test func aTubeSignWordIsSaidAsSigned() throws {
        let s = try #require(try spoken(jubileeEastbound).first)
        #expect(s.contains("Eastbound, as signed") && !s.contains("worked out"), "\(s)")
    }

    /// TfL's trip direction is not a sign word: it is never drawn or read.
    @Test func inboundAndOutboundAreNeverShown() throws {
        for word in ["inbound", "outbound", "Inbound", "null", ""] {
            let row = nadine486.replacingOccurrences(of: #""stopLetter":"M""#, with: #""stopLetter":"M","direction":"\#(word)""#)
                .replacingOccurrences(of: #""heading":"NW""#, with: #""heading":null"#)
                .replacingOccurrences(of: #""bearingDeg":312"#, with: #""bearingDeg":null"#)
                .replacingOccurrences(of: #""towards":"Charlton""#, with: #""towards":"null""#)
            let s = try #require(try spoken(row).first)
            #expect(!s.lowercased().contains("inbound") && !s.lowercased().contains("outbound") && !s.contains("null"), "\(s)")
            #expect(!s.contains("as signed") && !s.contains("worked out"), "nothing to say, so nothing said: \(s)")
        }
    }

    /// A broker older than Change 105 sends only the 4-point estimate: it is a worked-out heading, said as one.
    @Test func anOlderBrokersEstimateIsAWorkedOutHeading() throws {
        let s = try #require(try spoken(#"""
        {"line":"Southeastern","mode":"national-rail","platform":"1","destination":"London Cannon Street",
         "expectedAt":"2026-10-12T07:04:00Z","scheduledAt":"2026-10-12T07:04:00Z","secondsToArrive":240,
         "directionEstimate":"Westbound"}
        """#).first)
        #expect(s.contains("heading west, worked out by the app"), "\(s)")
    }
}
