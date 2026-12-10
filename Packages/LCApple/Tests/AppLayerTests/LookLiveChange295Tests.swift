@testable import Presentation
@testable import Application
@testable import Domain
@testable import Device
@testable import LookFeature
@testable import Composition
@testable import TestSupport
@testable import CommuterThemes
import Foundation
import Testing
@testable import ThemeConvoy
@testable import ThemeGrid
@testable import ThemeWayfinder
@testable import ThemeWireframe

// Change 295 (J26 defect D1; JB, 22 Oct 12:2x: "DEFECT, NEED TO CORRECT"): a template or theme chosen in Settings › Look
// did not reach the Board and Commute tabs (or the trip screen) until the next launch, because the app drew a look worked
// out once per process (`AppLook.launch`). Now every Look save reloads `LiveLook`, which both windows draw through.
// Failure modes, each with its test below: K295-1 a pick does not reach the live look; K295-2 a change mid-ride drops the
// On board pill, the trip or its phase, or leaves the trip screen in the old look; K295-3 a pick while locked changes
// anything; K295-4 a rapid double change ends on the wrong pair or the store and the screens disagree; K295-5 an
// unreadable stored value traps or draws something other than Commuter × Wayfinder; K295-6 Classic chosen switches the
// screens mid-run (it waits for the next launch, and the footer says so); K295-7 `-template`/`-theme`/`-themeSafeMode`
// lose to a pick for the run; K295-8 the glyph colour choice still waits for the next launch; K295-9 the footer still
// says "next time you open the app" for a change that now applies at once.

@MainActor
private func fresh() throws -> UserDefaults {
    let name = "c295-live-\(UUID().uuidString)"
    let d = try #require(UserDefaults(suiteName: name))
    d.removePersistentDomain(forName: name)
    return d
}

private func args(_ a: String...) -> DebugLaunch { DebugLaunch(arguments: ["app"] + a) }

@MainActor
private func services(_ d: UserDefaults) -> AppServices {
    let labs = LabsFlags(defaults: d, launch: DebugLaunch(arguments: []))
    labs.set(.newTrip, on: true)
    let base = URL(string: "https://broker.test") ?? URL(fileURLWithPath: "/")
    return AppServices(endpoint: BrokerEndpoint(baseURL: base, apiKeyHeader: "X-Test", apiKey: "t"), labs: labs) { _ in
        TripSession(provider: ScriptedProvider(), now: { T.t0 }, location: FakeLocation(status: .denied), store: MemoryStore(), autoPoll: false, railNetwork: { RailNetwork.shared }, railCallsScheduler: GCDDeadlineScheduler(qos: .userInitiated))
    }
}

@Suite("A Look change applies live (Change 295)")
@MainActor
struct LookLiveChange295Tests {
    private static let entries = [ThemeEntry(ThemeWayfinder.theme, builtFor: [.commuter, .line]),
                                  ThemeEntry(ThemeWireframe.theme, builtFor: [.commuter, .line], qaOnly: true),
                                  ThemeEntry(ThemeConvoy.theme, builtFor: [.line]),
                                  ThemeEntry(ThemeGrid.theme, builtFor: [.line])]
    private var catalogue: LookCatalogue { LookCatalogue(entries: Self.entries, includeQA: true) }
    private let convoy = ThemeConvoy.theme.id
    private let grid = ThemeGrid.theme.id
    private let wayfinder = ThemeWayfinder.theme.id

    private func live(_ d: UserDefaults, _ a: DebugLaunch = args()) -> LiveLook {
        LiveLook(args: a, store: LabsLook(defaults: d), glyphStore: GlyphColourStore(defaults: d), entries: Self.entries)
    }

    private func model(_ d: UserDefaults, _ live: LiveLook?, _ a: DebugLaunch = args()) -> LookPickerModel {
        LookPickerModel(catalogue: catalogue, store: LabsLook(defaults: d), glyphStore: GlyphColourStore(defaults: d), args: a, live: live)
    }

    private func pair(_ l: LiveLook) -> String { "\(l.look.template.id.rawValue) × \(l.look.theme.id.rawValue)" }

    // MARK: K295-1 — a pick reaches the live look at once

    @Test func k295PickedTemplateAndThemeReachTheLiveLookAtOnce() throws {
        let d = try fresh()
        let l = live(d)
        #expect(l.look.template.id == .commuter && l.look.theme.id == wayfinder, "the default before any pick")
        let m = model(d, l)
        m.choose(template: .line)
        #expect(l.look.template.id == .line && l.look.theme.id == wayfinder, "the new template, no relaunch: \(pair(l))")
        m.choose(theme: convoy)
        #expect(l.look.template.id == .line && l.look.theme.id == convoy, "the new theme, no relaunch: \(pair(l))")
        #expect(l.changes == 2, "one redraw per real change")
    }

