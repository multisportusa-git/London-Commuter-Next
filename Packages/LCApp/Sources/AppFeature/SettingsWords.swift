import Presentation
import Application
import SwiftUI

// The words of the settings' choices on screen, the faces of the fonts, and the choices as the drawing layer takes them.

extension AppTheme {
    var label: String {
        switch self {
        case .auto: return "AUTO"
        case .day: return "DAY"
        case .night: return "NIGHT"
        case .highContrast: return "HIGH CONTRAST"
        }
    }

    var detail: String {
        switch self {
        case .auto: return "Follows sunrise/sunset for the route's time window."
        case .day: return "Light surfaces, vibrant orange / black mark."
        case .night: return "True-black surfaces for low-light platforms and lock screens."
        case .highContrast: return "Pure black/white with no mid-tones, for maximum legibility in bright sun or low vision."
        }
    }
}

extension AppFont {
    var label: String {
        switch self {
        case .system: return "Theme default"
        case .rounded: return "Rounded"
        case .serif: return "Serif"
        case .atkinson: return "Atkinson Hyperlegible"
        case .mono: return "Terminal Mono"
        case .lexend: return "Lexend"
        case .avenirNextCondensed: return "Avenir Next Condensed"
        case .arial: return "Arial"
        case .courierNew: return "Courier New"
        case .ebGaramond: return "EB Garamond"
        case .montserrat: return "Montserrat"
        case .roboto: return "Roboto"
        }
    }

    var hint: String {
        switch self {
        case .system: return "Each theme's own lettering"
        case .rounded: return "Softer, friendlier numerals"
        case .serif: return "Printed-timetable feel"
        case .atkinson: return "Designed for low vision"
        case .mono: return "Literal departure-board feel"
        case .lexend: return "Tuned for reading proficiency"
        case .avenirNextCondensed: return "Narrow, fits more on a line"
        case .arial: return "Familiar, neutral sans"
        case .courierNew: return "Typewriter monospace"
        case .ebGaramond: return "Classic old-style serif"
        case .montserrat: return "Geometric, poster-style sans"
        case .roboto: return "Android's default sans"
        }
    }

    /// PostScript name of this font's bundled Regular-weight file
    /// (Fonts/*.ttf, registered via Info.plist's UIAppFonts) — the
    /// exact web fonts the canvas named (Space Grotesk, Nunito, Source
    /// Serif 4, Atkinson Hyperlegible, Space Mono, Lexend, in that
    /// order), not a system-design approximation. `.system` ("the app
    /// default") is Space Grotesk, the canvas's own base typeface —
    /// not iOS's San Francisco.
    ///
    /// Note: a font's PostScript name (what SwiftUI's `Font.custom`
    /// matches on) isn't always its file name — Space Grotesk's and
    /// Nunito's static exports carry odd internal family names
    /// (`SpaceGroteskLight-*`, `NunitoExtraLight-*`) left over from
    /// their source variable fonts. Verified with fontTools against
    /// the actual bundled files, not assumed from the file name.
    ///
    /// Change 01's five additions follow the same rule: `.arial` and
    /// `.courierNew` are built-in iOS system fonts (no bundled file,
    /// same as `.avenirNextCondensed`); `.ebGaramond` and `.roboto` bundle
    /// clean Regular/SemiBold files; `.montserrat`'s static export
    /// carries the same kind of leftover variable-font family name as
    /// Space Grotesk/Nunito (`MontserratThin-*`), verified with
    /// fontTools against the actual bundled file, not assumed.
    fileprivate var regularPostScriptName: String {
        switch self {
        case .system: return "SpaceGroteskLight-Regular"
        case .rounded: return "NunitoExtraLight-Regular"
        case .serif: return "SourceSerif4-Regular"
        case .atkinson: return "AtkinsonHyperlegible-Regular"
        case .mono: return "SpaceMono-Regular"
        case .lexend: return "Lexend-Regular"
        // Not bundled files — these ship as built-in iOS system
        // fonts, so these PostScript names resolve against the system
        // font catalog instead of Info.plist's UIAppFonts, same
        // Font.custom call either way. Avenir Next Condensed is
        // System/Library/Fonts/AppFonts/AvenirNextCondensed.ttc; a name
        // that is no font of iOS draws the system face (Arial Narrow
        // did until 11 Dec): FontChoiceEveryThemeTests reads the runtime.
        case .avenirNextCondensed: return "AvenirNextCondensed-Regular"
        case .arial: return "ArialMT"
        case .courierNew: return "CourierNewPSMT"
        case .ebGaramond: return "EBGaramond-Regular"
        case .montserrat: return "MontserratThin-Regular"
        case .roboto: return "Roboto-Regular"
        }
    }

    /// PostScript name of the bundled emphasized-weight file (SemiBold
    /// where available, Bold for the families that only ship
    /// Regular/Bold: Atkinson Hyperlegible, Space Mono, and — among
    /// Change 01's additions — Arial and Courier New, both built-in
    /// system fonts with no SemiBold weight).
    fileprivate var emphasizedPostScriptName: String {
        switch self {
        case .system: return "SpaceGroteskLight-SemiBold"
        case .rounded: return "NunitoExtraLight-SemiBold"
        case .serif: return "SourceSerif4-SemiBold"
        case .atkinson: return "AtkinsonHyperlegible-Bold"
        case .mono: return "SpaceMono-Bold"
        case .lexend: return "Lexend-SemiBold"
        case .avenirNextCondensed: return "AvenirNextCondensed-DemiBold"
        case .arial: return "Arial-BoldMT"
        case .courierNew: return "CourierNewPS-BoldMT"
        case .ebGaramond: return "EBGaramond-SemiBold"
        case .montserrat: return "MontserratThin-SemiBold"
        case .roboto: return "Roboto-SemiBold"
        }
    }

