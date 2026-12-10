@testable import Domain
@testable import Application
@testable import Device
import Foundation
import Testing
import TestSupport

// R277 (P1, QA safety, 16 Oct lifecycle audit): `-qa.commute.*` launch overrides covered only Home, Work and the two
// routes; a flip (manualDirection), a detour, a pin, "evening reverses" and the build-10 migration flag were still
// written to JB's real prefs during QA runs. A QA commute session now reads and writes a scratch copy of the commute
// keys: nothing it does reaches the rider's prefs.
@Suite("A QA commute session never writes the rider's prefs (R277)")
struct QACommuteScratchR277Tests {
    private func fresh() -> (UserDefaults, String) {
        let name = "QACommuteScratchR277Tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defaults.removePersistentDomain(forName: name)
        return (defaults, name)
    }

    private func commuteKeys(_ d: UserDefaults) -> [String: String] {
        d.dictionaryRepresentation().filter { $0.key.hasPrefix("commute.") }.mapValues { "\($0)" }
    }

    @Test func testQASessionNeverWritesAnyCommuteKey() {
        let (real, _) = fresh()
        let (_, scratchName) = fresh()
        real.set(#"{"id":"490010146N","name":"Nadine Street"}"#, forKey: "commute.home")
        real.set(true, forKey: "commute.eveningReverses")
        real.set(true, forKey: "commute.build10Migrated")
        let before = commuteKeys(real)

        let store = SavedPrefs.commuteStore(for: real, qaSession: true, scratchSuite: scratchName)
        #expect(store !== real, "a QA session must not get the rider's store")
        #expect(store.string(forKey: "commute.home") == real.string(forKey: "commute.home"), "it starts from the rider's values")

        // Everything CommuteStore writes during a QA run.
        store.set("evening", forKey: "commute.manualDirection")
        store.set(Date(), forKey: "commute.manualSetAt")
        store.set(false, forKey: "commute.eveningReverses")
        #expect(SavedPrefs.write(["origin": "A"], key: "commute.detour", in: store))
        #expect(SavedPrefs.write(["oneOff": true], key: "commute.pinned", in: store))
        #expect(SavedPrefs.write(["legs": [String]()], key: "commute.morningRoute", in: store))
        #expect(SavedPrefs.write(Station(id: "CTN", name: "Charlton"), key: "commute.work", in: store))
        store.removeObject(forKey: "commute.home")
        _ = SavedPrefs.shouldRunBuild10Migration(in: store)

        #expect(commuteKeys(real) == before, "JB's prefs are exactly as they were")
    }

    @Test func eachQALaunchStartsFromTheRidersValuesAgain() {
        let (real, _) = fresh()
        let (_, scratchName) = fresh()
        real.set(true, forKey: "commute.eveningReverses")
        let first = SavedPrefs.commuteStore(for: real, qaSession: true, scratchSuite: scratchName)
        first.set(false, forKey: "commute.eveningReverses")
        first.set("evening", forKey: "commute.manualDirection")
        let second = SavedPrefs.commuteStore(for: real, qaSession: true, scratchSuite: scratchName)
        #expect(second.bool(forKey: "commute.eveningReverses"), "the last QA run's flip is gone")
        #expect(second.object(forKey: "commute.manualDirection") == nil)
    }

    @Test func aNormalLaunchUsesTheRidersStore() {
        let (real, _) = fresh()
        #expect(SavedPrefs.commuteStore(for: real, qaSession: false) === real)
    }

    /// Review: lanes that avoid the commute overrides (`-qaHour 18`, `-labs`, `-qaBoardId`) still flipped and pinned on
    /// JB's prefs: any QA launch argument makes a QA session. A launch from the home screen (no arguments, or only the
    /// system's own) does not.
    @Test func anyQALaunchArgumentMakesAQASession() {
        #expect(DebugLaunch(arguments: ["app", "-qa.commute.home", "e30="]).isQASession)
        #expect(DebugLaunch(arguments: ["app", "-qaTab", "commute", "-qaHour", "18"]).isQASession)
        #expect(DebugLaunch(arguments: ["app", "-labs", "newBoard,newTrip"]).isQASession)
        #expect(DebugLaunch(arguments: ["app", "-qaBoardId", "HUBLBG"]).isQASession)
        #expect(DebugLaunch(arguments: ["app", "-now", "2026-10-25T01:30:00Z"]).isQASession)
        #expect(!DebugLaunch(arguments: ["app"]).isQASession)
        #expect(!DebugLaunch(arguments: ["app", "-NSDocumentRevisionsDebugMode", "YES", "-AppleLanguages", "(en)"]).isQASession)
        #expect(DebugLaunch(arguments: ["app", "-qaHour", "18", "-qaResume"]).resumesQASession)
        #expect(!DebugLaunch(arguments: ["app", "-qaHour", "18"]).resumesQASession)
    }

    /// Review: the protocol's "app killed mid-leg" relaunches the same run; with `-qaResume` it keeps what the run did.
    @Test func aResumedQARunKeepsItsScratch() {
        let (real, _) = fresh()
        let (_, scratchName) = fresh()
        real.set(true, forKey: "commute.eveningReverses")
        let first = SavedPrefs.commuteStore(for: real, qaSession: true, scratchSuite: scratchName)
        first.set("evening", forKey: "commute.manualDirection")
        let resumed = SavedPrefs.commuteStore(for: real, qaSession: true, resume: true, scratchSuite: scratchName)
        #expect(resumed.string(forKey: "commute.manualDirection") == "evening", "the run's flip survives the relaunch")
        #expect(real.object(forKey: "commute.manualDirection") == nil)
        let (_, emptyName) = fresh()
        let resumedFresh = SavedPrefs.commuteStore(for: real, qaSession: true, resume: true, scratchSuite: emptyName)
        #expect(resumedFresh.bool(forKey: "commute.eveningReverses"), "a resume with no scratch yet starts from the rider's values")
    }

    /// Review: a QA run's station, route, period and appearance changes (AppSettings) never reach the rider's prefs.
    @Test func aQASessionNeverWritesTheRidersSettings() {
        let (real, realName) = fresh()
        let (_, scratchName) = fresh()
        real.set("910GWOLWXR", forKey: "lastStation.id")
        real.set("morning", forKey: "route.commutePeriod")
        real.set(110.0, forKey: "appearance.textScale")
        let before = real.persistentDomain(forName: realName)?.mapValues { "\($0)" }
        let store = SavedPrefs.settingsStore(for: real, domain: realName, qaSession: true, scratchSuite: scratchName)
        #expect(store !== real)
        #expect(store.string(forKey: "lastStation.id") == "910GWOLWXR" && store.double(forKey: "appearance.textScale") == 110)
        store.set("940GZZLUKNG", forKey: "lastStation.id")
        store.set("evening", forKey: "route.commutePeriod")
        store.set("910GCHARLTN", forKey: "route.destination.id")
        store.removeObject(forKey: "appearance.textScale")
        #expect(real.persistentDomain(forName: realName)?.mapValues { "\($0)" } == before, "the rider's settings are as they were")
        #expect(SavedPrefs.settingsStore(for: real, domain: realName, qaSession: false) === real)
    }

    /// CommuteStore is in the app target (not compiled by `swift test`): it must take its store through the rule, and
    /// read and write only that store in its init (the parameter would be the rider's prefs).
    @Test func theAppsCommuteStoreUsesTheScratchInAQASession() throws {
        // R-INT (10 Dec): v4 applied the scratch rule inside the stores' inits; LC Next applies it where the stores are
        // built, the composition root, and the stores take the store they are given (they read no process state).
        let scene = try SourceTree.read("LondonCommuterScene.swift")
        #expect(scene.contains("commute = CommuteStore(defaults: SavedPrefs.commuteStore(for: standard, qaSession: launch.isQASession,"))
        #expect(scene.contains("settings = AppSettings(defaults: SavedPrefs.settingsStore(for: standard,"), "AppSettings takes its store through the rule")
        let debug = try #require(scene.range(of: "#if DEBUG\n        // R277"), "the scratch rule is the DEBUG branch")
        #expect(scene[debug.upperBound...].contains("#else\n        settings = AppSettings(defaults: standard)"), "release builds use the real store")
        for file in ["Commute.swift", "AppSettings.swift"] {
            #expect(!(try SourceTree.read(file)).contains("DebugLaunch.current"), "\(file) reads no process state")
        }
    }

    // Change 244 (D4): a QA launch that opened a board wrote find.recentStations into JB's real prefs.
    @Test func aQASessionNeverWritesTheRidersRecentStations() {
        let (real, realName) = fresh()
        let (_, scratchName) = fresh()
        let before = real.dictionaryRepresentation().mapValues { "\($0)" }
        let qa = RecentStations.session(defaults: real, domain: realName, qaSession: true, scratchSuite: scratchName)
        qa.record(Station(id: "HUBHBN", name: "Holborn"))
        #expect(qa.load().first?.id == "HUBHBN", "the run still sees what it recorded")
        #expect(real.dictionaryRepresentation().mapValues { "\($0)" } == before, "the rider's prefs are untouched")
        #expect(RecentStations(defaults: real).load().isEmpty)
    }

    @Test func aQASessionStartsFromTheRidersRecents() {
        let (real, realName) = fresh()
        let (_, scratchName) = fresh()
        RecentStations(defaults: real).record(Station(id: "HUBBAN", name: "Bank"))
        let qa = RecentStations.session(defaults: real, domain: realName, qaSession: true, scratchSuite: scratchName)
        #expect(qa.load().map(\.id) == ["HUBBAN"])
    }

    @Test func aNormalSessionKeepsItsRecentsInTheRidersPrefs() {
        let (real, _) = fresh()
        let normal = RecentStations.session(defaults: real, domain: "none", qaSession: false)
        normal.record(Station(id: "HUBBAN", name: "Bank"))
        #expect(RecentStations(defaults: real).load().first?.id == "HUBBAN")
    }

    // Change 247 (D4b): the recheck on build c87a597f still saw find.recentStations in JB's real prefs after a QA launch:
    // Change 244 wired the rule into the legacy search, but the new Find and Near me stores took `.standard`.
    @Test func noAppFileRecordsRecentsThroughTheRealDefaults() throws {
        let files = try SourceTree.appTargetSwiftFiles()
        #expect(!files.isEmpty, "the app sources were found")
        for file in files {
            let source = try String(contentsOf: file, encoding: .utf8)
            #expect(!source.contains("RecentStations.standard"), "\(file.lastPathComponent) records recents through the real defaults")
            #expect(!source.contains("recents: .standard"), "\(file.lastPathComponent) records recents through the real defaults")
        }
        let content = try SourceTree.read("ContentView.swift")
        // R-INT (10 Dec): the session's recents are made once by the composition root and read through AppAmbient.
        #expect(try SourceTree.read("LondonCommuterScene.swift").contains("AppAmbient.recents = RecentStations.session(qaSession: launch.isQASession)"))
        let wired = content.components(separatedBy: "recents: AppAmbient.recents").count - 1
        #expect(wired == 2, "the Find sheet and the Near me tab both take the session's recents")
    }
}
