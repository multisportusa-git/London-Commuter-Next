import Application
import SwiftUI

// The theme contract's tokens (spec 10.1, ADR-005, ADR-026). A theme declares values;
// the Chassis turns them into SwiftUI colours, fonts and shapes, so a theme never
// calls `.font(.system…)` or `Font.custom(…)` itself (F2) and never holds state (AR2).
//
// ADR-026 (accepted 2026-10-14 21:42, implemented in P0b): a theme carries tokens per appearance (`Theme.tokens(for:)`),
// custom font families registered at runtime (`FontFamily.custom`, `FontRegistry`), the shape tokens Convoy and Grid
// need (sticker outline, offset shadow, chamfer, arch), a text outline/glow per type role, motion tokens and
// theme-private colours (`extra`) that High Contrast resolves like every other colour. Every new field defaults to
// "off", so Wayfinder and Wireframe draw exactly as before (the P0 goldens are the proof).

/// A theme-private colour's key (open, like `ThemeID`: `extension ThemeColorKey { static let doorMint = … }`).
public struct ThemeColorKey: RawRepresentable, Hashable, Sendable {
    public let rawValue: String
    public init(rawValue: String) { self.rawValue = rawValue }
    public init(_ rawValue: String) { self.rawValue = rawValue }
}

/// A theme-private colour (Convoy's door palette, Grid's seam) and what it becomes under High Contrast / Reduce
/// Transparency: a fill becomes the solid background, ink becomes the solid foreground (ADR-026 point 3).
public struct ExtraColor: Sendable, Equatable {
    public enum SolidRole: Sendable, Equatable { case fill, ink }
    public var color: Color
    public var solidRole: SolidRole

    public init(_ color: Color, solidRole: SolidRole) {
        self.color = color
        self.solidRole = solidRole
    }
}

public struct ThemeColors: Sendable, Equatable {
    public var background, surface, surfaceRaised, textPrimary, textSecondary, textOnAccent: Color
    public var accent, live, warning, danger, info, separator: Color
    /// The board's own plate (Wayfinder's LED panel), its text and its alert colour.
    public var boardBackground, boardText, boardAlert: Color
    /// Text-safe variants (Change 157, R94): the colour WORDS take where a role's own colour is a fill or a mark that is
    /// too light to read as text (Wayfinder's Signal Orange is 2.6:1 on its paper). Each reads at 4.5:1 or better on the
    /// theme's background and surface (`ThemeTokenContrastR94Tests`); a theme that does not set one gets the role's own
    /// colour (it already reads). Fills, rail nodes, dots and icons keep `accent`, `live` and `warning`.
    public var accentText, liveText, warningText: Color
    /// The glow colour (spec 10.1 `glow?`): nil means the theme has none.
    public var glow: Color?
    /// Theme-private colours, resolved by `solid(_:)` like the named ones, so no skin needs its own High Contrast guard.
    public var extra: [ThemeColorKey: ExtraColor]

    public init(
        background: Color, surface: Color, surfaceRaised: Color, textPrimary: Color, textSecondary: Color,
        textOnAccent: Color, accent: Color, live: Color, warning: Color, danger: Color, info: Color, separator: Color,
        boardBackground: Color, boardText: Color, boardAlert: Color, glow: Color? = nil, extra: [ThemeColorKey: ExtraColor] = [:],
        accentText: Color? = nil, liveText: Color? = nil, warningText: Color? = nil
    ) {
        self.background = background; self.surface = surface; self.surfaceRaised = surfaceRaised
        self.textPrimary = textPrimary; self.textSecondary = textSecondary; self.textOnAccent = textOnAccent
        self.accent = accent; self.live = live; self.warning = warning; self.danger = danger; self.info = info
        self.separator = separator
        self.boardBackground = boardBackground; self.boardText = boardText; self.boardAlert = boardAlert
        self.glow = glow
        self.extra = extra
        self.accentText = accentText ?? accent; self.liveText = liveText ?? live; self.warningText = warningText ?? warning
    }

    /// A theme-private colour, or `fallback` when the theme has none under that key.
    public func extra(_ key: ThemeColorKey, or fallback: Color) -> Color {
        extra[key]?.color ?? fallback
    }

