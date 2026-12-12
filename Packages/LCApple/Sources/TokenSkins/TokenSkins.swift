import Application
import Domain
import Presentation
import SwiftUI

// TokenSkins: the slot skins the kept themes share, as token-driven views any theme can feed (they were the Commuter
// template's, P5 refactor, Change 218; that template was dropped on 10 Dec). A theme's skins ARE these: Wayfinder passes
// them as they are, Convoy and Grid are their tokens plus a variant where tokens cannot say the look. The Traveler template
// arranges them (Line draws its own slots), and the Chassis puts them in one column above Traveler's text limit. The target
// declares Presentation and the core and nothing else (F1), writes no word, hex, system font or stored value (F2), and adds
// no gesture, timer or motion.
//
// A theme feeds the renderers three ways, none of which edits them:
//  1. its tokens (colours, type roles, radii, stroke, sticker outline / offset shadow, chamfer, arch, material);
//  2. optional ROLE colours (`ThemeColorKey`s below, in `ThemeColors.extra`) for the few things tokens cannot say: the
//     colour of words and numerals on the raised plate, the plate's own fill, the primary action's fill and label. A
//     theme that sets none gets sensible defaults from its base tokens;
//  3. a per-slot override: `var s = TokenSkins.board; s.boardHeader = { … }` (the skins are plain values), reusing
//     the public pieces (`SkinDirection`, `SkinTripCard`, `skinPlate`, the role colours).

public enum TokenSkins {}

extension ThemeColorKey {
    /// The colour of words on the theme's raised plate: Wayfinder's white on its Night Plate. Default `textPrimary`.
    /// Resolved like every colour under High Contrast (declare it as ink: the solid foreground).
    public static let plateText = ThemeColorKey("skin.plateText")
    /// The quieter words on the raised plate. Default `textSecondary`.
    public static let plateSecondary = ThemeColorKey("skin.plateSecondary")
    /// The plate's own fill. Default `surfaceRaised`. A theme whose raised surface is a different thing from its plate
    /// (Convoy's yellow Action surface, its navy plate) declares it here; declare it as a fill.
    public static let plateFill = ThemeColorKey("skin.plateFill")
    /// The numerals and marks on the plate (the arrival time, the rider's stop, the glyphs). Default `boardText`, the
    /// colour the board's own numerals take.
    public static let plateAccent = ThemeColorKey("skin.plateAccent")
    /// The primary action's fill. Default `accent`.
    public static let actionFill = ThemeColorKey("skin.actionFill")
    /// The label on the primary action's fill. Default `textPrimary`. Declare it as ink.
    public static let actionText = ThemeColorKey("skin.actionText")
    /// The marks and links on the BOARD panel (a changed platform, the "Stops" control). Default `accent`. A theme whose
    /// board is dark where its accent is not (Convoy's navy board, its blue accent) declares the colour that reads there.
    public static let boardAccent = ThemeColorKey("skin.boardAccent")
    /// The selected tab's fill. Default `surface`. Declare it as a fill.
    public static let selectedFill = ThemeColorKey("skin.selectedFill")
    /// The selected tab's label. Default `textPrimary`. Declare it as ink.
    public static let selectedText = ThemeColorKey("skin.selectedText")
    /// The quieter words on the board panel (column headings, a row's second line, "Calling at"). Default: `boardText`
    /// dimmed. A theme whose panel is dark declares the exact colour it wants there (Convoy's #B9C9DE on navy).
    public static let boardSecondary = ThemeColorKey("skin.boardSecondary")
    /// A hairline between the board's rows. Default: none. Decorative (a fill, not a text colour).
    public static let boardRule = ThemeColorKey("skin.boardRule")
    /// The status of a delayed or expected row ("Exp 08:58", "Delayed") and a changed platform's pill. Default `boardText`
    /// (no emphasis). Declare it as ink.
    public static let boardStatus = ThemeColorKey("skin.boardStatus")
    /// The warning triangle of a board message. Default `accent`.
    public static let noticeMark = ThemeColorKey("skin.noticeMark")
    /// The platform board's hero card: its fill, its words and its cancelled rows. Defaults: the board's own
    /// `boardBackground` / `boardText` / `boardAlert` (a dark panel); a theme whose hero is a light card (Convoy's yellow
    /// Action card) declares them.
    public static let heroFill = ThemeColorKey("skin.heroFill")
    public static let heroText = ThemeColorKey("skin.heroText")
    public static let heroAlert = ThemeColorKey("skin.heroAlert")
    /// The next stop's dot on the trip. Default `accent`.
    public static let markFill = ThemeColorKey("skin.markFill")
    /// A hairline round the board panel (the departures board, the platform hero, a platform's number plate). Default:
    /// none. A night form whose board is as dark as its ground declares it (KD-1: Wayfinder Night's #2A2C31), so the
    /// board still reads as a panel. Declare it as ink (High Contrast draws it in the solid foreground).
    public static let boardEdge = ThemeColorKey("skin.boardEdge")
}

