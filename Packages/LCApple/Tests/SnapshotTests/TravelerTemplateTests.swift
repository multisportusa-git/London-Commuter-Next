@testable import Presentation
@testable import Application
@testable import Domain
@testable import LookFeature
@testable import Composition
@testable import TestSupport
import CommuterThemes
import Foundation
import SwiftUI
import Testing
@testable import TemplateTraveler
import ThemeConvoy
import ThemeGrid
import ThemeWayfinder

// P7 (Change 224, R351-R360): the Traveler template (map first, the sheet host) and Traveler × Wayfinder. Red first: every
// drawing test was run against a stub Traveler whose four renderers return `EmptyView` (it compiles and fails); the rule
// tests (layout, wiring, cache, structure, map placing) were made to fail by mutating the rule each guards (the PR lists
// each mutation and its failing run). Drawn through P0's golden path (fixed clock, static layout), except the placing
// tests, which host the view in a window on a live clock.

@MainActor
enum TravelerProbe {
    static var traveler: Template { TemplateTraveler.template }

    static func draw(_ view: some View, theme: Theme = ThemeWayfinder.theme, variant: GoldenVariant = .normal,
                     locked: Bool = false, template: Template = TemplateTraveler.template, feed: FakeMapFeed? = nil) -> LineDrawn {
        LineProbe.draw(AnyView(view.chassisMapFeed(feed)), theme: theme, template: template, variant: variant, locked: locked)
    }

    static func mapModel(_ f: MapFixture = .onBoard) -> TripMapModel? { MapFixtures.make(f, now: LineProbe.now) }

    /// `theme` with no `TripSkins` (as Convoy and Grid had before P5/P6), to prove the trip is never blank without them.
    static func withoutTripSkins(_ theme: Theme) -> Theme {
        Theme(id: theme.id, tokens: theme.tokens, skins: theme.skins, maxDynamicType: theme.maxDynamicType, trip: nil,
              appearance: theme.supports.contains(.light) ? .light : .dark, fonts: theme.fonts,
              maxDynamicTypeInTemplates: theme.maxDynamicTypeInTemplates)
    }

    /// The TemplateTraveler source files' code (comments removed), for the structural tests.
    static func sourceCode() -> [(file: String, code: String)] {
        // rk: the folder from the shared locator (TestSupport), not this file's path.
        let files = (try? SourceTree.layer("TemplateTraveler")).flatMap { try? FileManager.default.contentsOfDirectory(at: $0, includingPropertiesForKeys: nil) } ?? []
        return files.filter { $0.pathExtension == "swift" }.sorted { $0.lastPathComponent < $1.lastPathComponent }.compactMap { url in
            guard let text = try? String(contentsOf: url, encoding: .utf8) else { return nil }
            let code = text.split(separator: "\n", omittingEmptySubsequences: false).map { line -> String in
                if let r = line.range(of: "//") { return String(line[..<r.lowerBound]) }
                return String(line)
            }.joined(separator: "\n")
            return (url.lastPathComponent, code)
        }
    }
}

@Suite("Traveler (R351): registered, offered in Settings › Look with Wayfinder")
@MainActor
struct TravelerRegistryTests {
    @Test func theRegistryHasTravelerAndLaunchArgumentsReachIt() {
        #expect(TemplateRegistry.template("traveler").id == .traveler)
        #expect(TemplateRegistry.launch(DebugLaunch(arguments: ["app", "-template", "traveler"]), stored: nil).id == .traveler)
        #expect(TemplateRegistry.launch(DebugLaunch(arguments: ["app", "-themeSafeMode", "-template", "traveler"]), stored: "traveler").id == TemplateRegistry.defaultTemplate.id,
                "safe mode always boots the default look")
        #expect(TemplateTraveler.template.maxDynamicType == nil, "above the theme's limit the Chassis accessible layout draws")
    }

    @Test func settingsLookOffersTravelerWithWayfinder() {
        let catalogue = LookCatalogue()
        #expect(catalogue.templates.map(\.id).contains(.traveler))
        #expect(catalogue.isBuilt(.wayfinder, for: .traveler))
        #expect(catalogue.themes(for: .traveler).first?.id == .wayfinder)
        let picked = catalogue.resolve(template: "traveler", theme: "wayfinder")
        #expect(picked.template.id == .traveler && picked.theme.id == .wayfinder && picked.fallback == nil)
    }
}

