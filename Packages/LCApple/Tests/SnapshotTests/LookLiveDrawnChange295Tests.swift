@testable import Presentation
@testable import Application
@testable import Domain
@testable import Device
@testable import LookFeature
@testable import Composition
@testable import TestSupport
import CommuterThemes
import Foundation
import SwiftUI
import Testing
import TemplateLine
import ThemeGrid
import ThemeWayfinder

// Change 295 (J26 defect D1): a tab host drawn through `.liveLook` redraws in the newly picked pair with no relaunch,
// pixel for pixel what that pair draws directly; the trip screen factory reading the live look does the same.
@Suite("A Look change redraws the tab hosts (Change 295, drawn)")
@MainActor
struct LookLiveDrawnChange295Tests {
    let now = GoldenRender.now

    private func fresh() throws -> UserDefaults {
        let name = "c295-drawn-\(UUID().uuidString)"
        let d = try #require(UserDefaults(suiteName: name))
        d.removePersistentDomain(forName: name)
        return d
    }

    private func png(_ v: some View) throws -> Data {
        try #require(GoldenRender.png(v.environment(\.chassisClock, .fixed(now)).environment(\.chassisStaticLayout, true)
            .frame(width: 390, height: 320, alignment: .top).clipped()))
    }

    @Test func boardAndCommuteHostsRedrawInThePickedPair() throws {
        let d = try fresh()
        let live = LiveLook(args: DebugLaunch(arguments: ["app"]), store: LabsLook(defaults: d), glyphStore: GlyphColourStore(defaults: d))
        let model = LookPickerModel(store: LabsLook(defaults: d), glyphStore: GlyphColourStore(defaults: d), args: DebugLaunch(arguments: ["app"]), live: live)
        let commute = C237.liveScreen(now: now)
        let screens: [(String, AnyView)] = [("board", LineProbe.boardScreen(LabData.model(.f05, now: now))),
                                            ("commute", AnyView(CommuteScreenView(model: CommuteScreenModel.make(commute, fare: commute.route?.fare, now: now),
                                                                                  send: { _ in }, refresh: {})))]
        let before = try screens.map { try png($0.1.liveLook(live, appearance: .system)) }
        model.choose(template: .line)
        model.choose(theme: ThemeGrid.theme.id)
        let picked = Look(theme: ThemeGrid.theme, template: TemplateLine.template)
        for (i, screen) in screens.enumerated() {
            let after = try png(screen.1.liveLook(live, appearance: .system))
            let direct = try png(screen.1.look(picked, appearance: .system))
            #expect(after == direct, "\(screen.0): the host draws Line × Grid at once")
            #expect(after != before[i], "\(screen.0): the host no longer draws the old pair")
        }
    }

    @Test func theTripScreenFactoryDrawsTheLiveLook() throws {
        let d = try fresh()
        let live = LiveLook(args: DebugLaunch(arguments: ["app"]), store: LabsLook(defaults: d), glyphStore: GlyphColourStore(defaults: d))
        let factory = TripRoot.tripScreenFactory(look: { live.look })
        let trip = TripFixtures.make(.onBoard, now: now)
        let before = try png(factory(trip, { _ in }, {}))
        LookPickerModel(store: LabsLook(defaults: d), glyphStore: GlyphColourStore(defaults: d), args: DebugLaunch(arguments: ["app"]), live: live)
            .choose(template: .line)
        let after = try png(factory(trip, { _ in }, {}))
        let direct = try png(TripRoot.tripScreenFactory(look: Look(theme: ThemeWayfinder.theme, template: TemplateLine.template))(trip, { _ in }, {}))
        #expect(after == direct, "the trip screen redraws in Line × Wayfinder")
        #expect(after != before)
    }

    /// Review P2-1: the overlay's factory, as `TripRoot.wired(services:live:)` builds it (not a hand-built one), redraws.
    @Test func theWiredRootsTripScreenRedrawsInThePickedPair() throws {
        let d = try fresh()
        let args = DebugLaunch(arguments: ["app"])
        let live = LiveLook(args: args, store: LabsLook(defaults: d), glyphStore: GlyphColourStore(defaults: d))
        let labs = LabsFlags(defaults: d, launch: DebugLaunch(arguments: []))
        labs.set(.newTrip, on: true)
        let base = URL(string: "https://broker.test") ?? URL(fileURLWithPath: "/")
        let services = AppServices(endpoint: BrokerEndpoint(baseURL: base, apiKeyHeader: "X-Test", apiKey: "t"), labs: labs) { _ in
            TripSession(provider: ScriptedProvider(), now: { T.t0 }, location: FakeLocation(status: .denied), store: MemoryStore(), autoPoll: false, railNetwork: { RailNetwork.shared }, railCallsScheduler: GCDDeadlineScheduler(qos: .userInitiated))  // R-INT: ra's required scheduler, as AppLayer's LookLiveChange295Tests
        }
        let wiring = TripRoot.wired(services: services, live: live, launch: args)
        let factory = try #require(wiring.screen)
        let trip = TripFixtures.make(.onBoard, now: now)
        let before = try png(factory(trip, { _ in }, {}))
        LookPickerModel(store: LabsLook(defaults: d), glyphStore: GlyphColourStore(defaults: d), args: args, live: live).choose(template: .line)
        let after = try png(factory(trip, { _ in }, {}))
        let direct = try png(TripRoot.tripScreenFactory(look: Look(theme: ThemeWayfinder.theme, template: TemplateLine.template))(trip, { _ in }, {}))
        #expect(after == direct, "the wired root's trip screen redraws in Line x Wayfinder, not the look it was built in")
        #expect(after != before)
    }
}
