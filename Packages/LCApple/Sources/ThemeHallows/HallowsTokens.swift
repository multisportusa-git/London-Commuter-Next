import Application
import Presentation
import SwiftUI
import TemplateCommuter

// Hallows (BF, Group B; docs/design/group-b/hallows.md): midnight purple, a pumpkin-orange accent that glows, Creepster for
// the display words and Nunito for everything else. Dark only (pinned dark in system light). Library-based draft (no deck):
// JB confirms the open questions in the sheet's section 7; the values below are the sheet's proposals, each one token.
//
// Corrected pairs (sheet 1, "Corrected pairs"): the library's tombstone stone #6A6778 under #D8D2E4 is 3.73:1 and fails, so
// `surfaceRaised` (the door stone) is the darker #4E4B5C (5.74:1); the lit door and the primary action carry ink #2A0F3D on
// the orange, not the library's pale words (3.04:1).
//
// Not built (CLAUDE.md themes rule: decorative deck layouts are not built, ThemeColors has no gradient): the tombstone
// silhouette, the lantern bar, the cobweb, the bats and the flat-gradient ground. The ground is the flat #170B26.

enum HallowsTokens {
    struct Face {
        let postScriptName: String
        let file: String
    }

    static let creepster = "Creepster-Regular"
    static let nunitoSemiBold = "Nunito-SemiBold"
    static let nunitoBold = "Nunito-Bold"
    static let nunitoExtraBold = "Nunito-ExtraBold"

    /// The files in `Fonts/`: Creepster, and three named instances of the one variable Nunito file (as Convoy does).
    static let faces: [Face] = [
        Face(postScriptName: creepster, file: "Creepster-Regular"),
        Face(postScriptName: nunitoSemiBold, file: "Nunito-wght"),
        Face(postScriptName: nunitoBold, file: "Nunito-wght"),
        Face(postScriptName: nunitoExtraBold, file: "Nunito-wght"),
    ]

    /// Creepster is wide and ornate, so it is the greeting and the hero time only; Nunito is as narrow as Wayfinder's
    /// face, so Line draws it at every size the Commuter template does (sheet 2).
    static let maxDynamicTypeInTemplates: DynamicTypeSize? = nil

    static let ground = Color(hex: "#170B26")
    static let card = Color(hex: "#241238")
    static let stone = Color(hex: "#4E4B5C")
    static let ink = Color(hex: "#F0EDF5")
    static let quiet = Color(hex: "#B9A9CF")
    static let onOrange = Color(hex: "#2A0F3D")
    static let orange = Color(hex: "#FF7A1A")
    static let live = Color(hex: "#6EE7A0")
    static let warning = Color(hex: "#FFB15C")
    static let danger = Color(hex: "#FF6B6B")
    static let info = Color(hex: "#8FB8FF")
    static let separator = Color(hex: "#3A2A52")
    static let struck = Color(hex: "#FF9A3C")

    /// The glow: orange at 35% (sheet `glow`), on the display role only; it drops under High Contrast and Reduce Motion.
    static let glow = orange.opacity(0.35)
    /// The 1 pt card outline: orange at 30% (library `.hero`).
    static let edge = orange.opacity(0.3)

    static let tokens = ThemeTokens(
        colors: ThemeColors(
            background: ground, surface: card, surfaceRaised: stone, textPrimary: ink, textSecondary: quiet, textOnAccent: onOrange,
            accent: orange, live: live, warning: warning, danger: danger, info: info, separator: separator,
            boardBackground: card, boardText: ink, boardAlert: struck,
            glow: glow,
            extra: [
                // The Commuter renderers' role colours (TemplateCommuter; sheet 4): the card is the plate, orange the
                // primary action and the selected tab with ink words, orange for the changed platform and "next".
                .plateFill: ExtraColor(card, solidRole: .fill), .plateText: ExtraColor(ink, solidRole: .ink),
                .plateSecondary: ExtraColor(quiet, solidRole: .ink), .plateAccent: ExtraColor(orange, solidRole: .ink),
                .actionFill: ExtraColor(orange, solidRole: .fill), .actionText: ExtraColor(onOrange, solidRole: .ink),
                .selectedFill: ExtraColor(orange, solidRole: .fill), .selectedText: ExtraColor(onOrange, solidRole: .ink),
                .boardSecondary: ExtraColor(quiet, solidRole: .ink), .boardRule: ExtraColor(separator, solidRole: .fill),
                .boardStatus: ExtraColor(warning, solidRole: .ink), .noticeMark: ExtraColor(warning, solidRole: .ink),
                .markFill: ExtraColor(orange, solidRole: .fill), .boardAccent: ExtraColor(orange, solidRole: .ink),
                .boardEdge: ExtraColor(edge, solidRole: .ink),
            ]),
        type: ThemeTypography(
            display: TypeRole(.custom(creepster, fallback: .rounded), .regular, .title2, effect: TextEffect(glow: TextGlow(radius: 5, color: glow))),
            title: TypeRole(.custom(nunitoBold, fallback: .rounded), .bold, .subheadline),
            body: TypeRole(.custom(nunitoSemiBold, fallback: .rounded), .semibold, .callout),
            caption: TypeRole(.custom(nunitoSemiBold, fallback: .rounded), .semibold, .caption, uppercase: true),
            numerals: TypeRole(.custom(nunitoExtraBold, fallback: .rounded), .heavy, .footnote),
            board: TypeRole(.custom(nunitoExtraBold, fallback: .rounded), .heavy, .footnote)),
        shape: ThemeShape(radiusS: 10, radiusM: 14, radiusL: 20, stroke: 1, outline: ShapeOutline(width: 1, color: edge)),
        material: .slab,
        motion: ThemeMotion(glowAllowed: true))

    /// Every text colour on the ground and on the card and stone, the ink on the orange fill, and the board's text on its
    /// card. The test computes every ratio from these very colours (>= 4.5:1).
    static let contrastPairs: [(name: String, fg: Color, bg: Color)] = {
        let c = tokens.colors
        var out: [(name: String, fg: Color, bg: Color)] = []
        let texts: [(String, Color)] = [("textPrimary", c.textPrimary), ("textSecondary", c.textSecondary), ("accentText", c.accentText),
                                        ("liveText", c.liveText), ("warningText", c.warningText), ("info", c.info)]
        for (name, fg) in texts {
            out.append((name: "\(name) on background", fg: fg, bg: c.background))
            out.append((name: "\(name) on surface", fg: fg, bg: c.surface))
        }
        out.append((name: "textPrimary on surfaceRaised", fg: c.textPrimary, bg: c.surfaceRaised))
        out.append((name: "textOnAccent on accent", fg: c.textOnAccent, bg: c.accent))
        out.append((name: "boardText on boardBackground", fg: c.boardText, bg: c.boardBackground))
        out.append((name: "boardAlert on boardBackground", fg: c.boardAlert, bg: c.boardBackground))
        return out
    }()
}