@Suite("Traveler (R352, F4): every slot the Chassis built is placed, in every theme")
@MainActor
struct TravelerSlotPresenceTests {
    @Test(arguments: [LabFixture.f05, .f06, .f07, .f08, .f20])
    func boardPlacesEverySlot(_ f: LabFixture) {
        for (name, theme) in LineProbe.themes {
            for (tab, expanded) in [(BoardTab.departures, false), (.departures, true), (.platforms, false), (.arrivals, false)] {
                let m = LabData.model(f, now: LineProbe.now, tab: tab, expanded: expanded)
                let ctx = SlotContext(tokens: theme.tokens, send: { _ in })
                let built = Set(BoardScreen.slotViews(m, skins: theme.skins, ctx: ctx, now: LineProbe.now).slots)
                let d = TravelerProbe.draw(LineProbe.boardScreen(m), theme: theme)
                #expect(built.isSubset(of: d.slots), "\(f.rawValue) \(name) \(tab) expanded \(expanded): missing \(built.subtracting(d.slots).map(\.rawValue))")
                #expect(!LineProbe.isBlank(d.png))
            }
        }
    }

    @Test(arguments: [LabFixture.f05, .f06, .f08])
    func platformPlacesItsSlots(_ f: LabFixture) throws {
        let board = LabData.model(f, now: LineProbe.now, tab: .platforms)
        guard let screen = LineProbe.platformScreen(board) else { return }
        let p = try #require(board.platformGroups.first.flatMap { board.platformView($0.platform.value) })
        for (name, theme) in LineProbe.themes {
            let ctx = SlotContext(tokens: theme.tokens, send: { _ in })
            let built = Set(PlatformScreen.slotViews(p, board: board, skins: theme.skins, ctx: ctx, now: LineProbe.now).slots)
            let d = TravelerProbe.draw(screen, theme: theme)
            #expect(built.isSubset(of: d.slots), "\(f.rawValue) \(name): missing \(built.subtracting(d.slots).map(\.rawValue))")
            #expect(!LineProbe.isBlank(d.png))
        }
    }

    @Test(arguments: FindKind.allCases)
    func findPlacesItsSlots(_ kind: FindKind) {
        let m = LabData.find(now: LineProbe.now, kind)
        for (name, theme) in LineProbe.themes {
            let ctx = SlotContext(tokens: theme.tokens, send: { _ in })
            let built = Set(FindBoardScreen.slotViews(m, skins: theme.skins, ctx: ctx).slots)
            let d = TravelerProbe.draw(LineProbe.findScreen(m), theme: theme)
            #expect(built.isSubset(of: d.slots), "\(kind) \(name): missing \(built.subtracting(d.slots).map(\.rawValue))")
            #expect(!LineProbe.isBlank(d.png))
        }
    }

    @Test(arguments: [nil] + TripFixture.allCases.map { Optional($0) })
    func tripPlacesEverySlotTheModelAsksFor(_ f: TripFixture?) {
        let m = LineProbe.trip(f)
        for (name, theme) in LineProbe.themes {
            let d = TravelerProbe.draw(LineProbe.tripScreen(m), theme: theme)
            #expect(Set(m.slots).isSubset(of: d.slots), "\(f?.rawValue ?? "none") \(name): missing \(Set(m.slots).subtracting(d.slots).map(\.rawValue))")
            #expect(!LineProbe.isBlank(d.png))
        }
    }

    /// R360: a theme with no TripSkins still gets every trip slot (the skins-only template's token-driven renderers).
    @Test(arguments: [nil] + TripFixture.allCases.map { Optional($0) })
    func aThemeWithNoTripSkinsStillDrawsTheTrip(_ f: TripFixture?) {
        let m = LineProbe.trip(f)
        for (name, theme) in LineProbe.themes {
            let bare = TravelerProbe.withoutTripSkins(theme)
            let d = TravelerProbe.draw(LineProbe.tripScreen(m), theme: bare)
            #expect(Set(m.slots).isSubset(of: d.slots), "\(f?.rawValue ?? "none") \(name) without TripSkins: missing \(Set(m.slots).subtracting(d.slots).map(\.rawValue))")
            #expect(!LineProbe.isBlank(d.png))
        }
    }
}