    /// High Contrast / Reduce Transparency: every colour becomes one of the
    /// solid pair (ADR-004; S3 acceptance 5), the theme-private ones too.
    public func solid(_ s: SolidContrast) -> ThemeColors {
        ThemeColors(
            background: s.background, surface: s.background, surfaceRaised: s.background,
            textPrimary: s.foreground, textSecondary: s.foreground, textOnAccent: s.background,
            accent: s.foreground, live: s.foreground, warning: s.foreground, danger: s.foreground,
            info: s.foreground, separator: s.foreground,
            boardBackground: s.background, boardText: s.foreground, boardAlert: s.foreground,
            glow: nil,
            extra: extra.mapValues { ExtraColor($0.solidRole == .fill ? s.background : s.foreground, solidRole: $0.solidRole) },
            accentText: s.foreground, liveText: s.foreground, warningText: s.foreground)
    }
}

/// A type role's family. `custom` is a font the theme ships in its target's resources (`Theme.fonts`), named by its
/// PostScript name; the Chassis registers it at runtime (`FontRegistry`). If it is missing or fails to register, the
/// role is drawn in the system font of the same style and weight, in `fallback`'s design: never a crash (brief
/// failure row 13).
public enum FontFamily: Sendable, Equatable {
    case system, rounded, monospaced, serif
    case custom(String, fallback: Font.Design = .default)
}

/// A neon outline round display type (Grid): drawn as a hairline of `color` around each glyph.
public struct TextOutline: Sendable, Equatable {
    public var width: CGFloat
    public var color: Color
    public init(width: CGFloat, color: Color) { self.width = width; self.color = color }
}

/// A soft glow behind display type (Grid). Drawn only when the theme's `motion.glowAllowed` is on.
public struct TextGlow: Sendable, Equatable {
    public var radius: CGFloat
    public var color: Color
    public init(radius: CGFloat, color: Color) { self.radius = radius; self.color = color }
}

/// A plate behind a role's words where they stand on the bare ground, not on a panel (KG4: Grid Day's glow, JB 21 Oct "THE
/// DAY VERSION IS TOO FLAT ... EMULATE IDEA TO DAY AS WELL"): a fill, a hairline seam and a soft centred glow, the same
/// treatment as the theme's panels. The words keep their own colours and stay crisp. Drawn only by `glowPlate(_:)`, which a
/// panel-less screen opts into; `role(_:)` never draws it, so words already on a panel get no second plate.
public struct TextPlate: Sendable, Equatable {
    public var fill: Color
    public var seam: Color
    public var seamWidth: CGFloat
    public var cornerRadius: CGFloat
    /// The glow round the plate; nil (Reduce Motion, or a theme without `glowAllowed`): none.
    public var glow: TextGlow?
    public init(fill: Color, seam: Color, seamWidth: CGFloat = 1, cornerRadius: CGFloat, glow: TextGlow? = nil) {
        self.fill = fill; self.seam = seam; self.seamWidth = seamWidth; self.cornerRadius = cornerRadius; self.glow = glow
    }
}

/// A type role's optional effect (spec 10.1 glow; Grid's neon outline headings). High Contrast forces it off; Reduce
/// Motion, and a theme without `glowAllowed`, drop the glow (`ThemeTokens.resolved`).
public struct TextEffect: Sendable, Equatable {
    public var outline: TextOutline?
    public var glow: TextGlow?
    /// The plate for words on the bare ground (KG4). High Contrast drops it with the rest; Reduce Motion drops its glow.
    public var plate: TextPlate?
    public init(outline: TextOutline? = nil, glow: TextGlow? = nil, plate: TextPlate? = nil) {
        self.outline = outline; self.glow = glow; self.plate = plate
    }

    var isEmpty: Bool { outline == nil && glow == nil && plate == nil }
}

