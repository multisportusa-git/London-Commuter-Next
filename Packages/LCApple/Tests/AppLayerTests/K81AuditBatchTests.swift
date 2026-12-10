@testable import Presentation
@testable import Application
@testable import Domain
@testable import Device
@testable import LookFeature
@testable import Composition
@testable import CommuterThemes
import CoreLocation
import Foundation
import SwiftUI
import Testing
import TestSupport
@testable import ThemeConvoy

// K81 audit batch (M0 click-through pairs 1-6, audit of 24 Oct 2026): U-2 tab-bar clearance, U-3 banner place vs resolver,
// U-4 official colours at Standard, U-5 grounds, U-6 landing in QA launches, PREF-3 period rule, PREF-4 QA writes never reach
// the rider's prefs, OBS-2 the End-trip question in view. Each suite names its failure modes; each test failed first (the red
// run, filtered to `K81Audit`, is quoted in the PR). The app target is not compiled by `swift test`, so a fix there is also
// checked at source level (the pattern of Changes 201/203) and compiled by the app build.

private enum Source {
    /// v4 named a path under `ios/CommuterKit/` or `ios/<app folder>/`; LC Next finds the file by name (`SourceTree`).
    static func read(_ path: String) throws -> String {
        try SourceTree.read((path as NSString).lastPathComponent)
    }

    /// v4's `Sources` (the kit) is every package layer; v4's `../LondonCommuter` is the app target layers.
    static func lines(under folder: String) throws -> [(file: String, line: String)] {
        let files = folder == "Sources" ? try SourceTree.kitSwiftFiles() : try SourceTree.appTargetSwiftFiles()
        var out: [(String, String)] = []
        for url in files {
            guard let text = try? String(contentsOf: url, encoding: .utf8) else { continue }
            for line in text.components(separatedBy: "\n") { out.append((url.lastPathComponent, line)) }
        }
        return out
    }
}

private func fresh(_ tag: String = "k81") throws -> (UserDefaults, String) {
    let name = "\(tag)-\(UUID().uuidString)"
    let d = try #require(UserDefaults(suiteName: name))
    d.removePersistentDomain(forName: name)
    return (d, name)
}

private func args(_ a: String...) -> DebugLaunch { DebugLaunch(arguments: ["app"] + a) }

// MARK: - U-2

/// F1 the last row of a tab's page scrolls under the floating glass bar, text showing through (Commute "Next departures",
/// Board, Platform, trip, find)  F2 the margin is smaller at accessibility sizes, where the bar's labels grow  F3 a
/// scroll host applies the number (a number nobody applies fixes nothing).
@Suite("K81Audit U-2: scroll hosts clear the floating tab bar")
struct K81AuditU2Tests {
    @Test("F1/F2: the clearance clears the bar at every text size and never shrinks as the text grows")
    func clearance() {
        var last: CGFloat = 0
        for size in [DynamicTypeSize.xSmall, .large, .xxxLarge, .accessibility1, .accessibility3, .accessibility5] {
            let c = ChassisScrollLayout.floatingBarClearance(size)
            #expect(c >= 96, "the last row must clear the tab bar at \(size)")
            #expect(c >= last, "no smaller at \(size) than at the size below")
            last = c
        }
    }

    @Test("F3: ChassisScroll and the Board's fallback list apply it as a bottom content margin")
    func hostsApplyIt() throws {
        let margin = ".contentMargins(.bottom, ChassisScrollLayout.bottomMargin(barShown: floatingBar, typeSize), for: .scrollContent)"
        #expect(try Source.read("Sources/CommuterChassis/Theme/ScreenHosts.swift").contains(margin))
        #expect(try Source.read("Sources/CommuterChassis/Board/BoardChassisView.swift").contains(margin))
    }
}

// MARK: - U-3

/// F1 the banner says "at home" (the first of Home, Work within 1.5 km) while the card says "You're near work" (the nearer of
/// the two) when the two places are close: a wrong answer shown as right  F2 a fix near neither names no place  F3 no fix
/// names no place  F4 the banner reads the same rule the resolver does.
@Suite("K81Audit U-3: the banner's place agrees with the commute's reason")
struct K81AuditU3Tests {
    // 1.39 km apart along a parallel: a fix between them is within 1.5 km of both.
    let home = Station(id: "H", name: "Home Place", lat: 51.4800, lon: 0.0000)
    let work = Station(id: "W", name: "Work Place", lat: 51.4800, lon: 0.0200)
    private func fix(_ lon: Double, accuracy: Double = 10) -> LocationFix {
        LocationFix(coordinate: .init(latitude: 51.4800, longitude: lon), altitude: 0, horizontalAccuracy: accuracy, verticalAccuracy: -1, timestamp: Date())
    }

