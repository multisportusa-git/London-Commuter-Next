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
import ThemeGrid
import ThemeWayfinder

// ADR-033 PR 2: the fixed-clock drawing (what Theme Lab and the goldens render), the optional `map` on the slot views, and
// the trip screen handing a template the map. Each test was checked red (mutations in the PR description).

@MainActor
final class FakeMapFeed: ChassisMapFeed {
    var map: TripMapModel?
    private(set) var refreshed: [Date] = []
    private(set) var foregrounds = 0
    private(set) var placing = 0
    init(map: TripMapModel? = nil) { self.map = map }
    func refreshMap(at now: Date) { refreshed.append(now) }
    func noteForeground() { foregrounds += 1 }
    func beginPlacing() -> MapPlacingToken {
        placing += 1
        return MapPlacingToken { [weak self] in self?.placing -= 1 }
    }
}

@MainActor
private func draw(_ model: TripMapModel?, theme: Theme = ThemeWayfinder.theme, scheme: ColorScheme = .light,
                  official: Color? = nil, height: CGFloat = 320, part: ChassisMapPart = .tile) -> Data? {
    let tokens = theme.tokens(for: Appearance(scheme))
    let map = ChassisMap(model: model, tokens: tokens, part: part).frame(height: height)
        .chassisLineColour(official.map { c in { _, _ in c } })
    return GoldenRender.png(map.look(Look(theme: theme)), scheme: scheme)
}

@Suite("ADR-033 PR 2: the fixed-clock map drawing")
@MainActor
struct ChassisMapDrawingTests {
    @Test func theSameModelDrawsTheSamePicture() throws {
        let a = try #require(draw(MapFx.model()))
        #expect(a == draw(MapFx.model()), "no tiles, no clock: byte for byte")
        #expect(a != draw(MapFx.model(vehicle: .some(nil))), "the glyph is drawn")
        #expect(a != draw(MapFx.model(stops: MapFx.stops([.upcoming, .upcoming, .upcoming]))), "the stops carry the list's status")
        // B-3 tile 1 (#600) moved the line saying why there is no dot from the tile to the captions (the foot of the page).
        let captions = try #require(draw(MapFx.model(), part: .captions))
        #expect(captions != draw(MapFx.model(absence: .denied), part: .captions), "and the line saying why there is no dot")
    }

    @Test func theLineIsDrawnInTheLinesOfficialColourWhenTheAppSuppliesIt() throws {
        let red = Probe.groundRed
        let with = try #require(draw(MapFx.model(), official: red))
        #expect(Probe.redPixels(with) > 300, "the line (and the plate) are in the official colour")
        #expect(Probe.redPixels(try #require(draw(MapFx.model()))) == 0, "without a source the theme's accent, never invented")
    }

    @Test func aThemeStylesTheMapThroughItsTokensOnly() throws {
        let wayfinder = try #require(draw(MapFx.model(), theme: ThemeWayfinder.theme))
        let grid = try #require(draw(MapFx.model(), theme: ThemeGrid.theme, scheme: .dark))
        #expect(wayfinder != grid)
        #expect(grid == draw(MapFx.model(), theme: ThemeGrid.theme, scheme: .dark))
    }

    @Test func aModelWithNothingToDrawStillShowsTheGroundAndSaysSo() throws {
        let empty = MapFx.model(route: nil, stops: [], vehicle: .some(nil))
        #expect(try #require(draw(empty)) != draw(MapFx.model()))
        _ = draw(nil)       // no model at all: nothing drawn, no crash
    }

    @Test func aSceneWithNoPlacesNeverDividesByZero() throws {
        // A one-point route inside a framing of nothing: the drawing keeps the ground and does not crash.
        let one = MapFx.model(route: [MapFx.pt(0)], stops: [], vehicle: .some(nil))
        #expect(draw(one) != nil)
        let scene = MapScene.make(one, tokens: ThemeWayfinder.theme.tokens(for: .light), now: MapFx.t0)
        #expect(scene.passed.isEmpty && scene.ahead.isEmpty)
    }
}

@Suite("ADR-033 PR 2: the map on the slot views")
@MainActor
struct MapSlotViewsTests {
    @Test func slotViewsHaveNoMapByDefaultAndSlotIDsAreUnchanged() {
        #expect(TripSlotViews(ordered: []).map == nil)
        let placed = TripSlotViews(ordered: []).placing(map: AnyView(Text("map")))
        #expect(placed.map != nil && placed.slots.isEmpty, "the map is not a slot")
        // The board's slot views are built exactly as before; the map is nil until the Traveler board (P7).
        let board = Probe.board
        let ctx = SlotContext(tokens: ThemeWayfinder.theme.tokens(for: .light), send: { _ in })
        let views = BoardScreen.slotViews(board, skins: ThemeWayfinder.theme.skins, ctx: ctx, now: Probe.now)
        #expect(views.map == nil)
        #expect(views.slots.first == .boardHeader)
        #expect(!SlotID.allCases.map(\.rawValue).contains("map") && !SlotID.allCases.map(\.rawValue).contains("tripMap"))
    }

