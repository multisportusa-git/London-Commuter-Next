@testable import Presentation
@testable import Application
@testable import Domain
@testable import TestSupport
import Foundation
import SwiftUI
import Testing
@testable import ThemeGrid
@testable import ThemeWayfinder

// ADR-033 PR 2: the pure part of the map host. `MapScene` (what to draw, from the model and tokens) and `MapProjection`.
// One test per row of the ADR's failure-mode table that belongs to the drawing. Each was checked red: the mutations listed
// in the PR description (rule removed, test fails).

@MainActor
private let tokens = ThemeWayfinder.theme.tokens(for: .light)

@MainActor
private func scene(_ m: TripMapModel?, officialLine: Color? = nil, now: Date = MapFx.t0, glyph: MapGlyphDraw? = nil) -> MapScene {
    MapScene.make(m, tokens: tokens, officialLine: officialLine, now: now, glyph: glyph)
}

@Suite("ADR-033 PR 2: MapScene")
@MainActor
struct MapSceneTests {
    // MARK: The line

    @Test func theLineIsSplitWhereTheGlyphIsDrawnNotWhereTheEvidenceIs() throws {
        // While the glide catches up the glyph is behind the evidence: the grey passed part must not run past it.
        let s = scene(MapFx.model(), glyph: MapGlyphDraw(point: MapFx.pt(1.0), heading: 90))
        let split = try #require(s.passed.last)
        #expect(abs(split.longitude - MapFx.pt(1.0).longitude) < 0.0002)
    }

    @Test func theLineIsSplitAtTheVehicle() throws {
        let s = scene(MapFx.model())
        #expect(s.passed.count >= 2 && s.ahead.count >= 2)
        let split = try #require(s.passed.last)
        #expect(split == s.ahead.first, "one line: where it was passed is where it is ahead")
        #expect(abs(split.longitude - MapFx.pt(1.5).longitude) < 0.0002, "at the vehicle")
        #expect(s.passed.first == MapFx.pt(0) && s.ahead.last == MapFx.pt(4))
        #expect(s.linePoints.first == MapFx.pt(0) && s.linePoints.last == MapFx.pt(4))
    }

    @Test func beforeBoardingTheWholeLegIsAheadAndThereIsNoGlyph() {
        let s = scene(MapFx.model(vehicle: .some(nil)))
        #expect(s.passed.isEmpty && s.ahead == MapFx.route && s.glyph == nil)
        #expect(s.lines.first?.key == .mapSourceNone, "the line says why: the position is not known")
    }

    @Test func aStaleOrPastTheStopVehicleKeepsItsGlyphAndSaysWhy() throws {
        // JB 26 Oct: old data and a vehicle past the stop are flagged, never dropped.
        let base = MapFx.vehicle(at: 1.5)
        let stale = TripMapModel.Vehicle(point: base.point, heading: base.heading, chainage: base.chainage, target: base.target,
                                         basis: .interpolated, source: .estimated, asOf: MapFx.t0, fixAge: nil, heldAtList: false,
                                         dataAsOf: MapFx.t0.addingTimeInterval(-200), isStale: true, passedBoardingStop: true)
        let s = scene(MapFx.model(vehicle: .some(stale)))
        let glyph = try #require(s.glyph, "not dropped")
        #expect(glyph.stale && glyph.passedStop && glyph.estimated)
        #expect(glyph.ring(style: s.style) != nil, "the dashed ring")
        let fresh = try #require(scene(MapFx.model()).glyph)
        #expect(!fresh.stale && !fresh.passedStop)
    }

    private func flagged(stale: Bool, passed: Bool) -> TripMapModel {
        let base = MapFx.vehicle(at: 1.5)
        let v = TripMapModel.Vehicle(point: base.point, heading: base.heading, chainage: base.chainage, target: base.target,
                                     basis: .interpolated, source: .estimated, asOf: MapFx.t0, fixAge: nil, heldAtList: false,
                                     dataAsOf: MapFx.t0.addingTimeInterval(-200), isStale: stale, passedBoardingStop: passed)
        return MapFx.model(vehicle: .some(v))
    }