    @Test("F1: within 1.5 km of both, the nearer one is named, and the resolver says the same")
    func nearerOfTwoWins() throws {
        let f = fix(0.0130)                                  // 0.90 km from Home, 0.49 km from Work
        let place = try #require(CommuteResolver.nearestPlace(location: f, home: home, work: work))
        #expect(!place.isHome && place.station.id == "W")
        let r = CommuteResolver.resolve(now: Date(), location: f, home: home, work: work)
        #expect(r.direction == .toHome && r.reason == "You're near work", "the card reads 'near work' for the same fix")
    }

    @Test("F1: the same, nearer Home")
    func nearerHome() throws {
        let f = fix(0.0060)
        let place = try #require(CommuteResolver.nearestPlace(location: f, home: home, work: work))
        #expect(place.isHome)
        #expect(CommuteResolver.resolve(now: Date(), location: f, home: home, work: work).reason == "You're near home")
    }

    @Test("F1: along the whole line the banner and the resolver never name different ends")
    func neverDisagrees() {
        var lon = -0.0100
        while lon <= 0.0300 {
            let f = fix(lon)
            let r = CommuteResolver.resolve(now: Date(), location: f, home: home, work: work)
            if r.byLocation, let place = CommuteResolver.nearestPlace(location: f, home: home, work: work) {
                #expect(place.isHome == (r.direction == .toWork), "lon \(lon)")
            }
            lon += 0.0005
        }
    }

    @Test("F2/F3: near neither, or no fix: no place")
    func none() {
        #expect(CommuteResolver.nearestPlace(location: fix(0.5), home: home, work: work) == nil)
        #expect(CommuteResolver.nearestPlace(location: nil, home: home, work: work) == nil)
        #expect(CommuteResolver.nearestPlace(location: fix(0.0), home: nil, work: nil) == nil)
    }

    @Test("F4: the banner reads the shared rule")
    func bannerUsesIt() throws {
        let src = try Source.read("../LondonCommuter/ContentView.swift")
        #expect(src.contains("CommuteResolver.nearestPlace("))
        #expect(!src.contains("for (label, station) in [(\"at home\", commute.home), (\"at work\", commute.work)]"))
    }
}

// MARK: - U-4

/// F1 at the default (Standard) a bus badge and a rail operator pill take their official colour in every theme, Convoy's yellow
/// plate included  F2 at Theme colours (the rider's explicit choice) they do not  F3 an absent or unknown stored choice is
/// Standard (the default; JB 20 Oct), so a QA toggle can only have set 'theme'  F4 no official colour is ever drawn plain on a
/// plate it cannot be read against.
@Suite("K81Audit U-4: official colours follow the Standard rule")
@MainActor
struct K81AuditU4Tests {
    private static let red = Color(red: 0.86, green: 0.14, blue: 0.12)

    @Test("F1/F2: the resolver gives the official colour only at Standard")
    func standardVersusTheme() {
        let red = Self.red
        let source: ChassisLineColour = { _, _ in red }
        #expect(ChassisOfficial.colour(source: source, glyphs: .standard, mode: .bus, lineID: "380", lineName: "380") != nil)
        #expect(ChassisOfficial.colour(source: source, glyphs: .theme, mode: .bus, lineID: "380", lineName: "380") == nil)
    }

    @Test("F1/F4: on Convoy's yellow Action plate an official bus red is framed or filled, never drawn plain")
    func convoyPlate() {
        let red = Self.red
        for scheme in [ColorScheme.light, .dark] {
            let colors = ThemeConvoy.theme.drawnTokens(scheme, solid: nil, reduceMotion: false, appearance: .system).colors
            #expect(CommuterBadgeStyle.resolve(official: red, ground: colors.surfaceRaised, solid: false) != .plain, "\(scheme)")
            #expect(CommuterBadgeStyle.resolve(official: red, ground: colors.surfaceRaised, solid: false, words: true) != .plain, "\(scheme)")
        }
    }

