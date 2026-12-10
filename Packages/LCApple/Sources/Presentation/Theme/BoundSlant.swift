import Application
import CoreText
import SwiftUI
#if os(iOS) || os(tvOS) || os(visionOS)
import UIKit
#endif

// X2 (JB, 20 Oct 08:42, decision 6, "B SLANTED"): the worked-out bound ("NB") is italic in every theme (CLAUDE.md
// "direction label"). Convoy's Nunito and Grid's Titillium Web ship as regular or variable files with no italic face, and
// iOS does not invent one for a custom face, so the bound was drawn upright and read like the app's own sign. A type role
// with a custom face now hands the text below a synthetic oblique of that same face (the face under a shear matrix: no new
// font files); `boundItalic()` draws the bound in it. A role in system type keeps the system's own italic (Wayfinder).
// K32 review of X2: the slant is found from the THEME's own roles by the font the text is in (`Theme.boundFace(forFont:)`), not
// from the nearest `.role(_:)` above: the Commuter board and the Commute screen set the direction in `.font(caption.font)`
// beneath another role, and a comparison with the ancestor's face left it upright.

/// A role's font and the same face slanted, as one value for the environment.
public struct BoundFace: Equatable, Sendable {
    /// The role's font exactly as `role(_:)` or `.font(role.font)` applies it: text is drawn in the slant only while its font is
    /// this one (any other font gets the plain italic, never a slant of the wrong face).
    public let base: Font
    public let slanted: Font
}

public enum BoundSlant {
    /// The shear of the oblique: 0.25 (about 14 degrees), what browsers and Skia draw for a face with no italic.
    public static let slant: CGFloat = 0.25

    /// `base` (the style's point size at the default text size) scaled to the rider's text size the way
    /// `Font.custom(_:size:relativeTo:)` scales it. Off iOS (Mac renders, which skip Dynamic Type) it is `base`.
    static func pointSize(base: CGFloat, style: Font.TextStyle, dynamicTypeSize: DynamicTypeSize) -> CGFloat {
        #if os(iOS) || os(tvOS) || os(visionOS)
        let traits = UITraitCollection(preferredContentSizeCategory: category(dynamicTypeSize))
        return UIFontMetrics(forTextStyle: textStyle(style)).scaledValue(for: base, compatibleWith: traits)
        #else
        return base
        #endif
    }

    #if os(iOS) || os(tvOS) || os(visionOS)
    private static func textStyle(_ s: Font.TextStyle) -> UIFont.TextStyle {
        switch s {
        case .largeTitle: .largeTitle
        case .title: .title1
        case .title2: .title2
        case .title3: .title3
        case .headline: .headline
        case .subheadline: .subheadline
        case .body: .body
        case .callout: .callout
        case .footnote: .footnote
        case .caption: .caption1
        case .caption2: .caption2
        default: .body
        }
    }

    private static func category(_ s: DynamicTypeSize) -> UIContentSizeCategory {
        switch s {
        case .xSmall: .extraSmall
        case .small: .small
        case .medium: .medium
        case .large: .large
        case .xLarge: .extraLarge
        case .xxLarge: .extraExtraLarge
        case .xxxLarge: .extraExtraExtraLarge
        case .accessibility1: .accessibilityMedium
        case .accessibility2: .accessibilityLarge
        case .accessibility3: .accessibilityExtraLarge
        case .accessibility4: .accessibilityExtraExtraLarge
        case .accessibility5: .accessibilityExtraExtraExtraLarge
        @unknown default: .large
        }
    }
    #endif
}

extension TypeRole {
    /// This role's face and a slanted copy of it, or nil when the bound needs none: a system, rounded, monospaced or serif
    /// role has a real italic, and a custom face that is not usable is drawn in system type (`font(registry:)`).
    public func boundFace(registry: FontRegistry = .shared, dynamicTypeSize: DynamicTypeSize = .large) -> BoundFace? {
        guard case let .custom(name, _) = family, registry.isAvailable(name) else { return nil }
        let size = BoundSlant.pointSize(base: Self.basePointSize(style), style: style, dynamicTypeSize: dynamicTypeSize)
        var shear = CGAffineTransform(a: 1, b: 0, c: BoundSlant.slant, d: 1, tx: 0, ty: 0)
        let slanted = CTFontCreateWithName(name as CFString, size, &shear)
        return BoundFace(base: font(registry: registry), slanted: Font(slanted))
    }
}