    @Test func aStaleVehicleGetsAnAmberNoticeFirstWithReadableInk() throws {
        let s = scene(flagged(stale: true, passed: false))
        #expect(s.staleNoticeFirst && s.lines.first?.key == .mapVehicleStale, "JB 26 Oct: a stale-data notification on amber")
        #expect(CommuterContrast.ratio(s.style.noticeInk, s.style.noticeFill) >= 4.5, "white or black, whichever reads")
        #expect(!scene(flagged(stale: false, passed: false)).staleNoticeFirst)
        #expect(scene(flagged(stale: false, passed: false)).lines.first?.key != .mapVehicleStale)
    }

    @Test func aVehiclePastTheStopAsksWhatToDo() throws {
        let s = scene(flagged(stale: false, passed: true))
        let p = try #require(s.passedPrompt, "continue / next / stop")
        #expect(p.title.key == .mapPassedPrompt && p.continueTracking.key == .mapPassedContinue)
        #expect(p.showNext.key == .mapPassedNext && p.stopShowing.key == .mapPassedStop)
        #expect(scene(flagged(stale: false, passed: false)).passedPrompt == nil)
    }

    @Test func thePopUpNamesTheVehicleFromTheCatalogueAndNeverStartsLowercase() throws {
        let p = try #require(scene(flagged(stale: false, passed: true)).passedPrompt)
        guard case .phrase(let noun)? = p.title.values["vehicle"] else { Issue.record("the vehicle word is a catalogue phrase"); return }
        #expect(noun.key == MapScene.vehicleNoun(.bus) && noun.key == .mapVehicleBus)
        #expect(MapScene.vehicleNoun(.riverBus) == .mapVehicleBoat && MapScene.vehicleNoun(.tube) == .mapVehicleTrain)
        #expect(MapScene.vehicleNoun(.unknown) == .mapVehicleGeneric)
        for variant in [CopyVariant.full, .short, .spoken] {
            let first = CopyKey.mapPassedPrompt.text(variant).first
            #expect(first?.isUppercase == true, "\(variant): the pop-up title starts with a capital")
        }
    }

    @Test func continueTrackingSilencesThePopUpButKeepsTheGlyph() throws {
        let base = MapFx.vehicle(at: 1.5)
        let v = TripMapModel.Vehicle(point: base.point, heading: base.heading, chainage: base.chainage, target: base.target,
                                     basis: .interpolated, source: .estimated, asOf: MapFx.t0, fixAge: nil, heldAtList: false,
                                     dataAsOf: MapFx.t0, passedBoardingStop: true, promptDismissed: true)
        let s = scene(MapFx.model(vehicle: .some(v)))
        #expect(s.passedPrompt == nil && s.glyph?.passedStop == true)
    }

    // MARK: The whole run (JB 26 Oct)

    private let wholeRun: [GeoPoint] = (-2...6).map { MapFx.pt(Double($0)) }

    @Test func theWholeRunIsDrawnAndEverythingBehindTheVehicleIsGrey() throws {
        let s = scene(MapFx.model(run: wholeRun))
        #expect(s.linePoints.first == MapFx.pt(-2) && s.linePoints.last == MapFx.pt(6), "origin to terminus, not only the trip")
        let split = try #require(s.passed.last)
        #expect(abs(split.longitude - MapFx.pt(1.5).longitude) < 0.0002, "grey ends at the vehicle")
        #expect(s.passed.first == MapFx.pt(-2), "the run's start is behind it: grey")
    }

