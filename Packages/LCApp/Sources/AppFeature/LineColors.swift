import Presentation
import Application
import Domain
import SwiftUI

// Line-color lookup for anywhere a line/operator needs a brand color.
//
// The color table itself now lives in TransitGlyph.swift's
// TransitPalette (the ONE colour table — spec TRANSIT_GLYPH_SYSTEM.md
// §3), kept separately in sync with the broker's own
// internal/planner.lineColors table for the Watch/complications
// consumer (spec §3.6). TfL's line ids: `TfLLine` (Domain).
enum LineColors {
    /// Looks up a line/mode name case-insensitively, falling back to a
    /// neutral gray for anything not recognized (an unrecognized bus
    /// route, an operator name rather than a line name, etc.) rather
    /// than guessing. `lineOrMode` is passed as both the line and the
    /// mode argument: TransitPalette.identityHex checks the line table
    /// first (so a real line name like "Victoria" resolves correctly)
    /// and falls back to the mode table otherwise (so a mode token like
    /// "tube" or "bus" also resolves correctly) — one function serves
    /// both of this method's historic callers.
    static func hex(for lineOrMode: String) -> String {
        TransitPalette.identityHex(line: lineOrMode, mode: lineOrMode)
    }

    /// Color for a Station's first mode token (StationPinView — Apple
    /// Maps integration, build 7). `nil`/unrecognized falls back to the
    /// same neutral gray `hex(for:)` uses, via that function, so there's
    /// one fallback color for "don't know what this is" across the app.
    static func color(forMode mode: String?) -> Color {
        Color(hex: hex(for: mode ?? ""))
    }
}
