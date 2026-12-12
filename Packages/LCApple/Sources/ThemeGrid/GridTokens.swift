import Application
import Presentation
import SwiftUI
import TokenSkins

// Grid (spec 10.2 J, Volume 3 p.12; Change 156): the F1 pit wall. Dark only. A charcoal panel wall with light seams;
// Michroma, wide, with a neon outline on the display type and numerals; Titillium Web for everything you read;
// F1 red for state and the rounded gradient-style buttons (the next stop, the rider's dot, "now", the selected tab).
//
// Palette (spec 10.2): Charcoal #2C2E35 (the panel), Light seam #D6E2FF, Neon fill #2B3FB8 with its edge #E6EEFF,
// F1 Red #E10600. The ground is a darker charcoal so the panels read as a wall of plates on it.
//
// F1 Red against Charcoal is 2.7:1, under the 4.5:1 a TEXT colour needs, and Line draws its state words in `accent`.
// So `accent` is F1 Red lifted to #FF6B63 (4.9:1 on the panel, 5.9:1 on the ground; dark ink #14161B on it 6.5:1), and the
// exact F1 Red #E10600 is kept as a theme colour (`.f1Red`, a fill: white on it is 5.0:1) for shapes, never for text.
//
// Contrast pairs (WCAG, computed in GridThemeTests from these very colours): every text colour on the ground and on the
// panel is declared in `contrastPairs`, each at least 4.5:1.
//
// Fit (the Volume 3 render had Michroma colliding with its neighbours): Michroma is used only where a line is short and
// known (the screen's name, a time, a platform), at small styles, each with a `minimumScale`; Titillium Web carries the long
// names and sentences. Line draws Grid up to `maxDynamicTypeInTemplates`; above it Grid's skins draw in one column and
// the Michroma roles take Titillium Web (`largeTextFamily`, Change 248), so nothing can overlap at any size.

extension ThemeColorKey {
    /// The exact F1 Red #E10600 (shapes and fills; its text pairing is white).
    static let f1Red = ThemeColorKey("grid.f1Red")
    /// Neon fill #2B3FB8 (the line, the glow).
    static let neonFill = ThemeColorKey("grid.neonFill")
    /// Neon edge #E6EEFF (the outline of neon type).
    static let neonEdge = ThemeColorKey("grid.neonEdge")
    /// Light seam #D6E2FF (a seam between panels, where it must be seen).
    static let lightSeam = ThemeColorKey("grid.lightSeam")
}

enum GridTokens {
    struct Face {
        let postScriptName: String
        let file: String
    }

    static let michroma = "Michroma-Regular"
    static let titillium = "TitilliumWeb-Regular"
    static let titilliumSemiBold = "TitilliumWeb-SemiBold"
    static let titilliumBold = "TitilliumWeb-Bold"

    /// The files in `Fonts/` (names verified from the files' own name tables), in the order the theme lists them.
    static let faces: [Face] = [
        Face(postScriptName: michroma, file: "Michroma-Regular"),
        Face(postScriptName: titillium, file: "TitilliumWeb-Regular"),
        Face(postScriptName: titilliumSemiBold, file: "TitilliumWeb-SemiBold"),
        Face(postScriptName: titilliumBold, file: "TitilliumWeb-Bold"),
    ]

    /// The largest text size at which a template draws Grid (Line: the headings, in Michroma, still fit their room;
    /// GridFitTests derives it). Above it, the Chassis accessible layout.
    static let maxDynamicTypeInTemplates: DynamicTypeSize? = .accessibility1

    static let ground = Color(hex: "#1D1F24")
    static let charcoal = Color(hex: "#2C2E35")
    static let raised = Color(hex: "#30333B")
    static let ink = Color(hex: "#F2F5FF")
    static let inkQuiet = Color(hex: "#B5BFD6")
    static let f1Red = Color(hex: "#E10600")
    static let f1RedLifted = Color(hex: "#FF6B63")
    static let onRed = Color(hex: "#14161B")
    static let neonFill = Color(hex: "#2B3FB8")
    static let neonEdge = Color(hex: "#E6EEFF")
    static let lightSeam = Color(hex: "#D6E2FF")
    static let live = Color(hex: "#4ADE80")
    static let warning = Color(hex: "#FFB84D")
    static let danger = Color(hex: "#FF7A70")
    static let info = Color(hex: "#8FA8FF")
    static let seam = Color(hex: "#74809F")

    /// Grid's narrow face for its Michroma roles at accessibility sizes (Change 248).
    static let narrow: FontFamily = .custom(titilliumSemiBold, fallback: .default)