    /// A run that retraces a road: out east to point 2, back west over the same road to point -2. The vehicle is on the way back at
    /// point 1 (3 of the 6 steps along), the track-scale chainage 500 m + 3 steps (the run begins at 500 m).
    private let spurRun: [GeoPoint] = [MapFx.pt(0), MapFx.pt(2), MapFx.pt(-2)]
    private func spurVehicle() -> (TripMapModel.Vehicle, unit: Double) {
        let unit = RoutePath(spurRun.map(\.coordinate)).length / 6
        let c = 500 + 3 * unit
        let v = TripMapModel.Vehicle(point: MapFx.pt(1), heading: 270, chainage: c, target: MotionTarget(chainage: c, speed: 0, upper: c),
                                     basis: .interpolated, source: .estimated, asOf: MapFx.t0, fixAge: nil, heldAtList: false)
        return (v, unit)
    }

    @Test func aRunThatRetracesARoadSplitsAtTheGlyphsOwnPassNotTheFirst() throws {
        let (v, _) = spurVehicle()
        let s = scene(MapFx.model(vehicle: .some(v), run: spurRun, pathOrigin: 500))
        #expect(s.passed.contains(MapFx.pt(2)), "grey takes in the whole outbound pass to the turn-round, not only the first metres")
        #expect(s.passed.count >= 3 && s.ahead.first.map { abs($0.longitude - MapFx.pt(1).longitude) < 0.0002 } == true)
        #expect(s.ahead.last == MapFx.pt(-2), "what is still to run on the way back stays in the line's colour")
    }

    @Test func withNoVehicleTheRunBehindTheTripsStartIsGrey() throws {
        let s = scene(MapFx.model(vehicle: .some(nil), run: wholeRun))
        #expect(s.glyph == nil)
        let split = try #require(s.passed.last)
        #expect(abs(split.longitude - MapFx.pt(0).longitude) < 0.0002, "grey ends at the boarding stop")
        #expect(s.ahead.last == MapFx.pt(6))
    }

    @Test func theRunsStopsOutsideTheTripAreDrawnTheOnesBeforeGrey() throws {
        func outside(_ position: Int, _ at: Double) -> TripMapModel.Stop {
            TripMapModel.Stop(position: position, stopID: "o\(position)", name: "O\(position)", point: Sourced(MapFx.pt(at), source: .timetable, asOf: MapFx.t0),
                              chainage: nil, isBoarding: false, isAlighting: false, status: nil)
        }
        let s = scene(MapFx.model(run: wholeRun, runStops: [outside(-1, -1), outside(5, 5)]))
        let before = try #require(s.stops.first { $0.id == "-1:o-1" })
        let after = try #require(s.stops.first { $0.id == "5:o5" })
        #expect(before.role == .passed && before.isOutsideTrip, "behind the trip: greyed")
        #expect(after.role == .ahead && after.isOutsideTrip && !after.isBoarding && !after.isAlighting)
        #expect(s.stops.filter { !$0.isOutsideTrip }.count == MapFx.stops().count, "the trip's own marks are unchanged")
    }

    @Test func iAmOnThisIsOfferedWhileWatchingTheVehicleComeBeforeTheStop() {
        for phase in [LegPhase.planned, .walking] {
            #expect(scene(MapFx.model(phase: phase)).imOnThis != nil, "\(phase): watching it come, with a way to say I'm on it")
        }
        for phase in [LegPhase.atStop, .boarding, .onBoard, .approaching] {
            #expect(scene(MapFx.model(phase: phase)).imOnThis == nil, "\(phase): the trip screen has it, or the rider is on board")
        }
        #expect(scene(MapFx.model(vehicle: .some(nil), phase: .planned)).imOnThis == nil, "no vehicle on the map: nothing to be on")
    }

    @Test func beforeBoardingThereIsNoAmberLegAndNoGPSDot() {
        // Review of #510: the amber leg and the on-board GPS dot are on-board ideas. A rider with a good fix on the bus road, the coming
        // vehicle at or past the boarding stop (so no approach line): neither shows.
        let rider = TripMapModel.Rider(point: MapFx.pt(0.5), accuracy: 10, asOf: MapFx.t0, style: .dot)
        for phase in [LegPhase.planned, .walking, .atStop, .boarding] {
            let s = scene(MapFx.model(rider: rider, phase: phase))
            #expect(s.mode == .none && s.amber.isEmpty, "\(phase): no amber leg before boarding")
            #expect(s.rider?.gpsDot == false, "\(phase): the rider is a plain dot, not the on-board GPS dot")
        }
    }

