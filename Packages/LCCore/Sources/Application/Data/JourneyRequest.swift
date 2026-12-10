import Domain
import Foundation

// Change 237: the planner (`/v1/journey`) in the new data layer, for the new Commute tab (Labs `newCommute`). The
// legacy `BrokerClient.fetchJourneyRoutes` stays for the legacy screens; this is the contract-2 call (422 `no_journey`,
// UTC times), read route by route so one bad route never loses the others and a bad fare never loses the route.

/// One planner question: between two places (TfL stop ids, CRS codes or "lat,lon"), optionally on some modes, leaving
/// at a London wall-clock time (`time` "HHmm", `date` "yyyyMMdd"; both nil: leaving now).
public struct JourneyRequest: Hashable, Sendable, CustomStringConvertible {
    public let from: String
    public let to: String
    /// The broker's comma list of app modes ("tube", "bus", "national-rail", ...); nil for every mode.
    public let modes: String?
    public let time: String?
    public let date: String?

    public init(from: String, to: String, modes: String? = nil, time: String? = nil, date: String? = nil) {
        self.from = from.trimmingCharacters(in: .whitespaces)
        self.to = to.trimmingCharacters(in: .whitespaces)
        self.modes = modes.flatMap { $0.isEmpty ? nil : $0 }
        self.time = time
        self.date = date
    }

    /// Leaving at `departing` (London wall clock, so the broker and TfL read the same minute either side of a clock
    /// change); nil: leaving now.
    public init(from: String, to: String, modes: String? = nil, departing: Date?) {
        let wall = departing.flatMap(Self.londonWallClock)
        self.init(from: from, to: to, modes: modes, time: wall?.time, date: wall?.date)
    }

    public var description: String { "\(from)→\(to)" + (modes.map { "?modes=\($0)" } ?? "") + (time.map { "@\($0)" } ?? "") }

    static func londonWallClock(_ date: Date) -> (time: String, date: String)? {
        guard date.timeIntervalSince1970.isFinite, let london = TimeZone(identifier: "Europe/London") else { return nil }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = london
        let c = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: date)
        guard let y = c.year, let mo = c.month, let d = c.day, let h = c.hour, let mi = c.minute, (1...9999).contains(y) else { return nil }
        return (String(format: "%02d%02d", h, mi), String(format: "%04d%02d%02d", y, mo, d))
    }
}