    @Test("F3: an absent, unknown or mistyped stored glyph choice reads as Standard")
    func defaultsToStandard() throws {
        let (d, _) = try fresh()
        #expect(GlyphColourStore(defaults: d).read() == .standard)
        d.set("sparkly", forKey: GlyphColourStore.key)
        #expect(GlyphColourStore(defaults: d).read() == .standard)
        d.set(7, forKey: GlyphColourStore.key)
        #expect(GlyphColourStore(defaults: d).read() == .standard)
        d.set("theme", forKey: GlyphColourStore.key)
        #expect(GlyphColourStore(defaults: d).read() == .theme, "an explicit choice is kept")
    }
}

// MARK: - U-5

/// F1 Near me's list rows are the look's own card surface (Convoy: white cards on cream, by design), never the system's cell
/// colour: the audit's "white on a cream page" is the card, not a mismatch  F2 a legacy page (Choose journey, Find a Station) draws on the look's own ground, the one the new screens use.
@Suite("K81Audit U-5: one ground per look")
@MainActor
struct K81AuditU5Tests {
    @Test("F1: Near me's saved and nearby rows take the look's surface token (green from the start: the finding is by design)")
    func nearMeRowsAreTheLooksCards() throws {
        let src = try Source.read("Sources/CommuterChassis/NearMe/NearMeCardView.swift")
        #expect(src.components(separatedBy: ".listRowBackground(colors.surface)").count - 1 >= 2)
    }

    @Test("F2: a legacy page's ground is the look's background at Convoy, day and night")
    func legacyGroundIsTheLooks() {
        for scheme in [ColorScheme.light, .dark] {
            let look = Look(theme: ThemeConvoy.theme, template: .commuter, glyphColours: .standard)
            let page = look.screenColours(choice: .system, scheme: scheme)
            let tokens = ThemeConvoy.theme.drawnTokens(scheme, solid: nil, reduceMotion: false, appearance: .system).colors
            #expect(page.background == tokens.background, "\(scheme)")
            #expect(page.surface == tokens.surface, "\(scheme)")
        }
    }
}

// MARK: - U-6

/// F1 a QA launch with `-template` / `-theme` / `-labs` / `-now` / `-replay` and no `-qaTab` opened on the landing page (it
/// only hid for a `-qa` prefix), covering where the QA run meant to be  F2 a launch from the home screen still opens on it
/// (JB's Q4: once per cold launch)  F3 a QA run can still ask for it  F4 any `-qa<anything>` argument is a QA session, so its
/// writes go to the scratch.
@Suite("K81Audit U-6: the landing page and QA launches")
struct K81AuditU6Tests {
    @Test("F2: a plain launch shows the landing page")
    func plain() {
        #expect(LandingRules.showsOnLaunch(args()))
        #expect(LandingRules.showsOnLaunch(args("-NSDocumentRevisionsDebugMode", "YES", "-AppleLanguages", "(en)")))
    }

    @Test("F1: every QA launch goes straight to the tabs", arguments: [
        ["-template", "line", "-theme", "wayfinder"], ["-theme", "convoy"], ["-labs", "newTrip"], ["-now", "2026-10-25T01:30:00Z"],
        ["-replay", "/x"], ["-themeLab"], ["-qaTab", "commute"], ["-qaSomethingNew", "1"], ["-qaTripPhase", "onBoard"],
    ])
    func qaLaunch(_ a: [String]) {
        #expect(!LandingRules.showsOnLaunch(DebugLaunch(arguments: ["app"] + a)))
    }

    @Test("F3: -qaLanding asks for it, with or without other arguments")
    func asked() {
        #expect(LandingRules.showsOnLaunch(args("-qaLanding")))
        #expect(LandingRules.showsOnLaunch(args("-template", "line", "-theme", "obsidian", "-qaLanding")))
        #expect(!LandingRules.showsOnLaunch(args("-qaLanding", "NO", "-template", "line")))
    }

    @Test("F4: an unlisted -qa argument still makes a QA session")
    func unlisted() {
        #expect(args("-qaSomethingNew", "1").isQASession)
        #expect(!args("-quality", "high").isQASession)
    }

