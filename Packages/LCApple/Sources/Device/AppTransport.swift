import Application
import Domain
import Foundation

/// KG (D1, D6): the one HTTP transport every broker call in the app goes through (the app layer's `BrokerProvider` and
/// the legacy `BrokerClient`). A release build, and a DEBUG launch without the options below, is `URLSession.shared`.
///
/// DEBUG launch options (on-device click-through with saved data, never a release build):
/// - `-qaOffline`: every broker call throws `URLError.notConnectedToInternet`, as with no network (wins over `-replay`).
///   Calls that do not go to the broker (WeatherKit, MapKit directions) are not covered.
/// - `-replay <dir>`: every broker call answers from a recorded corpus (`ReplayCorpus`; a recording's optional `at`, seconds
///   after launch on the wall clock, lets several answers to one request play back in order), its times moved to the app's
///   clock (`-now`, `-qaHour`); a call nothing was recorded for answers 404, never the live broker. An empty `<dir>` is an
///   empty corpus. The corpus is read once, at launch (when `shared` is first used), and its time offset is fixed then: with
///   `-qaRider`, start the trip promptly so the ride and the answers stay in step. A relative `<dir>` is under the app's
///   Documents folder (copied there with `devicectl device copy to`).
public enum AppTransport {
    public static let shared: any HTTPTransport = make(launch: .current)

    /// `wallClock`: the real time the timed recordings (`at`) play back on; never the app Clock, which `-now` / `-qaHour`
    /// freeze (tests pass their own).
    public static func make(launch: DebugLaunch, documents: URL? = defaultDocuments,
                            wallClock: @escaping @Sendable () -> Date = { Date() }) -> any HTTPTransport {
        #if DEBUG
        if launch.bool(.qaOffline) { return OfflineTransport() }
        if let raw = launch.string(.replay) {
            guard !raw.trimmingCharacters(in: .whitespaces).isEmpty else { return ReplayTransport([]) }
            let corpus = (try? ReplayCorpus.load(directory: ReplayCorpus.resolve(raw, documents: documents))) ?? ReplayCorpus()
            let pinned: Date? = launch.now
            let appNow = (pinned.map { Clock(fixed: $0, hourOverride: launch.int(.qaHour)) } ?? Clock(hourOverride: launch.int(.qaHour), source: { Date() })).now()
            let offset = corpus.recordedAt.map { appNow.timeIntervalSince($0) } ?? 0
            return ReplayTransport(corpus.recordings, timeOffset: offset.isFinite ? offset : 0, now: wallClock)
        }
        #endif
        return URLSession.shared
    }

    public static var defaultDocuments: URL? { FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first }
}

#if DEBUG
/// D6: no network for any call (`-qaOffline`).
public final class OfflineTransport: HTTPTransport {
    public init() {}
    public func data(for request: URLRequest) async throws -> (Data, URLResponse) {
        throw URLError(.notConnectedToInternet)
    }
}

/// D1: a recorded broker corpus for `-replay <dir>`. Every `*.json` file in the folder (not in sub-folders) holds one
/// recording or an array of them:
///
///     {"path": "/v1/stations/CTN/arrivals", "query": {"modes": "bus"}, "status": 200,
///      "headers": {"X-Unavailable-Stops": "490001"}, "body": [ ... the broker's JSON ... ]}
///
/// `query` (nil matches any query), `status` (200), `headers` ({}), `at` (L2R: seconds after launch from which this answer is
/// served, so several recordings of one request play back in order) are optional; `body` is any JSON value, or
/// `bodyText` a string sent as is. An optional `replay.json` manifest `{"recordedAt": "2026-10-14T08:00:00Z"}` moves every
/// timestamp in the bodies so the recording's start is now (or `-now`). A file that is not a recording is skipped and
/// named in `skipped`, never a crash.
public struct ReplayCorpus: Sendable {
    public var recordings: [ReplayTransport.Recording] = []
    public var recordedAt: Date?
    public var skipped: [String] = []

