import Foundation

/// JB 23 Oct: no GPS position starts a journey. At a TfL or rail stop the app only ASKS; the gate below decides whether
/// it may ask at all (Q5 review 2: never while on board or tracking, moving, locked, or with a poor fix).
public enum SmartStart {
    /// A rider further than this from a stop is not "at" it.
    public static let atStopMetres: Metres = 120
    public static let repeatAfter: TimeInterval = 30 * 60
    public static let minCheckGap: TimeInterval = 45
    /// GPS speed (m/s) at or under this counts as standing still (a platform, not a train or a brisk walk).
    public static let stationaryMaxSpeed: Double = 1.0
    public static let timeChoices: [(label: String, minutes: Int)] = [("Now", 0), ("Next 10 min", 10), ("Next 20 min", 20), ("Next 30 min", 30), ("Next hour", 60)]

    /// The departure the rider's three choices name: the first on that line and direction inside the window (Now: the next one).
    public static func pick(_ all: [Departure], line: String, direction: String, minutes: Int) -> Departure? {
        let mine = all.filter { $0.line == line && directionName($0) == direction }.sorted { $0.secondsToArrive < $1.secondsToArrive }
        if minutes == 0 { return mine.first }
        return mine.first { $0.secondsToArrive <= minutes * 60 }
    }

    public static func directionName(_ d: Departure) -> String { d.destination.isEmpty ? d.direction : d.destination }

    /// Whether this fix may trigger a stop check at all. Unknown speed (-1) is not stationary, so it does not ask.
    public static func mayCheck(enabled: Bool, locked: Bool, onBoard: Bool, sheetOpen: Bool,
                                horizontalAccuracy: Double, speed: Double, secondsSinceCheck: TimeInterval) -> Bool {
        enabled && !locked && !onBoard && !sheetOpen
            && horizontalAccuracy > 0 && horizontalAccuracy < 100
            && speed >= 0 && speed <= stationaryMaxSpeed
            && secondsSinceCheck > minCheckGap
    }

    /// A stop is asked about at most once per `repeatAfter`.
    public static func mayAsk(lastAsked: Date?, now: Date) -> Bool {
        guard let lastAsked else { return true }
        return now.timeIntervalSince(lastAsked) >= repeatAfter
    }
}
