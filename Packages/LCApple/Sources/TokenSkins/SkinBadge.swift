import Application
import Presentation
import SwiftUI

// A mode's or line's badge in its OFFICIAL colour (JB, 17 Oct, every theme: "THE GLYPHS THEMSELVES RETAIN THEIR DEFAULT COLORS ...
// IN THE EVENT THERE IS A CONTRAST ISSUE THEN USING THE ALT VERSION ... IS APPROVED WITH THE RED FRAME, WHITE BACKGROUND, BLACK BUS").
// The colour comes from the app's source (`ChassisOfficial`, the one palette); the template names no hex. Three looks:
//  - filled: the official colour as the badge's fill, the glyph in white or black, whichever reads better on it;
//  - framed (the alternative, when the official colour is under 3:1 against what the badge sits on): a white plate, the official
//    colour as its frame, a black glyph;
//  - plain: no official colour (no source, a neutral glyph, High Contrast): the theme's own, as it always was.

extension View {
    /// The font only when there is one (so an inherited font is never wiped).
    @ViewBuilder fileprivate func optionalFont(_ font: Font?) -> some View {
        if let font { self.font(font) } else { self }
    }
}

/// A mode glyph in a square badge. `plain` is what the theme drew before (ink on its own fill); the official look replaces it.
struct SkinModeBadge: View {
    let symbol: String
    let official: Color?
    let ground: Color
    let c: SlotContext
    var size: CGFloat = 36
    var font: Font?
    /// The theme's own look when there is no official colour: the glyph's ink, the square's fill and an optional edge.
    var plainInk: Color
    var plainFill: Color
    var plainEdge: (Color, CGFloat)?

    var body: some View {
        let radius = c.tokens.shape.radiusS
        switch OfficialBadgeStyle.resolve(official: official, ground: ground, solid: c.isSolid) {
        case .plain:
            Image(systemName: symbol).optionalFont(font).foregroundStyle(plainInk)
                .frame(width: size, height: size)
                .background(RoundedRectangle(cornerRadius: radius).fill(plainFill))
                .overlay { if let e = plainEdge { RoundedRectangle(cornerRadius: radius).stroke(e.0, lineWidth: e.1) } }
                .accessibilityHidden(true)
        case let .filled(fill, ink):
            Image(systemName: symbol).optionalFont(font).foregroundStyle(ink)
                .frame(width: size, height: size)
                .background(RoundedRectangle(cornerRadius: radius).fill(fill))
                .accessibilityHidden(true)
        case let .framed(line):
            Image(systemName: symbol).optionalFont(font).foregroundStyle(Color.black)
                .frame(width: size, height: size)
                .background(RoundedRectangle(cornerRadius: radius).fill(Color.white))
                .overlay(RoundedRectangle(cornerRadius: radius).strokeBorder(line, lineWidth: 2))
                .accessibilityHidden(true)
        }
    }
}

/// A line or route name on a small plate in its official colour (a bus route red, each line its own): the colour as the fill, or a
/// white plate framed in it when it is too close to what the plate sits on; with no colour, the theme's own plate. Shared by the
/// board row (M0-P9-B-1: the rider can tell which bus) and the trip's vehicle card.
struct SkinLinePlate: View {
    let label: String
    let official: Color?
    let ground: Color
    let c: SlotContext
    /// The role the destination above the plate is drawn in (a board style's row): the plate is lettered smaller than it. nil: the
    /// theme's numerals, as on the theme's own board and the trip's vehicle card.
    var under: TypeRole?

    var body: some View {
        let role = under.map { c.tokens.type.numerals.quieter(than: $0) } ?? c.tokens.type.numerals
        // L2-F4: the name wraps only between its words ("Hammersmith / & City") and shrinks as a whole when one word is wider than
        // the plate: never "Southeaste / rn" (WholeWordText, as the destination beside it).
        let text = WholeWordText(label) { $0.role(role, reporting: .line) }.fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, Space.s).padding(.vertical, Space.xxs)
        switch OfficialBadgeStyle.resolve(official: official, ground: ground, solid: c.isSolid, words: true) {
        case .plain:
            text.foregroundStyle(c.plateText).skinPlate(c.tokens, size: .s, fill: c.plateFill, hairline: c.isSolid)
        case let .filled(fill, ink):
            text.foregroundStyle(ink).skinPlate(c.tokens, size: .s, fill: fill)
        case let .framed(line):
            text.foregroundStyle(Color.black).skinPlate(c.tokens, size: .s, fill: .white)
                .overlay(RoundedRectangle(cornerRadius: c.tokens.shape.radiusS).strokeBorder(line, lineWidth: 2))
        }
    }
}