    public init() {}

    public static let manifestName = "replay.json"

    public static func resolve(_ raw: String, documents: URL?) -> URL {
        if raw.hasPrefix("/") || documents == nil { return URL(fileURLWithPath: raw) }
        return documents!.appendingPathComponent(raw, isDirectory: true)
    }

    /// Throws when the folder cannot be read; files are read in name order (a later recording of the same request wins).
    public static func load(directory: URL) throws -> ReplayCorpus {
        let names = try FileManager.default.contentsOfDirectory(atPath: directory.path).filter { $0.hasSuffix(".json") }.sorted()
        var corpus = ReplayCorpus()
        for name in names {
            let url = directory.appendingPathComponent(name)
            guard let data = try? Data(contentsOf: url), let root = try? JSONSerialization.jsonObject(with: data) else {
                corpus.skipped.append(name); continue
            }
            if name == manifestName {
                corpus.recordedAt = ((root as? [String: Any])?["recordedAt"] as? String).flatMap(DepartureFormatting.date(fromISO8601:))
                continue
            }
            let objects = (root as? [[String: Any]]) ?? (root as? [String: Any]).map { [$0] } ?? []
            let parsed = objects.compactMap(recording)
            if parsed.isEmpty || parsed.count != objects.count { corpus.skipped.append(name) }
            corpus.recordings += parsed
        }
        return corpus
    }

    /// L2R: the latest `at` a recording may carry (a week after launch).
    static let maxAt: TimeInterval = 7 * 24 * 3600

    static func recording(_ o: [String: Any]) -> ReplayTransport.Recording? {
        // A path with a query in it, or a query or headers that are not flat, would never match or would match wrongly:
        // not a recording (the file is listed as skipped).
        guard let path = o["path"] as? String, !path.isEmpty, !path.contains("?") else { return nil }
        var query: [String: String]?
        if let raw = o["query"], !(raw is NSNull) {
            guard let flat = strings(raw) else { return nil }
            query = flat
        }
        var headers: [String: String] = [:]
        if let raw = o["headers"], !(raw is NSNull) {
            guard let flat = strings(raw) else { return nil }
            headers = flat
        }
        let body: Data
        if let text = o["bodyText"] as? String {
            body = Data(text.utf8)
        } else if let value = o["body"], !(value is NSNull),
                  let encoded = try? JSONSerialization.data(withJSONObject: value, options: [.fragmentsAllowed]) {
            body = encoded
        } else {
            body = Data()
        }
        let status = (o["status"] as? Int).flatMap { (100...599).contains($0) ? $0 : nil } ?? 200
        // L2R: `at` (seconds after launch this answer is served from) must be a number from 0 to a week when present.
        var at: TimeInterval?
        if let raw = o["at"], !(raw is NSNull) {
            guard let seconds = seconds(raw), seconds.isFinite, seconds >= 0, seconds <= maxAt else { return nil }
            at = seconds
        }
        return ReplayTransport.Recording(path: path, query: query, status: status, headers: headers, at: at, body: body)
    }

    /// L2R: a number as seconds (a Swift Int or Double, or a JSON NSNumber that is not a boolean); nil for anything else.
    static func seconds(_ value: Any) -> Double? {
        if let number = value as? NSNumber {
            return CFGetTypeID(number) == CFBooleanGetTypeID() ? nil : number.doubleValue
        }
        return nil
    }

    /// A JSON object of strings, numbers or booleans as strings (`{"n": 3}` is `["n": "3"]`); nil for anything else.
    static func strings(_ value: Any) -> [String: String]? {
        guard let object = value as? [String: Any] else { return nil }
        var flat: [String: String] = [:]
        for (key, item) in object {
            if let text = item as? String {
                flat[key] = text
            } else if let number = item as? NSNumber {
                flat[key] = CFGetTypeID(number) == CFBooleanGetTypeID() ? (number.boolValue ? "true" : "false") : number.stringValue
            } else {
                return nil
            }
        }
        return flat
    }
}
#endif
