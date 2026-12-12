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
@testable import TemplateLine
import ThemeWayfinder

// R338 (JB 20 Oct 21:2x): the map host was placed by no template JB can see (Traveler places it, but hands over to the theme's
// skins above its text limit, and JB's size is above it). Line and skins-only now place the Chassis map as a band after what
// to do now (and the vehicle), before the stops, on a live trip. These tests were run red on main first (C2): there Line
// ignores `TripSlotViews.map`, skins-only's trip never builds one, and neither template asks for the feed.

@MainActor
enum BandProbe {
    /// The band's height in points (`TripMapBand.height`; a literal here so the red run compiles on main).
    static let band = 240
    static let scale = 2
    static var line: Template { TemplateLine.template }
    static var skins: Template { .skinsOnly }
    static var templates: [(name: String, template: Template)] { [("line", line), ("skins", skins)] }

    static func drawn(_ f: TripFixture, template: Template, theme: Theme = ThemeWayfinder.theme, feed: FakeMapFeed?,
                      locked: Bool = false, variant: GoldenVariant = .normal) -> LineDrawn {
        TravelerProbe.draw(LineProbe.tripScreen(LineProbe.trip(f)), theme: theme, variant: variant, locked: locked,
                           template: template, feed: feed)
    }

    static func height(_ d: LineDrawn) -> Int? { d.size?.h }

    /// B-3 tile 1 (#600): the map is two blocks beside the band, not one. `TripMapBelow` (the prompt and I'm on) goes directly
    /// under the tile; `TripMapCaptions` (the position-source lines) goes after the page's last slot. Each drawn alone, in the
    /// pixels of the same theme and the same width as the screen (the screens put both inside the column's horizontal Space.l).
    static func alone(_ below: Bool, theme: Theme, template: Template, model: TripMapModel? = TravelerProbe.mapModel()) -> Int {
        let tokens = theme.tokens(for: Appearance(GoldenRender.scheme(for: theme)))
        let block = below ? AnyView(TripMapBelow(tokens: tokens)) : AnyView(TripMapCaptions(tokens: tokens))
        let view = block.padding(.horizontal, Space.l).frame(maxWidth: .infinity, alignment: .leading)
        return TravelerProbe.draw(view, theme: theme, template: template, feed: FakeMapFeed(map: model)).size?.h ?? 0
    }

    /// The map model of the two-block test: the on-board fixture in the planned phase. TripMapBelow takes no room while it has
    /// nothing to show (TripMapBand.swift, "Takes no room while there is nothing to show"), and it shows something only for the
    /// passed-stop prompt or I'm on (MapScene.swift:409, :412: a vehicle and phase planned or walking); the on-board phase has
    /// neither, so there it measures 0 and the block could not be seen inserted.
    static var planned: TripMapModel? { MapFixtures.make(.onBoard, now: LineProbe.now, phase: .planned) }
}

