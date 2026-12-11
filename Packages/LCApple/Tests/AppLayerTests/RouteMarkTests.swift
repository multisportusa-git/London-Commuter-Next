@testable import Presentation
@testable import Application
@testable import Domain
@testable import Device
@testable import TestSupport
import CommuterThemes
import Foundation
import SwiftUI
import Testing

// "'Bold your route. Gray everything else' remains an option toggle in settings" (owner, 11 Dec). v4's keys, defaults and rule
// (`AppSettings.isOnRoute`, `RouteFilter`), now acting on the new Board through the row's `routeMark`. Failure modes, each with a
// test: M1 a toggle marks the wrong rows, or one toggle does the other's work; M2 no saved route, or no row on it, and the board
// is marked all the same; M3 "Your commuter route only" or the arrivals board is marked; M4 the toggle waits for the next answer;
// M5 the mark changes what VoiceOver says; M6 grey that does not read, or that hides a delay or a cancellation; M7 grey under High
// Contrast; M8 a bold role that is not heavier (a face with no heavier file, or a font the rider chose).

private func board() throws -> BoardWire {
    func row(_ line: String, _ vehicle: String, _ dest: String, _ at: String) -> String {
        #"{"line":"\#(line)","mode":"tube","platform":"Westbound - Platform 1","destination":"\#(dest)","expectedAt":"\#(at)","scheduledAt":"\#(at)","secondsToArrive":120,"vehicleId":"\#(vehicle)"}"#
    }
    let rows = [row("Jubilee", "312", "Stanmore", "2026-10-12T07:05:00Z"), row("Northern", "500", "Morden", "2026-10-12T07:06:00Z"),
                row("Jubilee", "330", "Stratford", "2026-10-12T07:07:00Z")]
    return try JSONDecoder().decode(BoardWire.self, from: Data(#"{"board":"departures","generatedAt":"2026-10-12T07:00:00Z","rows":[\#(rows.joined(separator: ","))],"messages":[]}"#.utf8))
}

private func scope(_ destination: String, _ show: BoardRouteScope.Show) -> BoardRouteScope {
    BoardRouteScope(show: show, isOnRoute: { $0.destination.localizedCaseInsensitiveContains(destination) }, hasSavedLine: false, isOnLine: { _ in false })
}

@MainActor
private func loaded(_ scope: BoardRouteScope?) async throws -> BoardStore {
    let p = StubProvider(boards: [.departures: try board()], caps: .baseline)
    let s = BoardStore(hub: BoardFeedHub(provider: p, now: { Date() }), provider: p, stationID: "940GZZLUWYP", stationName: "Wembley Park", modes: nil,
                       gazetteer: StationGazetteer.bundled, now: { Date() })
    s.routeScope = scope
    s.start()
    for _ in 0..<2000 where s.model.freshness == .none { try await Task.sleep(for: .milliseconds(5)) }
    try #require(s.model.rows.count > 0, "the board loaded")
    return s
}

@Suite("Bold your route, Gray everything else")
@MainActor
struct RouteMarkTests {
    @Test("M1: each toggle marks exactly its own rows", arguments: [
        (true, true, [RouteMark.gray, .gray, .bold]), (true, false, [nil, nil, .bold]), (false, true, [.gray, .gray, nil]), (false, false, [nil, nil, nil]),
    ] as [(Bool, Bool, [RouteMark?])])
    func toggles(_ bold: Bool, _ gray: Bool, _ want: [RouteMark?]) async throws {
        let s = try await loaded(scope("Stratford", .all(bold: bold, gray: gray)))
        #expect(s.model.rows.map(\.routeMark) == want)
        #expect(s.model.rows.count == 3 && !s.model.notices.contains { $0.kind == .routeFallback }, "every row, and no note")
        s.stop()
    }

    @Test("M2: no saved route, or no row on it: nothing is marked")
    func nothingToTellApart() async throws {
        for sc in [nil, scope("Cannon Street", .all(bold: true, gray: true))] {
            let s = try await loaded(sc)
            #expect(s.model.rows.allSatisfy { $0.routeMark == nil })
            s.stop()
        }
        #expect(RouteFilter.marks([Int](), isOnRoute: { _ in true }, bold: true, gray: true).isEmpty)
    }

    @Test("M3: the route-only board marks nothing")
    func routeOnly() async throws {
        let s = try await loaded(scope("Stratford", .routeOnly))
        #expect(s.model.rows.count == 1 && s.model.rows.allSatisfy { $0.routeMark == nil })
        s.stop()
    }

    @Test("M4: a toggle redraws the board that is on screen")
    func atOnce() async throws {
        let s = try await loaded(scope("Stratford", .all(bold: false, gray: false)))
        s.routeScope = scope("Stratford", .all(bold: true, gray: false))
        #expect(s.model.rows.map(\.routeMark) == [nil, nil, .bold])
        s.stop()
    }

    @Test("M5: the mark is never spoken")
    func spoken() async throws {
        let s = try await loaded(nil)
        var row = try #require(s.model.rows.first)
        let plain = row.spokenLabel(now: .now, source: s.model.provider)
        for mark in [RouteMark.bold, .gray] { row.routeMark = mark; #expect(row.spokenLabel(now: .now, source: s.model.provider) == plain) }
        s.stop()
    }

    @Test("the app stores both under v4's keys, on until the rider turns them off, and the store hears every change")
    func wiring() throws {
        let s = try SourceTree.read("AppSettings.swift")
        for (name, key) in [("highlightRouteBold", "board.highlightRouteBold"), ("dimNonRouteGray", "board.dimNonRouteGray")] {
            #expect(s.contains("\(name) = defaults.object(forKey: \"\(key)\") as? Bool ?? true"), "\(key)")
            #expect(s.contains("defaults.set(\(name), forKey: \"\(key)\")"), "\(key)")
        }
        let c = try SourceTree.read("ContentView.swift")
        #expect(c.contains(".onChange(of: boardRouteShow)") && c.contains("guard settings.hasSavedRoute else { return nil }"))
        #expect(try SourceTree.read("SettingsSections.swift").contains("if !settings.hasSavedRoute {"), "the page says when there is no route to mark")
    }
}

@Suite("The route's marks in every theme")
@MainActor
struct RouteMarkDrawingTests {
    nonisolated private static let themes = ["wayfinder", "convoy", "grid"]
    nonisolated private static let face = AppearanceFont(regular: "Test-Regular", emphasized: "Test-Bold", fallback: .serif)

    @Test("M6: grey words read at 4.5:1 on the page and the card; warnings, cancellations and the official accent fills keep their colour", arguments: themes, [ColorScheme.light, .dark])
    func gray(_ id: String, _ scheme: ColorScheme) {
        let c = SlotContext(tokens: TestThemes.theme(id).drawnTokens(scheme, solid: nil, reduceMotion: false), send: { _ in })
        let a = c.tokens.colors, g = c.marked(.gray).tokens.colors
        #expect(g.textPrimary == a.textSecondary && g.textPrimary != a.textPrimary)
        for ground in [a.background, a.surface] { #expect(WCAGContrast.ratio(g.textPrimary, ground) >= 4.5, "\(id) \(scheme)") }
        #expect(g.warningText == a.warningText && g.danger == a.danger && g.boardAlert == a.boardAlert && g.accent == a.accent)
        #expect(c.marked(nil).tokens == c.tokens)
    }

    @Test("M7: High Contrast has no grey; bold still tells the route apart", arguments: themes)
    func highContrast(_ id: String) {
        let c = SlotContext(tokens: TestThemes.theme(id).drawnTokens(.dark, solid: AppearanceChoice.highContrastPair, reduceMotion: false), send: { _ in })
        #expect(c.marked(.gray).tokens == c.tokens)
        #expect(c.marked(.bold).tokens.type != c.tokens.type && c.marked(.bold).tokens.colors == c.tokens.colors)
    }

    @Test("M8: bold is heavier in every role, with the theme's own font and a chosen one", arguments: themes, [nil, face] as [AppearanceFont?])
    func bold(_ id: String, _ font: AppearanceFont?) {
        let t = TestThemes.theme(id).drawnTokens(.light, solid: nil, reduceMotion: false, appearance: AppearanceChoice(font: font)).type
        let b = SlotContext(tokens: TestThemes.theme(id).drawnTokens(.light, solid: nil, reduceMotion: false, appearance: AppearanceChoice(font: font)), send: { _ in })
            .marked(.bold).tokens.type
        for (before, after) in [(t.title, b.title), (t.body, b.body), (t.caption, b.caption), (t.numerals, b.numerals), (t.board, b.board)] {
            #expect(after.thickened || after.weight != before.weight || after.family != before.family, "\(id)")
            #expect(after.style == before.style && after.uppercase == before.uppercase, "\(id): only the weight")
            if let font, !after.thickened { #expect(after.family == .custom(font.emphasized, fallback: font.fallback), "\(id): the chosen font's emphasized face") }
        }
    }

    @Test("M8: every heavier face a theme names is one of its own registered files", arguments: themes)
    func boldFacesExist(_ id: String) {
        let theme = TestThemes.theme(id)
        _ = Look(theme: theme)
        for r in [theme.tokens.type.display, theme.tokens.type.title, theme.tokens.type.body, theme.tokens.type.caption, theme.tokens.type.numerals, theme.tokens.type.board] {
            if case .custom(let name, _)? = r.boldFamily { #expect(FontRegistry.shared.isAvailable(name), "\(id): \(name)") }
        }
    }
}
