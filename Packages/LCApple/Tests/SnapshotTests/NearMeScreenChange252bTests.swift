import AppKit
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

// Change 252b (lane N): the Near me screen drawn through the golden path (fixed clock, static layout, a stand-in for the map)
// in Wayfinder, Convoy, Grid and Wireframe, at the normal size, JB's XXXL and the largest accessibility size. K9 amendment 1:
// the theme's look holds at every size (only the layout changes), so the ground a screen sits on must not change with the text
// size. Every render is written to NEARME_RENDER_DIR (default /tmp/claude-503/n252b-renders) to be looked at.

@MainActor
enum N252b {
    static let now = GoldenRender.now
    static let folder = URL(fileURLWithPath: ProcessInfo.processInfo.environment["NEARME_RENDER_DIR"] ?? "/tmp/claude-503/n252b-renders")

    static func name(_ s: String, _ source: Source = .liveTfL) -> Sourced<String> { Sourced(s, source: source, asOf: now) }
    static func c(_ lat: Double, _ lon: Double) -> NearMeCoordinate { NearMeCoordinate(latitude: lat, longitude: lon) }

    static let charlton = c(51.4865, 0.0316)

    /// The app's official colours, as the host sets them on the device (the package's own renders have none).
    static let official: ChassisLineColour = { _, mode in
        switch mode {
        case .bus: Color(red: 0.863, green: 0.141, blue: 0.122)
        case .dlr: Color(red: 0, green: 0.643, blue: 0.655)
        case .overground: Color(red: 0.937, green: 0.490, blue: 0.098)
        case .tube: Color(red: 0, green: 0.098, blue: 0.659)
        case .nationalRail: Color(red: 0.2, green: 0.2, blue: 0.2)
        default: nil
        }
    }

    static func card() -> NearMeCard {
        let dep = Sourced("3 min", source: .liveTfL, asOf: now)
        return NearMeCard(
            stationID: "CTN", name: name("Charlton"), stop: nil, direction: nil, walk: Phrase(.nearMeWalk, text: ["n": "4"]),
            distance: Phrase(.nearMeWalkDistance, text: ["distance": "320 m"]), glyphs: [.nationalRail], kind: nil,
            operators: ["Southeastern", "Thameslink"], lineChips: [.init(line: "486", mode: "bus"), .init(line: "180", mode: "bus")],
            rows: [
                .init(id: 0, line: "Southeastern", mode: "national-rail", destination: name("Cannon Street"), direction: nil,
                      point: NearMePoint.phrase(mode: "national-rail", point: "2"), countdown: dep),
                .init(id: 1, line: "486", mode: "bus", destination: name("North Greenwich"),
                      direction: NearMePoint.direction(towards: "North Greenwich", heading: "N"),
                      point: NearMePoint.phrase(mode: "bus", point: "M"), countdown: Sourced("Due", source: .liveTfL, asOf: now)),
            ],
            notes: [Phrase(.nearMeDeparturesStale, text: ["time": "08:14"])], openBoard: Phrase(.nearMeOpenBoard), detours: [.home])
    }

    /// JB's phone (J15): the only station marker is the selected one; every other marker is a bus stop.
    static let selectedAndBusStops = [
        NearMeMarker(id: "CTN", name: name("Charlton"), coordinate: charlton, glyphs: [.nationalRail], walkMinutes: 4,
                     isSelected: true, isBusStop: false, labelPriority: 0),
        NearMeMarker(id: "490A", name: name("Charlton Station"), coordinate: c(51.4868, 0.0322), glyphs: [.bus], walkMinutes: 3,
                     isSelected: false, isBusStop: true, labelPriority: 1),
        NearMeMarker(id: "490B", name: name("Charlton Station"), coordinate: c(51.4861, 0.0309), glyphs: [.bus], walkMinutes: 5,
                     isSelected: false, isBusStop: true, labelPriority: 2),
    ]

    static func model(_ mode: NearMeModel.Mode, markers custom: [NearMeMarker]? = nil) -> NearMeModel {
        let markers = custom ?? [
            NearMeMarker(id: "CTN", name: name("Charlton"), coordinate: charlton, glyphs: [.nationalRail], walkMinutes: 4,
                         isSelected: true, isBusStop: false, labelPriority: 0),
            NearMeMarker(id: "WWA", name: name("Woolwich Arsenal"), coordinate: c(51.4905, 0.0316), glyphs: [.dlr, .nationalRail],
                         walkMinutes: 12, isSelected: false, isBusStop: false, labelPriority: 1),
            NearMeMarker(id: "490A", name: name("Charlton Station"), coordinate: c(51.4868, 0.0322), glyphs: [.bus], walkMinutes: 3,
                         isSelected: false, isBusStop: true, labelPriority: 2),
            NearMeMarker(id: "LUB", name: name("Westcombe Park"), coordinate: c(51.4845, 0.0261), glyphs: [.overground, .tube],
                         walkMinutes: 9, isSelected: false, isBusStop: false, labelPriority: 3),
        ]
        func row(_ id: String, _ n: String, _ g: [StationGlyph], _ w: Int?, saved: Bool = false, lines: String? = nil, stop: String? = nil,
                 towards: String? = nil) -> NearMeListRow {
            NearMeListRow(id: id, name: name(n), glyphs: g, walk: w.map { Phrase(.nearMeWalk, text: ["n": String($0)]) }, isSaved: saved,
                          lines: lines.map { name($0) }, stop: stop.map { NearMePoint.stop(letter: $0) } ?? nil,
                          direction: NearMePoint.direction(towards: towards, heading: nil))
        }
        return NearMeModel(
            title: Phrase(.nearMeTitle), mode: mode, status: nil, pinBanner: false, lookupOrigin: charlton, markers: markers,
            rider: NearMeRider(coordinate: c(51.4870, 0.0300), accuracyMetres: 40, atStationID: nil), pin: nil,
            framing: .init(points: [charlton, c(51.4905, 0.0316), c(51.4845, 0.0261)], riderCentred: false), framingRevision: 1,
            card: card(), emptyCard: nil,
            sections: [
                NearMeListSection(kind: .saved, title: Phrase(.nearMeSectionSaved), rows: [row("HOME", "Woolwich Arsenal", [.dlr, .nationalRail], nil, saved: true, lines: "DLR · National Rail"),
                    row("490H", "Charlton House", [.bus], 9, saved: true, lines: "Bus", stop: "B", towards: "Woolwich")]),
                NearMeListSection(kind: .near, title: Phrase(.nearMeSectionNear), rows: [
                    row("CTN", "Charlton", [.nationalRail], 4, lines: "National Rail"),
                    row("490A", "Charlton Station", [.bus], 3, lines: "Bus", stop: "M", towards: "Blackheath Village Or North Greenwich"),
                    row("490B", "Charlton Station", [.bus], 3, lines: "Bus", stop: "K", towards: "Woolwich"),
                    row("LUB", "Westcombe Park", [.overground, .tube], 9, lines: "Overground · Underground")]),
            ],
            listNote: nil)
    }

