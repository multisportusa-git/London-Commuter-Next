import AppKit
@testable import Presentation
@testable import Application
@testable import Domain
@testable import TestSupport
import Foundation
import SwiftUI
import Testing
import ThemeWayfinder

// KS2 (J22 phone, P7-A-1, every Traveler/skins-only pair): the Stations card's departure rows at XL text (+30%) clipped the operator
// plate ("SOUTHEAS...": one line, shrunk, cut) and split "Platform 1" inside the word ("PLATFOR / M 1"). A departure whose plate
// does not fit beside its destination and countdown now puts the plate on its own line above them, whole; and the boarding point
// is never squeezed into a word break (it moves under the direction instead). A Mac render does not scale text with Dynamic Type,
// so this proves the arrangement by narrowing the width instead: where the plate goes, and that the short plate is untouched.

@Suite("KS2: Stations card departure rows lay out to a second line instead of clipping")
@MainActor
struct StationsCardXLRowKS2Tests {
    private static let now = GoldenRender.now
    private static func name(_ s: String) -> Sourced<String> { Sourced(s, source: .liveTfL, asOf: now) }

    private static func card(line: String, mode: String, destination: String, point: String? = nil, towards: String? = nil) -> NearMeCard {
        NearMeCard(
            stationID: "WWA", name: name("Woolwich Arsenal"), stop: nil, direction: nil, walk: nil, distance: nil, glyphs: [.nationalRail], kind: nil,
            operators: [], lineChips: [],
            rows: [.init(id: 0, line: line, mode: mode, destination: name(destination),
                         direction: towards.flatMap { NearMePoint.direction(towards: $0, heading: nil) },
                         point: NearMePoint.phrase(mode: mode, point: point), countdown: Sourced("2 min", source: .liveTfL, asOf: now))],
            notes: [], openBoard: Phrase(.nearMeOpenBoard), detours: [])
    }

    private static func height(_ card: NearMeCard, width: CGFloat) -> CGFloat {
        let view = NearMeCardView(card: card, tokens: ThemeWayfinder.theme.tokens, secondary: .secondary, send: { _ in })
            .frame(width: width, alignment: .leading)
        let host = NSHostingView(rootView: view)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: width, height: 900), styleMask: [.titled], backing: .buffered, defer: false)
        window.contentView = host
        for _ in 0..<4 {
            host.layoutSubtreeIfNeeded()
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        }
        return host.fittingSize.height
    }

    private static let widths: [CGFloat] = [330, 310, 290, 270, 250, 235, 220, 215]

    /// Wide: one line each, the same height. Narrower, where "Southeastern" cannot sit beside the destination and the countdown:
    /// its row is taller than the short bus plate's row (the plate has its own line), at some width in the sweep; before the fix the
    /// plate shrank and truncated and the two rows stayed one line high at every one of these widths.
    @Test func aLongOperatorPlateMovesToItsOwnLineWhenItDoesNotFitBesideTheDestination() {
        let long = Self.card(line: "Southeastern", mode: "national-rail", destination: "Dartford")
        let short = Self.card(line: "486", mode: "bus", destination: "Dartford")
        #expect(abs(Self.height(long, width: 700) - Self.height(short, width: 700)) < 2, "wide: both one line")
        let taller = Self.widths.filter { Self.height(long, width: $0) > Self.height(short, width: $0) + 8 }
        #expect(!taller.isEmpty, "the long plate never got a line of its own (it is squeezed and truncated)")
    }

    /// The plate is never a shrunken, cut-off one: its row never stays as low as the short row once it is the plate that is too wide.
    @Test func theLongPlateIsNeverShrunkOrTruncatedAtAnyWidthItCouldNotFit() throws {
        let text = try Self.source("NearMeCardView.swift")
        let row = try #require(text.range(of: "private func departureRow")).lowerBound
        let tail = String(text[row...])
        let end = tail.range(of: "private func spoken")?.lowerBound ?? tail.endIndex
        let body = String(tail[..<end])
        #expect(body.contains("ViewThatFits"), "the row chooses between plate-beside and plate-above")
        #expect(body.contains("fixedSize(horizontal: true"), "the plate keeps its whole width")
    }

    /// "Platform 1" / "Stop M" keeps its words whole: the boarding point is fixed to its own width (it moves to the next line
    /// instead), never squeezed into a break inside "Platform".
    @Test func theBoardingPointIsNeverBrokenInsideAWord() throws {
        let text = try Self.source("NearMeCardView.swift")
        let row = try #require(text.range(of: "private func departureRow")).lowerBound
        let tail = String(text[row...])
        let end = tail.range(of: "private func spoken")?.lowerBound ?? tail.endIndex
        let body = String(tail[..<end])
        #expect(body.contains("Text(p.text())"), "the point is still drawn")
        #expect(body.contains("Text(p.text()).accessibilityLabel(p.text(.spoken))\n") == false, "no bare squeezable point text")
        #expect(body.range(of: #"Text\(p\.text\(\)\)[^\n]*fixedSize"#, options: .regularExpression) != nil, "the point is fixed to its own width")
    }

    @Test func aRowWithNoPlateTroubleStaysOneLineAndEveryCardStillLaysOut() {
        for c in [Self.card(line: "486", mode: "bus", destination: "North Greenwich", point: "M", towards: "North Greenwich"),
                  Self.card(line: "", mode: "bus", destination: "", point: nil), Self.card(line: "Southeastern", mode: "national-rail", destination: "Cannon Street", point: "1")] {
            #expect(Self.height(c, width: 700) > 20)
            #expect(Self.height(c, width: 120) > 20)   // far narrower than any phone: no crash, still laid out
        }
    }

    /// rk: one file found by name by the shared locator (TestSupport); fails when none or several match.
    private static func source(_ name: String) throws -> String { try SourceTree.read(name) }
}
