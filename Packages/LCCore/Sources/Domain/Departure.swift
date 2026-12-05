import Foundation

/// A stop's identifier as the broker knows it ("CTN", "940GZZLUNGW").
public struct StationID: Hashable, Sendable {
    public let value: String
    public init(_ value: String) { self.value = value }
}

/// One service leaving a station.
public struct Departure: Equatable, Sendable {
    public let line: String
    public let mode: String
    public let destination: String
    public let platform: String?
    public let scheduled: Date
    public let expected: Date
    public let cancelled: Bool

    public init(line: String, mode: String, destination: String, platform: String?,
                scheduled: Date, expected: Date, cancelled: Bool = false) {
        self.line = line
        self.mode = mode
        self.destination = destination
        self.platform = platform
        self.scheduled = scheduled
        self.expected = expected
        self.cancelled = cancelled
    }

    /// Whole minutes until it leaves, never negative.
    public func minutesAway(from now: Date) -> Int {
        max(0, Int((expected.timeIntervalSince(now) / 60).rounded(.down)))
    }

    /// Seconds late against the timetable (0 when on time or early).
    public var delaySeconds: Int { max(0, Int(expected.timeIntervalSince(scheduled))) }
    public var isDelayed: Bool { delaySeconds >= 60 }
}

/// A station's board at one moment.
public struct DepartureBoard: Equatable, Sendable {
    public let station: StationID
    public let generatedAt: Date
    public let departures: [Departure]
    public let messages: [String]

    public init(station: StationID, generatedAt: Date, departures: [Departure], messages: [String] = []) {
        self.station = station
        self.generatedAt = generatedAt
        self.departures = departures
        self.messages = messages
    }

    /// Services still to leave, soonest first.
    public func upcoming(after now: Date, limit: Int = 12) -> [Departure] {
        Array(departures.filter { $0.expected >= now.addingTimeInterval(-30) }
                        .sorted { $0.expected < $1.expected }
                        .prefix(limit))
    }
}

import CoreLocation
public extension Departure { var planted: CLLocationDegrees { 0 } }