@Suite("Traveler (R353): what floats, what is on the sheet, what the ground is")
@MainActor
struct TravelerLayoutTests {
    @Test func everySlotIsPlacedOnceInTheModelsOrder() {
        for f in [nil] + TripFixture.allCases.map({ Optional($0) }) {
            let slots = LineProbe.trip(f).slots
            for hasMap in [true, false] {
                for settled in [true, false] {
                    let layout = TravelerTrip.layout(slots, hasMap: hasMap, settled: settled)
                    #expect((layout.top + layout.sheet).sorted { $0.rawValue < $1.rawValue } == slots.sorted { $0.rawValue < $1.rawValue },
                            "\(f?.rawValue ?? "none") map \(hasMap) settled \(settled)")
                    #expect(layout.top == slots.filter { layout.top.contains($0) } && layout.sheet == slots.filter { layout.sheet.contains($0) },
                            "each group keeps the model's order")
                    if !hasMap { #expect(layout.top.isEmpty && layout.sheet == slots) }
                }
            }
        }
    }

    /// MUST 2 (review 1): a clock time on top is shown as live only when it is. Over a map, a calm live trip floats the
    /// next stop alone; a stale, lost, offline, refused or timetable trip, or one to act on (board now, get off next, an
    /// alert, a proposal, a question), puts its header, its instruction and its state words above the map instead.
    @Test(arguments: TripFixture.allCases)
    func aClockTimeOnTopIsLiveOrNotThere(_ f: TripFixture) {
        let m = LineProbe.trip(f)
        let settled = TravelerTrip.isSettled(m)
        let layout = TravelerTrip.layout(m.slots, hasMap: true, settled: settled)
        if m.freshness.kind != .live || m.now.emphasis != .calm || m.now.proposal != nil || m.now.question != nil {
            #expect(!settled, "\(f.rawValue)")
            #expect(!layout.top.contains(.tripNextStop), "\(f.rawValue): no next-stop time on top unless live and calm")
            if m.slots.contains(.tripNow) { #expect(layout.top.contains(.tripNow), "\(f.rawValue): the instruction comes before the map") }
            if m.slots.contains(.tripFooter) { #expect(layout.top.contains(.tripFooter), "\(f.rawValue): the state words come before the map") }
        } else if m.slots.contains(.tripNextStop) {
            #expect(layout.top == [.tripNextStop], "\(f.rawValue)")
        }
    }

    @Test func theStaleLostAndOfflineTripsAreNotSettled() {
        for f in [TripFixture.stale, .offline, .offlineNoData, .offlineFromGPS, .refused, .timetable, .loading, .closeConfirm, .boarding, .approaching] {
            #expect(!TravelerTrip.isSettled(LineProbe.trip(f)), "\(f.rawValue)")
        }
        #expect(TravelerTrip.isSettled(LineProbe.trip(.onBoard)), "a calm live ride floats its next stop")
    }
}

@Suite("Traveler (R354, ADR-033 failure table): the map is placed, or the trip is drawn without it")
@MainActor
struct TravelerMapFailureTests {
    /// "No map at runtime: trip screen drawn without it": no feed, every slot in the model's order, no band.
    @Test(arguments: TripFixture.allCases)
    func withNoFeedTheTripIsDrawnWithoutABand(_ f: TripFixture) {
        let m = LineProbe.trip(f)
        let layout = TravelerTrip.layout(m.slots, hasMap: false, settled: TravelerTrip.isSettled(m))
        #expect(layout.top.isEmpty && layout.sheet == m.slots)
        let d = TravelerProbe.draw(LineProbe.tripScreen(m))
        #expect(!LineProbe.isBlank(d.png) && Set(m.slots).isSubset(of: d.slots))
    }

    /// "Killed and resumed, no geometry yet" / a National Rail leg (R322): a feed with no model draws exactly the no-map
    /// screen (never an empty map band), and the map view is still in place, asking the session to work the map out.
    @Test(arguments: TripFixture.allCases)
    func aFeedWithNoModelDrawsNoBandButKeepsAsking(_ f: TripFixture) {
        let m = LineProbe.trip(f)
        let feed = FakeMapFeed(map: nil)
        let withFeed = TravelerProbe.draw(LineProbe.tripScreen(m), feed: feed), without = TravelerProbe.draw(LineProbe.tripScreen(m))
        #expect(withFeed.png == without.png, "\(f.rawValue): no model, no band")
    }

    /// With a model on a live trip the map is drawn between the next-stop plate and the sheet: the screen grows by the band,
    /// and every slot is still placed once.
    @Test func withAModelTheMapIsTheGround() throws {
        let m = LineProbe.trip(.onBoard)
        #expect(m.isActive)
        let feed = FakeMapFeed(map: TravelerProbe.mapModel())
        #expect(feed.map != nil)
        let with = TravelerProbe.draw(LineProbe.tripScreen(m), feed: feed), without = TravelerProbe.draw(LineProbe.tripScreen(m))
        let h1 = try #require(with.size?.h), h0 = try #require(without.size?.h)
        #expect(h1 >= h0 + Int(TravelerSheetHost.mapHeight) * 2 - 4, "the map band is drawn (@2x): \(h0) → \(h1)")
        #expect(Set(m.slots).isSubset(of: with.slots))
    }

    /// An ended or closed trip shows no map even if the feed still holds a last model.
    @Test(arguments: [TripFixture.ended, .abandoned])
    func anEndedTripHasNoMap(_ f: TripFixture) {
        let m = LineProbe.trip(f)
        let feed = FakeMapFeed(map: TravelerProbe.mapModel())
        #expect(TravelerProbe.draw(LineProbe.tripScreen(m), feed: feed).png == TravelerProbe.draw(LineProbe.tripScreen(m)).png)
    }

    /// "Locked: map holds still; Re-centre gated": the map sits inside the host's lock gate; locking changes no layout.
    @Test func lockedWithAMapChangesNoLayout() throws {
        let m = LineProbe.trip(.onBoard)
        let feed = FakeMapFeed(map: TravelerProbe.mapModel())
        let locked = TravelerProbe.draw(LineProbe.tripScreen(m), locked: true, feed: feed)
        let unlocked = TravelerProbe.draw(LineProbe.tripScreen(m), locked: false, feed: feed)
        #expect(locked.size?.w == unlocked.size?.w && locked.size?.h == unlocked.size?.h)
        #expect(!LineProbe.isBlank(locked.png))
    }
}

@Suite("Traveler (R355): the lock")
@MainActor
struct TravelerLockTests {
    static func capturing(_ box: ContextBox) -> Template {
        let t = TemplateTraveler.template
        return Template(
            id: .traveler,
            board: ScreenTemplate(screen: { m, c, s in box.ctx = c; return t.board.screen!(m, c, s) }),
            platform: ScreenTemplate(screen: { m, c, s in box.ctx = c; return t.platform.screen!(m, c, s) }),
            find: ScreenTemplate(screen: { m, c, s in box.ctx = c; return t.find.screen!(m, c, s) }),
            trip: ScreenTemplate(screen: { m, c, s in box.ctx = c; return t.trip.screen!(m, c, s) }))
    }

    @Test func everyTravelerScreenHandsItsControlsAGatedSend() {
        for locked in [true, false] {
            for name in LineProbe.allScreens().map(\.name) {
                let box = ContextBox()
                let view = LineProbe.allScreens(send: { box.sent.append($0) }).first { $0.name == name }!.view
                _ = TravelerProbe.draw(view, locked: locked, template: Self.capturing(box))
                guard let ctx = box.ctx else { Issue.record("\(name): the Traveler renderer was not used"); continue }
                ctx.send(.retry)
                #expect(box.sent == (locked ? [] : [.retry]), "\(name) locked \(locked)")
            }
        }
    }

    @Test func lockingChangesNoLayout() {
        for (name, view) in LineProbe.allScreens() {
            let locked = TravelerProbe.draw(view, locked: true), unlocked = TravelerProbe.draw(view, locked: false)
            #expect(!LineProbe.isBlank(locked.png) && !LineProbe.isBlank(unlocked.png), "\(name)")
            #expect(locked.size?.w == unlocked.size?.w && locked.size?.h == unlocked.size?.h, "\(name): the gate changes no layout")
        }
    }
}

@Suite("Traveler (R356): structure only — no state, gesture, timer, clock, scroll reader, data layer or literal")
@MainActor
struct TravelerStructureTests {
    @Test func theTemplateOnlyArranges() {
        let code = TravelerProbe.sourceCode()
        #expect(code.count >= 3, "the TemplateTraveler sources were found")
        let banned = ["@State", "@StateObject", "@ObservedObject", "Timer", "Date()", "onTapGesture", "DragGesture", "LongPressGesture",
                      ".gesture(", "GeometryReader", "onScrollGeometryChange", "ScrollViewReader", "import CommuterData", "UserDefaults",
                      "Color(red", "Color(hex", "Text(\"", ".font(.system", "withAnimation", ".animation("]
        for (file, text) in code {
            for b in banned { #expect(!text.contains(b), "\(file) uses \(b)") }
        }
    }
}

@Suite("Traveler (R357): High Contrast draws in black and white")
@MainActor
struct TravelerContrastTests {
    @Test func highContrastIsBlackAndWhiteOnly() throws {
        for (name, view) in LineProbe.allScreens() {
            let d = TravelerProbe.draw(view, variant: .highContrast)
            let png = try #require(d.png, "\(name)")
            #expect(LineProbe.colouredPixels(png) == 0, "\(name): coloured pixels under High Contrast")
        }
    }
}

@Suite("Traveler × Wayfinder, × Convoy and × Grid (R358, R361, R362): golden renders")
@MainActor
struct TravelerGoldenTests {
    nonisolated static let goldens: [Golden] = ["wayfinder", "convoy", "grid"].flatMap { t in
        ["board", "platform", "find", "trip", "trip-map"].flatMap { s in
            [GoldenVariant.normal, .highContrast].map { Golden(theme: "traveler-\(t)", screen: s, variant: $0) }
        }
    }

    @Test(arguments: goldens)
    func matchesItsGolden(_ g: Golden) {
        let isMap = g.screen == "trip-map"
        let theme = TestThemes.theme(String(g.theme.dropFirst("traveler-".count)))
        #expect("traveler-\(theme.id.rawValue)" == g.theme, "the golden's theme is the registered one, not the Wayfinder fallback")
        let screen = GoldenRender.screen(Golden(theme: theme.id.rawValue, screen: isMap ? "trip" : g.screen))
            .chassisMapFeed(isMap ? FakeMapFeed(map: TravelerProbe.mapModel()) : nil)
        let png = GoldenRender.png(screen.look(Look(theme: theme, template: TemplateTraveler.template)), variant: g.variant, scheme: GoldenRender.scheme(for: theme))
        GoldenRender.expectMatches(png, golden: g, "in Traveler × \(theme.id.rawValue)")
    }
}

@Suite("Traveler above the theme's text limit: the theme's skins in one column, v4's recorded renders")
@MainActor
struct TravelerLargestTextGoldenTests {
    nonisolated static let goldens: [Golden] = ["wayfinder", "convoy", "grid"].flatMap { t in
        ["board", "platform", "find", "trip"].map { Golden(theme: t, screen: $0, variant: .largestText) }
    }

    @Test(arguments: goldens)
    func matchesV4(_ g: Golden) {
        let theme = GoldenRender.theme(g.theme)
        let png = GoldenRender.png(GoldenRender.screen(g).look(Look(theme: theme, template: TemplateTraveler.template)), variant: .largestText,
                                   scheme: GoldenRender.scheme(for: theme))
        GoldenRender.expectMatches(png, golden: g, "in Traveler at the largest text")
    }
}

@Suite("Traveler × Convoy (R361): Convoy's sticker edge reaches the sheet through its tokens")
@MainActor
struct TravelerConvoyTests {
    @Test func convoyIsBuiltAndOfferedForTraveler() {
        let catalogue = LookCatalogue()
        #expect(catalogue.isBuilt(.convoy, for: .traveler))
        let picked = catalogue.resolve(template: "traveler", theme: "convoy")
        #expect(picked.template.id == .traveler && picked.theme.id == .convoy && picked.fallback == nil)
    }

    /// The sheet's edge is the theme's outline when it declares one, in place of the shadow: Convoy gets its sticker edge
    /// with no Convoy code in the template.
    @Test func theSheetEdgeFollowsTheThemesOutline() throws {
        let base = ThemeWayfinder.theme.tokens
        func sheet(_ tokens: ThemeTokens) -> Data? {
            let ctx = SlotContext(tokens: tokens, send: { _ in })
            return GoldenRender.png(TravelerSheet(ctx: ctx, chrome: true, content: [])
                .frame(height: 120).padding(.top, 24).background(base.colors.surface))
        }
        var outlined = base
        outlined.shape.outline = ShapeOutline(width: 2.5, color: base.colors.textPrimary)
        #expect(sheet(base) != sheet(outlined), "an outline changes the sheet's edge")
        var solid = base
        solid.material = .solid
        #expect(sheet(solid) != sheet(base), "solid draws an outline instead of the shadow")
    }

    /// What the edge really draws, read from pixels: Convoy's ink along the TOP of the sheet, none down its sides, and no
    /// shadow above it (the ground stays the ground).
    @Test func convoyDrawsItsInkOutlineAlongTheTopOnly() throws {
        let tokens = ThemeConvoy.theme.tokens
        let ink = try #require(tokens.shape.outline).color.resolve(in: EnvironmentValues())
        let ctx = SlotContext(tokens: tokens, send: { _ in })
        let ground = Color(red: 1, green: 0, blue: 0)
        let png = try #require(GoldenRender.png(
            TravelerSheet(ctx: ctx, chrome: true, content: [TravelerPiece(id: .tripNow, view: AnyView(Color.clear.frame(height: 80)))])
                .padding(.top, 24).background(ground), scheme: .light))
        let px = try #require(GoldenRender.pixels(png))
        func at(_ x: Int, _ y: Int) -> (Double, Double, Double) {
            let i = (y * px.w + x) * 4
            return (Double(px.rgba[i]) / 255, Double(px.rgba[i + 1]) / 255, Double(px.rgba[i + 2]) / 255)
        }
        func near(_ a: (Double, Double, Double), r: Float, g: Float, b: Float) -> Bool {
            abs(a.0 - Double(r)) < 0.06 && abs(a.1 - Double(g)) < 0.06 && abs(a.2 - Double(b)) < 0.06
        }
        let mid = px.w / 2
        // The first row, from the top, that is not the red ground: the outline, in the theme's ink.
        let firstRow = try #require((0..<px.h).first { !near(at(mid, $0), r: 1, g: 0, b: 0) })
        #expect(near(at(mid, firstRow + 1), r: ink.red, g: ink.green, b: ink.blue), "the top edge is the theme's ink outline")
        #expect(near(at(mid, firstRow + 4), r: ink.red, g: ink.green, b: ink.blue), "and it is the full 2.5 pt (5 px) thick, not half")
        #expect(!near(at(mid, firstRow + 7), r: ink.red, g: ink.green, b: ink.blue), "and no thicker")
        #expect(firstRow >= 2 && near(at(mid, firstRow - 2), r: 1, g: 0, b: 0), "no shadow above the edge: the ground stays the ground")
        // Down the sides, below the corners: no outline.
        #expect(!near(at(1, px.h - 20), r: ink.red, g: ink.green, b: ink.blue), "no outline down the sides of the sheet")
    }
}

