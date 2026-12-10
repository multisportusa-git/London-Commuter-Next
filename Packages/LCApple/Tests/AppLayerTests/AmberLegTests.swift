@testable import Presentation
@testable import Application
@testable import Domain
@testable import TestSupport
import CoreLocation
import Foundation
import SwiftUI
import Testing
@testable import ThemeGrid
@testable import ThemeWayfinder

// Card 4 (JB 20 Oct 11:3x: the legacy plate always; amber leg + dotted GPS dot when the rider's GPS and the glyph are NOT tracked and
// synced; the plate alone when they are; H1 with no verified GPS point; the line colour beyond the leg). The rules first, as pure
// functions and as the scene they make, then the look. Each rule has a test that failed first (the red run is the commit before the fix).

@MainActor private let tokens = ThemeWayfinder.theme.tokens(for: .light)
private let red = Color(.sRGB, red: 0xDC / 255, green: 0x24 / 255, blue: 0x1F / 255)

/// A vehicle the rider's fresh good fix has placed (basis .riderGPS, fix age 3 s) unless said otherwise.
private func gpsVehicle(at i: Double = 1.5, asOf: Date = MapFx.t0, fixAge: TimeInterval? = 3, basis: VehicleMapPosition.Basis = .riderGPS,
                        source: Source = .fromYourGPS, heldAtList: Bool = false) -> TripMapModel.Vehicle {
    MapFx.vehicle(at: i, basis: basis, source: source, asOf: asOf, fixAge: fixAge, heldAtList: heldAtList)
}

private func rider(at i: Double, accuracy: Double = 10, style: RiderMarker.Style = .halo, asOf: Date = MapFx.t0) -> TripMapModel.Rider {
    TripMapModel.Rider(point: MapFx.pt(i), accuracy: accuracy, asOf: asOf, style: style)
}

@MainActor private func scene(_ m: TripMapModel, now: Date = MapFx.t0, glyph: MapGlyphDraw? = nil, official: Color? = red) -> MapScene {
    MapScene.make(m, tokens: tokens, officialLine: official, now: now, glyph: glyph)
}

private func path(_ route: [GeoPoint] = MapFx.route) -> RoutePath { RoutePath(route.map(\.coordinate)) }

private func near(_ a: GeoPoint?, _ b: GeoPoint, metres: Double = 2) -> Bool {
    guard let a else { return false }
    return CLLocation(latitude: a.latitude, longitude: a.longitude).distance(from: CLLocation(latitude: b.latitude, longitude: b.longitude)) <= metres
}

private func kinds(_ s: MapScene) -> [MapScene.LineLayer.Kind] { s.lineLayers.map(\.kind) }

@Suite("Card 4: the amber leg (rules)")
@MainActor
struct AmberLegRuleTests {
    // MARK: Tracked and synced: the legacy plate and nothing else

    @Test func whenTheGlyphIsPlacedByTheRidersFixAndTheDotAgreesNothingIsAmberAndThereIsNoGPSDot() throws {
        let s = scene(MapFx.model(vehicle: .some(gpsVehicle()), rider: rider(at: 1.5, style: .halo)))
        #expect(s.mode == .synced)
        #expect(s.amber.isEmpty && !kinds(s).contains(.amber) && !kinds(s).contains(.amberCasing), "synced: the legacy plate only")
        #expect(kinds(s).contains(.ahead) && kinds(s).contains(.passed), "the line as it always was")
        #expect(try #require(s.rider).gpsDot == false, "no GPS dot when synced")
        #expect(s.glyph?.estimated == false)
        // With no separate dot (the model has none and says nothing against it) the glyph's own placement is the evidence.
        #expect(scene(MapFx.model(vehicle: .some(gpsVehicle()), rider: nil)).mode == .synced)
    }

    @Test func aMissingDotThatTheModelExplainsIsNotSynced() {
        for why in [RiderAbsence.stale, .approximateOnly, .noFix] {
            let s = scene(MapFx.model(vehicle: .some(gpsVehicle()), rider: nil, absence: why))
            #expect(s.mode == .estimated, "\(why): the model says there is no usable fix")
            #expect(!s.amber.isEmpty)
        }
    }

