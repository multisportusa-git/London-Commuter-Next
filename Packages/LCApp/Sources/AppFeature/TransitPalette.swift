import Presentation
import Application
import Domain
import SwiftUI

// MARK: - Palette (the ONE colour table; spec TRANSIT_GLYPH_SYSTEM.md §3)
//
// Replaces LineColors.byKey, ModeBadge.forMode's inline hexes, and the
// broker's own lineColors table as the single source of truth on the
// iOS side (the broker table is kept in sync separately for the
// Watch/complications consumer — see spec §3.6).
//
// Deliberately its own file, separate from TransitGlyph.swift's View
// structs: this is pure data (plus ColorHex's rgbComponents), so it
// compiles cleanly into the Watch and Complications targets too, which
// need it via LineColors.swift but don't carry the glyph UI layer
// (LCStyle, ModeGlyph, etc. — main-app only).
enum TransitPalette {
    // §3.1 modes
    static let mode: [String: String] = [
        "tube": "#DC241F", "elizabeth-line": "#60399E", "overground": "#EE7C0E",
        "dlr": "#00A4A7", "tram": "#84B817", "bus": "#DC241F",
        "national-rail": "#2C3E57", "rail": "#2C3E57", "river-bus": "#0A84C6",
        "cable-car": "#DC241F",
    ]
    static let neutralHex = "#6F6F68"

    // §3.2 Underground lines (unchanged values) + §3.3 Overground named
    // lines. Confirmed live against the broker 2026-10-07 (console
    // capture, Stratford board, two fetches): Overground departures
    // arrive as the named line directly — "Weaver", then "Mildmay" — and
    // never as "London Overground" — so no fallback string is needed.
    // See TRANSIT_GLYPH_SYSTEM.md §3.3 for the full writeup.
    //
    // Overground hex values below are PROVISIONAL: TfL's own current
    // standard (TfL Line Diagram Standard, Issue 4, Jan 2025, via
    // https://www.lurs.org.uk/_files/ugd/98da3e_bb849a242068459b97013d6b3016ae45.pdf)
    // publishes only Pantone codes for these six lines, not RGB/hex:
    // Liberty PMS 6215, Lioness PMS 2012, Mildmay PMS 2383,
    // Suffragette PMS 6171, Weaver PMS 689, Windrush PMS 1795. The hex
    // values here are the best third-party cross-reference found
    // (office-watch.com, itself marked "subject to confirmation") —
    // swap for TfL's own hex the day it's published.
    static let line: [String: String] = [
        "bakerloo": "#B36305", "central": "#E32017", "circle": "#FFD300", "district": "#00782A",
        "hammersmith & city": "#F3A9BB", "hammersmith-city": "#F3A9BB",
        "jubilee": "#A0A5A9", "metropolitan": "#9B0056", "northern": "#000000",
        "piccadilly": "#003688", "victoria": "#0098D4",
        "waterloo & city": "#95CDBA", "waterloo-city": "#95CDBA",
        "elizabeth line": "#60399E", "elizabeth": "#60399E", "elizabeth-line": "#60399E",
        "dlr": "#00A4A7", "tram": "#84B817", "trams": "#84B817", "london trams": "#84B817",
        "london overground": "#EE7C0E", "overground": "#EE7C0E", "london-overground": "#EE7C0E",
        "liberty": "#676767", "lioness": "#F1B41C", "mildmay": "#437EC1",
        "suffragette": "#39B97A", "weaver": "#972861", "windrush": "#EF4D5E",
    ]

    // §3.4 river routes (provisional). RB5 confirmed NOT to exist
    // (Thames Clippers' current route map, fetched 2026-10-07) — not
    // carried as a dead key. RB4 confirmed to exist (Canary Wharf ↔
    // Rotherhithe) but no colour was recoverable from the route map
    // (image-based legend); it falls through to the river-bus mode
    // colour below, which is correct pending a real value.
    static let river: [String: String] = ["rb1": "#B967A9", "rb2": "#249A8A", "rb6": "#F2C62A"]

    static func modeHex(_ mode: String?) -> String {
        guard let m = mode?.lowercased(), !m.isEmpty else { return neutralHex }
        return TransitPalette.mode[m] ?? neutralHex
    }

    /// Identity colour for a chip (spec §2.2 resolution order).
    ///
    /// River codes are checked before the generic bus-route shape test:
    /// "RB1".."RB9" also satisfy that test (≤5 chars, all upper/digit,
    /// contains a digit), so checking bus first would quietly paint
    /// every river route bus-red and never reach the river table.
    static func identityHex(line: String, mode: String?) -> String {
        let key = line.lowercased().trimmingCharacters(in: .whitespaces)
        if let hex = TransitPalette.line[key] { return hex }
        if isRiverRoute(line) { return river[key] ?? modeHex("river-bus") }
        if isBusRoute(line) || mode == "bus" { return modeHex("bus") }
        return modeHex(mode)
    }

    static func isBusRoute(_ line: String) -> Bool {
        let s = line.uppercased()
        return !s.isEmpty && s.count <= 5 && s.allSatisfy { $0.isNumber || $0.isUppercase } && s.contains(where: \.isNumber)
    }
    static func isRiverRoute(_ line: String) -> Bool {
        line.uppercased().range(of: #"^RB\d$"#, options: .regularExpression) != nil
    }

    /// WCAG relative luminance 0…1 of a hex colour.
    static func luminance(_ hex: String) -> Double {
        let (r, g, b) = Color.rgbComponents(hex: hex)
        func lin(_ c: Double) -> Double { c <= 0.03928 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4) }
        return 0.2126 * lin(r) + 0.7152 * lin(g) + 0.0722 * lin(b)
    }
    static func textColor(onHex hex: String) -> Color {
        luminance(hex) > 0.45 ? Color(hex: "#14171C") : .white
    }
}
