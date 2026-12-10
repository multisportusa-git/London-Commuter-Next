@testable import TestSupport
import AppKit
@testable import Presentation
@testable import Application
@testable import Domain
import Foundation
import SwiftUI
@testable import TemplateCommuter
import Testing
import ThemeWayfinder

// L2-F4 (P2, JB's commute line, phone QA of Southeastern, 15 Oct ride): on the trip's vehicle card the line plate drew
// "Southeaste / rn" at text size 100. The plate and the destination shared one HStack and the plate was squeezed below its own
// word. A line or operator name on a plate is never broken inside a word: the plate keeps its words whole (and the front display
// goes under it when the two cannot sit side by side). (A Mac render does not scale text with Dynamic Type, so every width here
// comes from measured text, not a constant.)
// Failure modes, each with a test: F1 the plate is narrower than its widest word (a word is cut) next to a long destination;
// F2 the same for the other long names (Hammersmith & City, London Overground, Elizabeth line, Thameslink, Southeastern);
// F3 the plate sits beside a destination that fits next to it: the two still share the row (no needless stacking).

@Suite("L2-F4: a line plate never breaks inside a word")
@MainActor
struct LinePlateWholeWordL2F4Tests {
    private func ctx() -> SlotContext { SlotContext(tokens: ThemeWayfinder.theme.tokens, send: { _ in }) }
    private let navy = Color(.sRGB, red: 0.07, green: 0.17, blue: 0.30, opacity: 1)

    private final class Probe: @unchecked Sendable { var plate = CGSize.zero; var row = CGSize.zero; var words = CGSize.zero }

    private func plate(_ label: String) -> some View {
        CommuterLinePlate(label: label, official: navy, ground: .white, c: ctx())
    }

    private func words(_ front: String) -> some View {
        VStack(alignment: .leading, spacing: Space.xxs) {
            WholeWordText(front) { $0.role(TripVehicleEmphasis.destinationRole(ctx().tokens), reporting: .frontDisplay) }.fixedSize(horizontal: false, vertical: true)
            Text("TRAIN").role(ctx().tokens.type.caption)
        }
    }

