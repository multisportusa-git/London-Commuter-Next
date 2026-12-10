import Domain
import Foundation
import Observation

/// A Labs flag (ADR-008): a journey's new root, turned on or off in Settings › Labs, or on with `-labs <flag,flag>`
/// (DEBUG). With no choice made it takes its default (Change 222).
public enum LabsFlag: String, CaseIterable, Sendable {
    case newBoard, newNavigation, newTrip, newNearMe, newPlanner, newCommute, newSettings

    /// The journeys whose new screens exist (drawn in the chosen Look); the rest are still the original screens.
    public static let built: Set<LabsFlag> = [.newBoard, .newTrip, .newCommute, .newNearMe]
    /// On when the rider has made no Labs choice and Classic isn't chosen (JB, 17 Oct: "the default screen will be
    /// commuter x wayfinder for now"). New Trip joined after R310 passed its phone check (K2, 17 Oct ~12:3x). New Commute
    /// (Change 237, "engine first": the Commute tab on the new data and application layers) joins as built; Classic keeps
    /// the original Commute tab. Near me (Change 239) joined on 20 Oct (N9, K13: JB's parity a-d were verified on the phone); a rider
    /// who turned it off keeps the original Stations screen. `newPlanner` is not built (Choose journey stays the original screen).
    public static let defaultOn: Set<LabsFlag> = [.newBoard, .newTrip, .newCommute, .newNearMe]
}

/// Local, per-device flags. The persisted value lives in UserDefaults
/// (only CommuterData may touch it, F2); a launch argument turns flags on
/// for one run without writing anything, so QA never changes JB's prefs.
/// Observable, so a view reading a flag redraws when Settings changes it.
/// Main-actor: only views and the app's composition read or set it.
///
/// A flag is on when (in order): this run's `-labs` names it; this is a Classic run (`labs.look.v1` says Classic: the
/// original screens, saved flags ignored but kept, so leaving Classic brings them back); the rider turned it on
/// (`labs.flags`, as build 30) or off (`labs.flags.off.v1`, Change 222); else its default, on for `LabsFlag.defaultOn`
/// unless this is a `-themeSafeMode` run. Classic and the default are worked out once per process (unlike the Look, which is live: Change 295).
/// Build 30 saved only the flags turned on, so an older "off" reads as no choice. A list that isn't an array of
/// strings reads as empty; a write replaces it.
@MainActor
@Observable
public final class LabsFlags {

    static let key = "labs.flags"
    /// The flags the rider turned off (Change 222; new key, ADR-011).
    public static let offKey = "labs.flags.off.v1"
    @ObservationIgnored private let defaults: any KeyValueStore
    @ObservationIgnored private let launchOn: Set<LabsFlag>
    /// This process's defaults (fixed at launch: going into or out of Classic applies next time; the Look itself is live, Change 295).
    @ObservationIgnored private let launchDefaults: Set<LabsFlag>
    /// This run is a Classic run (Change 222): only `-labs` turns a new screen on.
    @ObservationIgnored public let isClassicRun: Bool
    /// Bumped on every change, so readers of `isOn` are invalidated.
    private var revision = 0

    public init(defaults: any KeyValueStore, launch: DebugLaunch) {
        self.defaults = defaults
        #if DEBUG
        let raw = launch.string(.labs) ?? ""
        self.launchOn = Set(raw.split(separator: ",").compactMap { LabsFlag(rawValue: $0.trimmingCharacters(in: .whitespaces)) })
        #else
        self.launchOn = []
        #endif
        self.isClassicRun = LabsLook(defaults: defaults).isClassic
        self.launchDefaults = launch.bool(.themeSafeMode) ? [] : LabsFlag.defaultOn
    }

    public func isOn(_ flag: LabsFlag) -> Bool {
        _ = revision
        if launchOn.contains(flag) { return true }
        return !isClassicRun && resolved(flag, defaults: launchDefaults)
    }

    /// The rider (or this run's `-labs`) turned it on, as opposed to its default: QA recipes that pin a board need this.
    public func isChosenOn(_ flag: LabsFlag) -> Bool {
        _ = revision
        return launchOn.contains(flag) || (!isClassicRun && stored.contains(flag))
    }

    /// Whether `flag` will be on at a launch with Classic chosen or not, from the rider's saved choices (no launch
    /// arguments, no safe mode): what Settings › Look shows for the next launch. Classic: off.
    public func onAtLaunch(_ flag: LabsFlag, classic: Bool) -> Bool {
        _ = revision
        return !classic && resolved(flag, defaults: LabsFlag.defaultOn)
    }

    private func resolved(_ flag: LabsFlag, defaults: Set<LabsFlag>) -> Bool {
        if stored.contains(flag) { return true }
        if storedOff.contains(flag) { return false }
        return defaults.contains(flag)
    }

    /// Set by the launch argument for this run (not saved).
    public func isForcedOn(_ flag: LabsFlag) -> Bool { launchOn.contains(flag) }

    /// Saves the rider's choice: on goes in `labs.flags` (as build 30), off in `labs.flags.off.v1`; each leaves the other.
    public func set(_ flag: LabsFlag, on: Bool) {
        // R279: only this flag's entry moves; flags this build does not know (a newer build's, an old one's) stay in their list.
        let raw = flag.rawValue
        var onRaw = Self.rawList(defaults, Self.key).filter { $0 != raw }
        var offRaw = Self.rawList(defaults, Self.offKey).filter { $0 != raw }
        if on { onRaw.append(raw) } else { offRaw.append(raw) }
        defaults.set(Set(onRaw).sorted(), forKey: Self.key)
        defaults.set(Set(offRaw).sorted(), forKey: Self.offKey)
        revision += 1
    }

    private var stored: Set<LabsFlag> { Self.flags(defaults, Self.key) }
    private var storedOff: Set<LabsFlag> { Self.flags(defaults, Self.offKey) }

    /// `stringArray` is nil for a value that isn't an array of strings (a corrupt list): read as empty.
    private static func flags(_ defaults: any KeyValueStore, _ key: String) -> Set<LabsFlag> {
        Set(rawList(defaults, key).compactMap(LabsFlag.init(rawValue:)))
    }

    private static func rawList(_ defaults: any KeyValueStore, _ key: String) -> [String] {
        defaults.stringArray(forKey: key) ?? []
    }
}
