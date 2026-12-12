import Foundation
import Testing
import SourceTreeSupport  // R-INT: v4 read ../LondonCommuter/X by path; LC Next finds X by name

// Change 201 (O's audit 16 Oct): legacy safety patches checked at the source, where the screen is SwiftUI in the app
// target and has no model to call.

private func appSource(_ name: String) throws -> String {
    return try SourceTree.read(name)  // finds a v4 file the port split, too
}

@Suite("Legacy safety patches, Change 201")
struct LegacySafetyChange201Tests {
    /// R276 (P1): "Go back to the fastest route each time" deleted both saved routes on one tap. One tap now only asks;
    /// the routes go only from the confirmation's destructive button (Cancel is the default).
    @Test func oneTapOnGoBackToTheFastestRouteDeletesNothing() throws {
        let source = try appSource("PlacesScreen.swift")
        let lines = source.components(separatedBy: "\n")
        let i = try #require(lines.firstIndex { $0.contains("Button(\"Go back to the fastest route each time\")") })
        // The button's own action: up to its closing brace.
        let action = lines[i...].prefix { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("}") }.joined(separator: "\n")
        #expect(!action.contains("Route = nil"), "the button still clears a saved route itself:\n\(action)")
        #expect(source.contains(".confirmationDialog("), "no confirmation before the saved routes are removed")
        #expect(source.contains("Remove saved routes") && source.contains("fastestConfirmTitle"), "the confirmation must name what is removed")
    }
}
