import CommuterThemes
import Foundation
import Presentation
import Testing

/// 12 Dec 2026, found by the first run of the pictures on GitHub's machine: Convoy and Grid were drawn in the system face there, and on
/// any Mac when these tests ran by themselves. The list the tests (and Settings' Look page) read did not load the fonts; another test had.
@Suite("A theme from the registry has its own faces")
@MainActor
struct ThemeFontsLoadedTests {
    @Test func readingTheListLoadsEveryFace() {
        let fonts = ThemeRegistry.entries.flatMap(\.theme.fonts)
        #expect(fonts.count > 5)
        for font in fonts {
            let outcome = FontRegistry.shared.outcome(for: font)
            #expect(outcome == .registered || outcome == .alreadyAvailable, "\(font.postScriptName): \(String(describing: outcome))")
        }
    }
}
