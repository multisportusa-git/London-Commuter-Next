import Domain
import Foundation

/// The `line` the broker is asked to filter a vehicle's calls by. R58 (Change 139): the broker matches it,
/// case-insensitively, against TfL's line NAME ("Hammersmith & City"), but the planner's line reference and the run key
/// carry the line ID ("hammersmith-city"); the two agree only for one-word lines (jubilee / Jubilee), so the multi-word
/// lines were answered `[]` and the trip sat blank. A tube train number is reused across lines, so the filter stays on
/// (the vehicle id alone would follow the wrong train); only what is sent changes.
///
/// Until the broker accepts a line ID too (follow-up in the Change 139 entry), the app sends TfL's name.
enum VehicleLineFilter {
    /// TfL's line NAME for the line IDs whose name is not the id (TfL `/Line/Mode/{mode}`; the one-word lines match
    /// on their id, case-insensitively, and are not listed).
    static let tflNames: [String: String] = [
        "hammersmith-city": "Hammersmith & City",
        "waterloo-city": "Waterloo & City",
        "elizabeth": "Elizabeth line",
    ]

    /// - Parameters:
    ///   - runLine: the run key's line: the plan's line ID when the row was on the planned line, else the row's own
    ///     line (already TfL's name, e.g. a Metropolitan listing of a Hammersmith & City train).
    ///   - leg: the leg, whose line is the fallback when the run names none.
    static func name(runLine: String?, leg: TripPlanLeg) -> String {
        let run = runLine?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let raw = run.isEmpty ? (leg.line?.id ?? "") : run
        // "Hammersmith & City", "hammersmith-city" and "Hammersmith and City" are one line.
        if let known = tflNames[slug(raw)] { return known }
        // The planner's own spelling of its own line, for a line this table does not know.
        if let line = leg.line, !line.name.isEmpty, slug(raw) == slug(line.id) { return line.name }
        return raw
    }

    private static func slug(_ s: String) -> String {
        s.lowercased().replacingOccurrences(of: "&", with: " ").split { !$0.isLetter && !$0.isNumber }
            .filter { $0 != "and" }.joined(separator: "-")
    }
}