    // MARK: H2: a verified GPS point the glyph is not synced with

    @Test func aGoodFixTheGlyphIsNotSyncedWithIsAmberFromTheGPSPointToTheNextStopWithTheDottedDot() throws {
        // The glyph is where the fix put it (1.3) but the rider's dot is 0.4 of a step (55 m) further along the route: not synced.
        let s = scene(MapFx.model(vehicle: .some(gpsVehicle(at: 1.3)), rider: rider(at: 1.7, style: .dot)))
        #expect(s.mode == .gps)
        #expect(near(s.amber.first, MapFx.pt(1.7)) && near(s.amber.last, MapFx.pt(2)), "from the GPS point to the next stop only")
        #expect(kinds(s).contains(.amber) && kinds(s).contains(.amberCasing))
        #expect(kinds(s).contains(.ahead), "past the leg the line keeps its colour: no grey, no flip at stops")
        #expect(near(s.passed.last, MapFx.pt(1.3)), "behind the glyph the travelled part, as before")
        #expect(try #require(s.rider).gpsDot, "the dotted GPS dot")
    }

    @Test func theAmberLegIsOnTopOfTheLineAndItsCasingUnderIt() throws {
        let s = scene(MapFx.model(vehicle: .some(gpsVehicle(at: 1.3)), rider: rider(at: 1.7, style: .dot)))
        let k = kinds(s)
        let ahead = try #require(k.firstIndex(of: .ahead)), casing = try #require(k.firstIndex(of: .amberCasing)), amber = try #require(k.firstIndex(of: .amber))
        #expect(ahead < casing && casing < amber, "line, then the amber leg's casing (hides the line under it), then the leg")
        #expect(s.lineLayers.first { $0.kind == .amber }?.points == s.amber)
    }

    @Test func aGlyphHeldAtTheListsStopWithTheRiderAheadOfItIsGPSAmberFromTheRidersPoint() {
        let s = scene(MapFx.model(vehicle: .some(gpsVehicle(at: 2, heldAtList: true)), rider: rider(at: 2.4, style: .dot)))
        #expect(s.mode == .gps)
        #expect(near(s.amber.first, MapFx.pt(2.4)) && near(s.amber.last, MapFx.pt(4)))
    }

    @Test func aHeldGlyphWhoseDotIsStaleOrDisagreesIsNotSynced() {
        // Held where the rider's last fix put it (a dwell, a red light): the rider's own dot, still within the builder's 30 s, agrees.
        // A dot older than that (the builder would have dropped it as stale) is no verified point: estimated.
        let old = MapFx.t0.addingTimeInterval(-40)
        let held = gpsVehicle(asOf: old, fixAge: 40, basis: .riderHeld)
        #expect(scene(MapFx.model(vehicle: .some(held), rider: rider(at: 1.5, style: .halo, asOf: old))).mode == .estimated, "a 40 s old dot is no verified point")
        // A held glyph the rider's dot is 55 m away from along the route is not synced either.
        let near = gpsVehicle(asOf: MapFx.t0.addingTimeInterval(-6), fixAge: 6, basis: .riderHeld)
        #expect(scene(MapFx.model(vehicle: .some(near), rider: rider(at: 1.9, style: .dot, asOf: MapFx.t0.addingTimeInterval(-6)))).mode != .synced)
    }

    // MARK: Review fix 1: a held glyph at a stop or a red light is tracked and synced (JB: amber must not come and go on every commute)

    @Test func aDwellAtAStopAndARedLightBetweenStopsAreSyncedWhileTheDotIsFresh() throws {
        // The tracker holds the glyph at the last good fix once no new one arrives (5 m distance filter: a bus at a stop). The rider's own
        // dot is still there (the builder keeps it for 30 s) and sits on the glyph (the halo). 30 s at a stop, 20 s at a red light.
        for (label, i, age, heldAtList) in [("30 s dwell at a stop", 2.0, 30.0, false), ("20 s red light between stops", 1.5, 20.0, false),
                                            ("7 s, just past a fresh fix", 1.5, 7.0, false)] {
            let at = MapFx.t0.addingTimeInterval(-age)
            let held = gpsVehicle(at: i, asOf: at, fixAge: age, basis: .riderHeld, heldAtList: heldAtList)
            let s = scene(MapFx.model(vehicle: .some(held), rider: rider(at: i, style: .halo, asOf: at)))
            #expect(s.mode == .synced, "\(label)")
            #expect(s.amber.isEmpty && !kinds(s).contains(.amber), "\(label): the legacy plate only")
            #expect(s.rider?.gpsDot != true, "\(label): no dotted dot")
        }
    }

