@testable import TestSupport
@testable import Presentation
@testable import Application
@testable import Domain
@testable import Device
@testable import LookFeature
@testable import Composition
import CommuterThemes
import Foundation
import SwiftUI
import Testing
@testable import TemplateLine
import ThemeWayfinder
import ThemeWireframe

// P1 (Line x Wayfinder): the board, platform and find screens, slot presence on every screen, the lock, High Contrast
// and Reduce Motion, Line x Wireframe's field names, the Copy words, and Theme Lab. Each ran first against a stub
// renderer that returns EmptyView and failed (presentation brief section 6).

@Suite("Line: every slot the Chassis built is drawn (slot presence)")
@MainActor
struct LineSlotPresenceTests {
    @Test(arguments: [LabFixture.f05, .f06, .f07, .f08, .f20])
    func boardDrawsEverySlotInBothThemes(_ f: LabFixture) {
        for (name, theme) in LineProbe.themes {
            for (tab, expanded) in [(BoardTab.departures, false), (.departures, true), (.platforms, false), (.arrivals, false)] {
                let m = LabData.model(f, now: LineProbe.now, tab: tab, expanded: expanded)
                let ctx = SlotContext(tokens: theme.tokens, send: { _ in })
                let built = Set(BoardScreen.slotViews(m, skins: theme.skins, ctx: ctx, now: LineProbe.now).slots)
                let d = LineProbe.draw(LineProbe.boardScreen(m), theme: theme)
                #expect(built.isSubset(of: d.slots), "\(f.rawValue) \(name) \(tab) expanded \(expanded): missing \(built.subtracting(d.slots).map(\.rawValue))")
                #expect(!LineProbe.isBlank(d.png))
            }
        }
    }

    @Test(arguments: [LabFixture.f05, .f06, .f08])
    func platformDrawsItsSlots(_ f: LabFixture) throws {
        let board = LabData.model(f, now: LineProbe.now, tab: .platforms)
        guard let screen = LineProbe.platformScreen(board) else { return }
        for (name, theme) in LineProbe.themes {
            let p = try #require(board.platformGroups.first.flatMap { board.platformView($0.platform.value) })
            let ctx = SlotContext(tokens: theme.tokens, send: { _ in })
            let built = Set(PlatformScreen.slotViews(p, board: board, skins: theme.skins, ctx: ctx, now: LineProbe.now).slots)
            let d = LineProbe.draw(screen, theme: theme)
            #expect(built.isSubset(of: d.slots), "\(f.rawValue) \(name): missing \(built.subtracting(d.slots).map(\.rawValue))")
            #expect(d.fields.contains(.platformNumber) || d.fields.contains(.title))
        }
    }

    @Test(arguments: FindKind.allCases)
    func findDrawsItsSlots(_ kind: FindKind) {
        let m = LabData.find(now: LineProbe.now, kind)
        for (name, theme) in LineProbe.themes {
            let ctx = SlotContext(tokens: theme.tokens, send: { _ in })
            let built = Set(FindBoardScreen.slotViews(m, skins: theme.skins, ctx: ctx).slots)
            let d = LineProbe.draw(LineProbe.findScreen(m), theme: theme)
            #expect(built.isSubset(of: d.slots), "\(kind) \(name): missing \(built.subtracting(d.slots).map(\.rawValue))")
            #expect(!LineProbe.isBlank(d.png))
        }
    }

    @Test(arguments: [nil] + TripFixture.allCases.map { Optional($0) })
    func tripDrawsEverySlotTheModelAsksFor(_ f: TripFixture?) {
        let m = LineProbe.trip(f)
        for (name, theme) in LineProbe.themes {
            let d = LineProbe.draw(LineProbe.tripScreen(m), theme: theme)
            #expect(Set(m.slots).isSubset(of: d.slots), "\(f?.rawValue ?? "none") \(name): missing \(Set(m.slots).subtracting(d.slots).map(\.rawValue))")
            #expect(!LineProbe.isBlank(d.png))
        }
    }

    @Test func theTripFieldsAreNamed() {
        let d = LineProbe.draw(LineProbe.tripScreen(LineProbe.trip(.onBoard)))
        for f: SlotField in [.instruction, .from, .line, .nextStop, .eta, .stopsLeft, .state, .time, .station] {
            #expect(d.fields.contains(f), "\(f.rawValue)")
        }
    }

    @Test func theBoardFieldsAreNamed() {
        let d = LineProbe.draw(LineProbe.boardScreen(LabData.model(.f05, now: LineProbe.now)))
        for f: SlotField in [.station, .scheduled, .destination, .direction, .status, .platform, .updated, .hint] {
            #expect(d.fields.contains(f) || (f == .direction && d.fields.contains(.heading)), "\(f.rawValue) in \(d.fields.map(\.rawValue).sorted())")
        }
    }
}