@Suite("Traveler × Grid (R362): the seam edge (shape.outline), Day and Night (KD-4), and Grid in the picker")
@MainActor
struct TravelerGridTests {
    @Test func gridIsBuiltAndOfferedForTraveler() {
        let catalogue = LookCatalogue()
        #expect(catalogue.isBuilt(.grid, for: .traveler))
        #expect(catalogue.themes(for: .traveler).map(\.id) == [.wayfinder, .convoy, .grid])
        let picked = catalogue.resolve(template: "traveler", theme: "grid")
        #expect(picked.template.id == .traveler && picked.theme.id == .grid && picked.fallback == nil)
    }

    /// Grid's panel seam (a 1 pt outline, Change 220) is the sheet's top edge through `shape.outline`, the same rule as Convoy;
    /// Wayfinder declares none and keeps its shadow. No Traveler-only token or template change is needed.
    @Test func gridsSheetEdgeIsItsSeamOutline() throws {
        let outline = try #require(ThemeGrid.theme.tokens.shape.outline)
        #expect(outline.width == 1)
        #expect(ThemeWayfinder.theme.tokens.shape.outline == nil)
    }

    @Test func gridDrawsItsSeamAlongTheTopOnly() throws {
        let tokens = ThemeGrid.theme.tokens
        let seam = try #require(tokens.shape.outline).color.resolve(in: EnvironmentValues())
        let ctx = SlotContext(tokens: tokens, send: { _ in })
        let ground = Color(red: 1, green: 0, blue: 0)
        let png = try #require(GoldenRender.png(
            TravelerSheet(ctx: ctx, chrome: true, content: [TravelerPiece(id: .tripNow, view: AnyView(Color.clear.frame(height: 80)))])
                .padding(.top, 24).background(ground), scheme: .dark))
        let px = try #require(GoldenRender.pixels(png))
        func at(_ x: Int, _ y: Int) -> (Double, Double, Double) {
            let i = (y * px.w + x) * 4
            return (Double(px.rgba[i]) / 255, Double(px.rgba[i + 1]) / 255, Double(px.rgba[i + 2]) / 255)
        }
        func near(_ a: (Double, Double, Double), r: Float, g: Float, b: Float) -> Bool {
            abs(a.0 - Double(r)) < 0.06 && abs(a.1 - Double(g)) < 0.06 && abs(a.2 - Double(b)) < 0.06
        }
        let mid = px.w / 2
        let firstRow = try #require((0..<px.h).first { !near(at(mid, $0), r: 1, g: 0, b: 0) })
        #expect(near(at(mid, firstRow + 1), r: seam.red, g: seam.green, b: seam.blue), "the top edge is Grid's seam")
        #expect(firstRow >= 2 && near(at(mid, firstRow - 2), r: 1, g: 0, b: 0), "no shadow above the edge")
        #expect(!near(at(1, px.h - 20), r: seam.red, g: seam.green, b: seam.blue), "no seam down the sides")
    }

    /// The map's header pill is the next-stop card full width above the map: a 10 pt dot, the Michroma `title` label, and the
    /// time in Michroma numerals. Traveler caps text at the theme's `maxDynamicType` (.xxxLarge, above it the one-column layout
    /// draws), so at every size up to it the time and each long word of the label fit one line at the smallest scale.
    @Test func theNextStopPillFitsItsCardUpToTheTravelerCap() throws {
        // `GridType.width` measures with `NSFont(name:)`, which is nil (width infinite: "is inf pt in -inf pt", 20 Oct, 32 issues in one
        // run) until a Look with Grid has registered its files in this process; a test that runs first must register them itself.
        _ = FontRegistry.shared.register(ThemeGrid.fonts)
        let tokens = ThemeGrid.theme.tokens
        let title = tokens.type.title, numerals = tokens.type.numerals
        #expect(title.minimumScale != nil && numerals.minimumScale != nil, "Michroma must be allowed to shrink")
        let cap = ThemeGrid.theme.maxDynamicType
        #expect(cap == .xxxLarge, "Change 248: JB's text size")
        for size in GridType.sizes where size <= cap {
            let time = GridType.width("23:59", numerals, size) * (numerals.minimumScale ?? 1)
            let room = 390 - 2 * Space.l - 2 * Space.m - 10 - 2 * Space.s - time
            for word in GridFitTests.longWords {
                let w = GridType.width(word, title, size) * (title.minimumScale ?? 1)
                #expect(w <= room, "next-stop pill \(size): \(word) is \(w) pt in \(room) pt")
            }
        }
    }

    /// KD-4 (Grid on Auto): Traveler × Grid draws Grid's Day form in a light system appearance and its Night form in dark.
    @Test(arguments: ["board", "trip"])
    func gridDrawsItsDayFormInASystemLightAppearance(_ screen: String) throws {
        let view = GoldenRender.screen(Golden(theme: "grid", screen: screen)).look(Look(theme: ThemeGrid.theme, template: TemplateTraveler.template))
        let dark = try #require(GoldenRender.png(view, scheme: .dark)), light = try #require(GoldenRender.png(view, scheme: .light))
        #expect(dark != light, "\(screen): a light system still draws Grid's Night form")
    }
}

