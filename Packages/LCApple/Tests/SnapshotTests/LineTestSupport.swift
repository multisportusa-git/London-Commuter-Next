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
import ThemeWireframe

// Shared helpers for the Line template tests (P1): draw a screen in Line (or any template) through P0's golden path
// (fixed clock, static layout), read what it reported, build trip models with chosen progress rows.

/// What one render drew.
@MainActor
struct LineDrawn {
    var png: Data?
    var slots: Set<SlotID>
    var fields: Set<SlotField>
    var size: (w: Int, h: Int)? { png.flatMap { GoldenRender.pixels($0) }.map { ($0.w, $0.h) } }
}

@MainActor
enum LineProbe {
    static let now = GoldenRender.now
    static var line: Template { TemplateLine.template }
    /// Every registered theme (ADR-025: the registry is the only list), so a new theme is drawn in Line by these tests too.
    static var themes: [(name: String, theme: Theme)] { ThemeRegistry.all.map { ($0.id.rawValue, $0) } }

    static func trip(_ f: TripFixture?) -> TripScreenModel { TripScreenModel.make(f.map { TripFixtures.make($0, now: now) }) }

    static func draw(_ view: some View, theme: Theme = ThemeWayfinder.theme, template: Template = TemplateLine.template,
                     variant: GoldenVariant = .normal, locked: Bool = false, typeSize: DynamicTypeSize? = nil) -> LineDrawn {
        let rec = SlotPresenceRecorder()
        var content = AnyView(view.look(Look(theme: theme, template: template))
            .appLock(AppLockState(isLocked: locked)).recordingSlotPresence(into: rec))
        if let typeSize { content = AnyView(content.environment(\.dynamicTypeSize, typeSize)) }
        let png = GoldenRender.png(content, variant: variant, scheme: GoldenRender.scheme(for: theme))
        let fields = Set(rec.reported.compactMap { if case .field(let f) = $0 { f } else { nil } })
        return LineDrawn(png: png, slots: rec.slots, fields: fields)
    }

    // MARK: Screens

    static func tripScreen(_ m: TripScreenModel?, send: @escaping (Intent) -> Void = { _ in }) -> AnyView {
        AnyView(TripScreen(model: m, send: send))
    }

    static func boardScreen(_ m: BoardModel, send: @escaping (Intent) -> Void = { _ in }) -> AnyView {
        AnyView(BoardScreen(model: m, send: send, refresh: {}))
    }

    static func platformScreen(_ board: BoardModel, send: @escaping (Intent) -> Void = { _ in }) -> AnyView? {
        board.platformGroups.first.flatMap { board.platformView($0.platform.value) }
            .map { AnyView(PlatformScreen(model: $0, board: board, send: send, refresh: {})) }
    }

    static func findScreen(_ m: FindBoardModel, send: @escaping (Intent) -> Void = { _ in }) -> AnyView {
        AnyView(FindBoardScreen(model: m, send: send))
    }

    /// Every Line screen once, for the tests that apply to all of them (name, view, theme-independent).
    static func allScreens(send: @escaping (Intent) -> Void = { _ in }) -> [(name: String, view: AnyView)] {
        let f05 = LabData.model(.f05, now: now), platforms = LabData.model(.f05, now: now, tab: .platforms)
        var out: [(String, AnyView)] = [
            ("board", boardScreen(f05, send: send)), ("find", findScreen(LabData.find(now: now), send: send)),
            ("trip-onBoard", tripScreen(trip(.onBoard), send: send)), ("trip-atStop", tripScreen(trip(.atStop), send: send)),
            ("trip-closeConfirm", tripScreen(trip(.closeConfirm), send: send)),
        ]
        if let p = platformScreen(platforms, send: send) { out.append(("platform", p)) }
        return out
    }

    // MARK: Models

    static func row(_ id: String, _ name: String, _ status: StopStatus, minutes: Double? = 0, isBoarding: Bool = false,
                    isAlighting: Bool = false) -> TripProgressRowModel {
        let at = now
        return TripProgressRowModel(
            id: id, name: Sourced(name, source: .liveTfL, asOf: at),
            time: minutes.map { Sourced(at.addingTimeInterval($0 * 60), source: .liveTfL, asOf: at) }, status: status,
            isBoarding: isBoarding, isAlighting: isAlighting, honesty: nil)
    }

    /// `rows` in place of the model's progress.
    static func trip(_ base: TripScreenModel, progress rows: [TripProgressRowModel]) -> TripScreenModel {
        TripScreenModel(isActive: base.isActive, phase: base.phase, header: base.header, now: base.now, vehicle: base.vehicle,
                        progress: rows, nextStop: base.nextStop, eta: base.eta, freshness: base.freshness, generatedAt: base.generatedAt)
    }

    /// The model with no next-stop slot (the next row then has only its own time).
    static func withoutNextStop(_ base: TripScreenModel) -> TripScreenModel {
        TripScreenModel(isActive: base.isActive, phase: base.phase, header: base.header, now: base.now, vehicle: base.vehicle,
                        progress: base.progress, nextStop: nil, eta: base.eta, freshness: base.freshness, generatedAt: base.generatedAt)
    }

    static func trip(_ base: TripScreenModel, freshness: TripFreshness) -> TripScreenModel {
        TripScreenModel(isActive: base.isActive, phase: base.phase, header: base.header, now: base.now, vehicle: base.vehicle,
                        progress: base.progress, nextStop: base.nextStop, eta: base.eta, freshness: freshness, generatedAt: base.generatedAt)
    }

    /// A row of statuses as progress ("passed", "next" …), named A, B, C …
    static func rows(_ statuses: [StopStatus]) -> [TripProgressRowModel] {
        statuses.enumerated().map { i, s in row("S\(i)", "Stop \(i)", s, minutes: Double(i) * 3) }
    }

    // MARK: Pixels

    static func isBlank(_ png: Data?) -> Bool {
        guard let png, let p = GoldenRender.pixels(png) else { return true }
        return PixelScan.differingFromFirst(p.rgba) < (p.w * p.h) / 200
    }

    /// Pixels that are not a shade of grey (High Contrast draws in black and white only).
    static func colouredPixels(_ png: Data) -> Int {
        guard let p = GoldenRender.pixels(png) else { return -1 }
        return PixelScan.count(p.rgba) { r8, g8, b8, _ in
            let r = Int(r8), g = Int(g8), b = Int(b8)
            return max(abs(r - g), abs(g - b), abs(r - b)) > 3
        }
    }

    /// The TemplateLine source files' code (comments removed), for the structural tests.
    static func sourceCode() -> [(file: String, code: String)] {
        // rk: the folder from the shared locator (TestSupport), not this file's path.
        let files = (try? SourceTree.layer("TemplateLine")).flatMap { try? FileManager.default.contentsOfDirectory(at: $0, includingPropertiesForKeys: nil) } ?? []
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