    @Test func theTripScreenHandsATemplateTheMapOnlyWhenTheAppSuppliesAFeed() {
        final class Seen { var map: Bool?; var slots: [SlotID] = [] }
        let seen = Seen()
        let template = Template(id: .traveler, trip: ScreenTemplate(screen: { _, _, slots in
            seen.map = slots.map != nil
            seen.slots = slots.slots
            return AnyView(VStack { if let map = slots.map { map.frame(height: 200) } })
        }))
        let model = TripScreenModel.make(TripFixtures.make(.onBoard, now: Probe.now))
        _ = Probe.render(TripScreen(model: model, send: { _ in }), template: template)
        #expect(seen.map == false, "no feed: no map, the screen is drawn without it")

        let feed = FakeMapFeed(map: MapFx.model())
        let withFeed = TripScreen(model: model, send: { _ in }).environment(\.chassisMapFeed, feed)
        let with = Probe.render(withFeed, template: template)
        #expect(seen.map == true)
        #expect(seen.slots == model.slots, "the slot views are the same ones, in the same order")
        #expect(with != Probe.render(TripScreen(model: model, send: { _ in }), template: template), "and the map is drawn")
    }

    @Test func aFeedWithNoMapDrawsTheScreenWithoutOne() {
        let template = Template(id: .traveler, trip: ScreenTemplate(screen: { _, _, slots in AnyView(VStack { slots.map }) }))
        let model = TripScreenModel.make(TripFixtures.make(.onBoard, now: Probe.now))
        let none = Probe.render(TripScreen(model: model, send: { _ in }).environment(\.chassisMapFeed, FakeMapFeed(map: nil)), template: template)
        #expect(none == Probe.render(TripScreen(model: model, send: { _ in }), template: template), "the host's nil path")
    }

    /// R338 (JB 20 Oct 21:2x): Commuter places the map as a band on a live trip; a feed with no model changes no pixel.
    @Test func commuterPlacesTheMapOnlyWhenTheFeedHasAModel() throws {
        let model = TripScreenModel.make(TripFixtures.make(.onBoard, now: Probe.now))
        let plain = Probe.render(TripScreen(model: model, send: { _ in }))
        let empty = Probe.render(TripScreen(model: model, send: { _ in }).environment(\.chassisMapFeed, FakeMapFeed(map: nil)))
        let fed = Probe.render(TripScreen(model: model, send: { _ in }).environment(\.chassisMapFeed, FakeMapFeed(map: MapFx.model())))
        #expect(plain != nil && plain == empty, "no model: not a pixel changes")
        #expect(fed != nil && fed != plain, "a model: the band is drawn")
    }
}

@Suite("ADR-033 PR 2: Theme Lab map fixture")
@MainActor
struct ThemeLabMapTests {
    @Test func everyMapFixtureIsDrawnInEveryThemeAndVariant() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("ThemeLabMap-\(UUID())")
        defer { try? FileManager.default.removeItem(at: folder) }
        var required = 0, drawn = 0
        let results = try ThemeLabExport.runMaps(into: folder, themes: ThemeRegistry.all, now: MapFixtures.referenceNow, required: &required, drawn: &drawn)
        #expect(Set(results.keys) == ["wayfinder", "wireframe", "convoy", "grid", "obsidian", "hallows"])
        #expect(required == ThemeRegistry.all.count * MapFixture.allCases.count * 3 && drawn == required, "\(drawn)/\(required)")
        for (theme, rows) in results {
            #expect(rows.count == MapFixture.allCases.count * 3, "\(theme)")
            #expect(!rows.values.contains("missing"), "\(theme)")
        }
    }

    @Test func theFixturesAreWhatTheyClaimToBe() throws {
        let now = MapFixtures.referenceNow
        #expect(MapFixtures.make(.onBoard)?.rider?.style == .halo && MapFixtures.make(.onBoard)?.vehicle?.source == .fromYourGPS)
        #expect(MapFixtures.make(.estimated)?.vehicle?.source == .estimated && MapFixtures.make(.estimated)?.rider == nil)
        #expect(MapFixtures.make(.chords)?.geometry == .chords)
        #expect(MapFixtures.make(.noLocation)?.riderAbsence == .denied)
        #expect(MapFixtures.make(.beforeBoarding)?.vehicle == nil)
        #expect(MapFixtures.make(.stale)?.freshness.kind == .stale)
        for f in MapFixture.allCases {
            let m = try #require(MapFixtures.make(f, now: now), "\(f)")
            #expect(m.route?.value.count == 12 && m.stops.count == 5)
            // The stops sit on the drawn line: the glyph on a stop's dot is on the line.
            let scene = MapScene.make(m, tokens: ThemeWayfinder.theme.tokens(for: .light), now: now)
            #expect(!scene.isEmpty && scene.stops.count == 5, "\(f)")
        }
    }
}