    @Test func aModelWithoutARunDrawsTheTripAsBefore() {
        let s = scene(MapFx.model())
        #expect(s.linePoints.first == MapFx.pt(0) && s.linePoints.last == MapFx.pt(4))
    }

    @Test func noGeometryDrawsALineThroughTheStopsAndSaysSo() {
        let s = scene(MapFx.model(geometry: .chords))
        #expect(s.isChords && s.lines.contains { $0.key == .mapChords }, "said, never passed off as the road")
        #expect(!scene(MapFx.model(geometry: .smoothed)).isChords)
    }

    @Test func aRouteWithNoLineOrOnePointDrawsNoLineAndNoGlyphButKeepsItsStops() {
        for route in [nil, [], [MapFx.pt(0)]] as [[GeoPoint]?] {
            let s = scene(MapFx.model(route: route, vehicle: .some(nil)))
            #expect(s.passed.isEmpty && s.ahead.isEmpty && s.glyph == nil, "route \(String(describing: route?.count))")
            #expect(s.stops.count == 3, "only stops with places, and they have")
            #expect(!s.isEmpty)
            #expect(!s.isChords, "no line to be a chord")
        }
        let none = scene(MapFx.model(route: nil, stops: [], vehicle: .some(nil)))
        #expect(none.isEmpty, "nothing at all to draw")
    }

    @Test func aVehicleAtTheEndsOfTheLegLeavesAWholeLine() {
        let atStart = scene(MapFx.model(vehicle: .some(MapFx.vehicle(at: 0))))
        #expect(atStart.passed.isEmpty && atStart.ahead.count >= 2)
        let atEnd = scene(MapFx.model(vehicle: .some(MapFx.vehicle(at: 4, upper: 4 * MapFx.step))))
        #expect(atEnd.ahead.isEmpty && atEnd.passed.count >= 2, "a line is never one point")
    }

    // MARK: Stops

    @Test func stopsCarryTheListsStatusAsTheirRole() {
        let s = scene(MapFx.model(stops: MapFx.stops([.passed, .next, .upcoming])))
        #expect(s.stops.map(\.role) == [.passed, .next, .ahead])
        #expect(s.stops.map(\.isBoarding) == [true, false, false] && s.stops.map(\.isAlighting) == [false, false, true])
        let odd = scene(MapFx.model(stops: MapFx.stops([.current, .skipped, nil])))
        #expect(odd.stops.map(\.role) == [.here, .skipped, .ahead], "a stop the list has no row for is simply ahead")
    }

    @Test func aBusStopIsNeverAPlatform() {
        let s = scene(MapFx.model(mode: .bus))
        let all = ([s.text(.full), s.text(.spoken)] + s.stops.map(\.name)).joined(separator: " ")
        #expect(!all.localizedCaseInsensitiveContains("platform"))
        #expect(s.glyph?.symbol == "bus.fill")
        #expect(scene(MapFx.model(mode: .tube)).glyph?.symbol == "tram.fill.tunnel")
    }

    // MARK: The position source (spec 11.1 rule 2; the map never says "live" alone)

    @Test func aNationalRailTrainIsEstimatedFromTheRailwaysTimesNotTfLs() {
        // Review of #510, finding 2: Darwin's times are not TfL's.
        func key(_ mode: WireMode) -> CopyKey? {
            scene(MapFx.model(mode: mode, vehicle: .some(MapFx.vehicle()), isLive: true), now: MapFx.t0.addingTimeInterval(40)).lines.first?.key
        }
        #expect(key(.nationalRail) == .mapSourceRail)
        #expect(key(.bus) == .mapSourceTfL)
    }

