import Foundation

/// Launch arguments for on-device QA (spec 10.4): one reader for every
/// `-qa*` name the docs and scripts already use, plus the new ones.
///
/// Arguments are read from the process's own argument list, never from
/// UserDefaults, so nothing here can be written to JB's prefs. Callers
/// keep their `#if DEBUG` guards; this type only parses.
///
///     xcrun devicectl device process launch ... com.coresf.londoncommuter.next -- -qaTab board -qaBoardId HUBLBG
///
/// Screen x state (Change 170, gate B->C item 5): `-qaScreen <board|platform|find|trip> -qaState <loading|empty|stale|
/// offline|refused|locked>` opens Theme Lab on that screen in that state (any theme and template, the Lab's pickers
/// still work). `-qaScreen` alone opens it on the screen's live fixture. A value that is not in the list is ignored,
/// never a crash: the app then starts as it would without the option.
///
///     ... -- -qaScreen platform -qaState offline
public struct DebugLaunch: Sendable {
    /// Every argument name in the catalogue (spec 10.4). `-qa.<key>` store
    /// overrides are read with `storeOverride(_:)`.
    public enum Name: String, CaseIterable, Sendable {
        // Existing (kept by name).
        case qaTab, qaSettings, qaSplashAt, qaHour, qaTrainOffset, qaEditor
        case qaBoardId, qaBoardName, qaBoardLat, qaBoardLon
        // New in the app layer (read from S3 on).
        case theme, themeLab, themeLabExport, replay, themeSafeMode, now, situation
        // P0 (ADR-032): `-template <id>` starts in a template (DEBUG; unknown → the default, Line).
        case template
        // Change 170: `-qaScreen <QAScreen> -qaState <QAState>` opens Theme Lab on that screen x state (DEBUG).
        case qaScreen, qaState
        // F6: fail the first N WeatherKit calls, to see the Weather tab recover.
        case qaWeatherFail
        // Change 187 (R26): fail the first N Leave-by trip-plan calls, to see "Can't plan this trip right now" and the
        // recovery on the phone (airplane mode fails the board too, so it cannot show this).
        case qaPlanFail
        // PR-A3 (plan A6): `-qaFault <name>` breaks the trip calls one way for a QA run (CommuterData `QAFault`:
        // drop-etd, cancel, plus6, platform-change, duplicate-dlr, short-turn, curtailment, 502, offline).
        case qaFault
        // R277: `-qaResume` relaunches a QA run on its own scratch prefs (the protocol's "app killed mid-leg").
        case qaResume
        // Change 264 (K9 tooling): `-qaTripPhase <QATripPhase>` opens the new trip screen in that phase from a fixture (DEBUG).
        case qaTripPhase
        // Sprint harness (31 Oct): `-qaTripMap [<MapFixture>]` gives the `-qaTripPhase` fixture trip a map (DEBUG), so the trip
        // screen's map tile can be exercised on the phone from home. Bare flag: `estimated`. Ignored without `-qaTripPhase`.
        case qaTripMap
        // V-D2 (K39 lane KC): `-qaUnavailable "modes=dlr;stops=<ids>;board=services;at=<station ids>"` adds the broker's
        // unavailable notices to the answers it names (CommuterCore `QAUnavailable`), so they can be seen on the phone.
        case qaUnavailable
        // KG (D1, D6): `-qaRider <ride.jsonl>` plays a recorded ride's GPS as the trip's location; `-qaOffline` makes every
        // broker call fail as with no network (`-replay <dir>`, above, answers every call from a recorded corpus).
        case qaRider, qaOffline
        // P1-C-11 (K42): `-qaLocation <denied|restricted|off>` makes the app's shared location manager (Find, Near me,
        // Leave-by) act as if the phone's location permission were that, so their "Location is off" states can be reached
        // without changing the phone's settings. The trip screen's own location source is not covered.
        case qaLocation
        // KS (item 6): `-qaColorScheme <light|dark>` forces the window's system colour scheme for a QA run (DEBUG), so Day can be
        // checked on a dark phone (and Night on a light one) without flipping the phone's own setting.
        case qaColorScheme
        // M0 audit U-6: `-qaLanding` opens the landing page in a QA launch (every other QA launch goes straight to the tabs).
        case qaLanding
        // Goal 3: `-qaOwns <product,product>` (bare: none) says what the rider owns, without the App Store (DEBUG).
        case qaOwns
        // Release safety (S2.2): DEBUG-only, traps two seconds after launch.
        case crashTest = "qa.crashTest"
    }