    // MARK: Review fix 2: agreement is judged along the route, not by the straight line

    @Test func aGPSPlacedGlyphWithTheRiderAgreeingAlongTheRouteIsSyncedOnRailAndOnChords() {
        // A tube line is drawn up to 300 m off the track: the fix is 100 m off the line, abreast of the glyph (the model gives a dot, not a halo).
        let off = GeoPoint(latitude: 51.5 + 100 / 111_132, longitude: -0.1 + 0.002 * 1.5)!
        let dot = TripMapModel.Rider(point: off, accuracy: 10, asOf: MapFx.t0, style: .dot)
        #expect(scene(MapFx.model(mode: .tube, vehicle: .some(gpsVehicle()), rider: dot)).mode == .synced, "rail: 100 m off the drawn line")
        // A chord (the line between two stops) is up to 60 m from the road a bus is on.
        let chord = GeoPoint(latitude: 51.5 + 45 / 111_132, longitude: -0.1 + 0.002 * 1.5)!
        let near = TripMapModel.Rider(point: chord, accuracy: 10, asOf: MapFx.t0, style: .dot)
        let s = scene(MapFx.model(geometry: .chords, vehicle: .some(gpsVehicle()), rider: near))
        #expect(s.mode == .synced && s.amber.isEmpty && s.rider?.gpsDot != true, "bus on a chord: 45 m off the drawn line")
    }

    @Test func aRiderFarAlongTheRouteFromTheGlyphIsNotSyncedOnRailEither() {
        let off = GeoPoint(latitude: 51.5 + 100 / 111_132, longitude: -0.1 + 0.002 * 0.5)!
        let dot = TripMapModel.Rider(point: off, accuracy: 10, asOf: MapFx.t0, style: .dot)
        let s = scene(MapFx.model(mode: .tube, vehicle: .some(gpsVehicle()), rider: dot))
        #expect(s.mode == .gps && s.rider?.gpsDot == true, "138 m behind the glyph along the line")
    }

    // MARK: H1: no verified GPS point

    @Test func withNoVerifiedGPSPointTheLegFromTheLastStopLeftToTheNextIsAmberBehindAndAheadOfTheGlyph() throws {
        let s = scene(MapFx.model(vehicle: .some(MapFx.vehicle(at: 1.5))))
        #expect(s.mode == .estimated)
        #expect(near(s.amber.first, MapFx.pt(0)) && near(s.amber.last, MapFx.pt(2)), "last stop left to the next stop")
        let glyph = try #require(s.glyph).point
        let first = try #require(s.amber.first), last = try #require(s.amber.last)
        #expect(first.longitude < glyph.longitude && glyph.longitude < last.longitude, "the leg runs behind AND ahead of the glyph")
        #expect(kinds(s).contains(.amber) && kinds(s).contains(.ahead))
        #expect(try #require(s.glyph).estimated, "the estimated plate keeps its ring")
    }

    @Test func anyEstimatedOrNotSyncedStateWithoutAVerifiedPointIsH1() {
        let tunnel = MapFx.vehicle(basis: .tunnelCarry, source: .estimated, fixAge: 40)
        let vague = rider(at: 1.5, accuracy: 400, style: .dot)
        let off = TripMapModel.Rider(point: GeoPoint(latitude: 51.51, longitude: -0.1 + 0.003)!, accuracy: 10, asOf: MapFx.t0, style: .dot)
        for (label, m) in [("tunnel carry", MapFx.model(vehicle: .some(tunnel))),
                           ("vague fix", MapFx.model(vehicle: .some(gpsVehicle()), rider: vague)),
                           ("fix 1.1 km off the route", MapFx.model(vehicle: .some(gpsVehicle()), rider: off))] {
            let s = scene(m)
            #expect(s.mode == .estimated && !s.amber.isEmpty, "\(label)")
            #expect(s.rider?.gpsDot != true, "\(label): no verified point, no dotted GPS dot")
        }
    }

