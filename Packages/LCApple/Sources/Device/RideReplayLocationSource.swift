// DEBUG only: a recorded ride's GPS stands in for the phone's (`-qaRider`), never a release build.
// Device (moved from Application, CORE rule): it reads the ride file.
#if DEBUG
import Application
import Domain
import Foundation

/// KG (D1): `-qaRider <ride.jsonl>` plays the GPS of a ride the phone recorded (the ride recorder's `gps` rows) as the
/// trip's location. The first fix is placed at the moment the trip starts tracking (`start()`), and each later fix at its
/// recorded spacing after it, so the rider walks, waits and rides as they did. Fixes keep their recorded accuracy and speed
/// and go through `RiderFixGate` like any other: a coarse or broken row is still rejected, and after the last row the
/// fix ages to stale (the ride is over). A missing or unreadable file gives no fixes: the trip runs on the data and the
/// clock alone, never on the phone's real GPS. Under `-now` or `-qaHour` the clock does not move, so the ride holds at its
/// first row: walk a ride on the live clock.
@MainActor
public final class RideReplayLocationSource: LocationSource {
    /// One recorded fix: delivered `offset` seconds after the ride's first row was logged, and taken `taken` seconds after
    /// it (earlier for a fix iOS had cached, so it reads as old).
    public struct Fix: Sendable, Equatable {
        public let offset: TimeInterval
        public let taken: TimeInterval
        public let latitude: Double
        public let longitude: Double
        public let accuracy: Double
        public let speed: Double
    }

    public let fixes: [Fix]
    private let now: @Sendable () -> Date
    private var anchor: Date?

    public var status: LocationStatus { .authorized }
    public var tracksInBackground: Bool { true }

    public init(fixes: [Fix], now: @escaping @Sendable () -> Date = { Date() }) {
        self.fixes = fixes
        self.now = now
    }

    public convenience init(rideFile: URL, now: @escaping @Sendable () -> Date = { Date() }) {
        let data: Data
        do { data = try Data(contentsOf: rideFile) } catch { data = Data() }
        self.init(fixes: Self.parse(data), now: now)
    }

    public func start() { if anchor == nil { anchor = now() } }
    public func stop() {}

    /// The last fix due by now, stamped at its replayed time; nil before `start()` or before the first fix.
    public var latest: RiderFix? {
        guard let anchor else { return nil }
        let elapsed = now().timeIntervalSince(anchor)
        guard elapsed.isFinite, let fix = fixes.last(where: { $0.offset <= elapsed }) else { return nil }
        return RiderFixGate.fix(latitude: fix.latitude, longitude: fix.longitude, accuracy: fix.accuracy, speed: fix.speed,
                                at: anchor.addingTimeInterval(fix.taken))
    }

    /// The `gps` rows of a ride file, in the order and at the pace the recorder logged them (`t`, else `fixTime`); each is
    /// stamped at when it was taken (`fixTime`, else `t`), so iOS's cached first fix stays old and does not push the ride
    /// later. Lines that are not JSON, rows of other types and rows without a time or a numeric position are skipped.
    public static func parse(_ data: Data) -> [Fix] {
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let plain = ISO8601DateFormatter()
        func date(_ value: Any?) -> Date? {
            guard let stamp = value as? String else { return nil }
            return fractional.date(from: stamp) ?? plain.date(from: stamp)
        }
        var rows: [(logged: Date, taken: Date, lat: Double, lon: Double, acc: Double, speed: Double)] = []
        for line in data.split(separator: UInt8(ascii: "\n")) {
            let object: Any
            do { object = try JSONSerialization.jsonObject(with: Data(line)) } catch { continue }
            guard let o = object as? [String: Any], o["type"] as? String == "gps",
                  let lat = o["lat"] as? Double, let lon = o["lon"] as? Double,
                  let logged = date(o["t"]) ?? date(o["fixTime"]) else { continue }
            rows.append((logged, date(o["fixTime"]) ?? logged, lat, lon, o["acc"] as? Double ?? -1, o["speed"] as? Double ?? -1))
        }
        rows.sort { $0.logged < $1.logged }
        guard let first = rows.first?.logged else { return [] }
        return rows.map { Fix(offset: $0.logged.timeIntervalSince(first), taken: $0.taken.timeIntervalSince(first),
                              latitude: $0.lat, longitude: $0.lon, accuracy: $0.acc, speed: $0.speed) }
    }
}
#endif