@Suite("Line: states on the board (failure mode 11)")
@MainActor
struct LineBoardStateTests {
    static var loading: BoardModel {
        BoardModel.make(stationName: "London Bridge", isNationalRail: true, state: .loading, capabilities: LabData.withArrivals, tab: .departures,
                        filter: .all, expandedRowID: nil)
    }

    @Test func loadingEmptyAndFailedSayDifferentThings() throws {
        let loading = Self.loading, empty = LabData.model(.f08, now: LineProbe.now), failed = LabData.model(.f07, now: LineProbe.now)
        let words = [loading, empty, failed].map { LineBoardPlan.make($0, now: LineProbe.now).stateWords }
        #expect(words.allSatisfy { $0 != nil }, "\(words)")
        #expect(Set(words.compactMap { $0 }).count == 3, "three different states: \(words)")
        #expect(words[0] == Phrase(.stateLoading).text(), "loading is never shown as empty")
        #expect(words[1] == Phrase(.stateEmptyBoard).text() && words[2]?.contains("Couldn") == true)
        var pngs: [Data] = []
        for m in [loading, empty, failed] {
            let d = LineProbe.draw(LineProbe.boardScreen(m))
            #expect(d.slots.contains(.states) && d.slots.contains(.board) && !LineProbe.isBlank(d.png))
            pngs.append(try #require(d.png))
        }
        #expect(Set(pngs).count == 3)
    }

    @Test func offlineAndStaleKeepTheLastBoardWithTheirAge() {
        let offline = LabData.model(.f06, now: LineProbe.now)
        let plan = LineBoardPlan.make(offline, now: LineProbe.now)
        #expect(plan.rows.count == offline.rows.count && !plan.rows.isEmpty)
        #expect(plan.stateWords == offline.stateLine(now: LineProbe.now)?.text())
        let d = LineProbe.draw(LineProbe.boardScreen(offline))
        #expect(d.slots.contains(.states) && d.slots.contains(.board))
    }

    @Test func aLiveBoardHasNoStateLine() {
        #expect(LineBoardPlan.make(LabData.model(.f05, now: LineProbe.now), now: LineProbe.now).stateWords == nil)
    }
}

@Suite("Line: the lock (failure mode 9)")
@MainActor
struct LineLockTests {
    /// Line's four renderers, each handing the context the host gave it to `box`.
    static func capturing(_ box: ContextBox) -> Template {
        let line = TemplateLine.template
        return Template(
            id: .line,
            board: ScreenTemplate(screen: { m, c, s in box.ctx = c; return line.board.screen!(m, c, s) }),
            platform: ScreenTemplate(screen: { m, c, s in box.ctx = c; return line.platform.screen!(m, c, s) }),
            find: ScreenTemplate(screen: { m, c, s in box.ctx = c; return line.find.screen!(m, c, s) }),
            trip: ScreenTemplate(screen: { m, c, s in box.ctx = c; return line.trip.screen!(m, c, s) }))
    }

    @Test func everyLineScreenHandsItsControlsAGatedSend() {
        for locked in [true, false] {
            for name in LineProbe.allScreens().map(\.name) {
                let box = ContextBox()
                let view = LineProbe.allScreens(send: { box.sent.append($0) }).first { $0.name == name }!.view
                _ = LineProbe.draw(view, template: Self.capturing(box), locked: locked)
                guard let ctx = box.ctx else { Issue.record("\(name): the Line renderer was not used"); continue }
                ctx.send(.retry)
                #expect(box.sent == (locked ? [] : [.retry]), "\(name) locked \(locked)")
            }
        }
    }

    @Test func lockedControlsDimAndNothingMoves() throws {
        for (_, theme) in LineProbe.themes {
            for (name, view) in LineProbe.allScreens() {
                let locked = LineProbe.draw(view, theme: theme, locked: true), unlocked = LineProbe.draw(view, theme: theme, locked: false)
                #expect(!LineProbe.isBlank(locked.png) && !LineProbe.isBlank(unlocked.png), "\(name)")
                #expect(locked.size?.w == unlocked.size?.w && locked.size?.h == unlocked.size?.h, "\(name): the gate changes no layout")
                if name != "trip-onBoard" {
                    // Trip actions are TripActionButtons (disabled while locked); the on-board strip has none.
                    #expect(locked.png != unlocked.png, "\(name): controls dim while locked")
                }
            }
        }
    }