    @Test func atAStopTheH1LegRunsFromThatStopToTheNext() {
        let s = scene(MapFx.model(vehicle: .some(MapFx.vehicle(at: 2))))
        #expect(near(s.amber.first, MapFx.pt(2)) && near(s.amber.last, MapFx.pt(4)))
        let atFirst = scene(MapFx.model(vehicle: .some(MapFx.vehicle(at: 0))))
        #expect(near(atFirst.amber.first, MapFx.pt(0)) && near(atFirst.amber.last, MapFx.pt(2)))
    }

    @Test func noVehicleOrNoUsableLineIsNoModeAndNoAmber() {
        #expect(scene(MapFx.model(vehicle: .some(nil))).mode == .none)
        for route in [nil, [], [MapFx.pt(0)], [MapFx.pt(0), MapFx.pt(0)]] as [[GeoPoint]?] {
            let s = scene(MapFx.model(route: route, vehicle: .some(gpsVehicle()), rider: rider(at: 1.5)))
            #expect(s.mode == .none && s.amber.isEmpty, "route \(String(describing: route?.count))")
            #expect(s.rider?.gpsDot != true, "no line, no verified point")
        }
    }

    // MARK: The next stop

    @Test func withNoStopAheadThereIsNoAmberLegInEitherRule() {
        let route = (0...5).map { MapFx.pt(Double($0)) }
        let h2 = scene(MapFx.model(route: route, vehicle: .some(gpsVehicle(at: 4.3)), rider: rider(at: 4.7, style: .dot)))
        #expect(h2.mode == .gps && h2.amber.isEmpty, "past the last stop: nothing to be amber towards")
        let h1 = scene(MapFx.model(route: route, vehicle: .some(MapFx.vehicle(at: 4.5))))
        #expect(h1.mode == .estimated && h1.amber.isEmpty)
        #expect(kinds(h1).contains(.ahead), "the line as today")
        #expect(scene(MapFx.model(vehicle: .some(MapFx.vehicle(at: 4)))).amber.isEmpty, "at the end of the line")
    }

    @Test func withNoStopBehindThereIsNoH1Leg() {
        let route = (-1...4).map { MapFx.pt(Double($0)) }
        #expect(scene(MapFx.model(route: route, vehicle: .some(MapFx.vehicle(at: -0.5)))).amber.isEmpty, "no last stop left to start from")
    }

    @Test func aSkippedStopIsNotTheNextStopAndAPassedOneIsNotEither() {
        let skipped = MapFx.stops([.passed, .skipped, .upcoming])
        let h2 = scene(MapFx.model(stops: skipped, vehicle: .some(gpsVehicle(at: 1.3)), rider: rider(at: 1.7, style: .dot)))
        #expect(near(h2.amber.last, MapFx.pt(4)), "H2: the next stop the vehicle calls at")
        let h1 = scene(MapFx.model(stops: skipped, vehicle: .some(MapFx.vehicle(at: 1.5))))
        #expect(near(h1.amber.first, MapFx.pt(0)) && near(h1.amber.last, MapFx.pt(4)), "H1: skipped stops are neither end")
        let passed = scene(MapFx.model(stops: MapFx.stops([.passed, .passed, .upcoming]), vehicle: .some(MapFx.vehicle(at: 1.5))))
        #expect(near(passed.amber.last, MapFx.pt(4)), "the nearest UNPASSED stop ahead (the list says the nearer one is passed)")
    }

