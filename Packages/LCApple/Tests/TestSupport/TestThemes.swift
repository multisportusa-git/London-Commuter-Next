@testable import Presentation
import CommuterThemes
import ThemeWireframe

/// The themes the tests draw: the app's (`ThemeRegistry`, the only list the app has) and Wireframe, the reference theme that
/// boxes and labels every slot and field. Wireframe is for testing only (JB, 10 Dec), so it is added here, on both templates.
@MainActor
public enum TestThemes {
    public static let entries: [ThemeEntry] = ThemeRegistry.entries + [ThemeEntry(ThemeWireframe.theme, builtFor: [.line, .traveler])]
    public static var all: [Theme] { entries.map(\.theme) }
    public static func theme(_ id: String) -> Theme { ThemeRegistry.theme(id, in: all) }
}
