import Domain
import Foundation
import Observation

/// The Weather page's forecast: for where the rider is (or Home, or central London), the last good one kept and said to
/// be old when a call fails (F6). When to call again and what is too old are `WeatherRefresh`.
@Observable
@MainActor
public final class ForecastStore {
    public private(set) var weather: WeatherReport?
    public private(set) var credit: WeatherCredit?
    public private(set) var errorMessage: String?
    public private(set) var loadedAt: Date?
    /// The place the shown forecast is for (a saved one may be from earlier).
    public private(set) var loadedName: String?
    /// Failed calls in a row since the last good one (F6), and when the last call was made.
    public private(set) var failures = 0
    @ObservationIgnored private var loadedFor: Coordinate?
    /// The last failure was Apple refusing the app (401), not the network.
    @ObservationIgnored private var refused = false
    @ObservationIgnored private var lastAttempt: Date?
    /// `-qaWeatherFail N` (DEBUG): the first N calls fail, to see the page recover.
    @ObservationIgnored private var qaFailuresLeft: Int
    @ObservationIgnored private let source: any WeatherSource
    /// F6's automatic tries (its own threads: see `DeadlineScheduler`).
    @ObservationIgnored private let deadlines: any DeadlineScheduler
    @ObservationIgnored private var retry: DeadlineHandle?
    /// Where the forecast is for, read at each try, while the page is on screen; nil when it is not.
    @ObservationIgnored private var place: (@MainActor () -> Place)?
    /// Bumped on every show and hide, so a try that fires for an earlier showing does nothing.
    @ObservationIgnored private var showing = 0
    /// Where DEBUG `[LC-VERIFY]` lines go.
    @ObservationIgnored private let verify: (String) -> Void
    @ObservationIgnored private let now: () -> Date

    public init(source: any WeatherSource, deadlines: any DeadlineScheduler, qaFailures: Int = 0,
                verify: @escaping (String) -> Void = { _ in }, now: @escaping () -> Date) {
        self.source = source; self.deadlines = deadlines; self.qaFailuresLeft = qaFailures; self.verify = verify; self.now = now
    }

    // MARK: On screen (F6)

    /// The page is on screen (the tab shown, the app in front): the saved forecast at once, then a call when one is due. A
    /// failed call (no signal underground) is tried again by itself while the page stays on screen: 15 s, 30 s, 60 s, then
    /// every 2 minutes (`WeatherRefresh`). `place`: where the forecast is for, read at each try.
    public func shown(_ place: @escaping @MainActor () -> Place) async {
        hidden()
        self.place = place
        let savedAt = restoreSaved()
        #if DEBUG
        if let savedAt { verify("[LC-VERIFY] weather restored from \(savedAt)") }
        #endif
        await load(force: false)
    }

    /// The page left the screen (another tab, the app in the background): no more tries.
    public func hidden() {
        showing += 1
        place = nil
        retry?.cancel()
        retry = nil
    }

    /// Pull to refresh, or "Try again now": a call at once, wherever the page is.
    public func refresh(_ place: Place) async {
        let outcome = await load(place, force: true)
        log(outcome)
        scheduleRetry()
    }

    private func load(force: Bool) async {
        guard let place else { return }
        let outcome = await load(place(), force: force)
        log(outcome)
        scheduleRetry()
    }

    /// While on screen and the last call failed: the next try, when `retryIn` says.
    private func scheduleRetry() {
        retry?.cancel()
        retry = nil
        guard place != nil, failures > 0 else { return }
        let token = showing
        retry = deadlines.schedule(after: .seconds(max(0, retryIn))) { [weak self] in
            Task { @MainActor in await self?.retryDue(token) }
        }
    }

    func retryDue(_ token: Int) async {
        guard token == showing, place != nil else { return }
        retry = nil
        await load(force: true)
    }

    private func log(_ outcome: Outcome) {
        #if DEBUG
        switch outcome {
        case .notDue: break
        case .loaded: verify("[LC-VERIFY] weather OK")
        case .failed(let why): verify("[LC-VERIFY] weather FAILED \(why)")
        }
        #endif
    }

    public struct Place: Sendable, Equatable {
        public let coordinate: Coordinate, name: String
    }