@Suite("R338: Line and the Chassis column place the map")
@MainActor
struct TripMapBandPlacementTests {
    /// Every registered template places the map, so the composition root hands each one the session's feed.
    @Test func everyTemplatePlacesTheMap() {
        for t in TemplateRegistry.all { #expect(t.placesMap, "\(t.id)") }
        let feed = FakeMapFeed(map: nil)
        for (name, t) in BandProbe.templates {
            let got = TripRoot.mapFeed(for: Look(theme: ThemeWayfinder.theme, template: t)) { feed }
            #expect(got != nil, "\(name): the trip screen gets the feed")
        }
    }

    /// A live trip with a map model: the screen grows by the band (and its gap) exactly once, in every theme, on board and
    /// before boarding, and every slot the model asks for is still drawn.
    @Test(arguments: [TripFixture.onBoard, .walking, .atStop])
    func aLiveTripGrowsByTheBandOnce(_ f: TripFixture) throws {
        #expect(LineProbe.trip(f).isActive, "\(f.rawValue) is a live trip")
        for (name, template) in BandProbe.templates {
            for (themeName, theme) in LineProbe.themes {
                let with = BandProbe.drawn(f, template: template, theme: theme, feed: FakeMapFeed(map: TravelerProbe.mapModel()))
                let without = BandProbe.drawn(f, template: template, theme: theme, feed: nil)
                let h1 = try #require(BandProbe.height(with)), h0 = try #require(BandProbe.height(without))
                // The screen grows by the tile and its gap, plus the two blocks B-3 tile 1 (#600) inserts, each as drawn alone:
                //   low  = (band + Space.m) * scale - 4
                //   high = (band + Space.m) * scale + height(TripMapBelow) + height(TripMapCaptions) + 4   (pixels)
                let below = BandProbe.alone(true, theme: theme, template: template)
                let captions = BandProbe.alone(false, theme: theme, template: template)
                let low = (BandProbe.band + Int(Space.m)) * BandProbe.scale - 4
                let high = (BandProbe.band + Int(Space.m)) * BandProbe.scale + below + captions + 4
                #expect(h1 - h0 >= low && h1 - h0 <= high, "\(name) × \(themeName) \(f.rawValue): \(h0) → \(h1)")
                #expect(Set(LineProbe.trip(f).slots).isSubset(of: with.slots), "\(name) × \(themeName) \(f.rawValue): every slot")
            }
        }
    }

    /// B-3 tile 1 (#600): the map is inserted as two blocks. Everything above the tile is drawn as before; from the tile to the
    /// captions it is the same pixels moved down by d1 = the tile with its gap + TripMapBelow; after the captions it is moved down
    /// by d1 + the captions (TripMapCaptions after the last slot). Nothing is drawn over, nothing re-laid out. The two block
    /// heights are measured, each drawn alone in the same theme and width, not taken from the difference being checked.
    @Test func theMapIsInsertedAsTwoBlocks() throws {
        for (name, template) in BandProbe.templates {
            let with = BandProbe.drawn(.onBoard, template: template, feed: FakeMapFeed(map: BandProbe.planned))
            let without = BandProbe.drawn(.onBoard, template: template, feed: nil)
            let a = try #require(with.png.flatMap(GoldenRender.pixels)), b = try #require(without.png.flatMap(GoldenRender.pixels))
            #expect(a.w == b.w)
            let delta = a.h - b.h
            try #require(delta > 0, "\(name): no band")
            let belowAlone = BandProbe.alone(true, theme: ThemeWayfinder.theme, template: template, model: BandProbe.planned)
            let captionsAlone = BandProbe.alone(false, theme: ThemeWayfinder.theme, template: template, model: BandProbe.planned)
            try #require(belowAlone > 0 && captionsAlone > 0, "\(name): both blocks have a height alone (\(belowAlone), \(captionsAlone))")
            let d1 = (BandProbe.band + Int(Space.m)) * BandProbe.scale + belowAlone
            // The growth must hold both blocks, or the row reads below would run past the end of the drawing.
            try #require(d1 < delta, "\(name): the tile and its prompt leave room for the captions (\(d1) of \(delta))")
            let row = a.w * 4
            // Same within 2/255 a channel: skins-only's cards composite with ±1 rounding that depends on the image height.
            func same(_ ya: Int, _ yb: Int) -> Bool {
                zip(a.rgba[(ya * row)..<((ya + 1) * row)], b.rgba[(yb * row)..<((yb + 1) * row)])
                    .allSatisfy { abs(Int($0) - Int($1)) <= 2 }
            }
            /// Two rows of the with-map drawing.
            func same2(_ y1: Int, _ y2: Int) -> Bool {
                zip(a.rgba[(y1 * row)..<((y1 + 1) * row)], a.rgba[(y2 * row)..<((y2 + 1) * row)])
                    .allSatisfy { abs(Int($0) - Int($1)) <= 2 }
            }
            let y0 = (0..<b.h).first { !same($0, $0) } ?? b.h
            #expect(y0 > 0, "\(name): something is drawn above the band")
            // y1: where the captions come in. Measured (R338 job 5-20261113-225657): the captions follow the page's last slot, and
            // their own top gap (Space.s, blank) lies over the no-map drawing's bottom padding, so no row of the no-map drawing
            // differs at shift d1 and the captions begin at its last row, b.h. If a row does differ, that row is where they begin.
            let y1 = (y0..<b.h).first { !same($0 + d1, $0) } ?? b.h
            #expect((y0..<y1).allSatisfy { same($0 + d1, $0) }, "\(name): from the band to the captions, moved down by \(d1) px (band at \(y0))")
            let d2 = d1 + captionsAlone
            #expect((y1..<b.h).allSatisfy { same($0 + d2, $0) }, "\(name): under the captions, moved down by \(d2) px (captions at \(y1))")
            // The captions are drawn: between their start and the end of the with-map drawing, not every row is the blank row they
            // begin with.
            if d2 == delta {
                let blank = y1 + d1
                #expect((blank..<a.h).contains { !same2($0, blank) }, "\(name): the captions are drawn (from row \(blank) of \(a.h))")
            }
            #expect(d2 == delta, "\(name): the two blocks measured alone make the whole growth (\(d2) vs \(delta))")
        }
    }

    /// The band follows the vehicle when there is one, else what to do now; with neither, there is no band.
    @Test func theBandsAnchorInTheModelsOrder() {
        #expect(TripMapBand.anchor(in: [.tripHeader, .tripNow, .tripVehicle, .tripProgress, .tripFooter]) == .tripVehicle)
        #expect(TripMapBand.anchor(in: [.tripHeader, .tripNow, .tripProgress, .tripFooter]) == .tripNow)
        #expect(TripMapBand.anchor(in: [.tripFooter]) == nil)
        #expect(Int(TripMapBand.height) == BandProbe.band)
    }
}

@Suite("R338: the band's failure modes (ADR-033 table)")
@MainActor
struct TripMapBandFailureTests {
    /// No GPS fix, a National Rail leg, the leg's line not loaded: a feed with no model draws exactly the screen with no
    /// feed (no empty band, no gap), on every live and closed fixture.
    @Test(arguments: [TripFixture.onBoard, .walking, .atStop, .stale, .offline, .ended, .abandoned])
    func aFeedWithNoModelDrawsNoBand(_ f: TripFixture) {
        for (name, template) in BandProbe.templates {
            let withFeed = BandProbe.drawn(f, template: template, feed: FakeMapFeed(map: nil))
            let without = BandProbe.drawn(f, template: template, feed: nil)
            #expect(withFeed.png == without.png, "\(name) \(f.rawValue): no model, no band")
        }
    }