/// Layout variants a theme may choose, where tokens cannot say the shape: the theme names them, the skins draw them
/// (a theme never carries view code, JB: "design should allow for easy updates for future templates and themes"). All
/// defaults are Wayfinder's, so a theme that names none draws what it always drew.
public struct SkinVariants: Sendable, Equatable {
    public enum StationHeader: Sendable { case plate, titleOnGround }
    public enum Tabs: Sendable { case segmented, capsules }
    public enum Chips: Sendable { case capsule, rounded }
    /// The station on a raised plate (Wayfinder), or its name as the title on the ground with the live state under it.
    public var stationHeader = StationHeader.plate
    /// The tabs in one segmented bar (Wayfinder), or each its own capsule.
    public var tabs = Tabs.segmented
    /// The platform filters as capsules (Wayfinder), or rounded rectangles of the small radius.
    public var chips = Chips.capsule
    /// A changed platform's new number on a pill of `boardStatus`.
    public var platformChangePill = false
    /// A cancelled row's time struck through.
    public var strikeCancelledTime = false
    /// A cancelled row's second line (the reason) in the board's alert colour.
    public var cancelledDetailInAlert = false
    /// The rider's stop row on the trip: its time in the plate's words colour, not the plate accent.
    public var focusTimePlain = false
    /// The Split-flap board style: a double rule under the headings and a rule between rows (`ruled`), the times and platform
    /// numbers on flaps (`flaps`).
    var ruled = false
    var flaps = false
    public init() {}
}

extension SlotContext {
    private func role(_ key: ThemeColorKey, _ fallback: Color) -> Color { tokens.colors.extra(key, or: fallback) }

