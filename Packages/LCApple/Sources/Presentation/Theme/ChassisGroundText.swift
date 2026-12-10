import Application
import SwiftUI

// Text on a themed ground (Change 143, R74). A theme's ground is its own appearance (ADR-026 is still a proposal: one
// token set, whatever the system is set to), but SwiftUI's semantic colours (`.primary`, a default TextField's
// placeholder, a Button's tint) follow the SYSTEM appearance. On the phone in dark mode that drew white text on
// Wayfinder's cream paper. A Chassis layout drawn on `tokens.colors.background` therefore takes its text colours from
// the tokens and the system colour scheme from the ground, so nothing in it can come out as the wrong one of the two.
//
// The ground is read in the environment it is drawn in (the host paints it outside this layout), so tokens that differ
// by appearance (ADR-026) choose the scheme that matches what is really behind the text.

extension ThemeTokens {
    private static func luminance(_ color: Color, in env: EnvironmentValues) -> Double {
        let c = color.resolve(in: env)
        func lin(_ v: Float) -> Double {
            let s = Double(min(max(v, 0), 1))
            return s <= 0.04045 ? s / 12.92 : pow((s + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * lin(c.red) + 0.7152 * lin(c.green) + 0.0722 * lin(c.blue)
    }

    /// WCAG contrast ratio of `a` on `b` (opaque colours), both resolved in `env`.
    static func contrast(_ a: Color, _ b: Color, in env: EnvironmentValues) -> Double {
        let la = luminance(a, in: env), lb = luminance(b, in: env)
        return (max(la, lb) + 0.05) / (min(la, lb) + 0.05)
    }

    /// The system appearance that reads on this theme's ground as drawn in `env`: `.light` for a light ground (dark
    /// text), `.dark` for a dark one. The split is where black and white text contrast the same with the ground
    /// (relative luminance 0.179).
    public func groundColorScheme(in env: EnvironmentValues) -> ColorScheme {
        Self.luminance(colors.background, in: env) > 0.179 ? .light : .dark
    }

    /// The quieter text colour for the accessible layouts, which are used above the theme's largest text size by people
    /// who need the contrast: the theme's own secondary colour when it reads on the ground (4.5:1), else its primary.
    /// `env` is the environment the text is drawn in (the ground's colour scheme already applied).
    func readableSecondary(in env: EnvironmentValues) -> Color {
        readableSecondary(on: colors.background, in: env)
    }

    /// The quieter text colour on `fill` (a card, a field) as drawn in `env`: the theme's secondary where it reads at 4.5:1
    /// on that fill, else its primary (Change 164: a find field's placeholder, which the system would otherwise draw in its
    /// own, fainter colour).
    public func readableSecondary(on fill: Color, in env: EnvironmentValues) -> Color {
        Self.contrast(colors.textSecondary, fill, in: env) >= 4.5 ? colors.textSecondary : colors.textPrimary
    }

    /// The environment a Chassis accessible layout draws in on this theme's ground: `env` with the ground's scheme.
    func groundEnvironment(from env: EnvironmentValues) -> EnvironmentValues {
        var e = env
        e.colorScheme = groundColorScheme(in: env)
        return e
    }
}

private struct ChassisGroundModifier: ViewModifier {
    let tokens: ThemeTokens
    let styledText: Bool
    @Environment(\.self) private var env

    func body(content: Content) -> some View {
        let scheme = tokens.groundColorScheme(in: env)
        if styledText {
            content
                .foregroundStyle(tokens.colors.textPrimary)
                .tint(tokens.colors.textPrimary)
                .environment(\.colorScheme, scheme)
        } else {
            content.environment(\.colorScheme, scheme)
        }
    }
}

extension View {
    /// The system's semantic colours match the ground this is drawn on, nothing else changes: with a light system
    /// appearance on a light ground it draws exactly what it drew before.
    func chassisGroundScheme(_ tokens: ThemeTokens) -> some View {
        modifier(ChassisGroundModifier(tokens: tokens, styledText: false))
    }

    /// A Chassis accessible layout on the theme's ground: the system colour scheme of the ground, and the theme's own
    /// text colour and tint for whatever is not given a colour explicitly (a plain Text, a TextField's text and cursor).
    func chassisGroundText(_ tokens: ThemeTokens) -> some View {
        modifier(ChassisGroundModifier(tokens: tokens, styledText: true))
    }
}

/// The ground under a Chassis default layout that draws its text in system styles (`.primary`, `.secondary`): the trip's
/// `TripChassisView` and the board's Theme Lab stack (R87, Change 149). It is opaque and resolved in the SAME
/// environment as that text, so the two always come from one appearance. On the phone in dark mode the trip's layout
/// drew no ground (`Color.clear`): `.look()` pins a light-only theme's scheme (ADR-026), so its text was light-mode
/// black, while the ground behind it was the overlay host's, painted outside the look in the system's dark: black on
/// black. A layout that brings its own ground cannot depend on what a host paints behind it.
///
/// The solid pair under High Contrast / Reduce Transparency; Theme Lab's grey paper in light (exactly what it drew
/// before, so the P0 goldens are unchanged); otherwise the system background of the scheme the text is drawn in.
struct ChassisSystemGround: View {
    let solid: SolidContrast?
    /// Theme Lab's static layout.
    let paper: Bool
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        if let solid {
            solid.background
        } else if paper && scheme == .light {
            Color(white: 0.95)
        } else {
            Rectangle().fill(.background)
        }
    }
}

// MARK: Text and controls that read in light mode (Change 157, R94)

/// The Chassis's own text colours for layouts drawn in system styles on a system ground (the trip's and the board's
/// default layouts, and the overlay's system chrome: the On board pill). The system's `.secondary` is 3.95:1 on white on
/// the Mac and about 3.5:1 on the iPhone (secondaryLabel); system orange is about 2:1 on the pill's light material. These
/// read at 4.5:1 or better in light and dark (`ThemeTokenContrastR94Tests`).
public enum ChassisSystemText {
    /// Quieter text: the system's primary text at 72% (light: 6.0:1 on white on the Mac, 9.3:1 on the iPhone).
    public static let secondary: Color = Color.primary.opacity(0.72)

    /// A warning line in system chrome (the pill's "Offline · last updated"): a dark orange in light, system orange in
    /// dark (where it already reads on the dark material).
    public static func warning(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? .orange : lightWarning
    }

    /// #994500: 6.6:1 on white, 5.8:1 on the pill's light material (about #F1F1F1).
    static let lightWarning = Color(.sRGB, red: 0x99 / 255.0, green: 0x45 / 255.0, blue: 0)
}

extension ThemeTokens {
    /// The tint of a Chassis screen's own controls (the trip screen's Back, the default layouts' buttons): the theme's
    /// accent as text, so a control's words read (4.5:1) where the system blue (4.0:1 on white) and Signal Orange
    /// (2.9:1) do not.
    public var controlTint: Color { colors.accentText }
}

struct ChassisControlTint: ViewModifier {
    @Environment(\.theme) private var theme
    @Environment(\.colorScheme) private var scheme
    @Environment(\.solidContrast) private var solid
    @Environment(\.chassisAppearanceChoice) private var choice

    /// The tint to draw: the solid foreground under High Contrast, else the theme's control tint (with the rider's
    /// Palette applied); nil with neither (the system's tint stays).
    @MainActor
    static func tint(theme: Theme?, scheme: ColorScheme, choice: AppearanceChoice, solid: SolidContrast?) -> Color? {
        solid?.foreground ?? theme.map { $0.tokens(for: Appearance(scheme)).applying($0.effective(choice)).controlTint }
    }

    func body(content: Content) -> some View {
        if let tint = Self.tint(theme: theme, scheme: scheme, choice: choice, solid: solid) {
            content.tint(tint)
        } else {
            content
        }
    }
}

extension View {
    /// Tints the controls below with the active theme's control tint (the solid foreground under High Contrast); with
    /// no theme, the system's. For the Chassis and template screens only, never the legacy ones.
    public func chassisControlTint() -> some View {
        modifier(ChassisControlTint())
    }
}