/// One type role: family, weight, the Dynamic Type style it scales with,
/// its case, and (ADR-026) an optional effect and smallest scale.
public struct TypeRole: Sendable, Equatable {
    public var family: FontFamily
    public var weight: Font.Weight
    public var style: Font.TextStyle
    public var uppercase: Bool
    /// Off by default.
    public var effect: TextEffect?
    /// How far a line in this role may shrink to fit before it wraps (Grid fit, brief P3). nil: never shrinks.
    public var minimumScale: CGFloat?
    /// The theme's own face for this role above its largest template size (Change 248: Grid's wide Michroma becomes its
    /// Titillium Web there, so a long name still fits a line at accessibility sizes). nil: the same face at every size.
    public var largeTextFamily: FontFamily?
    /// The height of a line as a fraction of the point size (Baloo 2 ships at 1.60 em, which draws a blank line between wrapped
    /// lines; 1.26 is a normal face's). nil: the face's own line height.
    public var lineHeightEm: CGFloat?
    /// The role's heavier face, for a row drawn bold ("Bold your route"): a custom face has no synthesized bold. nil: the role's
    /// face has none, and bold thickens it (`bolder`).
    public var boldFamily: FontFamily?
    /// Drawn a hair thicker: bold for a face with no heavier file (Michroma) or already at its heaviest.
    var thickened = false

    public init(_ family: FontFamily, _ weight: Font.Weight, _ style: Font.TextStyle, uppercase: Bool = false,
                effect: TextEffect? = nil, minimumScale: CGFloat? = nil, largeTextFamily: FontFamily? = nil,
                lineHeightEm: CGFloat? = nil, boldFamily: FontFamily? = nil) {
        self.family = family
        self.weight = weight
        self.style = style
        self.uppercase = uppercase
        self.effect = effect
        self.minimumScale = minimumScale
        self.largeTextFamily = largeTextFamily
        self.lineHeightEm = lineHeightEm
        self.boldFamily = boldFamily
    }

    /// This role one step heavier: the system font's next weight, a custom face's own heavier file, else the same face thickened.
    var bolder: TypeRole {
        var r = self
        if case .custom = family {
            if let boldFamily, boldFamily != family { r.family = boldFamily; r.weight = .bold } else { r.thickened = true }
        } else {
            switch weight {
            case .black: r.thickened = true
            case .bold, .heavy: r.weight = .black
            case .semibold: r.weight = .heavy
            default: r.weight = .bold
            }
        }
        return r
    }

    /// The SwiftUI font (Dynamic Type follows `style`, custom fonts included: `Font.custom(_:size:relativeTo:)`).
    public var font: Font { font(registry: .shared) }

    /// The font, asking `registry` whether a custom face is usable (tests pass their own registry).
    public func font(registry: FontRegistry) -> Font {
        let design: Font.Design
        switch family {
        case .system: design = .default
        case .rounded: design = .rounded
        case .monospaced: design = .monospaced
        case .serif: design = .serif
        case let .custom(name, fallback):
            if registry.isAvailable(name) {
                return Font.custom(name, size: Self.basePointSize(style), relativeTo: style).weight(weight)
            }
            design = fallback
        }
        return Font.system(style, design: design, weight: weight)
    }

    /// The line height to draw: `lineHeightEm` only while the role's own face is the one drawn (a missing custom face falls back
    /// to the system font, whose line height is already normal, so tightening it would squeeze the lines together).
    func leadingEm(registry: FontRegistry) -> CGFloat? {
        guard let em = lineHeightEm else { return nil }
        if case let .custom(name, _) = family { return registry.isAvailable(name) ? em : nil }
        return em
    }

    /// The text style's size at the default text size (`.large`), which `relativeTo:` scales from.
    static func basePointSize(_ style: Font.TextStyle) -> CGFloat {
        switch style {
        case .largeTitle: 34
        case .title: 28
        case .title2: 22
        case .title3: 20
        case .headline: 17
        case .subheadline: 15
        case .body: 17
        case .callout: 16
        case .footnote: 13
        case .caption: 12
        case .caption2: 11
        default: 17
        }
    }

    /// This role where it is drawn under `heading` and must stay the quieter of the two (a line's plate under a row's destination):
    /// itself while its text style is the smaller, else in the largest text style that is smaller than `heading`'s.
    public func quieter(than heading: TypeRole) -> TypeRole {
        let limit = Self.basePointSize(heading.style)
        guard Self.basePointSize(style) >= limit else { return self }
        let styles: [Font.TextStyle] = [.largeTitle, .title, .title2, .title3, .body, .callout, .subheadline, .footnote, .caption, .caption2]
        var r = self
        r.style = styles.first { Self.basePointSize($0) < limit } ?? .caption2
        return r
    }

