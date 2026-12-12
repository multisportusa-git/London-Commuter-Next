import Foundation

/// Settings > Modes (KQ, P1-E-4): which transit modes are on, as the app's own tokens ("tube", "rail", ...), which are the
/// vocabulary of the broker's `modes` query param.
public enum ModeSelection: Sendable {
    /// The param when every mode is off (an empty value would read as "no filter" broker-side).
    public static let noneParam = "none"

    /// Whether the person may switch `mode` off: never the last one on.
    public static func canTurnOff(_ mode: String, enabled: Set<String>) -> Bool {
        !(enabled.contains(mode) && enabled.count == 1)
    }

    /// The param says every mode is off.
    public static func isNone(param: String?) -> Bool { param == noneParam }

    /// Whether a station or stop is served by a mode the param keeps. A nil param keeps everything.
    public static func matches(_ station: Station, param: String?) -> Bool {
        guard let param else { return true }
        if param == noneParam { return false }
        let wanted = Set(param.split(separator: ",").map { token -> String in
            let t = token.trimmingCharacters(in: .whitespaces)
            return t == "rail" ? "national-rail" : t
        })
        var served = Set(station.modes ?? [])
        if StationSearchCleanup.isNationalRailCRS(station.id) { served.insert("national-rail") }
        // M0-P1-settings-2: a bus stop the broker sent with no `modes` is still a bus stop (kind, or its 490 / 400 id prefix).
        if served.isEmpty, station.kind == "bus-stop" || station.kind == "bus-station" || station.id.hasPrefix("490") || station.id.hasPrefix("400") {
            served.insert("bus")
        }
        // An older broker sent no `modes`: nothing to filter against, so the station is not hidden by a guess.
        if served.isEmpty { return true }
        return !served.isDisjoint(with: wanted)
    }

    /// K82A: the modes a label (a Near Me row or marker, a card) may name for a station: its own `modes` less those `param`
    /// switches off (broker words, "national-rail" for the app's "rail"). Never empty for a station that has modes: when every one
    /// is off (or every mode is off) it keeps what it has, so a label is never blank and never invents a mode. nil param: all.
    public static func visibleModes(_ modes: [String], param: String?) -> [String] {
        guard let param, param != noneParam else { return modes }
        let wanted = Set(param.split(separator: ",").map { token -> String in
            let t = token.trimmingCharacters(in: .whitespaces)
            return t == "rail" ? "national-rail" : t
        })
        let kept = modes.filter { wanted.contains($0) }
        return kept.isEmpty ? modes : kept
    }

    /// The app's seven transit-mode tokens in Settings order.
    public static let allTokens = ["tube", "overground", "dlr", "elizabeth-line", "tram", "bus", "rail"]

    /// M0-FIX1 (P2-T-1): which of the modes a station serves are switched off by `param`, as the app's tokens in Settings order.
    /// A station's served modes are the broker's `modes` when known (a National Rail "national-rail" is the app's "rail"), plus
    /// the one its NaPTAN id prefix says (940GZZLU tube, 940GZZDL DLR, 940GZZCR tram, 490 / 400 bus). A bare CRS id says
    /// nothing (an Overground or Elizabeth line station has one): never guessed. A nil param keeps everything.
    public static func hiddenModes(stationID: String, stationModes: [String]?, param: String?) -> [String] {
        guard let param else { return [] }
        var served = Set((stationModes ?? []).map { $0 == "national-rail" ? "rail" : $0 })
        if stationID.hasPrefix("940GZZLU") { served.insert("tube") }
        else if stationID.hasPrefix("940GZZDL") { served.insert("dlr") }
        else if stationID.hasPrefix("940GZZCR") { served.insert("tram") }
        else if stationID.hasPrefix("490") || stationID.hasPrefix("400") { served.insert("bus") }
        let wanted: Set<String> = param == noneParam ? [] : Set(param.split(separator: ",").map { token in
            let t = token.trimmingCharacters(in: .whitespaces)
            return t == "national-rail" ? "rail" : t
        })
        return allTokens.filter { served.contains($0) && !wanted.contains($0) }
    }

    /// M0-FIX1 (review F2): the mode param for the Stations map and nearby list: the modes Settings > Transit Modes leaves on
    /// (`enabled`, as the app's tokens), with Maps > Underground nearby OFF counted as Underground off. nil = every mode on;
    /// "none" = every mode off (the list says so, it is never just empty).
    public static func nearbyParam(enabled: [String], undergroundNearby: Bool) -> String? {
        let on = undergroundNearby ? enabled : enabled.filter { $0 != "tube" }
        if undergroundNearby, Set(on).isSuperset(of: allTokens) { return nil }
        return on.isEmpty ? noneParam : on.joined(separator: ",")
    }

    /// M0-P1-settings-2: whether a departure row of `mode` (the broker's token, "national-rail" = the app's "rail") survives the
    /// mode param. A nil param keeps everything; a row with no mode, or a mode the settings have no switch for, is never hidden.
    public static func keeps(departureMode: String, param: String?) -> Bool {
        guard let param else { return true }
        let mode = departureMode.trimmingCharacters(in: .whitespaces)
        let token = mode == "national-rail" ? "rail" : mode
        guard allTokens.contains(token) else { return true }
        if param == noneParam { return false }
        let wanted = param.split(separator: ",").map { t -> String in
            let t = t.trimmingCharacters(in: .whitespaces)
            return t == "national-rail" ? "rail" : t
        }
        return wanted.contains(token)
    }

    /// M0-P1-settings-2: the Journey Planner's mode param: the pills the rider picked (the broker's tokens, empty = none picked)
    /// cut to the modes Settings > Transit Modes leaves on (`enabled`, nil = every mode on). Nothing picked = the settings' own
    /// param. Picked modes that are all off fall back to `enabled`; the result is nil only when every mode is on. The broker reads `none` as no filter, so callers do not send it.
    public static func plannerParam(picked: [String], enabled: String?) -> String? {
        guard let enabled else { return picked.isEmpty ? nil : picked.joined(separator: ",") }
        if picked.isEmpty { return enabled }
        let kept = picked.filter { keeps(departureMode: $0, param: enabled) }
        // Every picked pill is off (its pill is hidden): the settings' own modes, never nil (every mode) and never an empty pick.
        return kept.isEmpty ? enabled : kept.joined(separator: ",")
    }
}