    public static func place(location: LocationFix?, home: Station?) -> Place {
        if let location { return Place(coordinate: location.coordinate, name: "Where you are") }
        if let home, let c = home.coordinate {
            return Place(coordinate: Coordinate(latitude: c.latitude, longitude: c.longitude), name: lcDisplayName(home.name))
        }
        return Place(coordinate: Coordinate(latitude: 51.5074, longitude: -0.1278), name: "Central London")
    }

    /// What one `load` did, for the DEBUG log.
    public enum Outcome: Sendable { case notDue, loaded, failed(String) }

    @discardableResult
    public func load(_ place: Place, force: Bool) async -> Outcome {
        // WeatherKit calls are metered: at most every 10 minutes unless
        // you have moved a kilometre or pulled to refresh.
        if !force, weather != nil, let loadedAt, let loadedFor,
           now().timeIntervalSince(loadedAt) < 600, RoutePath.metres(loadedFor, place.coordinate) < 1000 {
            return .notDue
        }
        // After a failure, a new location fix waits for the retry like everything else.
        if !force, failures > 0, retryIn > 0 { return .notDue }
        lastAttempt = now()
        do {
            if qaFailuresLeft > 0 {
                qaFailuresLeft -= 1
                throw URLError(.notConnectedToInternet)
            }
            let fresh = try await source.report(at: place.coordinate)
            let at = now()
            weather = fresh
            loadedAt = at
            loadedFor = place.coordinate
            loadedName = place.name
            failures = 0
            refused = false
            errorMessage = nil
            source.save(SavedWeather(savedAt: at, latitude: place.coordinate.latitude, longitude: place.coordinate.longitude,
                                     name: place.name, report: fresh))
            if credit == nil { credit = await source.credit() }
            return .loaded
        } catch {
            failures += 1
            // WeatherKit refuses the app's token (401 invalidAuthorization,
            // or the older WDSJWTAuthenticator error) until the service is
            // switched on for the App ID: say exactly that (F6, seen on JB's
            // iPhone on 14 Oct at home, so not a signal problem).
            refused = WeatherRefresh.isRefusal("\(error)")
            if weather == nil {
                errorMessage = refused
                    ? "Apple hasn't authorised WeatherKit for this app yet. In the Apple Developer portal open Identifiers, com.coresf.londoncommuter.next, App Services, tick WeatherKit and save. It can take up to 30 minutes to start working."
                    : "Apple Weather didn't respond. Trying again by itself; pull down to try now."
            }
            return .failed("\(failures) \(error)")
        }
    }

    /// Seconds until the next automatic try after a failure; none left when zero or less.
    public var retryIn: TimeInterval {
        WeatherRefresh.retryDelay(afterFailures: failures, refused: refused) - now().timeIntervalSince(lastAttempt ?? .distantPast)
    }

    /// The last good forecast, shown at once while a fresh one loads, and
    /// kept on screen if that call fails. Returns when it is from, if there was one to show.
    public func restoreSaved() -> Date? {
        guard weather == nil, let saved = source.lastSaved(),
              WeatherRefresh.isUsable(savedAt: saved.savedAt, now: now()) else { return nil }
        weather = saved.report
        loadedAt = saved.savedAt
        loadedFor = Coordinate(latitude: saved.latitude, longitude: saved.longitude)
        loadedName = saved.name
        return saved.savedAt
    }

    // MARK: What the commuter reads from it

    /// The commuter's question: will I get wet in the next few hours? The first likely wet hour, else how many are dry.
    public enum Advice: Sendable, Equatable { case wet(WeatherReport.Hour), dry(hours: Int) }

    /// The hours the page shows: from the hour under way (later than an hour ago), twelve of them.
    public func hours(_ weather: WeatherReport) -> [WeatherReport.Hour] {
        Array(weather.hours.filter { $0.date > now().addingTimeInterval(-3600) }.prefix(12))
    }

    public func advice(_ weather: WeatherReport) -> Advice {
        let next = weather.hours.filter { $0.date > now().addingTimeInterval(-1800) }.prefix(10)
        return next.first { $0.chance >= 0.4 }.map(Advice.wet) ?? .dry(hours: max(1, next.count))
    }
}