    /// This role without its effect.
    var withoutEffect: TypeRole {
        var r = self
        r.effect = nil
        return r
    }

    /// This role without its glow (the outline stays).
    var withoutGlow: TypeRole {
        var r = self
        r.effect?.glow = nil
        r.effect?.plate?.glow = nil
        if r.effect?.isEmpty == true { r.effect = nil }
        return r
    }
}

public struct ThemeTypography: Sendable, Equatable {
    public var display, title, body, caption, numerals, board: TypeRole
    /// The title of a slot whose words are a sentence, for a theme whose `title` face is only for short lines (Grid). A role like the
    /// others, so the rider's font reaches it. nil: such a slot is drawn in `title`.
    public var sentence: TypeRole?

    public init(display: TypeRole, title: TypeRole, body: TypeRole, caption: TypeRole, numerals: TypeRole, board: TypeRole,
                sentence: TypeRole? = nil) {
        self.display = display; self.title = title; self.body = body; self.caption = caption
        self.numerals = numerals; self.board = board; self.sentence = sentence
    }

    func mapRoles(_ f: (TypeRole) -> TypeRole) -> ThemeTypography {
        ThemeTypography(display: f(display), title: f(title), body: f(body), caption: f(caption), numerals: f(numerals), board: f(board),
                        sentence: sentence.map(f))
    }
}

/// A sticker outline round a plate (Convoy: 2.5 pt ink).
public struct ShapeOutline: Sendable, Equatable {
    public var width: CGFloat
    public var color: Color
    public init(width: CGFloat, color: Color) { self.width = width; self.color = color }
}

/// A hard offset ("sticker") shadow under a plate (Convoy's chunky shadow): no blur unless `radius` says so.
public struct OffsetShadow: Sendable, Equatable {
    public var x: CGFloat
    public var y: CGFloat
    public var radius: CGFloat
    public var color: Color
    public init(x: CGFloat, y: CGFloat, radius: CGFloat = 0, color: Color) {
        self.x = x; self.y = y; self.radius = radius; self.color = color
    }
}

public struct ThemeShape: Sendable, Equatable {
    public var radiusS: CGFloat, radiusM: CGFloat, radiusL: CGFloat, stroke: CGFloat
    /// Chamfer size (spec 10.1 cutCorner). 0: none.
    public var cutCorner: CGFloat
    /// Top arch radius (spec 10.1 arch; Concord). 0: none.
    public var arch: CGFloat
    /// The plate outline (Convoy). nil: none. High Contrast keeps it, in the solid foreground.
    public var outline: ShapeOutline?
    /// The plate's offset shadow (Convoy). nil: none. High Contrast / Reduce Transparency drop it.
    public var offsetShadow: OffsetShadow?

    public init(radiusS: CGFloat, radiusM: CGFloat, radiusL: CGFloat, stroke: CGFloat, cutCorner: CGFloat = 0, arch: CGFloat = 0,
                outline: ShapeOutline? = nil, offsetShadow: OffsetShadow? = nil) {
        self.radiusS = radiusS; self.radiusM = radiusM; self.radiusL = radiusL; self.stroke = stroke
        self.cutCorner = cutCorner; self.arch = arch; self.outline = outline; self.offsetShadow = offsetShadow
    }

    /// High Contrast / Reduce Transparency: the outline in the solid foreground, no shadow.
    func solid(_ s: SolidContrast) -> ThemeShape {
        var t = self
        t.outline = outline.map { ShapeOutline(width: $0.width, color: s.foreground) }
        t.offsetShadow = nil
        return t
    }
}

public enum ThemeMaterial: Sendable, Equatable {
    case paper, solid, glass, slab
}

/// How a vehicle marker moves along a line (spec 10.1 motion).
public enum VehicleMotion: Sendable, Equatable { case glide, step }