    @Test func theNextStopIsFoundOnTheWayBackOverARoadTheLineAlreadyCoveredOnce() {
        // Out along 51.5 and back 6.7 m north of it. The return stop is 2.2 m from the outbound pass and 4.5 m from the return one: by
        // distance alone it is the outbound pass, behind the vehicle; looked for AFTER the turn it is where it is.
        let back = { (i: Double) in GeoPoint(latitude: 51.50006, longitude: -0.1 + 0.002 * i)! }
        let route = [MapFx.pt(0), MapFx.pt(1), MapFx.pt(2), MapFx.pt(3), back(2), back(1), back(0)]
        func stop(_ n: Int, _ p: GeoPoint, _ status: StopStatus) -> TripMapModel.Stop {
            TripMapModel.Stop(position: n, stopID: "L\(n)", name: "Stop \(n)", point: Sourced(p, source: .estimated, asOf: MapFx.t0), chainage: nil,
                              isBoarding: n == 0, isAlighting: n == 2, status: status)
        }
        let stops = [stop(0, MapFx.pt(0), .passed), stop(1, MapFx.pt(3), .passed),
                     stop(2, GeoPoint(latitude: 51.50002, longitude: -0.1 + 0.002 * 1.0)!, .next)]
        let v = TripMapModel.Vehicle(point: back(1.5), heading: 270, chainage: 0, target: MotionTarget(chainage: 0, speed: 0, upper: 0), basis: .interpolated,
                                     source: .estimated, asOf: MapFx.t0, fixAge: nil, heldAtList: false)
        let s = scene(MapFx.model(route: route, stops: stops, vehicle: .some(v)))
        #expect(s.mode == .estimated)
        #expect(near(s.amber.first, MapFx.pt(3), metres: 3), "the last stop left: the turn")
        #expect(near(s.amber.last, back(1), metres: 3), "the next stop on the way back, not the one on the outbound pass")
    }

    @Test func theTwentyMetreBoundaryOfAtAStop() {
        let before = { (metres: Double) in 2 - metres / MapFx.step }
        for (metres, amber) in [(15.0, false), (25.0, true)] {
            let i = before(metres)
            let s = scene(MapFx.model(vehicle: .some(gpsVehicle(at: i - 0.5)), rider: rider(at: i, style: .dot)))
            #expect(s.mode == .gps)
            #expect(s.amber.isEmpty == !amber, "\(metres) m before the stop")
        }
    }

    // MARK: Pure span functions

    @Test func theSpansAreInMetresAlongThePath() throws {
        let p = path()
        let h2 = try #require(AmberLeg.span(path: p, vehicleAt: 1.5 * MapFx.step, stops: MapFx.stops()))
        #expect(abs(h2.from - 1.5 * MapFx.step) < 0.01 && abs(h2.to - 2 * MapFx.step) < 1)
        let h1 = try #require(AmberLeg.estimatedSpan(path: p, glyphAt: 1.5 * MapFx.step, stops: MapFx.stops()))
        #expect(abs(h1.from) < 1 && abs(h1.to - 2 * MapFx.step) < 1)
        #expect(AmberLeg.span(path: p, vehicleAt: 4 * MapFx.step - 0.5, stops: MapFx.stops()) == nil, "at the last stop: no leg")
    }

    @Test func degenerateInputNeverCrashesOrGivesALeg() {
        for c in [Double.nan, -5, .infinity] {
            #expect(AmberLeg.span(path: path(), vehicleAt: c, stops: MapFx.stops()) == nil, "\(c)")
            #expect(AmberLeg.estimatedSpan(path: path(), glyphAt: c, stops: MapFx.stops()) == nil, "\(c)")
        }
        #expect(AmberLeg.span(path: path([MapFx.pt(0)]), vehicleAt: 0, stops: MapFx.stops()) == nil)
        #expect(AmberLeg.estimatedSpan(path: path([MapFx.pt(0)]), glyphAt: 0, stops: MapFx.stops()) == nil)
        #expect(AmberLeg.span(path: path(), vehicleAt: 10, stops: []) == nil && AmberLeg.estimatedSpan(path: path(), glyphAt: 10, stops: []) == nil, "no stops")
        let far = TripMapModel.Stop(position: 0, stopID: "X", name: "Far", point: Sourced(GeoPoint(latitude: 51.6, longitude: 0)!, source: .estimated, asOf: MapFx.t0),
                                    chainage: nil, isBoarding: false, isAlighting: false, status: .upcoming)
        #expect(AmberLeg.span(path: path(), vehicleAt: 10, stops: [far]) == nil, "a stop 10 km off the line is not on it")
    }

