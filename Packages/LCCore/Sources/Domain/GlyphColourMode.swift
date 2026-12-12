import Foundation

/// Change 262 (K15; JB, 19 Oct): how the app colours its mode glyphs and line badges. `.standard` (the default; JB 20 Oct: "THE DEFAULT WILL BE
/// STANDARD") is the official colours (a red bus, each line in its own colour, as Classic draws them); `.theme` is the theme's own
/// colours. The rider picks it in Settings › Look; CommuterData keeps the word, and anything missing or unreadable decodes to `.standard`.
public enum GlyphColourMode: String, CaseIterable, Sendable {
    case standard
    case theme

    /// What everyone gets until they choose.
    public static let `default`: GlyphColourMode = .standard

    /// The stored word, or `.standard` for anything else (nil, another type, an unknown word): never a trap, never a guess.
    public init(stored: Any?) {
        self = (stored as? String).flatMap(GlyphColourMode.init(rawValue:)) ?? .standard
    }
}