    private let values: [String: String]

    /// `-name value` pairs; a name with no value after it (`-themeLab`) is
    /// present with an empty value. A value may itself start with "-" when
    /// it is a number (`-qaTrainOffset -120`).
    public init(arguments: [String]) {
        var values: [String: String] = [:]
        var i = 0
        while i < arguments.count {
            let arg = arguments[i]
            guard arg.count > 1, arg.hasPrefix("-") else { i += 1; continue }
            let name = String(arg.dropFirst())
            if i + 1 < arguments.count, !DebugLaunch.isName(arguments[i + 1]) {
                values[name] = arguments[i + 1]
                i += 2
            } else {
                values[name] = ""
                i += 1
            }
        }
        self.values = values
    }

    private static func isName(_ arg: String) -> Bool {
        arg.count > 1 && arg.hasPrefix("-") && Double(arg) == nil
    }


    // MARK: Reading

    public func string(_ name: Name) -> String? { values[name.rawValue] }

    public func int(_ name: Name) -> Int? { string(name).flatMap { Int($0) } }

    public func double(_ name: Name) -> Double? { string(name).flatMap { Double($0) } }

    /// Present as a bare flag, or with a true value (YES/true/1), as
    /// UserDefaults' `bool(forKey:)` read the old launch arguments.
    public func bool(_ name: Name) -> Bool {
        guard let raw = string(name) else { return false }
        return raw.isEmpty || ["yes", "true", "1"].contains(raw.lowercased())
    }

    /// `-qa.<key> <base64 JSON>`: a store value for a QA run (a raw JSON
    /// argument would be parsed as a property list, not a string).
    public func storeOverride(_ key: String) -> Data? {
        values["qa." + key].flatMap { Data(base64Encoded: $0) }
    }

    /// True when any commute value is supplied (`-qa.commute.home`, `-qa.commute.morningRoute`, ...).
    public var overridesCommute: Bool { values.keys.contains { $0.hasPrefix("qa.commute.") } }

    /// R277: a QA run (any catalogue argument, or a `-qa.<key>` store value): its commute and settings writes go to a
    /// scratch copy, never the rider's prefs. A launch from the home screen has none of these.
    public var isQASession: Bool {
        overridesCommute || values.keys.contains { key in Name(rawValue: key) != nil || key.hasPrefix("qa") }
    }

    /// KO / P1-C-9: the trip snapshot a QA run leaves behind is dropped at the next QA launch, unless `-qaResume`.
    public var startsTripFresh: Bool { isQASession && !resumesQASession }

    /// `-qaResume`: a relaunch of the same QA run keeps its scratch (R277 review).
    public var resumesQASession: Bool { string(.qaResume) != nil }

    /// `-now 2026-10-25T01:30:00Z`: the exact instant for Clock. Partial until S3: only the
    /// commute direction reads it today; boards, leave-by and the planned window use the real time.
    public var now: Date? {
        string(.now).flatMap { Clock.iso8601().date(from: $0) }
    }

    // MARK: Screen x state (Change 170)

    /// `-qaScreen`, or nil when it is absent or not one of `QAScreen` (read without case, spaces trimmed).
    public var qaScreen: QAScreen? { string(.qaScreen).flatMap { QAScreen(launchValue: $0) } }

    /// `-qaState`, or nil when it is absent or not one of `QAState`.
    public var qaState: QAState? { string(.qaState).flatMap { QAState(launchValue: $0) } }

    /// Both options, each valid. Either one wrong or missing: nil.
    public var qaPair: QAPair? {
        guard let screen = qaScreen, let state = qaState else { return nil }
        return QAPair(screen, state)
    }

    // MARK: Trip phase (Change 264)

    /// `-qaTripPhase`, or nil when it is absent or not one of `QATripPhase` (read without case, spaces trimmed).
    public var qaTripPhase: QATripPhase? { string(.qaTripPhase).flatMap { QATripPhase(launchValue: $0) } }

    /// `-qaTripMap`: nil when absent; "" as a bare flag; else its value trimmed (the map fixture's name, read by the app layer).
    public var qaTripMap: String? { string(.qaTripMap).map { $0.trimmingCharacters(in: .whitespaces) } }