    private func layout<V: View>(_ view: V, width: CGFloat?) {
        let host = width.map { NSHostingView(rootView: AnyView(view.frame(width: $0, alignment: .leading))) } ?? NSHostingView(rootView: AnyView(view))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: width ?? 2000, height: 800), styleMask: [.titled], backing: .buffered, defer: false)
        window.contentView = host
        for _ in 0..<4 {
            host.layoutSubtreeIfNeeded()
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        }
    }

    /// The plate's own ideal size (one line, nothing squeezed).
    private func ideal(_ label: String) -> CGSize {
        let probe = Probe()
        layout(plate(label).onGeometryChange(for: CGSize.self, of: { $0.size }) { probe.plate = $0 }, width: nil)
        return probe.plate
    }

    /// The plate and the row as the vehicle card draws them in `width`.
    private func card(label: String, front: String, width: CGFloat) -> (plate: CGSize, row: CGSize, words: CGSize) {
        let probe = Probe()
        let head = CommuterVehicleHead(
            plate: { plate(label).onGeometryChange(for: CGSize.self, of: { $0.size }) { probe.plate = $0 } },
            words: { words(front).onGeometryChange(for: CGSize.self, of: { $0.size }) { probe.words = $0 } })
            .onGeometryChange(for: CGSize.self, of: { $0.size }) { probe.row = $0 }
        layout(head, width: width)
        return (probe.plate, probe.row, probe.words)
    }

    private func widestWord(_ label: String) -> String {
        WholeWordFit.words(in: label).max { ideal($0).width < ideal($1).width } ?? label
    }

    /// F1: a width where the plate fits whole but the destination's longest word cannot sit beside it.
    @Test func southeasternIsNotCutBesideALongDestination() {
        let whole = ideal("Southeastern")
        #expect(whole.width > 40 && whole.height > 5, "measured")
        let front = "London Cannon Street"
        let wordWidth = WholeWordFit.words(in: front).map { w in
            let probe = Probe()
            layout(Text(w).role(TripVehicleEmphasis.destinationRole(ctx().tokens), reporting: .frontDisplay).fixedSize()
                .onGeometryChange(for: CGSize.self, of: { $0.size }) { probe.plate = $0 }, width: nil)
            return probe.plate.width
        }.max() ?? 0
        let width = whole.width + Space.m + wordWidth - 6
        let r = card(label: "Southeastern", front: front, width: width)
        #expect(r.plate.width >= whole.width - 1, "F1: the plate is \(r.plate.width) wide, its word needs \(whole.width) (side by side it is squeezed)")
        #expect(r.plate.height <= whole.height + 1, "F1: the plate wrapped: \(r.plate.height) high against one line, \(whole.height)")
    }

    /// F2: whatever the name, the plate is never narrower than its widest word plus its padding, at a width where the words
    /// beside it have to give way.
    @Test func everyLongNameKeepsItsWordsWhole() {
        for label in ["Southeastern", "Hammersmith & City", "London Overground", "Elizabeth line", "Thameslink", "Waterloo & City"] {
            let word = ideal(widestWord(label)).width
            let front = "London Cannon Street"
            let width = word + Space.m + 70
            let r = card(label: label, front: front, width: width)
            #expect(r.plate.width >= word - 1, "F2 \(label): plate \(r.plate.width) wide, widest word needs \(word)")
        }
    }

    /// F3: a short line and a short destination still share the row.
    @Test func shortThingsStillShareTheRow() {
        let whole = ideal("Northern")
        let probe = Probe()
        layout(words("Bank").onGeometryChange(for: CGSize.self, of: { $0.size }) { probe.plate = $0 }, width: nil)
        let r = card(label: "Northern", front: "Bank", width: whole.width + Space.m + probe.plate.width + 40)
        #expect(r.row.height < whole.height + probe.plate.height, "F3: stacked: row \(r.row.height), plate \(whole.height), words \(probe.plate.height)")
    }

    private func widestWordWidth(_ text: String) -> CGFloat {
        WholeWordFit.words(in: text).map { w in
            let probe = Probe()
            layout(Text(w).role(TripVehicleEmphasis.destinationRole(ctx().tokens), reporting: .frontDisplay).fixedSize()
                .onGeometryChange(for: CGSize.self, of: { $0.size }) { probe.plate = $0 }, width: nil)
            return probe.plate.width
        }.max() ?? 0
    }

    /// F4 (review of 34e85b47): the plate's widest word plus the destination's widest word fits, the plate's whole name plus
    /// that word does not. The plate wraps between its words; the destination keeps its widest word whole and at its own size
    /// (a width under that word makes WholeWordText step it down) and the two still share the row.
    @Test func aMultiWordPlateWrapsInsteadOfSqueezingTheDestination() {
        let front = "London Cannon Street"
        let destWord = widestWordWidth(front)
        for label in ["Hammersmith & City", "London Overground", "Waterloo & City"] {
            let one = ideal(label)
            let word = ideal(widestWord(label)).width
            #expect(word + Space.m + destWord < one.width + Space.m + destWord - 4, "\(label): needs a plate wider whole than by its widest word")
            let r = card(label: label, front: front, width: word + Space.m + destWord + 2)
            #expect(r.words.width >= destWord - 1, "F4 \(label): destination \(r.words.width) wide, its widest word needs \(destWord) (squeezed by the plate)")
            #expect(r.plate.width >= word - 1, "F4 \(label): plate \(r.plate.width) wide, widest word needs \(word)")
            #expect(r.plate.height > one.height + 1, "F4 \(label): the plate did not wrap between words (\(r.plate.height) high, one line \(one.height))")
            #expect(r.row.height < r.plate.height + r.words.height, "F4 \(label): stacked, not side by side")
        }
    }

    /// F5 (shrink path): a card narrower than the plate's widest word stacks the destination and the plate shrinks as a whole:
    /// it never draws wider than the card.
    @Test func aCardNarrowerThanTheWidestWordShrinksThePlate() {
        let word = ideal(widestWord("Southeastern")).width
        let width = word - 20
        let r = card(label: "Southeastern", front: "London Cannon Street", width: width)
        #expect(r.plate.width <= width + 0.5, "F5: plate \(r.plate.width) wide in a card \(width) wide")
        #expect(r.plate.width > 0 && r.words.width > 0, "F5: nothing drawn")
    }
}
