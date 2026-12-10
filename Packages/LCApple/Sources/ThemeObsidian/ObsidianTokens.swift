import Application
import Presentation
import SwiftUI
import TemplateCommuter

// Obsidian (G, Group B; docs/design/group-b/obsidian.md): dark command. A near-black ground, gunmetal "slab" cards with a
// chamfer, signal red for action and alarm, Saira Condensed for every word. Dark only (pinned dark in system light).
//
// Corrected pair (sheet 1, README "Findings that need JB"): white on the signal red is 3.68:1 and fails, so the primary
// action and the selected tab carry ink #050506 on #FF2D44 (5.54:1). One token each to switch (`actionText`, `selectedText`).
// No glow: the signal red is flat (sheet row `glow`: none; open question 2).
//
// Chamfer: 14 pt (the value ThemeTokens.swift:226 gives for Obsidian), radii 4 (library `r: 4px`), no outline, no shadow.
// The sheet draws the chamfer on the top corners only; the shared plate shape (TokenPlateShape) chamfers all four, which is
// the deck's slab at the sizes the app draws it (open question 3 asks about 14 against 10 pt).

enum ObsidianTokens {
    struct Face {
        let postScriptName: String
        let file: String
    }

    static let medium = "SairaCondensed-Medium"
    static let semiBold = "SairaCondensed-SemiBold"
    static let bold = "SairaCondensed-Bold"

    /// The files in `Fonts/` (names verified from the files' own name tables), in the order the theme lists them.
    static let faces: [Face] = [
        Face(postScriptName: medium, file: "SairaCondensed-Medium"),
        Face(postScriptName: semiBold, file: "SairaCondensed-SemiBold"),
        Face(postScriptName: bold, file: "SairaCondensed-Bold"),
    ]

    /// Saira Condensed is narrow, so Line draws it at every size the Commuter template does; above `maxDynamicType` the
    /// Chassis accessible layout (system font) takes over, as for Group A (sheet question 6).
    static let maxDynamicTypeInTemplates: DynamicTypeSize? = nil

    static let ground = Color(hex: "#050506")
    static let slab = Color(hex: "#1A1B20")
    static let slabRaised = Color(hex: "#2A2B31")
    static let ink = Color(hex: "#F2F2F4")
    static let steel = Color(hex: "#8C8F99")
    static let signal = Color(hex: "#FF2D44")
    static let onSignal = Color(hex: "#050506")
    static let live = Color(hex: "#3DDB84")
    static let warning = Color(hex: "#FFB84D")
    static let info = Color(hex: "#5AB0FF")
    static let separator = Color(hex: "#2A2B31")

    static let tokens = ThemeTokens(
        colors: ThemeColors(
            background: ground, surface: slab, surfaceRaised: slabRaised, textPrimary: ink, textSecondary: steel, textOnAccent: onSignal,
            accent: signal, live: live, warning: warning, danger: signal, info: info, separator: separator,
            boardBackground: slab, boardText: ink, boardAlert: signal,
            glow: nil,
            extra: [
                // The Commuter renderers' role colours (TemplateCommuter; sheet 4): the slab is the plate, signal red the
                // primary action and the selected tab with ink words, red for the changed platform and "next".
                .plateFill: ExtraColor(slab, solidRole: .fill), .plateText: ExtraColor(ink, solidRole: .ink),
                .plateSecondary: ExtraColor(steel, solidRole: .ink), .plateAccent: ExtraColor(signal, solidRole: .ink),
                .actionFill: ExtraColor(signal, solidRole: .fill), .actionText: ExtraColor(onSignal, solidRole: .ink),
                .selectedFill: ExtraColor(signal, solidRole: .fill), .selectedText: ExtraColor(onSignal, solidRole: .ink),
                .boardSecondary: ExtraColor(steel, solidRole: .ink), .boardRule: ExtraColor(separator, solidRole: .fill),
                .boardStatus: ExtraColor(warning, solidRole: .ink), .noticeMark: ExtraColor(warning, solidRole: .ink),
                .markFill: ExtraColor(signal, solidRole: .fill), .boardAccent: ExtraColor(signal, solidRole: .ink),
            ]),
        type: ThemeTypography(
            display: TypeRole(.custom(bold, fallback: .default), .bold, .title2, uppercase: true),
            title: TypeRole(.custom(semiBold, fallback: .default), .semibold, .subheadline),
            body: TypeRole(.custom(medium, fallback: .default), .medium, .callout),
            caption: TypeRole(.custom(medium, fallback: .default), .medium, .caption, uppercase: true),
            numerals: TypeRole(.custom(semiBold, fallback: .default), .semibold, .footnote),
            board: TypeRole(.custom(bold, fallback: .default), .bold, .footnote)),
        shape: ThemeShape(radiusS: 4, radiusM: 4, radiusL: 4, stroke: 1, cutCorner: 14),
        material: .slab,
        motion: ThemeMotion(glowAllowed: false))

    /// Every text colour on the ground and on both slabs, the ink on the signal fill, and the board's text on its slab. The
    /// test computes every ratio from these very colours (>= 4.5:1).
    static let contrastPairs: [(name: String, fg: Color, bg: Color)] = {
        let c = tokens.colors
        var out: [(name: String, fg: Color, bg: Color)] = []
        let texts: [(String, Color)] = [("textPrimary", c.textPrimary), ("textSecondary", c.textSecondary), ("accentText", c.accentText),
                                        ("liveText", c.liveText), ("warningText", c.warningText), ("info", c.info)]
        for (name, fg) in texts {
            out.append((name: "\(name) on background", fg: fg, bg: c.background))
            out.append((name: "\(name) on surface", fg: fg, bg: c.surface))
        }
        out.append((name: "textOnAccent on accent", fg: c.textOnAccent, bg: c.accent))
        out.append((name: "boardText on boardBackground", fg: c.boardText, bg: c.boardBackground))
        out.append((name: "boardAlert on boardBackground", fg: c.boardAlert, bg: c.boardBackground))
        return out
    }()
}
