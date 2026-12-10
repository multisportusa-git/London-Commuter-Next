import Application
import Domain
import SwiftUI

// Q3 (JB 23 Oct): the Planner tab carries the same mode pills as the Near Me map ("Bus, Rail, Elizabeth line, ...").
// This is the Stations filter row, handed to the app target (which cannot reach the internal row or its action type).

public struct PlannerModeBanner: View {
    let selected: Set<StationModeFilter>
    let hidden: Set<StationModeFilter>
    let onToggle: (StationModeFilter) -> Void

    public init(selected: Set<StationModeFilter>, hidden: Set<StationModeFilter> = [], onToggle: @escaping (StationModeFilter) -> Void) {
        self.selected = selected
        self.hidden = hidden
        self.onToggle = onToggle
    }

    public var body: some View {
        NearMeFilterRow(selected: selected, hidden: hidden, tokens: ChassisDefaults.tokens) { action in
            if case .toggleFilter(let mode) = action { onToggle(mode) }
        }
    }
}

/// The pills' selection as the broker's `modes` param. Nothing selected = all modes (nil). Ferry and Cable car have no broker
/// token: a selection of only those cannot narrow the plan, which the Planner says in words instead of planning silently on all.
public enum PlannerModes {
    public static func param(for selected: Set<StationModeFilter>) -> String? {
        let tokens = StationModeFilter.allCases.filter(selected.contains).compactMap { mode -> String? in
            switch mode {
            case .bus: "bus"
            case .rail: "rail"
            case .elizabethLine: "elizabeth-line"
            case .tube: "tube"
            case .dlr: "dlr"
            case .overground: "overground"
            case .tram: "tram"
            case .ferry, .cableCar: nil
            }
        }
        return tokens.isEmpty ? nil : tokens.joined(separator: ",")
    }

    /// M0-P1-settings-2: the plan's mode param under Settings > Transit Modes (`enabled`, the app's `enabledModesQueryParam`): the
    /// pills cut to the modes left on; no pills = the settings' own modes. A search never plans on a mode Settings switched off.
    public static func param(for selected: Set<StationModeFilter>, enabled: String?) -> String? {
        let picked = param(for: selected)?.split(separator: ",").map(String.init) ?? []
        return ModeSelection.plannerParam(picked: picked, enabled: enabled)
    }

    /// The pills not offered because Settings has switched their mode off.
    public static func hiddenPills(enabled: String?) -> Set<StationModeFilter> {
        Set(StationModeFilter.allCases.filter { !$0.isOn(under: enabled) })
    }

    /// True when something is selected but none of it can be sent to the planner.
    public static func isUnplannable(_ selected: Set<StationModeFilter>) -> Bool {
        !selected.isEmpty && param(for: selected) == nil
    }
}