    @Test func k295AReloadToTheSameLookPublishesNothing() throws {
        let d = try fresh()
        let l = live(d)
        l.reload()
        l.reload()
        #expect(l.changes == 0, "nothing stored changed, so nothing redraws")
    }

    // MARK: K295-2 — mid-ride: the pill, the trip and its phase stay; the trip screen takes the new look

    @Test func k295ChangeMidRideKeepsThePillAndTheTripAndRedrawsTheTripScreen() async throws {
        let d = try fresh()
        let l = live(d)
        let w = TripRoot.wired(services: services(d), live: l, launch: args("-qaTripPhase", "onBoard")); let r = w.root
        await r.resumeOnce()
        r.closeTripScreen()
        let session = try #require(r.session as? FixtureTripSession)
        #expect(r.isPillShowing, "on board, trip screen closed: the pill shows")
        #expect(w.screenLook?.theme.id == wayfinder)

        model(d, l).choose(template: .line)
        model(d, l).choose(theme: grid)

        #expect(r.isPillShowing, "a Look change never drops the On board pill")
        #expect((r.session as? FixtureTripSession) === session, "the same trip session")
        #expect(r.session?.current?.phase == .onBoard, "still on board")
        #expect(w.screenLook?.template.id == .line && w.screenLook?.theme.id == grid, "the trip screen is drawn in the new look")
        #expect(r.send(.trip(.openTrip)) && r.showsTripScreen, "the pill still opens the trip")
    }

    // MARK: K295-3 — while locked, a pick changes nothing (the lock rule) and the lock holds

    @Test func k295APickWhileLockedChangesNothing() async throws {
        let d = try fresh()
        let l = live(d)
        let w = TripRoot.wired(services: services(d), live: l, launch: args("-qaTripPhase", "onBoard")); let r = w.root
        r.lock.lock()
        let m = model(d, l)
        m.choose(template: .line, locked: r.lock.state.isLocked)
        m.choose(glyphColours: .theme, locked: r.lock.state.isLocked)
        #expect(l.look.template.id == .commuter && l.look.glyphColours == .standard && l.changes == 0, "\(pair(l))")
        #expect(d.object(forKey: LabsLook.key) == nil, "nothing saved")
        #expect(r.lock.state.isLocked, "the lock still holds")
        #expect(w.screenLook?.template.id == .commuter)
    }

    // MARK: K295-4 — a rapid double change ends on the last pick, store and screens agreeing

    @Test func k295RapidDoubleChangeEndsOnTheLastPick() throws {
        let d = try fresh()
        let l = live(d)
        let m = model(d, l)
        m.choose(template: .line)
        m.choose(theme: grid)
        m.choose(theme: convoy)
        m.choose(template: .commuter)  // Convoy is not built for Commuter: the template's first theme (R329)
        m.choose(template: .line)
        m.choose(theme: grid)
        #expect(l.look.template.id == .line && l.look.theme.id == grid, "\(pair(l))")
        let saved = AppLook.make(args: args(), store: LabsLook(defaults: d), glyphStore: GlyphColourStore(defaults: d), entries: Self.entries)
        #expect(saved.template.id == l.look.template.id && saved.theme.id == l.look.theme.id, "the next launch draws what is on screen now")
        // A second picker (Settings opened again) reads and drives the same live look.
        model(d, l).choose(theme: convoy)
        #expect(l.look.theme.id == convoy)
    }

    // MARK: K295-5 — an unreadable stored value: Commuter × Wayfinder, no trap; a pick then applies

    @Test func k295UnreadableStoredValueDrawsTheDefaultThenAPickApplies() throws {
        for corrupt: Any in ["line", 42, ["template": 7], ["template": "line", "theme": 3], ["classic": 1]] {
            let d = try fresh()
            d.set(corrupt, forKey: LabsLook.key)
            let l = live(d)
            #expect(l.look.template.id == .commuter && l.look.theme.id == wayfinder, "corrupt \(corrupt): \(pair(l))")
            l.reload()
            #expect(l.look.template.id == .commuter && l.changes == 0, "corrupt \(corrupt): a reload keeps the default")
            model(d, l).choose(template: .line)
            #expect(l.look.template.id == .line, "corrupt \(corrupt): the pick applies at once")
        }
        // A value turning unreadable while the app runs (another build's write) falls back too, without a trap.
        let d = try fresh()
        let l = live(d)
        model(d, l).choose(template: .line)
        d.set(Data([0xFF]), forKey: LabsLook.key)
        l.reload()
        #expect(l.look.template.id == .commuter && l.look.theme.id == wayfinder, "\(pair(l))")
    }