    @Test func theSourceLineSaysHowTheGlyphIsPlaced() {
        func key(_ v: TripMapModel.Vehicle?, live: Bool = true) -> CopyKey? {
            scene(MapFx.model(vehicle: .some(v), isLive: live), now: MapFx.t0.addingTimeInterval(40)).lines.first?.key
        }
        let gps = { (b: VehicleMapPosition.Basis) in MapFx.vehicle(basis: b, source: .fromYourGPS, fixAge: 40) }
        #expect(key(gps(.riderGPS)) == .mapSourceGPS)
        #expect(key(gps(.riderHeld)) == .mapSourceHeld)
        // The model's rule: a train carried through a tunnel is `.estimated` (TfL gives times, not places) but its place is
        // the rider's last fix carried on, and the line says so (the builder never gives it `.fromYourGPS`).
        #expect(key(MapFx.vehicle(basis: .tunnelCarry, source: .estimated, fixAge: 40), live: true) == .mapSourceCarried)
        #expect(key(MapFx.vehicle(basis: .tunnelCarry, source: .estimated, fixAge: 40), live: false) == .mapSourceCarried)
        // The glyph is held at the list's next stop while the rider's fix is ahead of it: the line does not say it is the GPS's place.
        #expect(key(MapFx.vehicle(basis: .riderGPS, source: .fromYourGPS, fixAge: 3, heldAtList: true)) == .mapSourceListHold)
        #expect(key(MapFx.vehicle(), live: true) == .mapSourceTfL)
        #expect(key(MapFx.vehicle(), live: false) == .mapSourceDue)
        #expect(key(nil) == .mapSourceNone)
    }

    @Test func aRidersFixSaysItsAgeNeverLive() {
        let v = MapFx.vehicle(basis: .riderGPS, source: .fromYourGPS, asOf: MapFx.t0, fixAge: 40)
        let s = scene(MapFx.model(vehicle: .some(v)), now: MapFx.t0.addingTimeInterval(40))
        #expect(s.lines.first?.text(.full) == "From your GPS, 40\u{00A0}s\u{00A0}ago")
        #expect(s.lines.first?.text(.spoken).contains("40 seconds") == true || s.lines.first?.text(.spoken).contains("40") == true)
        #expect(!s.text().localizedCaseInsensitiveContains("live"))
        // A clock that moved back is an age of nothing, not a negative one.
        let back = scene(MapFx.model(vehicle: .some(v)), now: MapFx.t0.addingTimeInterval(-500))
        #expect(back.lines.first?.text(.full).contains("-") == false)
    }

    @Test func aStaleAnswerSaysHowOldItIs() {
        let stale = TripFreshness(kind: .stale, asOf: MapFx.t0.addingTimeInterval(-120))
        let s = scene(MapFx.model(freshness: stale))
        #expect(s.lines.contains { $0.key == .mapDataAge }, "the second line: how old the answer is")
        #expect(!scene(MapFx.model()).lines.contains { $0.key == .mapDataAge }, "a live one needs no second line")
    }

    @Test(arguments: RiderAbsence.allCases)
    func withoutTheRiderThereIsOneLineWhy(_ why: RiderAbsence) {
        let s = scene(MapFx.model(absence: why))
        #expect(s.rider == nil)
        let line = s.lines.last
        #expect(line?.key.rawValue.hasPrefix("map.rider.") == true, "\(why)")
        #expect(line?.text(.full).isEmpty == false && line?.text(.full) != line?.key.rawValue, "words, not a raw key")
    }

    @Test func theRidersDotOrHaloIsDrawnWithItsAccuracy() throws {
        let dot = TripMapModel.Rider(point: MapFx.pt(3), accuracy: 35, asOf: MapFx.t0, style: .dot)
        let r = try #require(scene(MapFx.model(rider: dot)).rider)
        #expect(r.accuracy == 35 && !r.halo && r.point == MapFx.pt(3))
        let halo = TripMapModel.Rider(point: MapFx.pt(1.5), accuracy: 8, asOf: MapFx.t0, style: .halo)
        #expect(try #require(scene(MapFx.model(rider: halo)).rider).halo)
    }

