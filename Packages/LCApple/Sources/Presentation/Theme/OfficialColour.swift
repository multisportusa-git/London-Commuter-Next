import Application
import Domain
import SwiftUI

// Where a mode's or line's OFFICIAL colour comes from for the shared skins and Line (JB, 17 Oct: "THE GLYPHS THEMSELVES RETAIN THEIR
// DEFAULT COLORS ... BUSSES ARE RED"). The colour table is the app's (`TransitPalette`, one table, shared with the Watch), so the
// package takes a SOURCE: the environment's `chassisLineColour` if a host set one (the map's), else the process-wide source the
// app sets once at launch. With neither, nothing here has a colour and the renderers draw as they always did (the package's tests).
// On the device the source is always set (Theme Lab and `-themeLabExport` run in the app process too); whether a badge uses it is the
// rider's glyph colour setting (Change 262: Standard, the default, or Theme), `\.chassisGlyphColours`, set with the Look.

public enum ChassisLineColourSource {
    /// Set once by the app before any view is drawn (`LondonCommuterApp.init`, on the main actor); nil in the package's tests.
    @MainActor public static var current: ChassisLineColour?
}

public enum ChassisOfficial {
    /// The environment's source, else the process-wide one.
    @MainActor public static func source(env: ChassisLineColour?) -> ChassisLineColour? { env ?? ChassisLineColourSource.current }

    /// The official colour of a leg or a station's mode (and its line, when known), or nil when there is no source or no colour, or
    /// when the rider's glyph colour setting is Theme (Change 262: the theme draws its own). `env` is the environment's source (a
    /// host's), which wins over the process-wide one; `glyphs` is `\.chassisGlyphColours`.
    @MainActor public static func colour(env: ChassisLineColour?, glyphs: GlyphColourMode, mode: WireMode?, lineID: String? = nil,
                                         lineName: String? = nil) -> Color? {
        colour(source: source(env: env), glyphs: glyphs, mode: mode, lineID: lineID, lineName: lineName)
    }

    /// The same, from a source already chosen (pure: what the tests exercise).
    public static func colour(source: ChassisLineColour?, glyphs: GlyphColourMode, mode: WireMode?, lineID: String? = nil,
                              lineName: String? = nil) -> Color? {
        guard glyphs == .standard else { return nil }
        return colour(source: source, mode: mode, lineID: lineID, lineName: lineName)
    }

    /// The same, from a source already chosen, whatever the setting (the map follows the setting in `MapContent.officialLine`).
    public static func colour(source: ChassisLineColour?, mode: WireMode?, lineID: String? = nil, lineName: String? = nil) -> Color? {
        guard let mode, let source else { return nil }
        let line: LineRef? = (lineID ?? lineName).map { LineRef(id: lineID ?? $0, name: lineName ?? lineID ?? $0) }
        return source(line, mode)
    }
}

/// What a glyph stands for, in a form a template can hold without naming the wire types (templates import only Chassis and Copy):
/// the mode, and the line when it is known. Change 262: the Line template's chips take their official colour from this.
public struct ChassisGlyphKey: Sendable, Equatable {
    public let mode: WireMode?
    public let lineID: String?
    public let lineName: String?

    public init(_ glyph: StationGlyph) { mode = glyph.wireMode; lineID = nil; lineName = nil }
    public init(_ header: TripHeaderModel) { mode = header.mode; lineID = header.lineID; lineName = header.line?.value }
}

extension ChassisOfficial {
    /// The colour for `key` under the rider's setting (nil: draw the theme's own).
    @MainActor public static func colour(env: ChassisLineColour?, glyphs: GlyphColourMode, key: ChassisGlyphKey) -> Color? {
        colour(env: env, glyphs: glyphs, mode: key.mode, lineID: key.lineID, lineName: key.lineName)
    }
}

private struct ChassisGlyphColoursKey: EnvironmentKey {
    static let defaultValue = GlyphColourMode.standard
}

extension EnvironmentValues {
    /// How glyphs and line badges are coloured (Change 262): the official ones (the default) or the theme's own. Set by `.look(_:)`.
    public var chassisGlyphColours: GlyphColourMode {
        get { self[ChassisGlyphColoursKey.self] }
        set { self[ChassisGlyphColoursKey.self] = newValue }
    }
}

extension StationGlyph {
    /// The mode this glyph draws, for its official colour; nil for the neutral glyph (a place that serves nothing we know).
    public var wireMode: WireMode? {
        switch self {
        case .tube: .tube
        case .elizabethLine: .elizabethLine
        case .overground: .overground
        case .dlr: .dlr
        case .nationalRail: .nationalRail
        case .tram: .tram
        case .riverBus: .riverBus
        case .cableCar: .cableCar
        case .bus: .bus
        case .neutral: nil
        }
    }
}
