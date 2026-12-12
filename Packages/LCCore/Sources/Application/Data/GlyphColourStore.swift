import Domain
import Foundation

/// Change 262 (K15): where the rider's glyph colour choice is kept, under the new key `glyphColours.v1` (no renames, ADR-011): the
/// word `"theme"` or `"standard"`. Only CommuterData touches UserDefaults (F2). It is a key of its own, so the saved Look
/// (`labs.look.v1`) is never touched and an older build ignores it. Absent, or anything that is not a known word, reads as
/// `.standard` (the default; JB 20 Oct); reading never writes or removes.
public struct GlyphColourStore: @unchecked Sendable {
    public static let key = "glyphColours.v1"
    private let defaults: any KeyValueStore

    public init(defaults: any KeyValueStore) {
        self.defaults = defaults
    }

    public func read() -> GlyphColourMode { GlyphColourMode(stored: defaults.object(forKey: Self.key)) }

    public func write(_ mode: GlyphColourMode) { defaults.set(mode.rawValue, forKey: Self.key) }
}
