import Application
import Presentation
import Foundation
import SwiftUI
import TokenSkins

// Convoy (spec 10.2 H; design kit `docs/design/volumes/source/kit.js` "convoy"; Volume 3 page H, Change 155): a
// warm cream ground (Future State PDF, sampled #F4F1EA), white cards, navy ink, a yellow Action plate and a door palette, in Baloo 2 (display,
// title, numerals) and Nunito (body, caption, board). Sticker outlines (2.5 pt ink) and a chunky offset shadow are
// the ADR-026 shape tokens, drawn by `tokenPlate` (the shared skins' plates); High Contrast keeps the outline in the solid
// foreground and drops the shadow.
//
// Contrast (WCAG 2.x, sRGB; every pair is checked by ConvoyContrastTests):
//   (ground re-sampled from the Future State PDF: cream #F4F1EA, was light blue #EAF4FF; ratios below are on the cream)
//   ink #0E2A47           on ground #F4F1EA 12.92:1, on card #FFFFFF 14.57:1, on Action #FFD23F 10.09:1
//   muted #4A6280         on ground 5.56:1, on card 6.27:1
//   accentText #1F4CB8    on card 7.54:1 (A1, Change 219b); on ground 6.69:1
//   accent #2559D1        on ground 5.43:1, on card 6.13:1; white on it 6.13:1. Route blue #3D7BFF (the kit's
//                         accent) is 3.45:1 on the ground and 3.84:1 on a card, so it cannot carry text: it is kept as
//                         a fill (`route`), and the text accent is the same hue, deepened.
//   live #167A47          on ground 4.76:1, on card 5.37:1
//   warning #9A4D00       on ground 5.42:1, on card 6.11:1
//   danger #B3222A        on ground 5.86:1, on card 6.61:1 (also the board's alert colour on the white board)
//   info = accent         5.51:1 / 6.13:1
//   ground on ink (selected chip) 12.92:1
// Shared skins (Change 219, deck: navy board, navy plates, yellow numerals and primary action): the board and the
// plates are Ink with white words, so the roles read on navy (ConvoyContrastTests checks every pair):
//   white #FFFFFF         on Ink 14.57:1;  plateSecondary #B9C9DE on Ink 8.6:1;  Action #FFD23F on Ink 10.09:1
//   boardAlert #FF9AA2    on Ink 7.2:1 (danger #B3222A is 2.2:1 there, so the board's alert is the light coral)
//   ink on Action (the primary action's label) 10.09:1; white on Ink (the selected tab) 14.57:1
//   ink on the doors: Mint #7FE0C3 9.27:1, Lilac #C9B8FF 8.18:1, Sky #8FB8FF 7.27:1, Pink #FFB3C7 8.69:1. The doors
//   are fills under ink glyphs and numbers only; they are 1.4-1.8:1 against the ground, so never a text colour.
enum ConvoyTokens {
    static let ink = Color(hex: "#0E2A47")
    static let ground = Color(hex: "#F4F1EA")
    static let card = Color(hex: "#FFFFFF")
    static let muted = Color(hex: "#4A6280")
    static let action = Color(hex: "#FFD23F")
    static let routeBlue = Color(hex: "#3D7BFF")
    static let accent = Color(hex: "#2559D1")
    static let danger = Color(hex: "#B3222A")

    // The faces Convoy draws, as named instances of the two variable files (Baloo 2: wght 400-800; Nunito: 200-1000).
    // Each role names the instance of its weight, so no weight is synthesised; a face that is missing or refused is
    // the rounded system font of the same style and weight (FontRegistry, brief failure row 13).
    /// Baloo 2 is 1.60 em tall per line as shipped (hhea ascent 1078, descent 524, per 1000), so a wrapped title drew about a
    /// blank line between its lines (M0-P5-board-1). The role sets the line to 1.26 em, a normal face's.
    static let balooLineHeight: CGFloat = 1.26
    static let balooHeavy = "Baloo2-ExtraBold"
    static let balooBold = "Baloo2-Bold"
    static let nunitoRegular = "Nunito-Regular"
    static let nunitoBold = "Nunito-Bold"
    static let nunitoSemiBold = "Nunito-SemiBold"
    static let nunitoHeavy = "Nunito-ExtraBold"

