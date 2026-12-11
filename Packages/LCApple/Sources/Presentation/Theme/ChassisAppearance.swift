import Application
import Combine
import SwiftUI

/// The rider's Settings › Appearance choices as the new layer draws them (P1-AP-1, P1-AP-2; J8, 21 Oct): every screen
/// drawn through `.look(_:)` (Commute, Stations, Board, the trip screen, the overlay window, the Look preview) follows
/// them, in every template and theme. The app owns the stored values (`AppSettings`, keys `appearance.*`) and hands them
/// over with `ChassisAppearance.shared.update(_:)`; the Chassis never reads the store itself.
///
/// - Mode: `highContrast` draws every screen in the solid white-on-black pair (the ADR-004 override, the same pair as the
///   legacy High Contrast page); `day` / `night` ask for the light / dark colour scheme and a theme follows when it has
///   that form (`Theme.scheme(for:)`; a theme with one form keeps it, Change 149); `auto` is the system's.
/// - Text size: the percent (85-135, 100 = unchanged) scales the system text size to the nearest Dynamic Type step, so
///   every theme font (`relativeTo:`) and every template's large-text limit follows it.
/// - Font (JB D3, 21 Oct): the chosen face replaces EVERY text role of the theme (display, title, body, caption, numerals,
///   board), at the role's own size, weight and case, in every theme. `font` nil ("Theme default") leaves the theme's own
///   faces. Applied to the theme's tokens (`ThemeTokens.applying(_:)`), before High Contrast resolves them.
/// - Board style (11 Dec): how the board draws its departures, in either template (`BoardStyle`). Colours are always the theme's.
public struct AppearanceChoice: Equatable, Sendable {
    /// Raw values are `AppTheme`'s in the app (`appearance.theme`), so the app maps by raw value.
    public enum Mode: String, CaseIterable, Sendable {
        case auto, day, night, highContrast
    }

    public var mode: Mode
    /// Percent of the system text size. Out of range, NaN or infinite reads as 100 (robustness: never a broken size).
    public var textScale: Double
    /// The chosen font face, or nil for the theme's own faces.
    public var font: AppearanceFont?
    /// How the departures list is drawn.
    public var boardStyle: BoardStyle

    public init(mode: Mode = .auto, textScale: Double = 100, font: AppearanceFont? = nil, boardStyle: BoardStyle = .theme) {
        self.mode = mode
        self.textScale = textScale
        self.font = font
        self.boardStyle = boardStyle
    }

    /// The app's stored values: an unknown or missing mode is `auto`; a missing (0) or broken scale is 100.
    public init(storedMode: String?, textScale: Double, font: AppearanceFont? = nil, boardStyle: BoardStyle = .theme) {
        self.init(mode: storedMode.flatMap(Mode.init(rawValue:)) ?? .auto, textScale: textScale, font: font, boardStyle: boardStyle)
    }

    /// Nothing chosen: the system's scheme, contrast and text size, exactly as before Appearance reached the new layer.
    public static let system = AppearanceChoice()

    /// High Contrast's pair: white on black, as the legacy High Contrast page draws.
    public static let highContrastPair = SolidContrast(foreground: .white, background: .black)

    /// The range the Appearance slider offers; values outside it are clamped to it.
    public static let textScaleRange: ClosedRange<Double> = 85...135

    /// The colour scheme asked for, before the theme decides whether it has that form: nil follows the system.
    public var requestedScheme: ColorScheme? {
        switch mode {
        case .auto: nil
        case .day: .light
        case .night, .highContrast: .dark
        }
    }

    /// The solid pair to draw in, or nil.
    public var forcedSolid: SolidContrast? { mode == .highContrast ? Self.highContrastPair : nil }

    /// The percent actually applied: clamped to the slider's range; broken values (NaN, infinite, 0 = never set) are 100.
    public var effectiveTextScale: Double {
        guard textScale.isFinite, textScale > 0 else { return 100 }
        return min(max(textScale, Self.textScaleRange.lowerBound), Self.textScaleRange.upperBound)
    }

