import Application
import SwiftUI

// The accessibility override every theme gets for free (ADR-004, S3 acceptance 5):
// with Increase Contrast or Reduce Transparency on, the screen is solid black
// and white whatever the theme draws. Themes may not opt out.

public struct SolidContrast: Equatable, Sendable {
    public let foreground: Color
    public let background: Color

    public init(foreground: Color, background: Color) {
        self.foreground = foreground
        self.background = background
    }
}

private struct StaticLayoutKey: EnvironmentKey {
    static let defaultValue = false
}

private struct FloatingBarKey: EnvironmentKey {
    static let defaultValue = false
}

private struct ForcedSolidKey: EnvironmentKey {
    static let defaultValue: SolidContrast? = nil
}

extension EnvironmentValues {
    /// Theme Lab: lay screens out without scroll views or lists, which
    /// `ImageRenderer` cannot draw into a PNG.
    public var chassisStaticLayout: Bool {
        get { self[StaticLayoutKey.self] }
        set { self[StaticLayoutKey.self] = newValue }
    }

    /// U-2: true under a tab's page, where the TabView draws its floating bar over the bottom of the screen; false (the default)
    /// in a full-cover trip, a sheet or Theme Lab, where scroll hosts leave no margin for it.
    public var chassisFloatingBar: Bool {
        get { self[FloatingBarKey.self] }
        set { self[FloatingBarKey.self] = newValue }
    }

    /// Theme Lab (F16): render as if High Contrast were on, without
    /// changing the phone's settings.
    public var forcedSolidContrast: SolidContrast? {
        get { self[ForcedSolidKey.self] }
        set { self[ForcedSolidKey.self] = newValue }
    }

    /// Non-nil when Increase Contrast or Reduce Transparency is on: draw
    /// in these two colours only.
    public var solidContrast: SolidContrast? {
        if let forced = forcedSolidContrast { return forced }
        guard colorSchemeContrast == .increased || accessibilityReduceTransparency else { return nil }
        return colorScheme == .dark
            ? SolidContrast(foreground: .white, background: .black)
            : SolidContrast(foreground: .black, background: .white)
    }
}

struct SolidContrastModifier: ViewModifier {
    @Environment(\.solidContrast) private var solid

    func body(content: Content) -> some View {
        if let solid {
            content
                .foregroundStyle(solid.foreground)
                .tint(solid.foreground)
                .background(solid.background)
        } else {
            content
        }
    }
}

extension View {
    /// Solid black and white when the system asks for it (HC / Reduce
    /// Transparency). The Chassis applies it at every slot edge.
    public func chassisA11yOverride() -> some View { modifier(SolidContrastModifier()) }

    /// An animation that is dropped under Reduce Motion.
    public func chassisAnimation<V: Equatable>(_ animation: Animation?, value: V) -> some View {
        modifier(ReduceMotionAnimation(animation: animation, value: value))
    }
}

struct ReduceMotionAnimation<V: Equatable>: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let animation: Animation?
    let value: V
    func body(content: Content) -> some View {
        content.animation(reduceMotion ? nil : animation, value: value)
    }
}