@Suite("Traveler (R359): Theme Lab, 100%")
@MainActor
struct TravelerThemeLabTests {
    @Test func travelerIsCompleteForEveryFixtureAndVariant() throws {
        // The shared export (skins-only + Line + Traveler at GoldenRender.now); the test only reads it.
        let shared = try SharedThemeLabExport.skinsLineAndTraveler()
        let dir = shared.dir, root = shared.root
        #expect(root.templates["traveler"] == "template-traveler/completeness.json")
        let report = try JSONDecoder().decode(ThemeLabExport.Report.self, from: Data(contentsOf: dir.appendingPathComponent("template-traveler/completeness.json")))
        #expect(report.template == "traveler")
        #expect(report.complete && report.percent == 100 && report.tripComplete && report.tripPercent == 100,
                "board \(report.drawn)/\(report.required) trip \(report.tripDrawn)/\(report.tripRequired)")
        for status in report.results.values.flatMap({ $0.values }).flatMap({ $0.values }) + report.tripResults.values.flatMap({ $0.values }).flatMap({ $0.values }) {
            #expect(!status.hasPrefix("missing"), "\(status)")
        }
        #expect(root.complete, "skins-only's own export is unchanged")
    }
}

@Suite("Traveler: the composition root hands the map feed only to a template that places the map")
@MainActor
struct TravelerMapWiringTests {
    /// R338: skins-only and Line place the map too (a band), so every registered template gets the feed; a template that
    /// placed none would still not even make it.
    @Test func everyTemplateThatPlacesTheMapGetsTheFeed() {
        #expect(TemplateTraveler.template.placesMap)
        #expect(TemplateRegistry.all.filter(\.placesMap).map(\.id) == [.line, .traveler])
        let feed = FakeMapFeed(map: nil)
        var asked = 0
        for t in TemplateRegistry.all + [Template(id: TemplateID("nomap"))] {
            let got = TripRoot.mapFeed(for: Look(theme: ThemeWayfinder.theme, template: t)) { asked += 1; return feed }
            #expect((got != nil) == t.placesMap, "\(t.id)")
        }
        #expect(asked == 2, "Line and Traveler: the session's feed is not even made for a template that draws no map")
    }