extension Theme {
    /// The slanted face for text set in `font`: the one of the theme's type roles whose font it is (however the font was applied:
    /// `.role(r)`, `.font(r.font)`, under another role), at the rider's text size. nil when `font` is no custom-face role's.
    public func boundFace(forFont font: Font?, dynamicTypeSize: DynamicTypeSize = .large) -> BoundFace? {
        guard let font else { return nil }
        let t = tokens.type
        for role in [t.display, t.title, t.body, t.caption, t.numerals, t.board] where role.font == font {
            return role.boundFace(dynamicTypeSize: dynamicTypeSize)
        }
        return nil
    }
}

/// X4: a screen that is not themed (the original app's own screens: Choose journey cards, the chip rows) sets its text in a bundled
/// custom face by PostScript name, which has no italic, so `.italic()` left the bound upright. Those screens say which face and
/// size the text is in, and the bound is drawn in a slanted copy of it.
public struct LegacyBoundFace: Equatable, Sendable {
    public let postScriptName: String
    public let size: CGFloat
    public init(postScriptName: String, size: CGFloat) { self.postScriptName = postScriptName; self.size = size }
}

private struct LegacyBoundFaceKey: EnvironmentKey { static let defaultValue: LegacyBoundFace? = nil }

extension EnvironmentValues {
    public var legacyBoundFace: LegacyBoundFace? {
        get { self[LegacyBoundFaceKey.self] }
        set { self[LegacyBoundFaceKey.self] = newValue }
    }
}

extension BoundSlant {
    /// The slanted copy of a bundled face at `size` (scaled to the rider's text size like `Font.custom(_:size:)`), or nil when the
    /// face is not installed (the system italic is then drawn, never a slant of nothing).
    public static func legacySlanted(_ face: LegacyBoundFace, dynamicTypeSize: DynamicTypeSize) -> Font? {
        guard !face.postScriptName.isEmpty, face.size > 0 else { return nil }
        let size = pointSize(base: face.size, style: .body, dynamicTypeSize: dynamicTypeSize)
        var shear = CGAffineTransform(a: 1, b: 0, c: slant, d: 1, tx: 0, ty: 0)
        let ct = CTFontCreateWithName(face.postScriptName as CFString, size, &shear)
        // CoreText answers a fallback face for a name it does not know: only the named face is slanted.
        guard CTFontCopyPostScriptName(ct) as String == face.postScriptName else { return nil }
        return Font(ct)
    }
}

/// Draws its text as a worked-out bound: in the slanted copy of the font it is in when that is one of the theme's custom faces,
/// else the system italic.
struct BoundItalic: ViewModifier {
    @Environment(\.font) private var font
    @Environment(\.theme) private var theme
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.legacyBoundFace) private var legacyFace

    func body(content: Content) -> some View {
        if let face = theme?.boundFace(forFont: font, dynamicTypeSize: typeSize) {
            content.font(face.slanted)
        } else if let legacyFace, let slanted = BoundSlant.legacySlanted(legacyFace, dynamicTypeSize: typeSize) {
            content.font(slanted)
        } else {
            content.italic()
        }
    }
}

extension View {
    /// X4: the face the text below is set in, for screens with no theme: the worked-out bound is drawn in a slant of it.
    public func legacyBoundFace(postScriptName: String, size: CGFloat) -> some View {
        environment(\.legacyBoundFace, LegacyBoundFace(postScriptName: postScriptName, size: size))
    }
}

extension View {
    /// The worked-out bound ("NB"): italic, slanted in a custom face that has no italic of its own (JB, 20 Oct, decision 6).
    public func boundItalic() -> some View { modifier(BoundItalic()) }
}

extension TripText {
    /// The font a sentence draws its worked-out run in: the slanted face of the font the text is in, else nil (the run is
    /// emphasis, the system italic). The run takes the face's own weight: a custom-face sentence set bold would draw its bound
    /// at the face's weight (not reached today: only system-font sentences set a weight).
    static func slantedFont(font: Font?, theme: Theme?, typeSize: DynamicTypeSize) -> Font? {
        theme?.boundFace(forFont: font, dynamicTypeSize: typeSize)?.slanted
    }
}