    // MARK: Location permission (P1-C-11)

    /// `-qaLocation`, or nil when it is absent or not one of `QALocation` (read without case, spaces trimmed).
    public var qaLocation: QALocation? { string(.qaLocation).flatMap { QALocation(launchValue: $0) } }

    // MARK: Forced system colour scheme (KS)

    /// `-qaColorScheme`, or nil when it is absent or not one of `QAColorScheme` (read without case, spaces trimmed).
    public var qaColorScheme: QAColorScheme? { string(.qaColorScheme).flatMap { QAColorScheme(launchValue: $0) } }

    // MARK: Shorthand for the running process

}

// MARK: Screen x state catalogue keys (Change 170)

/// A screen Theme Lab can force into a state (`-qaScreen`). The words are the launch values.
public enum QAScreen: String, CaseIterable, Sendable {
    case board, platform, find, trip

    init?(launchValue raw: String) {
        self.init(rawValue: raw.trimmingCharacters(in: .whitespaces).lowercased())
    }
}

/// A state a screen can be forced into (`-qaState`): `LoadState`'s loading, empty, stale and offline, "refused"
/// (`LoadState.failed`; the trip's `refused`), and the app lock.
public enum QAState: String, CaseIterable, Sendable {
    case loading, empty, stale, offline, refused, locked

    init?(launchValue raw: String) {
        self.init(rawValue: raw.trimmingCharacters(in: .whitespaces).lowercased())
    }
}

/// The system colour scheme a QA run forces (`-qaColorScheme`, KS, DEBUG). The phone's own setting is never changed.
public enum QAColorScheme: String, CaseIterable, Sendable {
    case light, dark

    init?(launchValue raw: String) {
        self.init(rawValue: raw.trimmingCharacters(in: .whitespaces).lowercased())
    }
}

/// The location permission the shared location manager acts on under `-qaLocation` (P1-C-11, DEBUG): `denied` (this app's Location set to
/// Never), `restricted` (blocked by Screen Time or a profile) and `off` (Location Services off for the whole phone, which
/// iOS reports to an app as denied). The phone's own setting is never changed.
public enum QALocation: String, CaseIterable, Sendable {
    case denied, restricted, off

    init?(launchValue raw: String) {
        self.init(rawValue: raw.trimmingCharacters(in: .whitespaces).lowercased())
    }

    /// The permission the app acts on: the forced one under `-qaLocation`, else the phone's own (`real`). Generic so the
    /// rule needs no CoreLocation: the host passes its own denied and restricted values.
    public static func status<Status>(_ real: Status, launch: DebugLaunch, denied: Status, restricted: Status) -> Status {
        switch launch.qaLocation {
        case nil: real
        case .denied, .off: denied
        case .restricted: restricted
        }
    }
}

/// A trip phase the new trip screen can be opened in (`-qaTripPhase`, Change 264): the rider-facing phases with a screen
/// to check. The words are the launch values; `alighting` is the engine's `approaching` ("Get off next stop").
public enum QATripPhase: String, CaseIterable, Sendable {
    case planned, walking, atStop, boarding, onBoard, alighting, interchange, arrived

    /// The leg phase the trip screen shows.
    public var legPhase: LegPhase {
        switch self {
        case .planned: .planned
        case .walking: .walking
        case .atStop: .atStop
        case .boarding: .boarding
        case .onBoard: .onBoard
        case .alighting: .approaching
        case .interchange: .interchange
        case .arrived: .arrived
        }
    }

    /// The launch value without case, spaces trimmed; the engine's own word `approaching` is `alighting`. Anything
    /// else (a finished phase, a typo) is nil: the app starts as it would without the option.
    init?(launchValue raw: String) {
        let word = raw.trimmingCharacters(in: .whitespaces).lowercased()
        if word == "approaching" { self = .alighting; return }
        guard let match = QATripPhase.allCases.first(where: { $0.rawValue.lowercased() == word }) else { return nil }
        self = match
    }
}

/// One screen in one state: 4 screens x 6 states = 24 pairs.
public struct QAPair: Hashable, Sendable {
    public let screen: QAScreen
    public let state: QAState

    public init(_ screen: QAScreen, _ state: QAState) {
        self.screen = screen
        self.state = state
    }
}
