import Foundation

// Defensive platform-string cleanup. The broker splits TfL's
// platformName into a clean platform + a separate direction before this
// ever reaches the app (see internal/arrivals.splitPlatform), so in the
// normal case this is a no-op pass-through. It stays defensive — not a
// force-unwrap of "the broker already did this" — for two real cases:
// an older/un-deployed broker still sending the raw combined string, and
// National Rail, whose Platform field is already bare (e.g. "1", "9A")
// but isn't produced by splitPlatform at all.
public enum PlatformFormatting: Sendable {
    /// The platform as given, or "" when there is none. TfL sends the
    /// literal text "null" as `platformName` at some bus stops (seen on
    /// route 486 at Anchor and Hope Lane, 2026-10-12: "Platform null" on
    /// the Commute card and "null" in the board's PLAT column); the broker
    /// passes it through, so the app treats it as no platform (Change 59).
    /// "Platform Unknown" (33 of 48 Overground rows at Highbury) and the other stand-ins are no platform
    /// either (R11, `Placeholder`).
    public static func announced(_ raw: String) -> String {
        Placeholder.platform(raw) ?? ""
    }

    public static func cleanPlatform(_ raw: String) -> String {
        var value = announced(raw)
        for direction in ["Northbound", "Southbound", "Eastbound", "Westbound",
                           "Inner Rail", "Outer Rail", "Clockwise", "Anti-Clockwise"] {
            if value.lowercased().hasPrefix(direction.lowercased()) {
                value = String(value.dropFirst(direction.count))
                value = value.trimmingCharacters(in: CharacterSet(charactersIn: " -–—").union(.whitespaces))
            }
        }
        // River piers name their berth by direction ("outbound"), not a
        // number; there is no platform to show.
        if ["inbound", "outbound"].contains(value.lowercased()) { return "" }
        if value.lowercased().hasPrefix("platform") {
            value = String(value.dropFirst("platform".count)).trimmingCharacters(in: .whitespaces)
        }
        return value
    }
}