    // MARK: K295-6 — Classic: the screens switch at the next launch, and the footer says exactly that

    @Test func k295ClassicChosenWaitsForTheNextLaunchAndSaysSo() throws {
        let d = try fresh()
        let flags = LabsFlags(defaults: d, launch: args())
        let l = live(d)
        let m = model(d, l)
        m.choose(template: .line)
        m.choose(template: LookCatalogue.classicID)
        #expect(flags.isOn(.newBoard) && !flags.isClassicRun, "this run keeps its new screens")
        #expect(l.look.template.id == .line, "the live look keeps the saved pair (any new screen Labs keeps on)")
        #expect(m.appliesLine(flags: flags) == "Classic starts next time you open the app.")
        m.choose(template: .line)
        #expect(m.appliesLine(flags: flags) == "Changes to template, theme and glyph colours apply at once.")

        // A Classic run: leaving Classic brings the new screens back at the next launch; the pick still reaches the live look.
        let c = try fresh()
        c.set(["classic": true], forKey: LabsLook.key)
        let classicFlags = LabsFlags(defaults: c, launch: args())
        let cl = live(c)
        let cm = model(c, cl)
        #expect(classicFlags.isClassicRun && cm.appliesLine(flags: classicFlags) == nil, "Classic in a Classic run: nothing waits")
        cm.choose(template: .line)
        #expect(classicFlags.isClassicRun && !classicFlags.isOn(.newBoard), "the original screens stay for this run")
        #expect(cm.appliesLine(flags: classicFlags) == "The new screens come back next time you open the app.")
        #expect(cl.look.template.id == .line)
    }

    // MARK: K295-7 — launch arguments still win for the run

    @Test func k295LaunchArgumentsStillWinForTheRun() throws {
        let d = try fresh()
        let l = live(d, args("-template", "line", "-theme", "grid"))
        let m = model(d, l, args("-template", "line", "-theme", "grid"))
        m.choose(template: .commuter)
        #expect(l.look.template.id == .line && l.look.theme.id == grid, "-template/-theme win for this run: \(pair(l))")
        #expect(LabsLook(defaults: d).template == "commuter", "the pick is saved for the next plain launch")

        let s = try fresh()
        let safe = live(s, args("-themeSafeMode"))
        model(s, safe, args("-themeSafeMode")).choose(template: .line)
        #expect(safe.look.theme.id == ThemeWireframe.theme.id && safe.look.template.id == .commuter, "safe mode keeps Wireframe")
    }

    // MARK: K295-8 — the glyph colour choice applies at once

    @Test func k295GlyphColourChoiceAppliesAtOnce() throws {
        let d = try fresh()
        let l = live(d)
        model(d, l).choose(glyphColours: .theme)
        #expect(l.look.glyphColours == .theme)
        model(d, l).choose(glyphColours: .standard)
        #expect(l.look.glyphColours == .standard && l.changes == 2)
    }

    // MARK: K295-9 — the footer no longer says "next time" for what applies at once

    @Test func k295FooterSaysChangesApplyAtOnce() throws {
        let d = try fresh()
        let m = model(d, live(d))
        let flags = LabsFlags(defaults: d, launch: args())
        #expect(m.appliesLine(flags: flags) == "Changes to template, theme and glyph colours apply at once.")
        let glyphFooter = CopyKey.lookGlyphFooter.text()
        #expect(!glyphFooter.contains("next time"), "glyph colours apply at once: \(glyphFooter)")
    }

    /// Review P3-2: in a safe-mode run the pick does not apply to this run, so the footer must not say it does.
    @Test func k295FooterDoesNotPromiseAtOnceInSafeMode() throws {
        let d = try fresh()
        let safe = args("-themeSafeMode")
        let m = model(d, live(d, safe), safe)
        let flags = LabsFlags(defaults: d, launch: safe)
        #expect(m.safeMode)
        #expect(m.appliesLine(flags: flags) == nil, "only the safe-mode line shows: \(String(describing: m.appliesLine(flags: flags)))")
    }

    /// Review P2-3 (with #449): the Palette lock note follows the live theme after a pick, not the launch theme.
    @Test func k295PaletteNoteFollowsTheLiveTheme() throws {
        let d = try fresh()
        let l = live(d)
        let m = model(d, l)
        m.choose(template: .line)
        m.choose(theme: convoy)
        #expect(l.look.theme.id == convoy && l.look.theme.paletteNote != nil, "Convoy keeps its own colours: \(pair(l))")
        m.choose(theme: wayfinder)
        #expect(l.look.theme.id == wayfinder && l.look.theme.paletteNote == nil, "Wayfinder has no note: \(pair(l))")
    }
}