    static let fonts: [ThemeFont] = [
        ThemeFont(balooHeavy, file: "Baloo2-wght", in: .module), ThemeFont(balooBold, file: "Baloo2-wght", in: .module),
        ThemeFont(nunitoRegular, file: "Nunito-wght", in: .module), ThemeFont(nunitoBold, file: "Nunito-wght", in: .module),
        ThemeFont(nunitoSemiBold, file: "Nunito-wght", in: .module), ThemeFont(nunitoHeavy, file: "Nunito-wght", in: .module),
    ]

    static let tokens = ThemeTokens(
        colors: ThemeColors(
            background: ground, surface: card, surfaceRaised: action,
            textPrimary: ink, textSecondary: muted, textOnAccent: Color(hex: "#FFFFFF"),
            accent: accent, live: Color(hex: "#167A47"), warning: Color(hex: "#9A4D00"), danger: danger,
            info: accent, separator: Color(hex: "#DAD5C8"),
            boardBackground: ink, boardText: Color(hex: "#FFFFFF"), boardAlert: Color(hex: "#FF9AA2"),
            extra: [
                // The shared skins' role colours (TokenSkins), so the deck's navy plates and yellow marks are
                // tokens, not skin code. Fills are `.fill`, ink and marks `.ink`, so High Contrast resolves them solid.
                .plateFill: ExtraColor(ink, solidRole: .fill),
                .plateText: ExtraColor(Color(hex: "#FFFFFF"), solidRole: .ink),
                .plateSecondary: ExtraColor(Color(hex: "#B9C9DE"), solidRole: .ink),
                .plateAccent: ExtraColor(action, solidRole: .ink),
                .actionFill: ExtraColor(action, solidRole: .fill),
                .actionText: ExtraColor(ink, solidRole: .ink),
                .boardAccent: ExtraColor(action, solidRole: .ink),
                .selectedFill: ExtraColor(ink, solidRole: .fill),
                .selectedText: ExtraColor(Color(hex: "#FFFFFF"), solidRole: .ink),
                // The deck's board details (Group A spec, Change 219b): quieter words, row hairlines, emphasised status, the
                // message mark, the yellow Platform hero card, the next-stop dot.
                .boardSecondary: ExtraColor(Color(hex: "#B9C9DE"), solidRole: .ink),
                .boardRule: ExtraColor(Color(hex: "#2A4466"), solidRole: .fill),
                .boardStatus: ExtraColor(action, solidRole: .ink),
                .noticeMark: ExtraColor(Color(hex: "#9A4D00"), solidRole: .ink),
                .heroFill: ExtraColor(action, solidRole: .fill),
                .heroText: ExtraColor(ink, solidRole: .ink),
                .heroAlert: ExtraColor(danger, solidRole: .ink),
                .markFill: ExtraColor(action, solidRole: .fill),
                ConvoyColor.action: ExtraColor(action, solidRole: .fill),
                ConvoyColor.actionInk: ExtraColor(ink, solidRole: .ink),
                ConvoyColor.route: ExtraColor(routeBlue, solidRole: .fill),
                ConvoyColor.doorMint: ExtraColor(Color(hex: "#7FE0C3"), solidRole: .fill),
                ConvoyColor.doorLilac: ExtraColor(Color(hex: "#C9B8FF"), solidRole: .fill),
                ConvoyColor.doorSky: ExtraColor(Color(hex: "#8FB8FF"), solidRole: .fill),
                ConvoyColor.doorPink: ExtraColor(Color(hex: "#FFB3C7"), solidRole: .fill),
            ],
            // Finding A1 (Group A): the accent as text and as the Chassis accessible layout's tint, deepened so it reads on its
            // own 15% tint (5.39:1; #2559D1 is 4.45:1). `accent` stays #2559D1 for fills and bars.
            accentText: Color(hex: "#1F4CB8")),
        type: ThemeTypography(
            display: TypeRole(.custom(balooHeavy, fallback: .rounded), .heavy, .largeTitle, lineHeightEm: Self.balooLineHeight),
            title: TypeRole(.custom(balooBold, fallback: .rounded), .bold, .title3, lineHeightEm: Self.balooLineHeight,
                            boldFamily: .custom(balooHeavy, fallback: .rounded)),
            body: TypeRole(.custom(nunitoRegular, fallback: .rounded), .regular, .subheadline, boldFamily: .custom(nunitoBold, fallback: .rounded)),
            caption: TypeRole(.custom(nunitoBold, fallback: .rounded), .bold, .caption2, uppercase: true),
            numerals: TypeRole(.custom(balooHeavy, fallback: .rounded), .heavy, .title3, lineHeightEm: Self.balooLineHeight),
            board: TypeRole(.custom(nunitoSemiBold, fallback: .rounded), .semibold, .footnote, uppercase: true, boldFamily: .custom(nunitoHeavy, fallback: .rounded))),
        shape: ThemeShape(radiusS: 10, radiusM: 16, radiusL: 22, stroke: 2.5,
                          outline: ShapeOutline(width: 2.5, color: ink),
                          offsetShadow: OffsetShadow(x: 0, y: 3, color: ink)),
        material: .paper)

