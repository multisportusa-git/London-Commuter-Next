import SwiftUI
import Application

/// The look, as a plug-in. A theme is a small target that conforms to this; changing theme changes nothing below
/// Presentation.
public protocol Theme: Sendable {
    var name: String { get }
    var background: Color { get }
    var rowBackground: Color { get }
    var primaryText: Color { get }
    var secondaryText: Color { get }
    var accent: Color { get }
    var warning: Color { get }
    var titleFont: Font { get }
    var rowFont: Font { get }
    var dueFont: Font { get }
}

/// The layout of a board row, as a plug-in (a "template"). Themes may ship their own.
public protocol BoardTemplate: Sendable {
    @MainActor func row(_ row: BoardRow, theme: any Theme) -> AnyView
}

/// Used only when the app sets no theme.
public struct PlainTheme: Theme {
    public init() {}
    public let name = "Plain"
    public let background = Color(white: 0.95)
    public let rowBackground = Color.white
    public let primaryText = Color.black
    public let secondaryText = Color.gray
    public let accent = Color.blue
    public let warning = Color.orange
    public let titleFont = Font.title2.bold()
    public let rowFont = Font.body
    public let dueFont = Font.body.monospacedDigit().bold()
}

private struct ThemeKey: EnvironmentKey { static let defaultValue: any Theme = PlainTheme() }
private struct TemplateKey: EnvironmentKey { static let defaultValue: any BoardTemplate = ListTemplate() }

public extension EnvironmentValues {
    var theme: any Theme {
        get { self[ThemeKey.self] }
        set { self[ThemeKey.self] = newValue }
    }
    var boardTemplate: any BoardTemplate {
        get { self[TemplateKey.self] }
        set { self[TemplateKey.self] = newValue }
    }
}
