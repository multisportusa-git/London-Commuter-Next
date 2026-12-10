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

// KF (JB 21 Oct 12:29): the mode filter pills under the Stations search box, drawn in Map and List in every theme the screen
// has (one Chassis view, so every template x theme pair shows them), at the normal size, JB's XXXL and the largest accessibility
// size. A selected pill is drawn differently from an unselected one; the empty state draws its own words and its Clear button.
// Renders are written to KF_RENDER_DIR (default /tmp/claude-503/kf-renders) to be looked at.

@MainActor
private enum KFRender {
    static let now = GoldenRender.now
    static let folder = URL(fileURLWithPath: ProcessInfo.processInfo.environment["KF_RENDER_DIR"] ?? "/tmp/claude-503/kf-renders")
    static let charlton = NearMeCoordinate(latitude: 51.4865, longitude: 0.0316)

    static func name(_ s: String) -> Sourced<String> { Sourced(s, source: .liveTfL, asOf: now) }

    static func model(_ mode: NearMeModel.Mode, filter: Set<StationModeFilter>, empty: Bool = false, hidden: Int = 0) -> NearMeModel {
        let markers = empty ? [] : [
            NearMeMarker(id: "490A", name: name("Charlton Station"), coordinate: charlton, glyphs: [.bus], walkMinutes: 3,
                         isSelected: false, isBusStop: true, labelPriority: 1),
        ]
        let rows = empty ? [] : [
            NearMeListRow(id: "490A", name: name("Charlton Station"), glyphs: [.bus], walk: Phrase(.nearMeWalk, text: ["n": "3"]), isSaved: false,
                          lines: name("Bus"), stop: NearMePoint.stop(letter: "M"), direction: nil),
        ]
        return NearMeModel(
            title: Phrase(.nearMeTitle), mode: mode, status: nil, pinBanner: false, lookupOrigin: charlton, markers: markers,
            rider: NearMeRider(coordinate: charlton, accuracyMetres: 40, atStationID: nil), pin: nil,
            framing: .init(points: [charlton], riderCentred: false), framingRevision: 1, card: nil, emptyCard: Phrase(.nearMeCardEmpty),
            sections: rows.isEmpty ? [] : [NearMeListSection(kind: .near, title: Phrase(.nearMeSectionNear), rows: rows)], listNote: nil,
            modeFilter: filter, filteredOutMarkers: hidden, filteredOutRows: hidden)
    }

    static func png(_ theme: String, _ mode: NearMeModel.Mode, _ type: DynamicTypeSize, filter: Set<StationModeFilter>, empty: Bool = false, hidden: Int = 0) -> Data? {
        let find = FindBoardModel.make(query: "", results: .empty(Reason("noQuery")), favourites: [], nearby: [], favouriteIDs: [], now: now)
        let view = NearMeScreen(model: model(mode, filter: filter, empty: empty, hidden: hidden), find: find, walkPills: false, send: { _ in })
            .environment(\.theme, ThemeRegistry.theme(theme))
            .environment(\.dynamicTypeSize, type)
        return GoldenRender.png(view, variant: .normal, scheme: .light)
    }

    static func save(_ data: Data?, _ file: String) {
        guard let data else { return }
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try? data.write(to: folder.appendingPathComponent(file))
    }

    static func differing(_ a: Data?, _ b: Data?) -> Int {
        guard let a, let b, let pa = GoldenRender.pixels(a), let pb = GoldenRender.pixels(b), pa.rgba.count == pb.rgba.count else { return Int.max }
        return PixelScan.differingRGB(pa.rgba, pb.rgba)
    }
}

@Suite("KF: Stations filter pills render")
@MainActor
struct StationsFilterKFRenderTests {
    nonisolated static let themes = ["wayfinder", "convoy", "grid", "wireframe"]
    nonisolated static let sizes: [(String, DynamicTypeSize)] = [("large", .large), ("xxxLarge", .xxxLarge), ("accessibility5", .accessibility5)]

    @Test(arguments: themes)
    func aSelectedPillIsDrawnInMapAndListAtEverySizeAndDiffersFromNoneAndFromAnotherMode(_ theme: String) throws {
        for mode in [NearMeModel.Mode.map, .list] {
            for (label, size) in Self.sizes {
                let none = KFRender.png(theme, mode, size, filter: [])
                let bus = KFRender.png(theme, mode, size, filter: [.bus])
                let tube = KFRender.png(theme, mode, size, filter: [.tube])
                KFRender.save(bus, "\(theme)-\(mode)-\(label)-bus.png")
                #expect(none != nil && bus != nil && tube != nil, "\(theme) \(mode) \(label) drew nothing")
                #expect(KFRender.differing(none, bus) > 200, "\(theme) \(mode) \(label): a selected Bus pill is not drawn")
                #expect(KFRender.differing(bus, tube) > 200, "\(theme) \(mode) \(label): Bus and Underground selected look the same")
            }
        }
    }

    @Test(arguments: themes)
    func theEmptyStateDrawsItsOwnWordsAndClearButtonInMapAndList(_ theme: String) throws {
        for mode in [NearMeModel.Mode.map, .list] {
            for (label, size) in Self.sizes {
                // Nothing is hidden by the filter (nothing nearby at all) vs two places hidden by it: only the second says so.
                let normal = KFRender.png(theme, mode, size, filter: [.cableCar], empty: true, hidden: 0)
                let empty = KFRender.png(theme, mode, size, filter: [.cableCar], empty: true, hidden: 2)
                KFRender.save(empty, "\(theme)-\(mode)-\(label)-empty.png")
                #expect(KFRender.differing(normal, empty) > 500, "\(theme) \(mode) \(label): the empty state is not drawn")
            }
        }
    }

    @Test(arguments: themes)
    func theScrollCueIsDrawnOnTheRowInEveryThemeAndAnUnmeasuredRowShowsIt(_ theme: String) throws {
        let tokens = ThemeRegistry.theme(theme).drawnTokens(.light, solid: nil, reduceMotion: false)
        func row(_ cue: Bool?) -> Data? {
            let view = NearMeFilterRow(selected: [], tokens: tokens, send: { _ in }, cueOverride: cue)
                .frame(width: 390).background(tokens.colors.background)
                .environment(\.theme, ThemeRegistry.theme(theme))
            return GoldenRender.png(view, variant: .normal, scheme: .light)
        }
        let on = row(true), off = row(false), measured = row(nil)
        KFRender.save(on, "\(theme)-pillrow-cue.png")
        KFRender.save(off, "\(theme)-pillrow-nocue.png")
        #expect(on != nil && off != nil && measured != nil, "\(theme) drew nothing")
        #expect(KFRender.differing(on, off) > 200, "\(theme): the scroll cue is not drawn")
        #expect(KFRender.differing(measured, on) == 0, "\(theme): an unmeasured row must show the cue")
    }
}