    @Test func aBusAndATrainAreJudgedByTheirOwnLimits() {
        // 100 m off the line: a bus is off its road (limit max(60, 3 x accuracy)); a train line is drawn through stations and may be 350 m off.
        let off = GeoPoint(latitude: 51.5 + 100 / 111_132, longitude: -0.1 + 0.003)!
        let dot = TripMapModel.Rider(point: off, accuracy: 10, asOf: MapFx.t0, style: .dot)
        #expect(scene(MapFx.model(mode: .bus, vehicle: .some(gpsVehicle()), rider: dot)).mode == .estimated)
        #expect(scene(MapFx.model(mode: .tube, vehicle: .some(gpsVehicle()), rider: dot)).mode == .synced, "rail: on the route's limit and abreast of the glyph")
    }

    @Test func aGlyphThatTheGlideHasNotYetBroughtToTheFixKeepsTheH1LegAroundWhereItIsDrawn() {
        let s = scene(MapFx.model(vehicle: .some(MapFx.vehicle(at: 1.5))), glyph: MapGlyphDraw(point: MapFx.pt(2.5), heading: 90))
        #expect(near(s.amber.first, MapFx.pt(2)) && near(s.amber.last, MapFx.pt(4)), "the glide ran past a stop: the next leg")
    }

    @Test func onChordsTheLineAndTheAmberLegAreDashedAndTheCasingsAreNot() {
        let chords = scene(MapFx.model(geometry: .chords, vehicle: .some(MapFx.vehicle(at: 1.5))))
        #expect(chords.isChords && !chords.amber.isEmpty)
        #expect(chords.dash(for: .ahead) == [6, 5] && chords.dash(for: .amber) == [6, 5], "neither passes for the road")
        #expect(chords.dash(for: .casing).isEmpty && chords.dash(for: .amberCasing).isEmpty && chords.dash(for: .passed).isEmpty)
        let road = scene(MapFx.model(geometry: .smoothed, vehicle: .some(MapFx.vehicle(at: 1.5))))
        #expect(road.dash(for: .amber).isEmpty && road.dash(for: .ahead).isEmpty)
    }
}

@Suite("Card 4: the look (legacy plate, amber casing, dotted GPS dot)")
@MainActor
struct AmberLegLookTests {
    @Test func theAmberIsTheLegacyBoardAmberOnAWhiteCasingInLightAndTheGroundsInDark() {
        let light = MapStyle(tokens: tokens, officialLine: red)
        #expect(light.amber == Color(.sRGB, red: 1, green: 180.0 / 255, blue: 0) && light.amber == AmberLeg.colour, "#FFB400")
        #expect(light.amberCasing == .white, "white casing on a light ground")
        #expect(light.lineWidth == 5 && light.amberCasingWidth == 9, "5 pt line, 9 pt casing")
        let dark = MapStyle(tokens: ThemeGrid.theme.tokens(for: .dark), officialLine: red)
        #expect(dark.amberCasing == dark.casing, "dark mode: the casing as it is today")
        #expect(dark.amber == AmberLeg.colour)
    }

    @Test func theLegacyPlateIsWhiteWithALineColouredFrameAndABlackGlyph() {
        let s = MapStyle(tokens: tokens, officialLine: red)
        #expect(s.plateFill == .white && s.plateFrame == red && s.plateFrameWidth == 3 && s.plateRadius == 7)
        #expect(s.plateInk == MapStyle.darkInk, "#14171C")
        #expect(CommuterContrast.ratio(s.plateInk, s.plateFill) >= 4.5)
        let own = MapStyle(tokens: tokens, officialLine: nil)
        #expect(own.plateFill == .white && own.plateFrame == tokens.colors.accent, "no official colour: the theme's accent is the frame")
        for officialColour in [Color.black, Color(.sRGB, red: 1, green: 0xD3 / 255, blue: 0), Color(.sRGB, red: 0xB3 / 255, green: 0x63 / 255, blue: 5 / 255)] {
            let framed = MapStyle(tokens: tokens, officialLine: officialColour)
            #expect(framed.plateFill == .white && framed.plateFrame == officialColour)
        }
    }