    @Test func oneFeedPerSessionSoThePlacingTokenIsNotChurned() {
        let cache = TripMapFeedCache()
        let a = FixtureTripSession(), b = FixtureTripSession()
        #expect(cache.feed(a)! === cache.feed(a)!)
        #expect(cache.feed(nil) == nil, "no session: no feed, and the last one is let go")
        #expect(cache.feed(a) != nil)
        let first = cache.feed(a)!
        _ = cache.feed(b)!
        #expect(cache.feed(a)! !== first, "a new session gets a new feed")
    }
}

#if canImport(AppKit)
import AppKit

/// MUST 1 (review 1): the map asks the session for its model on a live clock even before there is one (the session's
/// model is nil until a placing token is held). Hosted in a window, so onAppear/onDisappear really run.
@Suite("Traveler (R360): the map takes its placing token before the model exists", .serialized)
@MainActor
struct TravelerMapPlacingTests {
    static func host(_ view: some View) -> NSWindow {
        _ = NSApplication.shared
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 390, height: 900), styleMask: [.borderless], backing: .buffered, defer: false)
        w.isReleasedWhenClosed = false
        w.contentView = NSHostingView(rootView: AnyView(view))
        w.orderFrontRegardless()
        spin()
        return w
    }

    /// Lets `onAppear`/`onDisappear` run: the same turns as the other hosted views.
    static func spin() { for _ in 0..<4 { runMainLoopUntilIdle() } }

    @Test func aMapWithNoModelStillAsks() {
        let feed = FakeMapFeed(map: nil)
        let w = Self.host(ChassisMap(feed: feed, tokens: ThemeWayfinder.theme.tokens).frame(width: 390, height: 340))
        #expect(feed.placing == 1, "the map asks while its model is nil")
        w.contentView = NSView()
        Self.spin()
        #expect(feed.placing == 0, "and lets go when it leaves")
        w.close()
    }

    /// R338: Line and skins-only place the map too, so their trips ask for it before the model loads, as Traveler's does.
    @Test func everyTemplatesTripAsksBeforeItsMapLoads() {
        let m = LineProbe.trip(.onBoard)
        for (template, expected) in [(TemplateTraveler.template, 1), (TemplateRegistry.template("line"), 1), (Template.skinsOnly, 1)] {
            let feed = FakeMapFeed(map: nil)
            let view = TripScreen(model: m, send: { _ in }).chassisMapFeed(feed)
                .look(Look(theme: ThemeWayfinder.theme, template: template))
            let w = Self.host(view)
            #expect(feed.placing == expected, "\(template.id): placing \(feed.placing)")
            w.contentView = NSView()
            Self.spin()
            #expect(feed.placing == 0, "\(template.id): released")
            w.close()
        }
    }

    @Test func anEndedTripDoesNotAsk() {
        let feed = FakeMapFeed(map: TravelerProbe.mapModel())
        let w = Self.host(TripScreen(model: LineProbe.trip(.ended), send: { _ in }).chassisMapFeed(feed)
            .look(Look(theme: ThemeWayfinder.theme, template: TemplateTraveler.template)))
        #expect(feed.placing == 0, "an ended trip keeps no map running (F9)")
        w.close()
    }
}
#endif