    /// The text size to draw at when the system asks for `system`: the system's body size scaled by the percent, to
    /// the nearest Dynamic Type step (a tie goes the way the rider moved the slider). 100 % is `system` exactly.
    public func typeSize(system: DynamicTypeSize) -> DynamicTypeSize {
        let scale = effectiveTextScale
        guard abs(scale - 100) >= 0.5, let base = Self.bodyPoints.first(where: { $0.size == system })?.points else { return system }
        let target = base * scale / 100
        let up = scale > 100
        var best = system
        var bestDistance = Double.infinity
        for step in Self.bodyPoints {
            let d = abs(step.points - target)
            if d < bestDistance - 0.0001 || (abs(d - bestDistance) <= 0.0001 && (up ? step.points > base : step.points < base)) {
                best = step.size
                bestDistance = d
            }
        }
        return best
    }

    /// The body text size of each Dynamic Type step (Apple's Human Interface Guidelines, iOS), smallest first.
    static let bodyPoints: [(size: DynamicTypeSize, points: Double)] = [
        (.xSmall, 14), (.small, 15), (.medium, 16), (.large, 17), (.xLarge, 19), (.xxLarge, 21), (.xxxLarge, 23),
        (.accessibility1, 28), (.accessibility2, 33), (.accessibility3, 40), (.accessibility4, 47), (.accessibility5, 53),
    ]
}

/// How the board draws its departures (11 Dec; v4's board styles): Settings › Boards › Board style. It replaces the departures
/// list only; the header, tabs, filters, state line, messages and footer stay the template's. The drawings are in TokenSkins.
public enum BoardStyle: String, CaseIterable, Sendable {
    case theme, splitFlap, minimal, widget

    /// Not v4's `appearance.boardStyle`: that one had no effect on v4's new Board, so reading it would change an upgrading
    /// rider's board. It is left as it is, and never read.
    public static let key = "display.boardStyle.v1"

    /// The stored value; nothing stored, or a value this build does not know, is the theme's own list.
    public init(stored: String?) { self = stored.flatMap(BoardStyle.init(rawValue:)) ?? .theme }

    public var name: CopyKey {
        switch self {
        case .theme: .boardStyleTheme
        case .splitFlap: .boardStyleSplitFlap
        case .minimal: .boardStyleMinimal
        case .widget: .boardStyleWidget
        }
    }

    public var detail: CopyKey {
        switch self {
        case .theme: .boardStyleThemeDetail
        case .splitFlap: .boardStyleSplitFlapDetail
        case .minimal: .boardStyleMinimalDetail
        case .widget: .boardStyleWidgetDetail
        }
    }
}

/// A font the rider picked in Settings › Appearance, by PostScript name (the app bundles the files and registers them, so
/// `FontRegistry.isAvailable` finds them; a face that is not there falls back to the system font of the same role, in
/// `fallback`'s design, never a crash). Custom faces do not synthesize bold, so a role at semibold or heavier takes
/// `emphasized`.
public struct AppearanceFont: Equatable, Sendable {
    public let regular: String
    public let emphasized: String
    public let fallback: Font.Design

    public init(regular: String, emphasized: String, fallback: Font.Design = .default) {
        self.regular = regular
        self.emphasized = emphasized
        self.fallback = fallback
    }

    /// The face for a role of this weight.
    func family(weight: Font.Weight) -> FontFamily {
        .custom([.semibold, .bold, .heavy, .black].contains(weight) ? emphasized : regular, fallback: fallback)
    }
}

/// What `.look(_:)` sets below it for a choice: the colour scheme, the forced solid pair and the text size.
public struct LookEnvironment: Equatable, Sendable {
    public let scheme: ColorScheme
    public let forcedSolid: SolidContrast?
    public let typeSize: DynamicTypeSize
}

extension Look {
    /// The environment this look draws in for `choice`, given what is set above it (`scheme`, `typeSize`, and a solid
    /// pair `forced` by Theme Lab's High Contrast variant, which wins over the choice and keeps today's scheme pin).
    public func environment(choice: AppearanceChoice, scheme: ColorScheme, typeSize: DynamicTypeSize,
                            forced: SolidContrast?) -> LookEnvironment {
        let size = choice.typeSize(system: typeSize)
        if let forced {
            return LookEnvironment(scheme: theme.scheme(for: scheme), forcedSolid: forced, typeSize: size)
        }
        if let solid = choice.forcedSolid {
            // The solid pair's own scheme, so system colours (default text, spinners, pickers) agree with its ground
            // whatever forms the theme has (the R87 / R74 class: never dark text on the black ground).
            return LookEnvironment(scheme: .dark, forcedSolid: solid, typeSize: size)
        }
        return LookEnvironment(scheme: theme.scheme(for: choice.requestedScheme ?? scheme), forcedSolid: nil, typeSize: size)
    }
}