    @Test func tripActionsAreTripActionButtonsAndLineAddsNoGestures() {
        let code = LineProbe.sourceCode()
        let all = code.map(\.code).joined(separator: "\n")
        for banned in ["onTapGesture", ".gesture(", "DragGesture", "onLongPressGesture", "simultaneousGesture", "highPriorityGesture", "ScrollView("] {
            #expect(!all.contains(banned), "Line must not use \(banned): the Chassis owns scrolling and the lock")
        }
        #expect(all.contains("TripActionButton("))
        #expect(!all.contains("UserDefaults") && !all.contains("@AppStorage"))
    }

    @Test func tripActionsAreInertWhileLockedAndOfferedWhenNot() throws {
        let m = LineProbe.trip(.closeConfirm)
        #expect(m.now.question != nil && m.now.actions == [.confirmEnd, .keep])
        let unlocked = LineProbe.draw(LineProbe.tripScreen(m), locked: false), locked = LineProbe.draw(LineProbe.tripScreen(m), locked: true)
        #expect(unlocked.fields.contains(.actions) && locked.fields.contains(.actions), "still shown, but dimmed")
        #expect(unlocked.png != locked.png)
    }
}

@Suite("Line: High Contrast, Reduce Transparency, Reduce Motion (failure mode 12)")
@MainActor
struct LineAccessibilityTests {
    @Test func highContrastIsBlackAndWhiteOnly() throws {
        for (_, theme) in LineProbe.themes {
            for (name, view) in LineProbe.allScreens() {
                let d = LineProbe.draw(view, theme: theme, variant: .highContrast)
                let png = try #require(d.png)
                #expect(!LineProbe.isBlank(png), "\(name)")
                #expect(LineProbe.colouredPixels(png) == 0, "\(name): only the solid pair")
            }
        }
    }

    @Test func lineHasNoGroundSoThereIsNothingToMove() {
        let t = TemplateLine.template
        #expect(t.board.ground == nil && t.platform.ground == nil && t.find.ground == nil && t.trip.ground == nil)
    }

    @Test func noMotionAnywhereInTheTemplate() {
        let all = LineProbe.sourceCode().map(\.code).joined(separator: "\n")
        for banned in ["withAnimation", ".animation(", "repeatForever", ".transition(", "TimelineView", "Timer", "phaseAnimator", "keyframeAnimator"] {
            #expect(!all.contains(banned), "Line must not use \(banned)")
        }
    }
}

@Suite("Line x Wireframe prints SlotField names")
@MainActor
struct LineWireframeTests {
    static var quiet: Theme {
        var tokens = ThemeWireframe.theme.tokens
        tokens.printsFieldNames = false
        return Theme(id: .wireframe, tokens: tokens, skins: ThemeWireframe.theme.skins, maxDynamicType: ThemeWireframe.theme.maxDynamicType,
                     trip: ThemeWireframe.theme.trip)
    }

    @Test func namesArePrintedOnlyWhenTheTokenIsOn() throws {
        for (name, view) in LineProbe.allScreens() {
            let on = LineProbe.draw(view, theme: ThemeWireframe.theme), off = LineProbe.draw(view, theme: Self.quiet)
            #expect(on.png != off.png, "\(name): field names change the drawing")
            #expect(on.fields == off.fields, "\(name): the same fields are reported either way")
            #expect(try #require(on.size).h >= #require(off.size).h, "\(name)")
        }
        // Wayfinder never prints them.
        let w = LineProbe.draw(LineProbe.boardScreen(LabData.model(.f05, now: LineProbe.now)), theme: ThemeWayfinder.theme)
        #expect(!ThemeWayfinder.theme.tokens.printsFieldNames && w.png != nil)
    }
}

@Suite("Line: Copy, registry and the persisted look")
@MainActor
struct LineCopyAndRegistryTests {
    @Test func theNewWords() {
        #expect(Phrase(.lineNow).text() == "now" && Phrase(.lineHere).text() == "here" && Phrase(.lineYouAreHere).text() == "you are here")
        #expect(Phrase(.lineArrive).text() == "arrive" && Phrase(.lineLeave).text() == "leave")
        #expect(Phrase(.lineOtherPlatform).text() == "Other platform" && Phrase(.lineNextThreeTrains).text() == "Next three trains")
        #expect(Phrase(.linePlatformChangesHere).text() == "Platform changes appear here first")
        #expect(Phrase(.lineThen, text: ["place": "Work"]).text() == "then Work")
        #expect(Phrase(.lineSeparator).text() == " \u{00B7} " && Phrase(.lineSeparator).text(.spoken) == ", ")
        // The Labs "Look" row became Settings › Look (Change 217).
        #expect(Phrase(.lookTitle).text() == "Look" && Phrase(.lookTemplateCommuter).text() == "Commuter" && Phrase(.lookTemplateLine).text() == "Line")
        #expect(Phrase(.lookAppliesNow).text() == "Changes to template, theme and glyph colours apply at once.")
        // A stop is never a platform (CLAUDE.md): the bus-stop board has its own words.
        #expect(Phrase(.lineOtherStop).text() == "Other stop" && Phrase(.lineNextThreeBuses).text() == "Next three buses")
    }