    /// Weights at or above this are rendered with the bundled
    /// emphasized file rather than the regular one — custom
    /// (non-variable) fonts don't synthesize bold the way system
    /// fonts do, so the weight has to pick an actual bundled file.
    private static let emphasizedWeights: Set<Font.Weight> = [.semibold, .bold, .heavy, .black]

    /// Resolves this font choice to a concrete bundled `Font` at the
    /// given size/weight — regular or emphasized file depending on
    /// `weight`. Every case (including `.system`) uses a bundled
    /// custom font; there is no system-font fallback branch.
    func font(size: CGFloat, weight: Font.Weight = .regular) -> Font {
        let name = Self.emphasizedWeights.contains(weight) ? emphasizedPostScriptName : regularPostScriptName
        return .custom(name, size: size)
    }

    /// X4: the bundled face `font(size:weight:)` draws, named, so the worked-out bound can be drawn in a slant of it (the bundled
    /// files have no italic).
    func boundFace(size: CGFloat, weight: Font.Weight = .regular) -> LegacyBoundFace {
        let name = Self.emphasizedWeights.contains(weight) ? emphasizedPostScriptName : regularPostScriptName
        return LegacyBoundFace(postScriptName: name, size: size)
    }

    /// The new layer's Font (JB D3, 21 Oct): this face replaces every text role of the theme. `.system` is "the app default",
    /// which on the new layer is the theme's own faces, so it applies nothing (nil). The fallback design is the system font
    /// the role is drawn in if the bundled face cannot be loaded.
    var appearanceFont: AppearanceFont? {
        guard self != .system else { return nil }
        let design: Font.Design
        switch self {
        case .serif, .ebGaramond: design = .serif
        case .rounded: design = .rounded
        case .mono, .courierNew: design = .monospaced
        default: design = .default
        }
        return AppearanceFont(regular: regularPostScriptName, emphasized: emphasizedPostScriptName, fallback: design)
    }
}

extension MapMarkerStyle {
    var label: String {
        switch self {
        case .glyphs: return "Glyph markers"
        case .walkPills: return "Walk pills"
        }
    }

    var detail: String {
        switch self {
        case .glyphs: return "Each stop shows its transit mode and line."
        case .walkPills: return "A plain walk-time pill, closer to Apple's own style."
        }
    }
}

extension CommutePeriod {
    var label: String {
        switch self {
        case .morning: return "Morning commute"
        case .evening: return "Evening commute"
        }
    }
}

extension BoardContentMode {
    var label: String {
        switch self {
        case .all: return "All transits & platforms"
        case .routeOnly: return "Your commuter route only"
        }
    }

    var detail: String {
        switch self {
        case .all: return "Shows every departure at the station."
        case .routeOnly: return "Shows only departures on your saved route."
        }
    }
}

extension TransitMode {
    var label: String {
        switch self {
        case .underground: return "Underground"
        case .overground: return "Overground"
        case .dlr: return "DLR"
        case .elizabethLine: return "Elizabeth line"
        case .tram: return "Tram"
        case .bus: return "Bus"
        case .rail: return "National Rail"
        }
    }

    var detail: String {
        switch self {
        case .underground: return "Tube lines"
        case .overground: return "London Overground"
        case .dlr: return "Docklands Light Railway"
        case .elizabethLine: return "Elizabeth line"
        case .tram: return "London Trams"
        case .bus: return "TfL bus routes"
        case .rail: return "Southeastern & Thameslink"
        }
    }
}

extension JourneyPriority {
    var label: String {
        switch self {
        case .fastest: return "Fastest"
        case .leastTransfers: return "Fewest changes"
        case .shortest: return "Shortest walking"
        case .leastExpensive: return "Cheapest"
        case .preferredMode: return "Preferred mode"
        }
    }

    var detail: String {
        switch self {
        case .fastest: return "TfL's quickest route by total time."
        case .leastTransfers: return "Minimizes the number of changes."
        case .shortest: return "Minimizes walking between stops."
        // TfL's public Journey Planner API has no fare-comparison
        // parameter, so this can't actually rank by cost — stated
        // plainly here rather than silently substituting another
        // ranking and calling it "cheapest" (see the broker's
        // journeyPreferenceFor doc comment for the same limitation on
        // that side).
        case .leastExpensive: return "Not available from TfL's public API — falls back to Fastest."
        case .preferredMode: return "Restricts routes to your enabled transit modes above, falling back to all modes if none is found."
        }
    }
}

extension AppSettings {
    /// Settings › Appearance and Boards as the new layer takes them (`ChassisAppearance.shared.update`): High Contrast / Day /
    /// Night, Text size, Font (every role) and the board style.
    var appearanceChoice: AppearanceChoice {
        AppearanceChoice(storedMode: theme.rawValue, textScale: textScale, font: font.appearanceFont, boardStyle: boardStyle)
    }

    var textScaleLabel: String {
        let scale = Int(textScale.rounded())
        if scale == 100 { return "Default" }
        return scale > 100 ? "+\(scale - 100)%" : "−\(100 - scale)%"
    }
}