    @Test("F1: the app root asks the rule, not its own prefix test")
    func appUsesTheRule() throws {
        let src = try Source.read("../LondonCommuter/LondonCommuterApp.swift")
        // R-INT (10 Dec): v4's singleton read became the composition-set AppAmbient value (T6); same intent, new wiring.
        #expect(src.contains("LandingRules.showsOnLaunch(AppAmbient.launch)"))
        #expect(src.contains("AppAmbient.launch = launch") && src.contains("let launch = DebugLaunch.current"), "the launch is the process's")
        #expect(!src.contains("hasPrefix(\"-qa\") || [\"-themeLab\""))
    }
}

// MARK: - PREF-3

/// F1 `route.commutePeriod` flipped to evening at 11:27 on a plain launch with no explanation: it is the app's own rule
/// (the Board follows the Commute's direction; near Work the commute is the way home, whatever the clock says)  F2 with no
/// usable fix the clock decides and it is morning  F3 the Board follows through one rule, not a second copy.
@Suite("K81Audit PREF-3: the period the Board follows is the direction's")
struct K81AuditPref3Tests {
    let home = Station(id: "CTN", name: "Charlton", lat: 51.4866, lon: 0.0314)
    let work = Station(id: "NS", name: "Nadine Street", lat: 51.4915, lon: 0.0647)
    /// Saturday 24 Oct 2026, 11:27 BST.
    var elevenTwentySeven: Date { Clock(fixed: Date(timeIntervalSince1970: 1_792_837_620), hourOverride: 11).now() }
    private func fix(_ lat: Double, _ lon: Double) -> LocationFix {
        LocationFix(coordinate: .init(latitude: lat, longitude: lon), altitude: 0, horizontalAccuracy: 20, verticalAccuracy: -1, timestamp: Date())
    }

    @Test("F1: at 11:27 near Work the commute is the way home, so the period written is evening")
    func nearWorkAtMidMorning() {
        let r = CommuteResolver.resolve(now: elevenTwentySeven, location: fix(51.4916, 0.0646), home: home, work: work)
        #expect(r.direction == .toHome && r.byLocation)
        #expect(CommuteChoice.boardPeriodName(for: r.direction) == "evening")
    }

    @Test("F2: at 11:27 with no usable fix the clock says the way in, so the period is morning")
    func noFixAtMidMorning() {
        let r = CommuteResolver.resolve(now: elevenTwentySeven, location: nil, home: home, work: work)
        #expect(r.direction == .toWork && !r.byLocation)
        #expect(CommuteChoice.boardPeriodName(for: r.direction) == "morning")
    }

    @Test("F3: the app writes the period through the rule")
    func appUsesTheRule() throws {
        let src = try Source.read("../LondonCommuter/ContentView.swift")
        #expect(src.contains("CommutePeriod(rawValue: CommuteChoice.boardPeriodName(for: direction))"))
        #expect(!src.contains("settings.commutePeriod = direction == .toWork ? .morning : .evening"))
    }
}

// MARK: - PREF-4

/// F1 a QA launch's non-commute prefs (glyph colour, the saved Look, the Labs flags, the notice choices) were written to the
/// rider's own prefs: a QA toggle left glyph colour 'theme' and the Labs flags off on JB's phone  F2 a scratch that cannot
/// open fell back to the rider's own store  F3 the stores take the QA-safe prefs by default  F4 no app source writes the
/// route or commute keys through the standard defaults.
@Suite("K81Audit PREF-4: a QA launch never writes the rider's prefs")
@MainActor
struct K81AuditPref4Tests {
    @Test("F1: a QA launch gets a scratch seeded from the rider's values; its writes stay there")
    func qaWritesStayInTheScratch() throws {
        let (real, realName) = try fresh("k81-real")
        let scratchName = "k81-scratch-\(UUID().uuidString)"
        defer { UserDefaults.standard.removePersistentDomain(forName: scratchName) }
        real.set("standard", forKey: GlyphColourStore.key)
        real.set(["newBoard"], forKey: LabsFlags.offKey)
        let qa = AppDefaults.resolve(launch: args("-template", "line", "-theme", "wayfinder"), defaults: real, domain: realName,
                                     scratchSuite: scratchName)
        #expect(qa.string(forKey: GlyphColourStore.key) == "standard", "seeded from the rider's values")
        GlyphColourStore(defaults: qa).write(.theme)
        qa.set(["newBoard", "newCommute", "newNearMe", "newTrip"], forKey: LabsFlags.offKey)
        NoticeChoices(defaults: qa).save(Data("x".utf8))
        LabsLook(defaults: qa).write(.init(template: "line", theme: "convoy"))
        #expect(real.string(forKey: GlyphColourStore.key) == "standard")
        #expect(real.stringArray(forKey: LabsFlags.offKey) == ["newBoard"])
        #expect(real.data(forKey: NoticeChoices.key) == nil)
        #expect(real.object(forKey: LabsLook.key) == nil)
    }