    @Test func nextStopLineIsTheModelsLabelThenTheStopsLeft() throws {
        let m = LineProbe.trip(.onBoard)
        let plan = LineTripPlan.make(m)
        let label = try #require(m.nextStop?.label.text()), left = try #require(m.eta?.stopsLeft?.text())
        #expect(plan.nextLine == label + Phrase(.lineSeparator).text() + left, "\(plan.nextLine ?? "nil")")
        #expect(plan.stops.filter(\.showsNextLine).count == 1 && !plan.nextIsStandalone)
    }

    @Test func theRegistryHasLineAndUnknownMeansTheDefault() {
        #expect(TemplateRegistry.all.map(\.id) == [.line, .traveler])
        #expect(TemplateRegistry.template("line").id == .line && TemplateRegistry.template("lime").id == TemplateRegistry.defaultTemplate.id)
        let args = DebugLaunch(arguments: ["app", "-template", "line"])
        #expect(TemplateRegistry.launch(args, stored: nil).id == .line)
        #expect(TemplateRegistry.launch(DebugLaunch(arguments: ["app"]), stored: "line").id == .line)
        #expect(TemplateRegistry.launch(DebugLaunch(arguments: ["app"]), stored: nil).id == TemplateRegistry.defaultTemplate.id)
        #expect(TemplateRegistry.launch(DebugLaunch(arguments: ["app", "-themeSafeMode"]), stored: "traveler").id == TemplateRegistry.defaultTemplate.id)
    }

    @Test func theSettingsRowsStoreRoundTrips() throws {
        let suite = "LineLookTests-\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = LabsLook(defaults: defaults)
        #expect(store.template == nil)
        store.write(.init(template: "line"))
        #expect(store.template == "line")
        let look = AppLook.make(args: DebugLaunch(arguments: ["app"]), store: store, glyphStore: GlyphColourStore(defaults: defaults))
        #expect(look.template.id == .line)
        store.write(.init(template: "traveler"))
        #expect(AppLook.make(args: DebugLaunch(arguments: ["app"]), store: store, glyphStore: GlyphColourStore(defaults: defaults)).template.id == .traveler)
    }
}

@Suite("Line: Theme Lab, 100% in both themes")
@MainActor
struct LineThemeLabTests {
    @Test func lineIsCompleteForEveryFixtureAndVariant() throws {
        let fm = FileManager.default
        let shared = try SharedThemeLabExport.skinsLineAndTraveler()
        let dir = shared.dir, root = shared.root
        #expect(root.templates["line"] == "template-line/completeness.json")
        let report = try JSONDecoder().decode(ThemeLabExport.Report.self, from: Data(contentsOf: dir.appendingPathComponent("template-line/completeness.json")))
        #expect(report.template == "line")
        #expect(report.complete && report.percent == 100 && report.tripComplete && report.tripPercent == 100,
                "board \(report.drawn)/\(report.required) trip \(report.tripDrawn)/\(report.tripRequired)")
        for status in report.results.values.flatMap({ $0.values }).flatMap({ $0.values }) {
            #expect(!status.hasPrefix("missing"), "\(status)")
        }
        for status in report.tripResults.values.flatMap({ $0.values }).flatMap({ $0.values }) {
            #expect(!status.hasPrefix("missing"), "\(status)")
        }
        // Every TripFixture, in Wayfinder and Wireframe, normal / F16 / F17, with the slots by name.
        for theme in ["wayfinder", "wireframe"] {
            for f in TripFixture.allCases {
                for suffix in ["", "-F16", "-F17"] {
                    let key = "trip-\(f.rawValue)\(suffix)"
                    #expect(report.tripResults[theme]?[key]?["screen-trip"] != nil, "\(theme) \(key)")
                    #expect(fm.fileExists(atPath: dir.appendingPathComponent("template-line/\(theme)/\(key)/screen-trip.png").path), "\(theme) \(key)")
                }
            }
            for fx in ["F05", "F06", "F07", "F08", "F20"] {
                for suffix in ["", "-F16", "-F17"] {
                    #expect(fm.fileExists(atPath: dir.appendingPathComponent("template-line/\(theme)/\(fx)\(suffix)/screen-board.png").path), "\(theme) \(fx)\(suffix)")
                }
            }
        }
        let present = try #require(report.slotsPresent["wayfinder"]?["trip-onBoard"]?["screen-trip"])
        #expect(present.contains("slot:tripProgress") && present.contains("slot:tripNextStop") && present.contains("slot:tripETA"),
                "the merged strip reports each slot by name: \(present)")
        #expect(root.complete, "Commuter's own export is unchanged")
    }
}