    /// Words on the raised plate (the theme's `plateText`, else `textPrimary`). Under High Contrast the plate is the solid
    /// ground, so this is the solid ink.
    public var plateText: Color { role(.plateText, tokens.colors.textPrimary) }
    public var plateSecondary: Color { role(.plateSecondary, tokens.colors.textSecondary) }
    public var plateFill: Color { role(.plateFill, tokens.colors.surfaceRaised) }
    public var plateAccent: Color { role(.plateAccent, tokens.colors.boardText) }
    public var actionFill: Color { role(.actionFill, tokens.colors.accent) }
    public var actionText: Color { role(.actionText, tokens.colors.textOnAccent) }
    public var boardAccent: Color { role(.boardAccent, tokens.colors.accent) }
    public var selectedFill: Color { role(.selectedFill, tokens.colors.surface) }
    public var selectedText: Color { role(.selectedText, tokens.colors.textPrimary) }
    public var boardStatus: Color { role(.boardStatus, tokens.colors.boardText) }
    public var noticeMark: Color { role(.noticeMark, tokens.colors.accent) }
    public var heroFill: Color { role(.heroFill, tokens.colors.boardBackground) }
    public var heroText: Color { role(.heroText, tokens.colors.boardText) }
    public var heroAlert: Color { role(.heroAlert, tokens.colors.boardAlert) }
    public var markFill: Color { role(.markFill, tokens.colors.accent) }
    /// A role the theme may leave undeclared: its colour, or nil.
    public func declared(_ key: ThemeColorKey) -> Color? { tokens.colors.extra[key]?.color }
    /// The quieter words on the board panel: the theme's `boardSecondary`, else the board's text dimmed by `dim`.
    public func boardSecondary(dim: Double) -> Color {
        declared(.boardSecondary) ?? tokens.colors.boardText.opacity(tokens.dim(dim))
    }
    /// The hairline between a board's rows: the theme's, else the board's text faintly.
    var boardRule: Color { declared(.boardRule) ?? tokens.colors.boardText.opacity(tokens.dim(0.25)) }
    /// `marked(_:)`, on the board's own roles too: a grey row takes the board's quieter words, at the strength that still reads
    /// with the row's second line; a delay keeps its colour.
    func boardMarked(_ mark: RouteMark?) -> SlotContext {
        guard mark == .gray, !isSolid else { return marked(mark) }
        let quiet = boardSecondary(dim: 0.65), status = boardStatus
        var t = marked(mark).tokens
        t.colors.boardText = quiet
        t.colors.extra[.boardSecondary] = ExtraColor(quiet, solidRole: .ink)
        t.colors.extra[.boardStatus] = ExtraColor(status, solidRole: .ink)
        return SlotContext(tokens: t, send: send)
    }
    /// The edge of a small control (a chip, a button): the theme's sticker outline when it declares one (colour and
    /// width, solid under High Contrast), else `fallback`.
    public func edgeColor(_ fallback: Color) -> Color { tokens.shape.outline?.color ?? fallback }
    public func edgeWidth(_ fallback: CGFloat) -> CGFloat { tokens.shape.outline?.width ?? fallback }
    /// A theme with a sticker outline keeps it on the primary action; one without draws that action edgeless.
    public var primaryHasEdge: Bool { tokens.shape.outline != nil }
    /// Solid (High Contrast, Reduce Transparency): plates and cards are the solid ground, so they get an outline.
    public var isSolid: Bool { tokens.material == .solid }
}

extension View {
    /// The board panel's edge (`boardEdge`) when the theme declares one: a hairline in the plate's own shape (KD-1).
    @ViewBuilder public func skinBoardEdge(_ c: SlotContext, size: PlateSize) -> some View {
        if let edge = c.declared(.boardEdge) {
            self.overlay {
                TokenPlateShape(c.tokens.shape, size: size).strokeBorder(edge, lineWidth: max(1, c.tokens.shape.stroke)).accessibilityHidden(true)
            }
        } else {
            self
        }
    }

    /// The view on a plate or card of `fill`, in the theme's shape language. A theme that declares a sticker outline, an
    /// offset shadow, a chamfer or an arch gets the Chassis's token plate (`tokenPlate`: Convoy); with `hairline` and no
    /// sticker outline of its own it also gets the theme's hairline (`separator`, `stroke`), so a chamfered card keeps its
    /// edge under High Contrast. Otherwise it is a rounded rectangle of the size's radius, with that hairline when
    /// `hairline` asks for one: how Wayfinder, and flat themes like it, draw a card. Pass resolved tokens
    /// (`ctx.tokens`), so High Contrast (outline in the solid foreground, no shadow) reaches the plate.
    @ViewBuilder public func skinPlate(_ tokens: ThemeTokens, size: PlateSize, fill: Color, hairline: Bool = false) -> some View {
        let shape = tokens.shape
        if shape.outline != nil || shape.offsetShadow != nil || shape.cutCorner > 0 || shape.arch > 0 {
            self.tokenPlate(tokens, size: size, fill: fill)
                .overlay {
                    if hairline && shape.outline == nil {
                        TokenPlateShape(shape, size: size).strokeBorder(tokens.colors.separator, lineWidth: shape.stroke).accessibilityHidden(true)
                    }
                }
        } else {
            let radius = TokenPlateShape(shape, size: size).radius
            self.background(RoundedRectangle(cornerRadius: radius).fill(fill))
                .overlay {
                    if hairline { RoundedRectangle(cornerRadius: radius).stroke(tokens.colors.separator, lineWidth: shape.stroke) }
                }
        }
    }
}
