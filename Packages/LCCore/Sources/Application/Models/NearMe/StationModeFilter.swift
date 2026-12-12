import Domain
import Foundation

// KF (JB 21 Oct 12:29): the mode filter on the Stations page. One pill per mode the stations data can return, under the search
// box, in Map and List and in every template x theme (the screen is one Chassis view; a theme only supplies tokens). Any
// combination may be selected; none selected means everything shows. The selection lives in `NearMeStore` (memory only: it
// resets when the app is relaunched and at no other time).

public enum StationModeFilter: String, Sendable, CaseIterable, Hashable {
    // JB's order (21 Oct, KF1): Bus, Rail, Elizabeth line, Underground, DLR, Overground, Tram, Ferry, Cable car. `allCases` is the pill order.
    case bus, rail, elizabethLine, tube, dlr, overground, tram, ferry, cableCar

    /// The own-drawn mode glyph (official colour on the pill, never an operator logo).
    public var glyph: StationGlyph {
        switch self {
        case .bus: .bus
        case .rail: .nationalRail
        case .tube: .tube
        case .ferry: .riverBus
        case .overground: .overground
        case .elizabethLine: .elizabethLine
        case .dlr: .dlr
        case .tram: .tram
        case .cableCar: .cableCar
        }
    }

    public init?(glyph: StationGlyph) {
        switch glyph {
        case .bus: self = .bus
        case .nationalRail: self = .rail
        case .tube: self = .tube
        case .riverBus: self = .ferry
        case .overground: self = .overground
        case .elizabethLine: self = .elizabethLine
        case .dlr: self = .dlr
        case .tram: self = .tram
        case .cableCar: self = .cableCar
        case .neutral: return nil
        }
    }

    /// The pill's words: the official service name as text.
    public var label: Phrase {
        switch self {
        case .bus: Phrase(.nearMeFilterBus)
        case .rail: Phrase(.nearMeFilterRail)
        case .tube: Phrase(.nearMeFilterTube)
        case .ferry: Phrase(.nearMeFilterFerry)
        case .overground: Phrase(.nearMeFilterOverground)
        case .elizabethLine: Phrase(.nearMeFilterElizabethLine)
        case .dlr: Phrase(.nearMeFilterDlr)
        case .tram: Phrase(.nearMeFilterTram)
        case .cableCar: Phrase(.nearMeFilterCableCar)
        }
    }

    /// Every mode a place serves: the broker's `modes` (plus `extra`, a linked National Rail twin's), else what its kind or id
    /// prefix says. Nothing says anything: none (a place of unknown mode shows only while no filter is selected).
    public static func modes(of station: Station, extra: [String] = []) -> Set<StationModeFilter> {
        var found = Set<StationModeFilter>()
        for mode in (station.modes ?? []) + extra {
            if let glyph = StationGlyph.lead(modes: [mode]), let filter = StationModeFilter(glyph: glyph) { found.insert(filter) }
        }
        if !found.isEmpty { return found }
        guard let lead = StationModeFilter(glyph: StationGlyph.lead(for: station)) else { return [] }
        return [lead]
    }

    /// M0-FIX1 (P2-M-3): whether Settings' mode switches (the broker's `modes` param, nil = all on) leave this mode on. The pill
    /// modes with no switch of their own (Ferry, Cable car) are always on.
    public func isOn(under param: String?) -> Bool {
        guard let param else { return true }
        let token: String? = switch self {
        case .bus: "bus"
        case .rail: "rail"
        case .elizabethLine: "elizabeth-line"
        case .tube: "tube"
        case .dlr: "dlr"
        case .overground: "overground"
        case .tram: "tram"
        case .ferry, .cableCar: nil
        }
        guard let token else { return true }
        if param == ModeSelection.noneParam { return false }
        let wanted = param.split(separator: ",").map { t -> String in
            let t = t.trimmingCharacters(in: .whitespaces)
            return t == "national-rail" ? "rail" : t
        }
        return wanted.contains(token)
    }

    /// With nothing selected everything shows; else a place shows when ANY selected mode is one of its modes.
    public static func matches(_ modes: Set<StationModeFilter>, selected: Set<StationModeFilter>) -> Bool {
        selected.isEmpty || !modes.isDisjoint(with: selected)
    }

    /// "Bus", "Bus or Underground", "Bus, Rail or Ferry": the selected modes in pill order, for the empty state.
    public static func names(_ selected: Set<StationModeFilter>) -> String {
        let names = allCases.filter(selected.contains).map { $0.label.text() }
        guard let last = names.last else { return "" }
        return names.count == 1 ? last : names.dropLast().joined(separator: ", ") + " or " + last
    }

    /// Search results under the selection: a row stays when it matches the selected modes, as `matches` says.
    public static func visible(_ rows: [StationRowModel], selected: Set<StationModeFilter>) -> [StationRowModel] {
        rows.filter { matches($0.filterModes, selected: selected) }
    }
}

/// When the pill row shows its trailing "more to the right" cue: while more than `slack` points of the row lie beyond the right edge.
public enum FilterRowScrollCue {
    public static let slack: CGFloat = 1

    public static func showsTrailing(contentWidth: CGFloat, viewportWidth: CGFloat, offset: CGFloat) -> Bool {
        contentWidth - offset - viewportWidth > slack
    }
}
