import Application
import Presentation
import SwiftUI

// Wireframe (spec 10.2 W): black on white, grey labels, system type. Every
// slot and field name printed, so a missing field shows (F4).
// Grey labels at #6B6B6B (5.3:1 on white; Change 157, R94: #8A8A8A was 3.5:1).
enum WireframeTokens {
    static let tokens = ThemeTokens(
        colors: ThemeColors(
            background: Color(hex: "#FFFFFF"), surface: Color(hex: "#FFFFFF"), surfaceRaised: Color(hex: "#FFFFFF"),
            textPrimary: Color(hex: "#000000"), textSecondary: Color(hex: "#6B6B6B"), textOnAccent: Color(hex: "#FFFFFF"),
            accent: Color(hex: "#000000"), live: Color(hex: "#000000"), warning: Color(hex: "#000000"),
            danger: Color(hex: "#000000"), info: Color(hex: "#000000"), separator: Color(hex: "#000000"),
            boardBackground: Color(hex: "#FFFFFF"), boardText: Color(hex: "#000000"), boardAlert: Color(hex: "#000000")),
        type: ThemeTypography(
            display: TypeRole(.system, .bold, .title2), title: TypeRole(.system, .semibold, .headline),
            body: TypeRole(.system, .regular, .body), caption: TypeRole(.system, .regular, .caption2),
            numerals: TypeRole(.monospaced, .semibold, .body), board: TypeRole(.monospaced, .regular, .callout)),
        shape: ThemeShape(radiusS: 0, radiusM: 0, radiusL: 0, stroke: 1),
        material: .solid,
        printsFieldNames: true)
}