    // MARK: Glide and nil

    @Test func theGlideMovesTheGlyphAndNothingElse() throws {
        let m = MapFx.model()
        let base = scene(m)
        let moved = scene(m, glyph: MapGlyphDraw(point: MapFx.pt(1.8), heading: 45))
        #expect(moved.glyph?.point == MapFx.pt(1.8) && moved.glyph?.heading == 45)
        #expect(moved.stops == base.stops && moved.lines == base.lines && moved.linePoints.count > 0)
        #expect(moved.passed != base.passed, "only the split between passed and ahead follows the glyph")
        // The glide cannot make a glyph where the evidence has no vehicle.
        let none = scene(MapFx.model(vehicle: .some(nil)), glyph: MapGlyphDraw(point: MapFx.pt(1), heading: nil))
        #expect(none.glyph == nil)
    }

    @Test func noModelIsAnEmptySceneThatSaysTheMapIsNotAvailable() {
        let s = scene(nil)
        #expect(s.isEmpty && s.lines.first?.key == .mapUnavailable)
    }

    // MARK: Tokens and the official colour

    @Test func theLineKeepsItsOfficialColourAndEverythingElseIsTheThemes() {
        let official = Color(.sRGB, red: 0.8, green: 0.1, blue: 0.1)
        let a = scene(MapFx.model(), officialLine: official).style
        #expect(a.line == official && a.plateFrame == official && a.lineIsOfficial, "card 4: the official colour is the legacy plate's frame")
        let wayfinder = ThemeWayfinder.theme.tokens(for: .light).colors
        #expect(a.ground == wayfinder.background && a.stopFill == wayfinder.surface && a.rider == wayfinder.info)
        #expect(a.plateFill == .white && a.plateInk == MapStyle.darkInk, "card 4: the legacy plate is white with a near-black glyph on every colour")
        // No source for the colour: the theme's accent, and it says so.
        let fallback = scene(MapFx.model()).style
        #expect(fallback.line == wayfinder.accent && !fallback.lineIsOfficial)
        // Another theme, another look; the official colour is the same in both.
        let grid = MapStyle(tokens: ThemeGrid.theme.tokens(for: .dark), officialLine: official)
        #expect(grid.line == official && grid.ground != a.ground)
    }

    // MARK: Framing and projection

    @Test func theSceneFitsTheModelsFramingElseWhatItDraws() throws {
        let framed = scene(MapFx.model())
        #expect(framed.fittedRegion == GeoRegion.enclosing(MapFx.route))
        let m = MapFx.model(route: nil, stops: [], vehicle: .some(nil))
        #expect(scene(m).fittedRegion == nil, "nothing to fit")
        let noFraming = TripMapModel(tripID: "t", legIndex: 0, legID: "l", phase: .onBoard, line: nil, mode: .bus, route: nil, geometry: nil,
                                     stops: MapFx.stops(), vehicle: nil, rider: nil, riderAbsence: nil, framing: nil, followPoints: [],
                                     asOf: MapFx.t0, freshness: TripFreshness(kind: .live, asOf: MapFx.t0))
        #expect(scene(noFraming).fittedRegion != nil, "falls back to the points drawn")
    }

    @Test func theProjectionPutsNorthUpEastRightAndNeverStretches() throws {
        let region = try #require(GeoRegion.enclosing(MapFx.route))
        let p = try #require(MapProjection(region: region, size: CGSize(width: 400, height: 200)))
        let mid = p.point(p.centre)
        #expect(abs(mid.x - 200) < 0.01 && abs(mid.y - 100) < 0.01)
        let east = p.point(MapFx.pt(4)), west = p.point(MapFx.pt(0))
        #expect(east.x > west.x && abs(east.y - west.y) < 0.01)
        let north = p.point(GeoPoint(latitude: p.centre.latitude + 0.001, longitude: p.centre.longitude)!)
        #expect(north.y < mid.y, "north is up")
        // One scale on both axes: 0.001 deg north and the same distance east are the same number of points.
        let metres = 0.001 * 111_132
        let east2 = p.point(GeoPoint(latitude: p.centre.latitude, longitude: p.centre.longitude + metres / (111_320 * cos(p.centre.latitude * .pi / 180)))!)
        #expect(abs((east2.x - mid.x) - (mid.y - north.y)) < 0.05)
    }

