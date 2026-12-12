import Application
import SwiftUI

// Change 261 (K10, JB 19 Oct 14:3x chose option a): a destination shrinks AS A WHOLE, just enough that its longest word
// fits on one line; never a break inside a word, never a hyphen drawn for one ("Cockfos-/ters", "Waltham-/stow Central").
// Whole words still wrap onto further lines ("Walthamstow / Central"); only a word wider than the line shrinks the text.
//
// How: the same text is offered at each text size from the rider's own down to Large (one step at a time); the first whose
// widest word fits the line is drawn (`ViewThatFits`), so the shrink is the least that fits. Every font in the package is a
// text style (`Font.custom(_:size:relativeTo:)` included), so the step scales it. Below Large nothing shrinks further: a word
// still wider than the line then breaks as the system does (the last resort, never reached by a London station name).

public enum WholeWordFit {
    /// The words of `text`: what the line can break between (spaces, hyphens, slashes). Empty parts are dropped.
    public static func words(in text: String) -> [String] {
        let breaks = CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "-\u{2010}\u{2013}\u{2014}/"))
        return text.components(separatedBy: breaks).filter { !$0.isEmpty }
    }

    /// The sizes to try, the rider's first and each smaller one after it, down to Large (or the rider's own when it is smaller).
    public static func candidates(from current: DynamicTypeSize) -> [DynamicTypeSize] {
        let floor = min(current, DynamicTypeSize.large)
        return DynamicTypeSize.allCases.filter { $0 <= current && $0 >= floor }.reversed()
    }

    /// The first candidate whose widest word fits `available`, else the last (the smallest). `widestWord` measures the widest
    /// word at a size. A width that is not a number or not positive is nothing to fit: the rider's own size.
    public static func chosen(from current: DynamicTypeSize, available: CGFloat, widestWord: (DynamicTypeSize) -> CGFloat) -> DynamicTypeSize {
        guard available.isFinite, available > 0 else { return current }
        let sizes = candidates(from: current)
        for size in sizes {
            let w = widestWord(size)
            if !w.isFinite || w <= available { return size }
        }
        return sizes.last ?? current
    }
}

/// Text that shrinks as a whole until its longest word fits one line. `style` is applied to the text and to the measure of
/// its words, so both are drawn the same way (the theme's role, colour, weight).
public struct WholeWordText<Styled: View>: View {
    private let text: String
    private let style: (Text) -> Styled
    @Environment(\.dynamicTypeSize) private var typeSize

    public init(_ text: String, @ViewBuilder style: @escaping (Text) -> Styled) {
        self.text = text
        self.style = style
    }

    public var body: some View {
        let words = WholeWordFit.words(in: text)
        let sizes = WholeWordFit.candidates(from: typeSize)
        if words.count < 2 && sizes.count < 2 {
            style(Text(text))
        } else {
            ViewThatFits(in: .horizontal) {
                ForEach(sizes, id: \.self) { size in
                    WidestWordLayout {
                        ZStack(alignment: .leading) {
                            ForEach(Array(words.enumerated()), id: \.offset) { _, word in style(Text(word)).fixedSize() }
                        }
                        .hidden()
                        .accessibilityHidden(true)
                        style(Text(text))
                    }
                    .dynamicTypeSize(...size)
                }
            }
        }
    }
}

extension WholeWordText where Styled == Text {
    public init(_ text: String) { self.init(text, style: { $0 }) }
}

/// Two subviews: a hidden measure of the widest word, then the text. Its ideal width is the widest word (what
/// `ViewThatFits` tests); given a width, the text wraps within it as `Text` does.
struct WidestWordLayout: Layout {
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard subviews.count == 2 else { return .zero }
        let text = subviews[1]
        guard let width = proposal.width else {
            let widest = subviews[0].sizeThatFits(.unspecified).width
            let size = text.sizeThatFits(ProposedViewSize(width: widest, height: nil))
            return CGSize(width: max(widest, size.width), height: size.height)
        }
        return text.sizeThatFits(ProposedViewSize(width: width, height: proposal.height))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard subviews.count == 2 else { return }
        subviews[0].place(at: bounds.origin, anchor: .topLeading, proposal: .unspecified)
        subviews[1].place(at: bounds.origin, anchor: .topLeading, proposal: ProposedViewSize(width: bounds.width, height: bounds.height))
    }
}