extension Look {
    /// The colour scheme this look asks its window or sheet to take (`.preferredColorScheme`), or nil to follow the system.
    /// `.look(_:)` sets the SwiftUI environment scheme, but a presented sheet's chrome (title, Close pill, search field) and a
    /// navigation title are drawn by UIKit from the presentation's own scheme: without this pin a light look on a dark phone
    /// got white-on-pale titles and a dark search field (M0-P1-landing-1, M0-P1-planner-2). It never depends on the system
    /// scheme, so an `auto` look on a both-forms theme pins nothing and a later system change still reaches it.
    public func pinnedScheme(choice: AppearanceChoice) -> ColorScheme? {
        if choice.forcedSolid != nil { return .dark }
        if let requested = choice.requestedScheme { return theme.scheme(for: requested) }
        let both = theme.supports.contains(Appearance.light) && theme.supports.contains(Appearance.dark)
        if both { return nil }
        return theme.supports.contains(Appearance.light) ? .light : .dark
    }
}

extension Look {
    /// The scheme a window takes: a QA override (DEBUG `-qaColorScheme`) wins; with none, the look's pin (or nil = system).
    /// A nil override never clears the pin.
    public static func windowScheme(pinned: ColorScheme?, qaOverride: ColorScheme?) -> ColorScheme? {
        qaOverride ?? pinned
    }
}

extension View {
    /// Pins the presentation (window or sheet) this view is the ROOT of to `look`'s scheme (`Look.pinnedScheme`), following
    /// the rider's Appearance live (or `appearance` when fixed). Deliberately NOT part of `.look(_:)`: a preview drawn
    /// through `.look` inside Settings or Theme Lab must not ask the whole page to take the previewed look's scheme, because
    /// `.preferredColorScheme` bubbles to the enclosing presentation.
    public func pinLookScheme(_ look: Look, appearance: AppearanceChoice? = nil) -> some View {
        modifier(LookSchemePinModifier(look: look, fixed: appearance, shared: ChassisAppearance.shared))
    }
}

struct LookSchemePinModifier: ViewModifier {
    let look: Look
    let fixed: AppearanceChoice?
    @ObservedObject var shared: ChassisAppearance

    func body(content: Content) -> some View {
        content.preferredColorScheme(look.pinnedScheme(choice: fixed ?? shared.choice))
    }
}

private struct AppearanceChoiceKey: EnvironmentKey {
    static let defaultValue: AppearanceChoice = .system
}

extension EnvironmentValues {
    /// The Appearance choice the nearest `.look(_:)` applied; the hosts hand it to `Theme.drawnTokens` so the Font
    /// reaches every skin, and the board reads its style here. `.system` (nothing chosen) outside a look.
    public var chassisAppearanceChoice: AppearanceChoice {
        get { self[AppearanceChoiceKey.self] }
        set { self[AppearanceChoiceKey.self] = newValue }
    }
}

extension ThemeTokens {
    /// These tokens with the rider's Font applied (JB D3): every role takes the face, its emphasized file as the heavier one
    /// (and no `largeTextFamily`, so the face holds at every size). Colours are always the theme's. No choice: unchanged.
    public func applying(_ choice: AppearanceChoice) -> ThemeTokens {
        guard let font = choice.font else { return self }
        var t = self
        t.type = type.mapRoles { role in
            var r = role
            r.family = font.family(weight: role.weight)
            r.boldFamily = .custom(font.emphasized, fallback: font.fallback)
            r.largeTextFamily = nil
            return r
        }
        return t
    }
}