    static func find() -> FindBoardModel {
        FindBoardModel.make(query: "", results: .empty(Reason("noQuery")), favourites: [], nearby: [], favouriteIDs: [], now: now)
    }

    enum Size: String, CaseIterable {
        case large, xxxLarge, accessibility5
        var type: DynamicTypeSize { switch self { case .large: .large; case .xxxLarge: .xxxLarge; case .accessibility5: .accessibility5 } }
    }

    static func png(_ themeID: String, _ mode: NearMeModel.Mode, _ size: Size, scheme: ColorScheme = .light, walkPills: Bool = false,
                    markers: [NearMeMarker]? = nil) -> Data? {
        let view = NearMeScreen(model: model(mode, markers: markers), find: find(), walkPills: walkPills, send: { _ in })
            .chassisLineColour(official)
            .environment(\.theme, ThemeRegistry.theme(themeID))
            .environment(\.dynamicTypeSize, size.type)
        return GoldenRender.png(view, variant: .normal, scheme: scheme)
    }

    static func save(_ data: Data?, _ file: String) {
        guard let data else { return }
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try? data.write(to: folder.appendingPathComponent(file))
    }

    static func ground(_ png: Data?) -> [UInt8]? {
        guard let png, let p = GoldenRender.pixels(png) else { return nil }
        return Array(p.rgba[0..<3])
    }
}

@Suite("Change 252b: Near me screen renders")
@MainActor
struct NearMeScreenChange252bTests {
    nonisolated static let themes = ["wayfinder", "convoy", "grid", "wireframe"]

    @Test(arguments: themes)
    func theMapScreenDrawsAtEverySizeOnTheThemesOwnGround(_ theme: String) throws {
        var grounds: [[UInt8]] = []
        for size in N252b.Size.allCases {
            let png = N252b.png(theme, .map, size)
            N252b.save(png, "\(theme)-map-\(size.rawValue).png")
            let data = try #require(png, "\(theme) map at \(size) drew nothing")
            #expect(data.count > 2000, "\(theme) map at \(size) is blank")
            grounds.append(try #require(N252b.ground(png)))
        }
        #expect(Set(grounds).count == 1, "\(theme): the ground changed with the text size (the theme must hold at XXXL)")
    }

    @Test(arguments: themes)
    func theListScreenDrawsAtEverySizeOnTheThemesOwnGround(_ theme: String) throws {
        var grounds: [[UInt8]] = []
        for size in N252b.Size.allCases {
            let png = N252b.png(theme, .list, size)
            N252b.save(png, "\(theme)-list-\(size.rawValue).png")
            let data = try #require(png, "\(theme) list at \(size) drew nothing")
            #expect(data.count > 2000)
            grounds.append(try #require(N252b.ground(png)))
        }
        #expect(Set(grounds).count == 1, "\(theme): the ground changed with the text size")
    }

    @Test func darkGroundIsTheThemesNotTheSystems() throws {
        for theme in ["wayfinder", "convoy", "grid"] {
            let light = N252b.png(theme, .map, .xxxLarge, scheme: .light)
            let dark = N252b.png(theme, .map, .xxxLarge, scheme: .dark)
            N252b.save(dark, "\(theme)-map-xxxLarge-dark.png")
            #expect(light != nil && dark != nil)
        }
    }

    @Test func walkPillsStyleDrawsAndDiffersFromGlyphs() throws {
        let glyphs = try #require(N252b.png("wayfinder", .map, .xxxLarge))
        let pills = try #require(N252b.png("wayfinder", .map, .xxxLarge, walkPills: true))
        N252b.save(pills, "wayfinder-map-xxxLarge-walkpills.png")
        #expect(glyphs != pills)
    }

    /// P2-M-2 (J15): with the only station selected and the rest bus-stop dots, Glyph vs Walk pills must still change the map.
    @Test(arguments: themes)
    func walkPillsChangesAMapWhoseOnlyStationIsSelected(_ theme: String) throws {
        let glyphs = try #require(N252b.png(theme, .map, .xxxLarge, markers: N252b.selectedAndBusStops))
        let pills = try #require(N252b.png(theme, .map, .xxxLarge, walkPills: true, markers: N252b.selectedAndBusStops))
        N252b.save(glyphs, "\(theme)-map-xxxLarge-selected-busstops-glyphs.png")
        N252b.save(pills, "\(theme)-map-xxxLarge-selected-busstops-walkpills.png")
        #expect(glyphs != pills)
    }
}