    /// An ended or closed trip shows no map even if the feed still holds a last model.
    @Test(arguments: [TripFixture.ended, .abandoned])
    func anEndedTripHasNoMap(_ f: TripFixture) {
        for (name, template) in BandProbe.templates {
            let withModel = BandProbe.drawn(f, template: template, feed: FakeMapFeed(map: TravelerProbe.mapModel()))
            let without = BandProbe.drawn(f, template: template, feed: nil)
            #expect(withModel.png == without.png, "\(name) \(f.rawValue)")
        }
    }

    /// Locked: the map holds still inside the lock gate and nothing moves.
    @Test func lockedWithABandChangesNoLayout() throws {
        for (name, template) in BandProbe.templates {
            let feed = FakeMapFeed(map: TravelerProbe.mapModel())
            let locked = BandProbe.drawn(.onBoard, template: template, feed: feed, locked: true)
            let unlocked = BandProbe.drawn(.onBoard, template: template, feed: feed, locked: false)
            #expect(locked.size?.w == unlocked.size?.w && locked.size?.h == unlocked.size?.h, "\(name)")
            #expect(!LineProbe.isBlank(locked.png), "\(name)")
        }
    }

    /// High Contrast: the band is drawn (the screen still grows by it) and the screen is not blank.
    @Test func highContrastKeepsTheBand() throws {
        for (name, template) in BandProbe.templates {
            let with = BandProbe.drawn(.onBoard, template: template, feed: FakeMapFeed(map: TravelerProbe.mapModel()), variant: .highContrast)
            let without = BandProbe.drawn(.onBoard, template: template, feed: nil, variant: .highContrast)
            let h1 = try #require(BandProbe.height(with)), h0 = try #require(BandProbe.height(without))
            #expect(h1 - h0 >= BandProbe.band * BandProbe.scale - 4, "\(name): \(h0) → \(h1)")
            #expect(!LineProbe.isBlank(with.png), "\(name)")
        }
    }
}

/// The renders the R338 decisions page shows (Line and skins-only × every theme, on board and before boarding, with and
/// without the map). Written to `R338_RENDER_DIR` (default /tmp/claude-503/r338-renders); never fails on a write.
@Suite("R338: renders for the decisions page")
@MainActor
struct TripMapBandRenderExport {
    static let folder = URL(fileURLWithPath: ProcessInfo.processInfo.environment["R338_RENDER_DIR"] ?? "/tmp/claude-503/r338-renders")

    @Test func writesTheRenders() throws {
        try? FileManager.default.createDirectory(at: Self.folder, withIntermediateDirectories: true)
        var written = 0
        for (name, template) in BandProbe.templates {
            for (themeName, theme) in LineProbe.themes where themeName != "wireframe" {
                for f in [TripFixture.onBoard, .walking] {
                    for (suffix, feed) in [("map", FakeMapFeed(map: TravelerProbe.mapModel(f == .walking ? .beforeBoarding : .onBoard))),
                                           ("nomap", nil)] as [(String, FakeMapFeed?)] {
                        guard let png = BandProbe.drawn(f, template: template, theme: theme, feed: feed).png else { continue }
                        let url = Self.folder.appendingPathComponent("\(name)-\(themeName)-\(f.rawValue)-\(suffix).png")
                        if (try? png.write(to: url)) != nil { written += 1 }
                    }
                }
            }
        }
        #expect(written > 0)
    }
}