    // Convoy Night (KD, JB D1 = A, 21 Oct): the friendly stickers after dark. A deep-navy ground, navy cards, the navy board
    // unchanged, the yellow Action plate and the doors unchanged, light words. The sticker outline becomes a lighter navy
    // (ink on a navy ground would vanish) and the shadow the darkest navy. The accent is Sky (#8FB8FF, already a door) so it
    // reads as text on the dark (9.4:1 on the ground, 7.8:1 on a card); words on an accent fill are Ink (7.27:1).
    // Contrast (WCAG; ground / card): text #F2F7FF 17.5 / 14.6:1; muted #A9BCD6 9.7 / 8.1:1; live 10.1 / 8.4:1; warning
    // 10.9 / 9.1:1; danger 8.4 / 6.9:1; on a plate #1B3E66: white 10.9:1, #C3D2E6 7.1:1, Action 7.5:1; Ink on Action 10.09:1
    // (danger #B3222A on the yellow hero 4.57:1, the day's); Ink on the selected (light) chip 13.6:1; Ink on the doors as by
    // day; the board's pairs are the day's. Official colours stay official:
    // under 3:1 on a navy card (Northern, Piccadilly, Metropolitan, Elizabeth, District, National Rail, Liberty, Weaver)
    // they are framed by the badge resolver, as buses already are on the day's navy board.
    static let nightGround = Color(hex: "#061220")
    static let nightCard = Color(hex: "#0C2440")
    static let nightPlate = Color(hex: "#1B3E66")
    static let nightText = Color(hex: "#F2F7FF")
    static let sky = Color(hex: "#8FB8FF")

    static let night: ThemeTokens = {
        var extra = tokens.colors.extra
        extra[.plateFill] = ExtraColor(nightPlate, solidRole: .fill)
        extra[.plateSecondary] = ExtraColor(Color(hex: "#C3D2E6"), solidRole: .ink)
        extra[.selectedFill] = ExtraColor(nightText, solidRole: .fill)
        extra[.selectedText] = ExtraColor(ink, solidRole: .ink)
        extra[.noticeMark] = ExtraColor(Color(hex: "#FFB84D"), solidRole: .ink)
        return ThemeTokens(
            colors: ThemeColors(
                background: nightGround, surface: nightCard, surfaceRaised: action,
                textPrimary: nightText, textSecondary: Color(hex: "#A9BCD6"), textOnAccent: ink,
                accent: sky, live: Color(hex: "#5FD39A"), warning: Color(hex: "#FFB84D"), danger: Color(hex: "#FF8A93"),
                // A quiet rule (1.54:1 on the night ground, as Wayfinder Night's): #2C4F7A at 2.25:1 read as faint text
                // where Line draws its 5 px rules (DarkGroundChange149, convoy-line board / platform / find).
                info: sky, separator: Color(hex: "#1A3658"),
                boardBackground: ink, boardText: Color(hex: "#FFFFFF"), boardAlert: Color(hex: "#FF9AA2"),
                extra: extra, accentText: sky),
            type: tokens.type,
            shape: ThemeShape(radiusS: 10, radiusM: 16, radiusL: 22, stroke: 2.5,
                              outline: ShapeOutline(width: 2.5, color: Color(hex: "#4A6E9C")),
                              offsetShadow: OffsetShadow(x: 0, y: 3, color: Color(hex: "#02080F"))),
            material: .paper)
    }()
}

/// Convoy's theme-private colours (ADR-026 `extra`): the Action yellow and its ink, Route blue as a fill, the doors.
enum ConvoyColor {
    static let action = ThemeColorKey("convoy.action")
    static let actionInk = ThemeColorKey("convoy.actionInk")
    static let route = ThemeColorKey("convoy.route")
    static let doorMint = ThemeColorKey("convoy.doorMint")
    static let doorLilac = ThemeColorKey("convoy.doorLilac")
    static let doorSky = ThemeColorKey("convoy.doorSky")
    static let doorPink = ThemeColorKey("convoy.doorPink")
}