    @Test("F1: a launch from the home screen uses the rider's prefs themselves")
    func plainUsesTheRiders() throws {
        let (real, realName) = try fresh("k81-real")
        let d = AppDefaults.resolve(launch: args(), defaults: real, domain: realName, scratchSuite: "k81-unused")
        GlyphColourStore(defaults: d).write(.theme)
        #expect(real.string(forKey: GlyphColourStore.key) == "theme")
    }

    @Test("F1: -qaResume keeps the run's scratch")
    func resumeKeepsTheScratch() throws {
        let (real, realName) = try fresh("k81-real")
        let scratchName = "k81-scratch-\(UUID().uuidString)"
        defer { UserDefaults.standard.removePersistentDomain(forName: scratchName) }
        let first = AppDefaults.resolve(launch: args("-qaTab", "settings"), defaults: real, domain: realName, scratchSuite: scratchName)
        first.set("kept", forKey: "k81.marker")
        let again = AppDefaults.resolve(launch: args("-qaTab", "settings", "-qaResume", "1"), defaults: real, domain: realName, scratchSuite: scratchName)
        #expect(again.string(forKey: "k81.marker") == "kept")
        let reseeded = AppDefaults.resolve(launch: args("-qaTab", "settings"), defaults: real, domain: realName, scratchSuite: scratchName)
        #expect(reseeded.string(forKey: "k81.marker") == nil, "a new QA launch starts again from the rider's values")
    }

    @Test("F2: a scratch that cannot open is a throwaway store, never the rider's")
    func unopenableScratch() throws {
        let (real, realName) = try fresh("k81-real")
        real.set("kept", forKey: "commute.home")
        let commute = SavedPrefs.commuteStore(for: real, qaSession: true, scratchSuite: UserDefaults.globalDomain)
        commute.set("changed", forKey: "commute.home")
        commute.set(Date(), forKey: "commute.manualSetAt")
        #expect(real.string(forKey: "commute.home") == "kept")
        #expect(real.object(forKey: "commute.manualSetAt") == nil)
        let settings = SavedPrefs.settingsStore(for: real, domain: realName, qaSession: true, scratchSuite: UserDefaults.globalDomain)
        settings.set("evening", forKey: "route.commutePeriod")
        #expect(real.object(forKey: "route.commutePeriod") == nil)
    }

    @Test("F3: the stores default to the QA-safe prefs")
    func storesDefault() throws {
        // R-INT (10 Dec): v4 gave each store a QA-safe default (`AppDefaults.current`). LC Next's Application has no
        // defaults to read (KeyValueStore port, no default argument), so the caller must choose; every caller that builds
        // one for the app is the composition root (or Device's shared instance), and each passes the QA-safe store.
        for (file, needle) in [("GlyphColourStore.swift", "public init(defaults: any KeyValueStore)"),
                               ("LabsLook.swift", "public init(defaults: any KeyValueStore)"),
                               ("LabsFlags.swift", "public init(defaults: any KeyValueStore, launch: DebugLaunch)"),
                               ("NoticeChoices.swift", "public init(defaults: any KeyValueStore)")] {
            #expect(try Source.read(file).contains(needle), "\(file): no default store")
        }
        let scene = try Source.read("LondonCommuterScene.swift"), shared = try Source.read("Shared.swift"), services = try Source.read("AppServices.swift")
        #expect(scene.contains("LabsLook(defaults: AppDefaults.current)") && scene.contains("GlyphColourStore(defaults: AppDefaults.current)"))
        #expect(shared.contains("LabsFlags(defaults: AppDefaults.current, launch: .current)") && shared.contains("NoticeChoices(defaults: AppDefaults.current)"))
        #expect(services.contains("store: LabsLook(defaults: AppDefaults.current)") && services.contains("glyphStore: GlyphColourStore(defaults: AppDefaults.current)"))
        for (file, line) in try Source.lines(under: "Sources") + Source.lines(under: "../LondonCommuter")
            where ["GlyphColourStore(defaults:", "LabsLook(defaults:", "LabsFlags(defaults:", "NoticeChoices(defaults:"].contains(where: line.contains) {
            let t = line.trimmingCharacters(in: .whitespaces)
            if t.hasPrefix("//") || t.hasPrefix("///") || t.contains("defaults: defaults") { continue }   // a store passing its own on
            #expect(t.contains("AppDefaults.current"), "\(file) builds a store on another store: \(t)")
        }
    }