    @Test func theGPSDotHasTheNumbersOfBoardV13() {
        #expect(GPSDotSpec.discRadius == 2.7 && GPSDotSpec.haloRadius == 4 && GPSDotSpec.ringRadius == 4.7)
        #expect(GPSDotSpec.dotCount == 44 && GPSDotSpec.dotDiameter == 0.57)
        #expect(GPSDotSpec.ringColour == Color(.sRGB, red: 0x4A / 255, green: 0x4F / 255, blue: 0x57 / 255), "#4A4F57")
        #expect(2 * .pi * GPSDotSpec.ringRadius / CGFloat(GPSDotSpec.dotCount) > GPSDotSpec.dotDiameter, "the dots do not overlap")
    }

    @Test func bothDrawersDrawTheSameLayersTheSameDashesTheSamePlateAndTheSameDot() throws {
        let host = try SourceTree.read("ChassisMapHost.swift")
        let drawing = try SourceTree.read("MapSceneDrawing.swift")
        #expect(host.contains("scene.lineLayers") && drawing.contains("scene.lineLayers"), "one list of strokes, two drawers")
        #expect(host.contains("scene.dash(for:") && drawing.contains("scene.dash(for:"), "one rule for the dashes")
        #expect(host.contains("plateFrameWidth") && drawing.contains("plateFrameWidth"), "both draw the 3 pt frame")
        #expect(host.contains("GPSDotSpec") && drawing.contains("GPSDotSpec"), "both draw the dotted GPS dot from the one spec")
        #expect(host.contains("a.mark.gpsDot") && drawing.contains("mark.gpsDot"), "the dotted dot only for a verified point the glyph is not synced with")
        #expect(host.contains("rider.gpsDot") && drawing.contains("rider.gpsDot"), "also inside the glyph's halo")
    }

    @Test func theLegacyPlateIsTheMapsAloneEveryOtherBadgeStaysSolid() throws {
        // JB 20 Oct: "THE LEGACY GLYPH IS SPECIFIC TO THE MAP ONLY AND DOES NOT CARRY OVER OTHERWISE UNLESS PART OF THE THEME SCHEMA".
        // The plate's style (MapStyle, the amber leg, the dotted dot) is read by the map's own files and nothing else: line badges, boards, lists,
        // the pill and Near me keep drawing the solid line-colour badge from their own code. Regression guard (not red-first: it holds by construction).
        // v4: every kit source outside CommuterChassis/Map. LC Next: every package layer outside the map's two folders
        // (its views in Presentation/Map, its models in Application/Models/Map).
        let files = try SourceTree.kitSwiftFiles()
        #expect(files.count > 100, "the scan found the sources")
        let mapOnly = ["MapStyle", "AmberLeg", "GPSDotSpec", "plateFrameWidth", "lineLayers"]
        for file in files where !file.path.contains("/Presentation/Map/") && !file.path.contains("/Application/Models/Map/") {
            let code = try String(contentsOf: file, encoding: .utf8)
            for name in mapOnly { #expect(!code.contains(name), "\(file.lastPathComponent) reads \(name), which is the map's own") }
        }
        // And the map's plate does not change what the shared official colour is: the line badge elsewhere is built from it, solid.
        let official = red
        #expect(MapStyle(tokens: tokens, officialLine: official).line == official, "the colour itself is untouched")
    }

    @Test func theColourAndWidthOfEveryLayerComeFromTheStyle() {
        let s = MapStyle(tokens: tokens, officialLine: red)
        #expect(s.colour(for: .amber) == s.amber && s.width(for: .amber) == s.lineWidth)
        #expect(s.colour(for: .amberCasing) == s.amberCasing && s.width(for: .amberCasing) == 9)
        #expect(s.colour(for: .passed) == s.passed, "the travelled grey, MapStyle.passed")
        #expect(s.colour(for: .ahead) == s.line && s.colour(for: .casing) == s.casing, "past the amber leg the line keeps its colour")
    }
}
