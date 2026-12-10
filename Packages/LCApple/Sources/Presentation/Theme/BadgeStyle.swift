import Application
import SwiftUI

// How a badge is drawn in an official colour (JB, 17 Oct, every theme; moved from TemplateCommuter in Change 262 so the Line template
// draws the same three looks). The colour is the app's (`ChassisOfficial`); a template names no hex.
//  - filled: the official colour as the badge's fill, the glyph in white or black, whichever reads better on it;
//  - framed (when the colour is under 3:1 against what the badge sits on): a white plate, the colour as its frame, a black glyph;
//  - plain: no colour (the setting is Theme, no source, a neutral glyph, High Contrast): the theme's own.

/// The WCAG contrast of two colours.
public enum CommuterContrast {
    public static func luminance(_ colour: Color) -> Double {
        let r = colour.resolve(in: EnvironmentValues())
        func lin(_ v: Float) -> Double { let x = Double(v); return x <= 0.03928 ? x / 12.92 : pow((x + 0.055) / 1.055, 2.4) }
        return 0.2126 * lin(r.red) + 0.7152 * lin(r.green) + 0.0722 * lin(r.blue)
    }

    public static func ratio(_ a: Color, _ b: Color) -> Double {
        let la = luminance(a), lb = luminance(b)
        return (max(la, lb) + 0.05) / (min(la, lb) + 0.05)
    }
}

public enum CommuterBadgeStyle: Equatable {
    case plain
    case filled(fill: Color, ink: Color)
    /// The official colour as a frame round a white plate with a black glyph.
    case framed(line: Color)

    /// How `official` is drawn on `ground`: filled when it is at least 3:1 against the ground (a graphic's minimum), else framed.
    /// A GLYPH is white on its colour, as Classic draws it (white reads on DLR, Victoria, the river bus at 3:1 and over), and black
    /// only where white does not reach 3:1 (Overground, tram, Circle). WORDS (a line number) need 4.5:1: the better of white and black.
    public static func resolve(official: Color?, ground: Color, solid: Bool, words: Bool = false) -> CommuterBadgeStyle {
        guard let official, !solid else { return .plain }
        guard CommuterContrast.ratio(official, ground) >= 3 else { return .framed(line: official) }
        let white = CommuterContrast.ratio(.white, official), black = CommuterContrast.ratio(.black, official)
        let useWhite = words ? white >= black : white >= 3
        return .filled(fill: official, ink: useWhite ? .white : .black)
    }
}