/// Motion tokens (spec 10.1). Reduce Motion forces `step` and no glow (`ThemeTokens.resolved`).
public struct ThemeMotion: Sendable, Equatable {
    public var fast: Double, normal: Double, slow: Double
    /// Whether text glow is drawn at all (off by default).
    public var glowAllowed: Bool
    public var vehicleMotion: VehicleMotion

    public init(fast: Double = 0.15, normal: Double = 0.3, slow: Double = 0.6, glowAllowed: Bool = false, vehicleMotion: VehicleMotion = .glide) {
        self.fast = fast; self.normal = normal; self.slow = slow
        self.glowAllowed = glowAllowed; self.vehicleMotion = vehicleMotion
    }
}

/// Spacing scale (spec 10.1, shared by every theme).
public enum Space {
    public static let xxs: CGFloat = 2, xs: CGFloat = 4, s: CGFloat = 8, m: CGFloat = 12, l: CGFloat = 16, xl: CGFloat = 24, xxl: CGFloat = 32
}

public struct ThemeTokens: Sendable, Equatable {
    public var colors: ThemeColors
    public var type: ThemeTypography
    public var shape: ThemeShape
    public var material: ThemeMaterial
    /// The QA token (ADR-032, brief item 8): a template renderer prints each field's `SlotField` name beside it when
    /// on, so a template in Wireframe is a QA skin without touching the Wireframe theme. Wireframe on, others off.
    public var printsFieldNames: Bool
    public var motion: ThemeMotion

    public init(colors: ThemeColors, type: ThemeTypography, shape: ThemeShape, material: ThemeMaterial, printsFieldNames: Bool = false,
                motion: ThemeMotion = ThemeMotion()) {
        self.colors = colors; self.type = type; self.shape = shape; self.material = material
        self.printsFieldNames = printsFieldNames
        self.motion = motion
    }

    /// An opacity for secondary marks: `amount` normally, 1 when the
    /// material is solid (High Contrast, or a theme that is solid anyway,
    /// such as Wireframe): solid means no tints (ADR-004).
    public func dim(_ amount: Double) -> Double {
        material == .solid ? 1 : amount
    }

    /// These tokens with each role in its `largeTextFamily`, where it has one (Change 248).
    public func forLargeText() -> ThemeTokens {
        var t = self
        t.type = type.mapRoles { r in
            var r = r
            if let f = r.largeTextFamily { r.family = f }
            return r
        }
        return t
    }

    /// The tokens as drawn: solid colours and material, no shadow and no text effect when the system asks for High
    /// Contrast or Reduce Transparency (`solid`); no glow (text or colour) and stepped vehicle motion under Reduce
    /// Motion, the static text outline kept; glow only where the theme allows it. With none of these, and no effects declared, the tokens unchanged.
    public func resolved(_ solid: SolidContrast?, reduceMotion: Bool = false) -> ThemeTokens {
        var t = self
        if let solid {
            t.colors = colors.solid(solid)
            t.material = .solid
            t.shape = shape.solid(solid)
            t.type = t.type.mapRoles(\.withoutEffect)
        }
        if reduceMotion {
            // Glow only: a static text outline is not motion (review SHOULD 9).
            t.motion.glowAllowed = false
            t.motion.vehicleMotion = .step
        }
        if !t.motion.glowAllowed {
            t.type = t.type.mapRoles(\.withoutGlow)
            t.colors.glow = nil
        }
        return t
    }
}

extension Color {
    /// "#RRGGBB" (token files only, F2).
    public init(hex: String) {
        let h = hex.trimmingCharacters(in: CharacterSet(charactersIn: "#"))
        let v = UInt64(h, radix: 16) ?? 0
        self.init(.sRGB, red: Double((v >> 16) & 0xFF) / 255, green: Double((v >> 8) & 0xFF) / 255, blue: Double(v & 0xFF) / 255)
    }
}

extension View {
    /// Applies a type role (font, case, and any effect or smallest scale) to this view and its text.
    public func role(_ r: TypeRole) -> some View {
        self.font(r.font).textCase(r.uppercase ? .uppercase : nil).modifier(RoleExtras(effect: r.effect, minimumScale: r.minimumScale, thickened: r.thickened))
            .modifier(RoleLeading(style: r.style, em: r.leadingEm(registry: .shared)))
    }
}

