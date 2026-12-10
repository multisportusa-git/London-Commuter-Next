@testable import TestSupport
import AppKit
@testable import Presentation
@testable import Application
@testable import Domain
import Foundation
import SwiftUI
import Testing
@testable import TemplateLine
import ThemeWayfinder

// KJ / P1-F-1 (L1 click-through, Line x Wayfinder): the trip vehicle card drew "South-/eastern": the line and the front display
// shared the row, so the operator name got less than its own word and broke inside it. The card's first row keeps the name
// whole: when the name's word and the front display's words do not fit side by side, the front display goes under it.
// (A Mac render does not scale text with Dynamic Type, so every width here comes from measured text, not a constant.)

@Suite("KJ: the vehicle card keeps the operator whole")
@MainActor
struct VehicleCardWholeWordKJTests {
    private func ctx() -> SlotContext { SlotContext(tokens: ThemeWayfinder.theme.tokens, send: { _ in }) }

    /// The size of the card's first row at `width` (nil: its own ideal size, one line).
    private func size(line: String?, front: String?, width: CGFloat?) -> CGSize {
        size(of: LineVehicleHead(line: line, front: front, ctx: ctx()), width: width)
    }

    /// The first row as the card drew it before KJ (the line and the front display always side by side).
    private struct SideBySideHead: View {
        let line: String
        let front: String
        let ctx: SlotContext
        var body: some View {
            let palette = LinePalette(ctx)
            LineAdaptiveStack(spacing: Space.s) {
                WholeWordText(line) { $0.role(palette.tokens.type.title) }.lineWraps()
                WholeWordText(front) { $0.role(TripVehicleEmphasis.destinationRole(palette.tokens), reporting: .frontDisplay) }.lineWraps()
            }
        }
    }

    private func size(of head: some View, width: CGFloat?) -> CGSize {
        let host = width.map { NSHostingView(rootView: AnyView(head.frame(width: $0, alignment: .leading))) }
            ?? NSHostingView(rootView: AnyView(head))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: width ?? 2000, height: 800), styleMask: [.titled], backing: .buffered, defer: false)
        window.contentView = host
        for _ in 0..<4 {
            host.layoutSubtreeIfNeeded()
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        }
        return host.fittingSize
    }

    /// The size of the row itself (not of the window): what the row takes of `width`.
    private func rowSize(of head: some View, width: CGFloat) -> CGSize {
        let probe = Probe()
        let measured = head.onGeometryChange(for: CGSize.self, of: { $0.size }) { probe.size = $0 }
        _ = size(of: measured, width: width)
        return probe.size
    }

    private final class Probe: @unchecked Sendable { var size = CGSize.zero }

    /// A width where the name fits whole but the two cannot sit side by side. Side by side the row fills the width and the name
    /// is cut inside its word; the card must be the name on one line with the front display under it, so the row is only as
    /// wide as the name. (Compared by width: the heights of the two layouts can be equal by chance.)
    @Test func theOperatorIsNeverSplitInsideItsWord() {
        let name = size(line: "Southeastern", front: nil, width: nil)
        #expect(name.width > 40 && name.height > 5, "measured")
        let frontWord = size(line: nil, front: "Dartford", width: nil).width
        let width = name.width + 24
        #expect(width < name.width + Space.s + frontWord, "premise: the two words do not fit side by side")
        let old = rowSize(of: SideBySideHead(line: "Southeastern", front: "Dartford", ctx: ctx()), width: width)
        // (Measured on the red run: the old row was 107.0 wide against the name's 103.5: it shares the row, so it is wider.)
        #expect(old.width > name.width + 2, "premise: side by side the row is wider than the name alone (\(old.width) vs \(name.width))")
        let card = rowSize(of: LineVehicleHead(line: "Southeastern", front: "Dartford", ctx: ctx()), width: width)
        #expect(card.width > 0, "measured")
        #expect(card.width <= name.width + 1, "name on one line, front under it: row \(card.width) wide, name alone \(name.width), side by side \(old.width)")
        let front = size(line: nil, front: "Dartford", width: width)
        #expect(abs(card.height - (name.height + Space.xxs + front.height)) < 2, "stacked height: card \(card.height)")
    }

    /// Two short things still share the row when both fit whole.
    @Test func aShortLineStaysBesideTheFrontDisplay() {
        let wide: CGFloat = 1200
        let a = size(line: "486", front: nil, width: wide).height
        let b = size(line: nil, front: "North Greenwich", width: wide).height
        let both = size(line: "486", front: "North Greenwich", width: wide).height
        #expect(abs(both - max(a, b)) < 3, "one row: \(both) vs \(max(a, b))")
    }

    /// TP06/TP07: in "End this trip?" the filled button is "Keep tracking"; "End trip" (the confirmation) is outlined.
    @Test func inTheEndQuestionKeepTrackingIsTheFilledButton() {
        let asking: [TripAction] = [.confirmEnd, .keep]
        #expect(asking.enumerated().map { LineActions.isPrimary($1, at: $0) } == [false, true])
        // Other states are as before: the first action is the filled one.
        let board: [TripAction] = [.imOn, .end]
        #expect(board.enumerated().map { LineActions.isPrimary($1, at: $0) } == [true, false])
    }
}
