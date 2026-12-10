@testable import Presentation
@testable import Application
@testable import Domain
@testable import LookFeature
@testable import Composition
@testable import TestSupport
import CommuterThemes
import Foundation
import SwiftUI
import TemplateTraveler
import Testing

// P2 (K55/KV): Traveler x Wayfinder drew the Circle line badge as a blank dark pill. With no official colour (Theme colours, High
// Contrast, no source) the Commute screen's badge put `textPrimary` (Ink) on `surfaceRaised` (Wayfinder's Night Plate). The words
// of a plain badge must read (4.5:1) on that plate in every theme and appearance.

@Suite("P2: Commute line badge with no official colour")
@MainActor
struct CommuteBadgePlainInkP2Tests {
    static let now = GoldenRender.now

    nonisolated static let themes = ["wayfinder", "convoy", "grid", "wireframe"]

    @Test(arguments: themes, Appearance.allCases)
    func plainBadgeWordsReadOnTheRaisedPlate(theme id: String, appearance: Appearance) {
        let theme = ThemeRegistry.theme(id)
        let c = theme.tokens(for: appearance).colors
        let ink = CommuteParts.plainBadgeInk(c)
        #expect(CommuterContrast.ratio(ink, c.surfaceRaised) >= 4.5, "\(id) \(appearance)")
    }

    static func screen() -> CommuteScreen {
        let ald = Station(id: "940GZZLUALD", name: "Aldgate", lat: 51.5143, lon: -0.0755)
        let sjp = Station(id: "940GZZLUSJP", name: "St. James's Park", lat: 51.4994, lon: -0.1335)
        func iso(_ m: Double) -> String { ISO8601DateFormatter().string(from: now.addingTimeInterval(m * 60)) }
        let leg = JourneyLeg(label: "Circle", color: "#FFD329", mode: "tube", from: ald.name, to: sjp.name,
                             path: [[51.5143, -0.0755], [51.4994, -0.1335]], durationMinutes: 15, departureTime: iso(6), arrivalTime: iso(21),
                             lineId: "circle", lineName: "Circle", directions: ["Edgware Road (Circle Line)"], fromId: ald.id, toId: sjp.id,
                             fromLat: ald.lat, fromLon: ald.lon, toLat: sjp.lat, toLon: sjp.lon)
        let route = JourneyRoute(durationMinutes: 15, departureTime: iso(6), arrivalTime: iso(21), legs: [leg], transferNote: "No changes")
        let board = [Departure(line: "Circle", mode: "tube", platform: "1", direction: "Eastbound", destination: "Edgware Road (Circle Line)",
                               expectedAt: iso(6), scheduledAt: iso(6), secondsToArrive: 360, operatorName: nil, status: nil)]
        let model = CommuteModel()
        let saved = CommuteSaved(detour: .init(origin: ald, destination: sjp, setAt: now.addingTimeInterval(-60)))
        let first = model.screen(CommuteInputs(saved: saved, now: now))
        var live = CommuteLive()
        live.plan = CommuteAnswer(key: first.needs.plan!.key, .fresh(CommutePlanAnswer(routes: [route]), asOf: now))
        live.board = CommuteAnswer(key: first.needs.board?.id ?? ald.id, .fresh(LeaveBy.ordered(board), asOf: now))
        live.walk = WalkEstimate(seconds: 0, metres: 0, routed: false, atStop: true)
        return model.screen(CommuteInputs(saved: saved, live: live, now: now))
    }

    /// Drawn: Traveler x each theme, no official colours (the package's own renders have none), kept to be looked at.
    @Test(arguments: themes, [ColorScheme.light, .dark])
    func travelerCommuteWithNoOfficialColourDraws(theme id: String, scheme: ColorScheme) throws {
        let view = CommuteScreenView(model: CommuteScreenModel.make(Self.screen(), now: Self.now), send: { _ in }, refresh: {})
            .look(Look(theme: GoldenRender.theme(id), template: TemplateTraveler.template))
        let png = try #require(GoldenRender.png(view, scheme: scheme))
        GoldenRender.keepRecorded(png, as: "p2-circle-badge-traveler-\(id)-\(scheme == .dark ? "dark" : "light").png")
    }
}