/// A role's line height (`TypeRole.lineHeightEm`): the exact height of a line, as a fraction of the size the role is drawn at (it
/// follows Dynamic Type). With none, the content untouched. A negative `lineSpacing` was tried first and the text engine
/// ignores it, so from iOS 26 the line height is set exactly; earlier systems keep the face's own.
struct RoleLeading: ViewModifier {
    let style: Font.TextStyle
    let em: CGFloat?
    @ScaledMetric private var size: CGFloat

    init(style: Font.TextStyle, em: CGFloat?) {
        self.style = style
        self.em = em
        _size = ScaledMetric(wrappedValue: TypeRole.basePointSize(style), relativeTo: style)
    }

    @ViewBuilder func body(content: Content) -> some View {
        if let em, #available(iOS 26, macOS 26, *) { content.lineHeight(.exact(points: em * size)) } else { content }
    }
}

/// A role's effect and smallest scale; with neither, the content untouched.
/// The smallest scale is set only when the role has one, and never above the caller's (review MUST 1: a role inside
/// Line's outer `.minimumScaleFactor(0.6)` must still shrink to 0.6).
struct RoleExtras: ViewModifier {
    let effect: TextEffect?
    let minimumScale: CGFloat?
    var thickened = false
    @Environment(\.minimumScaleFactor) private var outerScale

    func body(content: Content) -> some View {
        if thickened {
            // The words twice, 0.6 pt apart, in their own colours; the second copy is drawing only.
            plain(content).overlay(plain(content).offset(x: 0.6).accessibilityHidden(true).allowsHitTesting(false))
        } else {
            plain(content)
        }
    }

    @ViewBuilder private func plain(_ content: Content) -> some View {
        if effect == nil && minimumScale == nil {
            content
        } else if let minimumScale {
            decorated(content.minimumScaleFactor(min(outerScale, minimumScale)))
        } else {
            decorated(content)
        }
    }

    private func decorated(_ v: some View) -> some View {
        v.modifier(TextOutlineModifier(outline: effect?.outline)).modifier(TextGlowModifier(glow: effect?.glow))
    }
}

extension View {
    /// The role's plate (`TextEffect.plate`) behind this view, drawn outside its bounds so the layout does not move; nothing
    /// where the role has none. For words on the bare ground (Line's rail times and headings); words on a panel use `role`.
    public func glowPlate(_ r: TypeRole) -> some View { modifier(GlowPlateModifier(plate: r.effect?.plate)) }
}

struct GlowPlateModifier: ViewModifier {
    let plate: TextPlate?
    static let overhangX: CGFloat = 6
    static let overhangY: CGFloat = 2

    func body(content: Content) -> some View {
        if let p = plate {
            content.background {
                let shape = RoundedRectangle(cornerRadius: p.cornerRadius, style: .continuous)
                ZStack {
                    if let g = p.glow { shape.fill(g.color).blur(radius: g.radius) }
                    shape.fill(p.fill)
                    shape.strokeBorder(p.seam, lineWidth: p.seamWidth)
                }
                .padding(.horizontal, -Self.overhangX).padding(.vertical, -Self.overhangY)
                .accessibilityHidden(true)
            }
        } else {
            content
        }
    }
}

/// A hairline outline round glyphs, as four hard shadows (no blur).
struct TextOutlineModifier: ViewModifier {
    let outline: TextOutline?

    func body(content: Content) -> some View {
        if let o = outline {
            content
                .shadow(color: o.color, radius: 0, x: o.width, y: 0)
                .shadow(color: o.color, radius: 0, x: -o.width, y: 0)
                .shadow(color: o.color, radius: 0, x: 0, y: o.width)
                .shadow(color: o.color, radius: 0, x: 0, y: -o.width)
        } else {
            content
        }
    }
}

struct TextGlowModifier: ViewModifier {
    let glow: TextGlow?

    func body(content: Content) -> some View {
        if let g = glow {
            content.shadow(color: g.color, radius: g.radius)
        } else {
            content
        }
    }
}