    static let tokens = ThemeTokens(
        colors: ThemeColors(
            background: ground, surface: charcoal, surfaceRaised: raised,
            textPrimary: ink, textSecondary: inkQuiet, textOnAccent: onRed,
            accent: f1RedLifted, live: live, warning: warning, danger: danger, info: info, separator: seam,
            boardBackground: charcoal, boardText: ink, boardAlert: danger,
            glow: neonFill,
            extra: [
                .f1Red: ExtraColor(f1Red, solidRole: .fill), .neonFill: ExtraColor(neonFill, solidRole: .fill),
                .neonEdge: ExtraColor(neonEdge, solidRole: .ink), .lightSeam: ExtraColor(lightSeam, solidRole: .ink),
                // The shared skins' role colours (TokenSkins, Change 220; docs/design/group-a/commuter-grid.md 1): the
                // raised panel with light words, neon-blue marks on plates (info, 5.54:1 on the raised panel; the board's own marks, a changed platform and the Stops link, stay the accent pink, spec item 7), the F1 Red primary action
                // and selected tab with white words (4.97:1), the search prompt in the quiet ink. Fills are `.fill`, ink and
                // marks `.ink`, so High Contrast resolves them solid.
                .plateFill: ExtraColor(raised, solidRole: .fill), .plateText: ExtraColor(ink, solidRole: .ink),
                .plateSecondary: ExtraColor(inkQuiet, solidRole: .ink), .plateAccent: ExtraColor(info, solidRole: .ink),
                .actionFill: ExtraColor(f1Red, solidRole: .fill), .actionText: ExtraColor(Color.white, solidRole: .ink),
                .selectedFill: ExtraColor(f1Red, solidRole: .fill), .selectedText: ExtraColor(Color.white, solidRole: .ink),
                // The board's details (spec items 7, 8, 14): quiet words, a row hairline, amber status ("Exp", "Delayed", 7.88:1 on the board), the message mark, the rider's info-blue dot.
                .boardSecondary: ExtraColor(inkQuiet, solidRole: .ink), .boardRule: ExtraColor(Color(hex: "#3A3D46"), solidRole: .fill),
                .boardStatus: ExtraColor(warning, solidRole: .ink), .noticeMark: ExtraColor(warning, solidRole: .ink),
                .markFill: ExtraColor(info, solidRole: .fill),
            ]),
        // Change 248: above `maxDynamicTypeInTemplates` (accessibility1) the Michroma roles take Titillium Web SemiBold, the
        // theme's own narrow face, so a long name still fits a line in the one-column layout.
        type: ThemeTypography(
            // Wide and neon: the screen's name (Line's heading, from the first size down at the accessibility sizes), the times.
            display: TypeRole(.custom(michroma, fallback: .default), .regular, .title2, effect: neon(glow: 3), minimumScale: 0.55,
                              largeTextFamily: narrow),
            title: TypeRole(.custom(michroma, fallback: .default), .regular, .subheadline, minimumScale: 0.6, largeTextFamily: narrow),
            body: TypeRole(.custom(titillium, fallback: .default), .regular, .callout, boldFamily: .custom(titilliumBold, fallback: .default)),
            caption: TypeRole(.custom(titilliumSemiBold, fallback: .default), .semibold, .caption, uppercase: true),
            numerals: TypeRole(.custom(michroma, fallback: .default), .regular, .footnote, effect: neon(glow: 2), minimumScale: 0.7,
                               largeTextFamily: narrow),
            board: TypeRole(.custom(titilliumSemiBold, fallback: .default), .semibold, .footnote, uppercase: true, boldFamily: .custom(titilliumBold, fallback: .default)),
            // Titillium Web bold at `title`'s own size: the trip's instructions and the vehicle's destination (ThemeGrid, GridSkins).
            sentence: TypeRole(.custom(titilliumBold, fallback: .default), .bold, .subheadline)),
        // The 1 pt seam round every panel (the shared skins draw it from the shape tokens; Line draws its own seams).
        shape: ThemeShape(radiusS: 8, radiusM: 14, radiusL: 20, stroke: 1, outline: ShapeOutline(width: 1, color: seam)),
        material: .slab,
        motion: ThemeMotion(glowAllowed: true))

    // Grid Day (KD, JB D1 = A, 21 Oct): the pit wall in daylight. A brushed-aluminium ground with white panels and grey seams,
    // charcoal words, F1 Red for state; the timing board is a white panel too, so every state colour reads on it (the
    // Night board's light greens and ambers would not).
    // KD-3 (JB 21 Oct: "THE DAY VERSION IS TOO FLAT, THE NIGHT VERSION HAS A GLOW ASPECT ABOUT IT-EMULATE IDEA TO DAY AS WELL."):
    // the neon stays by day in the panels: every panel sits in a soft neon-blue glow (a centred, blurred `offsetShadow`)
    // with a blue seam. The words carry no effect by day (KD5 renders: a text halo on the light ground smeared the times
    // into blue blobs and drew a blue edge round the official red of a route badge), so they stay crisp and every text
    // pair keeps its ratio; High Contrast drops the panel glow.
    // KG4 (J3 phone retest 22 Oct): a screen that draws no panel (Line's trip, board, platform and find screens) had nothing to
    // glow by day, so its times and headings now sit on the same treatment, a white plate with the blue seam and the panels'
    // own soft glow (`TextEffect.plate`, drawn by `glowPlate(_:)` where a template draws the words on the bare ground). The
    // words keep their colours (every pair is checked on the plate's white, which is lighter than the ground), carry no text
    // halo, and High Contrast drops the plate (Reduce Motion its glow).
    // `accent` is F1 Red deepened to #B80500 so it reads as text on the ground (5.0:1) as well as on a panel; the exact F1 Red
    // stays the primary action and the selected tab, white on it 5.0:1. Official colours stay official: under 3:1 on the
    // light ground (Circle, Jubilee, H&C, W&C, DLR, tram, Overground, Victoria, Lioness, Suffragette, Windrush) they are framed
    // by the badge resolver, as on Wayfinder's paper.
    static let dayGround = Color(hex: "#DCE1E9")
    static let dayPanel = Color(hex: "#F5F7FA")
    static let dayRaised = Color(hex: "#FFFFFF")
    static let dayInk = Color(hex: "#14161B")
    static let dayInkQuiet = Color(hex: "#4A5263")
    static let daySeam = Color(hex: "#8C95A8")
    static let dayWarning = Color(hex: "#8A4F00")
    /// The day's seam round a panel: grey with the neon's blue in it (decorative).
    static let dayNeonSeam = Color(hex: "#8592C8")

