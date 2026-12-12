import Application
import SwiftUI

/// The Departures / Arrivals / Platforms row (boardTabs), laid out so no label is ever cut or hidden (KL, P1-C-3: at JB's text
/// size "Platforms" ran off the right edge of a sideways-scrolling row). The tabs share one line while they fit; when they do
/// not (a larger text size, a longer name, a narrow phone) they stack, one per line at the full width, and a label that is still
/// wider than the line wraps onto a second line (the tab's text must allow that: no `lineLimit(1)`).
/// No scrolling: a tab is never off-screen, whatever the text size.
///
/// `equalWidths` (the default): every tab as wide as its share of the line, and one line while the labels together fit the line
/// (a segmented control; the widest may be over an equal share, the spare width is then shared out). Without it the tabs keep their own widths and share a line while the sum fits (a bare row).
public struct ChassisTabRow: Layout {
    public var spacing: CGFloat
    public var equalWidths: Bool

    public init(spacing: CGFloat, equalWidths: Bool = true) {
        self.spacing = spacing
        self.equalWidths = equalWidths
    }

    /// How tabs of these ideal (one-line) widths are laid out in `width`.
    public enum Plan: Equatable, Sendable {
        /// One line, the tabs these widths.
        case row(widths: [CGFloat])
        /// One tab per line, each the full width.
        case stacked
    }

    public static func plan(idealWidths: [CGFloat], width: CGFloat, spacing: CGFloat, equalWidths: Bool = true) -> Plan {
        guard !idealWidths.isEmpty else { return .row(widths: []) }
        let gaps = spacing * CGFloat(idealWidths.count - 1)
        guard width.isFinite else {
            let widest = idealWidths.max() ?? 0
            return .row(widths: equalWidths ? idealWidths.map { _ in widest } : idealWidths)
        }
        if equalWidths {
            let share = (width - gaps) / CGFloat(idealWidths.count)
            if (idealWidths.max() ?? 0) <= share + 0.5 { return .row(widths: idealWidths.map { _ in share }) }
            // P3: the widest label is over an equal share, but the labels together still fit one line: keep the line, each tab its
            // label plus an equal share of the spare width.
            let total = idealWidths.reduce(0, +)
            guard total + gaps <= width + 0.5 else { return .stacked }
            let extra = (width - gaps - total) / CGFloat(idealWidths.count)
            return .row(widths: idealWidths.map { $0 + extra })
        }
        return idealWidths.reduce(0, +) + gaps <= width + 0.5 ? .row(widths: idealWidths) : .stacked
    }

    private func plan(width: CGFloat?, _ subviews: Subviews) -> Plan {
        Self.plan(idealWidths: subviews.map { $0.sizeThatFits(.unspecified).width }, width: width ?? .infinity, spacing: spacing,
                  equalWidths: equalWidths)
    }

    private func heights(_ subviews: Subviews, widths: [CGFloat]) -> [CGFloat] {
        zip(subviews, widths).map { $0.sizeThatFits(ProposedViewSize(width: $1, height: nil)).height }
    }

    public func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard !subviews.isEmpty else { return .zero }
        switch plan(width: proposal.width, subviews) {
        case .row(let widths):
            let gaps = spacing * CGFloat(subviews.count - 1)
            return CGSize(width: proposal.width ?? (widths.reduce(0, +) + gaps), height: heights(subviews, widths: widths).max() ?? 0)
        case .stacked:
            let width = proposal.width ?? 0
            let h = heights(subviews, widths: subviews.map { _ in width })
            return CGSize(width: width, height: h.reduce(0, +) + spacing * CGFloat(subviews.count - 1))
        }
    }

    public func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard !subviews.isEmpty else { return }
        switch plan(width: bounds.width, subviews) {
        case .row(let widths):
            let h = heights(subviews, widths: widths)
            let height = h.max() ?? 0
            var x = bounds.minX
            for (i, subview) in subviews.enumerated() {
                subview.place(at: CGPoint(x: x, y: bounds.minY), anchor: .topLeading, proposal: ProposedViewSize(width: widths[i], height: height))
                x += widths[i] + spacing
            }
        case .stacked:
            var y = bounds.minY
            for subview in subviews {
                let height = subview.sizeThatFits(ProposedViewSize(width: bounds.width, height: nil)).height
                subview.place(at: CGPoint(x: bounds.minX, y: y), anchor: .topLeading, proposal: ProposedViewSize(width: bounds.width, height: height))
                y += height + spacing
            }
        }
    }
}

/// A tab's words in the selected weight when it is selected and the regular weight when not, laid out at the WIDER of the two
/// (M0-P4-board-1: the semibold "Departures" was a little wider than its share of the line, so the row stacked into three
/// full-width rows while Departures was selected and sat on one line when Arrivals or Platforms was). The wider copy is drawn
/// hidden, so selecting a tab never changes the row's shape; VoiceOver does not see it.
public struct ChassisTabLabel<Content: View>: View {
    let selected: Bool
    let selectedWeight: Font.Weight
    let alignment: Alignment
    let content: (Font.Weight) -> Content

    /// `alignment`: where the words sit in the wider of the two (the leading edge for left-aligned tabs).
    public init(selected: Bool, selectedWeight: Font.Weight = .semibold, alignment: Alignment = .center,
                @ViewBuilder content: @escaping (Font.Weight) -> Content) {
        self.selected = selected
        self.selectedWeight = selectedWeight
        self.alignment = alignment
        self.content = content
    }

    public var body: some View {
        ZStack(alignment: alignment) {
            content(selectedWeight).hidden()
            content(selected ? selectedWeight : .regular)
        }
    }
}
