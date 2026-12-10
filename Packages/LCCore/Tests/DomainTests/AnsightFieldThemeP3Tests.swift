import Foundation
import Testing
import SourceTreeSupport  // R-INT: v4 read ../LondonCommuter/X by path; LC Next finds X by name

// P3 (JB, 25 Oct): Settings > About showed a white box round the Ansight paste field in every theme. The field is SwiftUI in
// the app target, so it is checked at the source: it draws only with the theme's tokens and the user's text size.

private func developerSection() throws -> String {
    let url = try SourceTree.url("SettingsView.swift")
    let source = try String(contentsOf: url, encoding: .utf8)
    let start = try #require(source.range(of: "struct DeveloperAnsightSection"))
    let rest = source[start.lowerBound...]
    let end = rest.range(of: "\n#endif")?.lowerBound ?? rest.endIndex
    return String(rest[..<end])
}

@Suite("Ansight paste field follows the theme (P3)")
struct AnsightFieldThemeP3Tests {
    @Test(.disabled("J20: Ansight dev SDK and its Settings section (DEBUG) not carried unless JB says (P3 J20, P6 C3)")) func noHardCodedWhiteOrFixedColours() throws {
        let s = try developerSection()
        #expect(!s.contains("Color.white") && !s.contains(".background(.white)"), "a white box is hard-coded")
        #expect(!s.contains("Color(hex:"), "a fixed hex colour is used instead of a theme token")
        #expect(!s.contains(".foregroundColor(.secondary)") && !s.contains(".foregroundColor(.primary)"), "system colours ignore the theme")
    }

    @Test(.disabled("J20: Ansight dev SDK and its Settings section (DEBUG) not carried unless JB says (P3 J20, P6 C3)")) func fieldUsesSurfaceAndTheThemesTextRoles() throws {
        let s = try developerSection()
        #expect(s.contains("tokens.surface"), "the field's box is not the theme's surface")
        #expect(s.contains("tokens.ink"), "the field's text is not the theme's ink")
        #expect(s.contains("tokens.muted"), "the labels are not the theme's secondary text")
    }

    @Test(.disabled("J20: Ansight dev SDK and its Settings section (DEBUG) not carried unless JB says (P3 J20, P6 C3)")) func textFollowsTheUsersTextSize() throws {
        let s = try developerSection()
        #expect(!s.contains(".system(.footnote"), "a Dynamic Type style bypasses the in-app text size")
        #expect(s.contains("scale"), "the section does not apply the app's text scale")
    }
}
