import Presentation
import Application
import Domain
import SwiftUI

// Line-color lookup shared by the App board's row dots (Main.dc.html)
// and anywhere else a line/operator needs a brand color.
//
// The color table itself now lives in TransitGlyph.swift's
// TransitPalette (the ONE colour table — spec TRANSIT_GLYPH_SYSTEM.md
// §3), kept separately in sync with the broker's own
// internal/planner.lineColors table for the Watch/complications
// consumer (spec §3.6). This file keeps only the TfL line-id lookup and
// the selectable-lines list, which have no equivalent in the palette.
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

    /// TfL's own line id (what `/Line/{id}/Route/Sequence` and other
    /// Line-family endpoints expect), for a display line name. `nil` for
    /// anything that isn't a TfL rail/tube/tram line (National Rail
    /// operator names, bus routes) — those have no line topology to
    /// fetch, so the Line Timeline screen shows "not available" rather
    /// than guessing an id.
    private static let tflIdByName: [String: String] = [
        "elizabeth line": "elizabeth",
        "dlr": "dlr",
        "bakerloo": "bakerloo",
        "central": "central",
        "circle": "circle",
        "district": "district",
        "hammersmith & city": "hammersmith-city",
        "jubilee": "jubilee",
        "metropolitan": "metropolitan",
        "northern": "northern",
        "piccadilly": "piccadilly",
        "victoria": "victoria",
        "waterloo & city": "waterloo-city",
        "london overground": "london-overground",
        "overground": "london-overground",
        "tram": "tram",
        "trams": "tram",
    ]

    static func tflLineID(for lineName: String) -> String? {
        tflIdByName[lineName.lowercased()]
    }

    /// Display-cased line names for the Manual Legs line selector
    /// (RouteSetupView). Tube/DLR/Overground/Elizabeth line/Tram only —
    /// National Rail and bus routes aren't a fixed, selectable set.
    static let selectableLines: [String] = [
        "Elizabeth line", "DLR", "Bakerloo", "Central", "Circle", "District",
        "Hammersmith & City", "Jubilee", "Metropolitan", "Northern",
        "Piccadilly", "Victoria", "Waterloo & City", "London Overground", "Tram",
    ]
}