    static let day: ThemeTokens = {
        var extra = tokens.colors.extra
        extra[.neonEdge] = ExtraColor(neonFill, solidRole: .ink)
        extra[.lightSeam] = ExtraColor(daySeam, solidRole: .ink)
        extra[.plateFill] = ExtraColor(dayRaised, solidRole: .fill)
        extra[.plateText] = ExtraColor(dayInk, solidRole: .ink)
        extra[.plateSecondary] = ExtraColor(dayInkQuiet, solidRole: .ink)
        extra[.plateAccent] = ExtraColor(neonFill, solidRole: .ink)
        extra[.noticeMark] = ExtraColor(dayWarning, solidRole: .ink)
        extra[.markFill] = ExtraColor(neonFill, solidRole: .fill)
        extra[.boardSecondary] = ExtraColor(dayInkQuiet, solidRole: .ink)
        extra[.boardRule] = ExtraColor(Color(hex: "#D3D8E2"), solidRole: .fill)
        extra[.boardStatus] = ExtraColor(dayWarning, solidRole: .ink)
        var type = tokens.type
        let plate = TextEffect(plate: TextPlate(fill: dayRaised, seam: dayNeonSeam, seamWidth: 1, cornerRadius: 8,
                                                glow: TextGlow(radius: 6, color: neonFill.opacity(0.35))))
        type.display.effect = plate
        type.numerals.effect = plate
        return ThemeTokens(
            colors: ThemeColors(
                background: dayGround, surface: dayPanel, surfaceRaised: dayRaised,
                textPrimary: dayInk, textSecondary: dayInkQuiet, textOnAccent: Color.white,
                accent: Color(hex: "#B80500"), live: Color(hex: "#0F6E36"), warning: dayWarning, danger: Color(hex: "#B0201A"),
                info: neonFill, separator: daySeam,
                boardBackground: dayRaised, boardText: dayInk, boardAlert: Color(hex: "#B0201A"),
                glow: neonFill, extra: extra),
            type: type,
            shape: ThemeShape(radiusS: 8, radiusM: 14, radiusL: 20, stroke: 1, outline: ShapeOutline(width: 1, color: dayNeonSeam),
                              offsetShadow: OffsetShadow(x: 0, y: 0, radius: 6, color: neonFill.opacity(0.35))),
            material: .slab,
            motion: ThemeMotion(glowAllowed: true))
    }()

    /// The neon outline: a hairline of the edge colour, and a soft glow of the neon fill (High Contrast and Reduce Motion
    /// drop the glow; High Contrast the outline too).
    private static func neon(glow radius: CGFloat) -> TextEffect {
        TextEffect(outline: TextOutline(width: 0.5, color: neonEdge), glow: TextGlow(radius: radius, color: neonFill))
    }

    /// Every text colour on the three grounds (background, panel, raised panel), the label on the accent fill and the
    /// board's text on its plate.
    static let contrastPairs: [(name: String, fg: Color, bg: Color)] = {
        let c = tokens.colors
        let texts: [(String, Color)] = [("textPrimary", c.textPrimary), ("textSecondary", c.textSecondary), ("accent", c.accent),
                                        ("live", c.live), ("warning", c.warning), ("danger", c.danger), ("info", c.info)]
        var out: [(name: String, fg: Color, bg: Color)] = []
        for (name, fg) in texts {
            out.append((name: "\(name) on background", fg: fg, bg: c.background))
            out.append((name: "\(name) on surface", fg: fg, bg: c.surface))
            out.append((name: "\(name) on surfaceRaised", fg: fg, bg: c.surfaceRaised))
        }
        out.append((name: "textOnAccent on accent", fg: c.textOnAccent, bg: c.accent))
        out.append((name: "boardText on boardBackground", fg: c.boardText, bg: c.boardBackground))
        out.append((name: "white on F1 Red", fg: .white, bg: f1Red))
        return out
    }()
}