    @Test("F4: only these app files use the standard defaults, and none of them touches a route or commute key")
    func standardDefaultsLedger() throws {
        let allowed: Set<String> = ["RideRecorder.swift", "LandingPage.swift", "CommuteRoutes.swift", "NearbyView.swift",
                                    "PhoneConnectivityManager.swift", "SavedPrefs.swift", "RecentStations.swift", "NearbyCacheStore.swift",
                                    "NoticeChoices.swift", "LabsLook.swift", "LabsFlags.swift", "GlyphColourStore.swift", "AppDefaults.swift",
                                    "AppSettings.swift", "Commute.swift",
                                    // R-INT (10 Dec): LC Next files that name the standard defaults. The composition root
                                    // picks it once for the app (AppAmbient.standard; screens read that), Device's stores
                                    // are where v4's RecentStations / NearbyCacheStore `.standard` moved, and the Watch's
                                    // own cache (v4 LondonCommuterWatch, not scanned by v4) is the Watch app's defaults.
                                    "LondonCommuterScene.swift", "RecentStationsStores.swift", "Shared.swift", "AppGroupStore.swift"]
        for folder in ["Sources", "../LondonCommuter"] {
            for (file, line) in try Source.lines(under: folder) where line.contains("UserDefaults.standard") || line.contains("defaults: .standard") {
                let t = line.trimmingCharacters(in: .whitespaces)
                if t.hasPrefix("//") || t.hasPrefix("///") { continue }
                #expect(allowed.contains(file), "\(file) uses the standard defaults: \(t)")
                if file != "AppSettings.swift" && file != "Commute.swift" && file != "SavedPrefs.swift" {
                    #expect(!t.contains("\"route.") && !t.contains("\"commute."), "\(file): \(t)")
                }
            }
        }
    }
}

// MARK: - OBS-2

/// F1 at XL the inline "End this trip?" card sits below the service notices with "Keep tracking" below the fold until the
/// rider scrolls  F2 nothing is scrolled when the trip is not asking  F3 the host scrolls to the slot (a rule nobody applies
/// fixes nothing)  F4 every trip layout can be scrolled to it.
@Suite("K81Audit OBS-2: the End-trip question is brought into view")
@MainActor
struct K81AuditObs2Tests {
    @Test("F1: asking brings the tripNow slot into view")
    func asking() {
        let m = TripScreenModel.make(TripFixtures.make(.closeConfirm, now: Date(timeIntervalSince1970: 1_791_000_000)))
        #expect(m.now.question != nil)
        #expect(TripScrollTarget.slot(for: m) == .tripNow)
    }

    @Test("F2: a trip that is not asking scrolls nothing")
    func notAsking() {
        let m = TripScreenModel.make(TripFixtures.make(.onBoard, now: Date(timeIntervalSince1970: 1_791_000_000)))
        #expect(m.now.question == nil)
        #expect(TripScrollTarget.slot(for: m) == nil)
        #expect(TripScrollTarget.slot(for: TripScreenModel.make(nil)) == nil)
    }

    @Test("F3/F4: the scroll host reads the target and the trip layouts tag the slot")
    func hostsWireIt() throws {
        let hosts = try Source.read("Sources/CommuterChassis/Theme/ScreenHosts.swift")
        #expect(hosts.contains("ScrollViewReader"))
        #expect(hosts.contains("proxy.scrollTo("))
        let screen = try Source.read("Sources/CommuterChassis/Trip/TripScreen.swift")
        #expect(screen.contains("ChassisScroll(isStatic: staticLayout, bringIntoView: TripScrollTarget.slot(for: m))"))
        #expect(screen.contains(".id(slot)"))
        let chassis = try Source.read("Sources/CommuterChassis/Trip/TripChassisView.swift")
        #expect(chassis.contains("ChassisScroll(isStatic: staticLayout, bringIntoView: TripScrollTarget.slot(for: model))"))
        #expect(chassis.contains(".id(slot)"))
    }
}

// MARK: - Review fixes (PR #477, K82)