extension View {
    /// The font of words a screen draws itself, outside the theme's type roles (the date banner, the trip screen's bar and
    /// notes, an open stop): the system face, or the face the rider chose, at the same style and weight.
    public func chassisFont(_ style: Font.TextStyle, _ weight: Font.Weight = .regular) -> some View {
        modifier(ChassisFontModifier(style: style, weight: weight))
    }
}

struct ChassisFontModifier: ViewModifier {
    let style: Font.TextStyle
    let weight: Font.Weight
    @Environment(\.chassisAppearanceChoice) private var choice

    func body(content: Content) -> some View {
        content.font(choice.font.map { TypeRole($0.family(weight: weight), weight, style).font } ?? Font.system(style).weight(weight))
    }
}

extension Color {
    /// This colour moved `amount` (0...1) of the way to `other`, in sRGB.
    func blended(toward other: Color, by amount: Double) -> Color {
        let a = resolve(in: EnvironmentValues()), b = other.resolve(in: EnvironmentValues())
        let t = Float(min(max(amount, 0), 1))
        return Color(.sRGB, red: Double(a.red + (b.red - a.red) * t), green: Double(a.green + (b.green - a.green) * t),
                     blue: Double(a.blue + (b.blue - a.blue) * t))
    }
}

/// The one live copy of the rider's Appearance choice for the new layer. Both windows (the app's and the overlay's)
/// draw through `.look(_:)`, which observes `shared`, so a change in Settings › Appearance redraws every new-layer
/// screen at once. Tests make their own instance or pass a fixed choice (`.look(_:appearance:)`); they never write
/// `shared`.
@MainActor
public final class ChassisAppearance: ObservableObject {
    public static let shared = ChassisAppearance()

    @Published public private(set) var choice: AppearanceChoice

    public init(_ choice: AppearanceChoice = .system) {
        self.choice = choice
    }

    /// Publishes only a real change, so an unrelated settings write does not redraw every screen.
    public func update(_ choice: AppearanceChoice) {
        guard choice != self.choice else { return }
        self.choice = choice
    }
}

/// The fill and the words of a selected control (segment, chip, tab, primary action) for an accent (K81, JB: "black on gray does
/// not work ... white on gray"; follow-up: a mid grey fill reads as a disabled button). One rule, derived by contrast, never a
/// fixed black: a LIGHT fill (black reads 7:1) keeps black words; any other fill takes WHITE words on the fill darkened toward
/// black until white reads 4.5:1, provided it still reads as a shape (3:1) on every ground. Where darkening would lose that (a
/// dark ground), the fill is lightened until black reads 7:1 and the words are black. Either way the pair reads at 4.5:1 or
/// better. A fill with no colour (a grey) must also read 7:1 against every ground, so it looks switched on, not disabled.
public enum SelectedControl {
    /// Below this channel spread a fill is a grey.
    public static let colourSpread: Double = 0.12

    public static func isGrey(_ c: Color) -> Bool {
        let x = c.resolve(in: EnvironmentValues())
        return Double(max(x.red, x.green, x.blue) - min(x.red, x.green, x.blue)) < colourSpread
    }

    /// Whether `fill` reads as a live control on `grounds`: coloured, or a grey strong enough (7:1) not to look disabled.
    public static func readsAsActive(_ fill: Color, on grounds: [Color]) -> Bool {
        !isGrey(fill) || grounds.allSatisfy { WCAGContrast.ratio(fill, $0) >= 7 }
    }

    public static func pair(_ accent: Color, on grounds: [Color]) -> (fill: Color, text: Color) {
        func shape(_ c: Color) -> Bool { grounds.allSatisfy { WCAGContrast.ratio(c, $0) >= 3 } }
        func active(_ c: Color) -> Bool { readsAsActive(c, on: grounds) }
        if WCAGContrast.ratio(.black, accent) >= 7, active(accent), shape(accent) { return (accent, .black) }
        for step in 0...10 {
            let c = accent.blended(toward: .black, by: Double(step) / 10)
            if WCAGContrast.ratio(.white, c) >= 4.5 {
                if !shape(c) { break }
                if active(c) { return (c, .white) }
            }
        }
        for step in 1...10 {
            let c = accent.blended(toward: .white, by: Double(step) / 10)
            if WCAGContrast.ratio(.black, c) >= 7 { return (c, .black) }
        }
        return (.white, .black)
    }
}
