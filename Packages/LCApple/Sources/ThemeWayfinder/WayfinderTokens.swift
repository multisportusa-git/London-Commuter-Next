import Application
import Presentation
import SwiftUI
import TemplateCommuter

// Wayfinder (spec 10.2 A; r2 p.14, r3 s7): Signal Orange, Night Plate,
// Paper, Ink, LED Amber. Paper and plates; the board is an amber LED panel.
// Contrast (WCAG): Ink on Paper 16.9:1; textSecondary on Paper 5.4:1;
// LED Amber on the LED panel 11.6:1; white on Night Plate 17.0:1.
// Change 157 (R94): Signal Orange (2.6:1 on Paper), the live green (3.1:1) and the warning amber (4.3:1) stay the fills,
// marks and dots they are; words in those roles take the darker text variants (on Paper / on white): accentText
// 5.5 / 6.2:1, liveText 5.5 / 6.1:1, warningText 5.6 / 6.3:1. Change 230 (R350): words ON a Signal Orange fill (the selected Line tab, a
// changed platform, the primary trip action) were Ink, 6.26:1; KP (JB 2026-10-21 00:42, "WHITE TEXT ON ORANGE") made them white, 2.87:1, by his order.
enum WayfinderTokens {
    static let signalOrange = Color(hex: "#FF6A00")
    static let nightPlate = Color(hex: "#1C1C1E")
    static let paper = Color(hex: "#F5F2EC")
    static let ink = Color(hex: "#14171C")
    static let ledAmber = Color(hex: "#FFB31A")
    static let ledPanel = Color(hex: "#0B0B0C")
    static let ledRed = Color(hex: "#FF4D3D")
    static let plateText = Color(hex: "#FFFFFF")
    static let plateSecondary = Color(hex: "#B8BCC4")

    static let tokens = ThemeTokens(
        colors: ThemeColors(
            background: paper, surface: Color(hex: "#FFFFFF"), surfaceRaised: nightPlate,
            textPrimary: ink, textSecondary: Color(hex: "#5E636B"), textOnAccent: Color(hex: "#FFFFFF"),
            accent: signalOrange, live: Color(hex: "#1E9E5A"), warning: Color(hex: "#B35A00"), danger: Color(hex: "#C62D1F"),
            info: Color(hex: "#2F6FC8"), separator: Color(hex: "#E2DDD3"),
            boardBackground: ledPanel, boardText: ledAmber, boardAlert: ledRed,
            // The words on a Night Plate (the Commuter renderers' `plateText` / `plateSecondary`): white 17.0:1, grey 9.0:1.
            // Under High Contrast the plate is the solid ground, so both become the solid ink.
            extra: [.plateText: ExtraColor(plateText, solidRole: .ink), .plateSecondary: ExtraColor(plateSecondary, solidRole: .ink)],
            accentText: Color(hex: "#A34400"), liveText: Color(hex: "#147040"), warningText: Color(hex: "#9A4A00")),
        type: ThemeTypography(
            display: TypeRole(.system, .heavy, .largeTitle), title: TypeRole(.system, .heavy, .title3),
            body: TypeRole(.system, .regular, .subheadline), caption: TypeRole(.system, .semibold, .caption2, uppercase: true),
            numerals: TypeRole(.system, .heavy, .title3), board: TypeRole(.monospaced, .semibold, .footnote, uppercase: true)),
        shape: ThemeShape(radiusS: 8, radiusM: 12, radiusL: 16, stroke: 1),
        material: .paper)

    // Wayfinder Night (KD, JB D1 = A, 21 Oct): the same street at night. The ground and cards go dark, the paper becomes the
    // ink, Signal Orange stays exactly as it is (6.6:1 on the night ground; white words on it, as by day), the LED panel and its amber
    // are unchanged and the Night Plates lift a step so they still read as plates. Contrast (WCAG; ground / card / plate):
    // paper 16.9 / 15.4 / 12.5:1; textSecondary 8.4 / 7.6 / 6.2:1; accentText 8.1 / 7.3 / 6.0:1; liveText 9.9 / 9.0 / 7.3:1;
    // warningText 10.9 / 9.9 / 8.1:1; danger 6.8 / 6.2:1 and info 7.9 / 7.2:1 (ground / card); white on a plate 14.0:1,
    // plateSecondary 7.3:1; the LED pairs are the day's (amber 11.0:1, red 6.0:1). Official colours stay
    // official: under 3:1 on the night ground (Northern, Piccadilly, Metropolitan, Elizabeth, National Rail, Weaver) the
    // badge resolver frames them, as it does Circle on paper.
    // KD-1 (JB 21 Oct, "FIX NOW"): the LED panel is as dark as the night ground, so the board takes a thin grey edge
    // (`boardEdge`, the lifted plate #2A2C31; 1.5:1 against the panel, decorative); the selected segment is the lifted plate
    // too, not the card it sat on (paper on it 12.5:1); words on Signal Orange are white, as by day (KP, JB's order, 2.87:1).
    static let nightGround = Color(hex: "#101113")
    static let nightCard = Color(hex: "#1A1B1E")
    static let nightPlateLifted = Color(hex: "#2A2C31")

    static let night = ThemeTokens(
        colors: ThemeColors(
            background: nightGround, surface: nightCard, surfaceRaised: nightPlateLifted,
            textPrimary: paper, textSecondary: Color(hex: "#A8ADB5"), textOnAccent: plateText,
            accent: signalOrange, live: Color(hex: "#2DB36A"), warning: Color(hex: "#E8892A"), danger: Color(hex: "#FF6B5E"),
            info: Color(hex: "#7AA7FF"), separator: Color(hex: "#34363C"),
            boardBackground: ledPanel, boardText: ledAmber, boardAlert: ledRed,
            extra: [.plateText: ExtraColor(plateText, solidRole: .ink), .plateSecondary: ExtraColor(plateSecondary, solidRole: .ink),
                    .boardEdge: ExtraColor(nightPlateLifted, solidRole: .ink), .selectedFill: ExtraColor(nightPlateLifted, solidRole: .fill)],
            accentText: Color(hex: "#FF8A3D"), liveText: Color(hex: "#4CD38A"), warningText: Color(hex: "#FFB65C")),
        type: tokens.type,
        shape: tokens.shape,
        material: .paper)
}