/// R1 two stores resolved on one scratch in one process wiped what the first wrote (AppSettings, then AppDefaults' first access)
/// R2 the tab-bar margin applied where no bar is drawn (trip cover, sheets)  R3 the banner named a place the card did not
/// (poor or ambiguous fix)  R4 a trip that opens already asking was not scrolled to the question.
@Suite("K81Audit review: shared scratch, bar margin, banner accuracy, first-appearance scroll")
@MainActor
struct K81AuditReviewTests {
    @Test("R1: a second resolve on the same scratch in one process keeps what the first wrote")
    func twoResolvesShareOneScratch() throws {
        let (real, realName) = try fresh("k81-real")
        let scratchName = "k81-scratch-\(UUID().uuidString)"
        defer { UserDefaults.standard.removePersistentDomain(forName: scratchName) }
        let a = SavedPrefs.settingsStore(for: real, domain: realName, qaSession: true, once: true, scratchSuite: scratchName)
        a.set("kept", forKey: "k81.marker")
        let b = AppDefaults.resolve(launch: args("-qaTab", "settings"), defaults: real, domain: realName, once: true, scratchSuite: scratchName)
        #expect(b.string(forKey: "k81.marker") == "kept", "AppSettings first, AppDefaults second")
        b.set("kept2", forKey: "k81.marker2")
        let c = SavedPrefs.settingsStore(for: real, domain: realName, qaSession: true, once: true, scratchSuite: scratchName)
        #expect(c.string(forKey: "k81.marker2") == "kept2", "and the other way round")
        #expect(c.string(forKey: "k81.marker") == "kept")
    }

    @Test("R2: no margin where no floating bar is drawn; the clearance where it is")
    func marginOnlyWithBar() {
        for size in [DynamicTypeSize.large, .accessibility3] {
            #expect(ChassisScrollLayout.bottomMargin(barShown: false, size) == 0)
            #expect(ChassisScrollLayout.bottomMargin(barShown: true, size) == ChassisScrollLayout.floatingBarClearance(size))
        }
    }

    @Test("R2: the hosts use it, the tabs say a bar is there, the sheets say none")
    func marginWired() throws {
        let hosts = try Source.read("Sources/CommuterChassis/Theme/ScreenHosts.swift")
        #expect(hosts.contains("ChassisScrollLayout.bottomMargin(barShown: floatingBar, typeSize)"))
        #expect(try Source.read("Sources/CommuterChassis/Board/BoardChassisView.swift").contains("ChassisScrollLayout.bottomMargin(barShown: floatingBar, typeSize)"))
        let content = try Source.read("../LondonCommuter/ContentView.swift")
        #expect(content.contains(".environment(\\.chassisFloatingBar, true)"))
        #expect(content.contains(".environment(\\.chassisFloatingBar, false)"))
    }

    private func at(_ lon: Double, accuracy: Double) -> LocationFix {
        LocationFix(coordinate: .init(latitude: 51.48, longitude: lon), altitude: 0, horizontalAccuracy: accuracy, verticalAccuracy: -1, timestamp: Date())
    }
    private let home = Station(id: "H", name: "Home Place", lat: 51.4800, lon: 0.0000)
    private let work = Station(id: "W", name: "Work Place", lat: 51.4800, lon: 0.0200)

    @Test("R3: a fix the resolver refuses (accuracy over 100 m, or the two ends too close to call) names no place")
    func bannerRespectsAccuracy() {
        #expect(CommuteResolver.nearestPlace(location: at(0.0060, accuracy: 10), home: home, work: work) != nil)
        #expect(CommuteResolver.nearestPlace(location: at(0.0060, accuracy: 250), home: home, work: work) == nil, "over 100 m")
        #expect(CommuteResolver.nearestPlace(location: at(0.0060, accuracy: -1), home: home, work: work) == nil, "invalid")
        // 0.0100 is the midpoint: the two distances differ by less than twice the accuracy.
        #expect(CommuteResolver.nearestPlace(location: at(0.0101, accuracy: 80), home: home, work: work) == nil, "ambiguous")
    }

    @Test("R4: the scroll host also scrolls when it first appears")
    func scrollsOnAppear() throws {
        let hosts = try Source.read("Sources/CommuterChassis/Theme/ScreenHosts.swift")
        #expect(hosts.contains(".onAppear"))
        #expect(hosts.contains("scrollToQuestion(proxy)"))
    }
}
