import Foundation

public enum TfLLine {
    /// TfL's own line id (what `/Line/{id}/Route/Sequence` and other
    /// Line-family endpoints expect), for a display line name. `nil` for
    /// anything that isn't a TfL rail/tube/tram line (National Rail
    /// operator names, bus routes) — those have no line topology to
    /// fetch, so the Line Timeline screen shows "not available" rather
    /// than guessing an id.
    private static let idByName: [String: String] = [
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

    public static func id(for lineName: String) -> String? {
        idByName[lineName.lowercased()]
    }

    /// The line id of a departure's row: its line's, or a bus route's own number.
    public static func id(for departure: Departure) -> String? {
        id(for: departure.line) ?? (departure.mode.lowercased() == "bus" ? departure.line.lowercased() : nil)
    }
}