    // MARK: Glyph symbols and facing (GLYPH-rail-b30)

    @Test func railGlyphsUseTrainSideSymbolOnTheChassisMap() {
        for mode in [WireMode.nationalRail, .overground, .elizabethLine] {
            let s = scene(MapFx.model(mode: mode))
            #expect(s.glyph?.symbol.hasPrefix("train.side") == true, "\(mode): must be a side-on facing glyph")
        }
    }

    @Test func tubeGlyphUsesTunnelSymbolNotTramFill() {
        #expect(scene(MapFx.model(mode: .tube)).glyph?.symbol == "tram.fill.tunnel")
    }

    @Test func dlrGlyphUsesLightRailSymbol() {
        #expect(scene(MapFx.model(mode: .dlr)).glyph?.symbol == "lightrail.fill")
    }

    @Test func trainSideGlyphIsMirroredWhenTravellingWest() {
        let g = MapScene.GlyphMark(point: MapFx.pt(1.5), heading: 270, symbol: "train.side.front.car", estimated: false)
        #expect(g.isMirrored, "heading 270° (west): sin = -1 < -0.05, must flip")
    }

    @Test func trainSideGlyphIsNotMirroredWhenTravellingEast() {
        let g = MapScene.GlyphMark(point: MapFx.pt(1.5), heading: 90, symbol: "train.side.front.car", estimated: false)
        #expect(!g.isMirrored, "heading 90° (east): sin = 1, never flip")
    }

    @Test func nonTrainSideGlyphIsNeverMirrored() {
        for symbol in ["bus.fill", "tram.fill", "ferry.fill", "lightrail.fill", "tram.fill.tunnel"] {
            let g = MapScene.GlyphMark(point: MapFx.pt(1.5), heading: 270, symbol: symbol, estimated: false)
            #expect(!g.isMirrored, "\(symbol): not a train.side symbol, never flip")
        }
    }

    @Test func trainSideGlyphWithNilHeadingIsNeverMirrored() {
        // guard let heading short-circuits: no heading means no flipping, regardless of symbol (FM: heading = nil)
        let g = MapScene.GlyphMark(point: MapFx.pt(1.5), heading: nil, symbol: "train.side.front.car", estimated: false)
        #expect(!g.isMirrored, "heading nil: guard exits, isMirrored must be false")
    }

    @Test func aSizeOrRegionThatIsNotOneProjectsNothing() throws {
        let region = try #require(GeoRegion.enclosing(MapFx.route))
        for size in [CGSize.zero, CGSize(width: -1, height: 10), CGSize(width: CGFloat.nan, height: 10), CGSize(width: 10, height: CGFloat.infinity)] {
            #expect(MapProjection(region: region, size: size) == nil, "\(size)")
        }
        let bad = GeoRegion(latitude: 51.5, longitude: -0.1, latitudeDelta: Double.nan, longitudeDelta: 0.01)
        #expect(MapProjection(region: bad, size: CGSize(width: 10, height: 10)) == nil)
        #expect(MapProjection(region: GeoRegion(latitude: 51.5, longitude: -0.1, latitudeDelta: 0, longitudeDelta: 0.01), size: CGSize(width: 10, height: 10)) == nil)
        #expect(MapProjection(region: GeoRegion(latitude: Double.nan, longitude: -0.1, latitudeDelta: 0.01, longitudeDelta: 0.01), size: CGSize(width: 10, height: 10)) == nil)
    }
}
