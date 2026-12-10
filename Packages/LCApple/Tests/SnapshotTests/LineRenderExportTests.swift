@testable import TestSupport
@testable import Presentation
@testable import Application
@testable import Domain
@testable import LookFeature
@testable import Composition
import Foundation
import SwiftUI
import Testing
@testable import TemplateLine
import ThemeWayfinder
import ThemeWireframe

// Renders of Line x Wayfinder (and a few in Wireframe) for JB to look at (P1). Written through P0's golden path (fixed
// clock, 390 pt, @2x) only when the folder below exists, so an ordinary `swift test` writes nothing.

@Suite("Line: renders for review")
@MainActor
struct LineRenderExportTests {
    /// `LINE_RENDER_DIR`, else /tmp/claude-503/p1-renders; nothing is written unless the folder exists.
    static let folder = URL(fileURLWithPath: ProcessInfo.processInfo.environment["LINE_RENDER_DIR"] ?? "/tmp/claude-503/p1-renders")

    @Test func writeRenders() throws {
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: Self.folder.path, isDirectory: &isDir), isDir.boolValue else { return }
        let now = LineProbe.now
        func write(_ name: String, _ view: AnyView, _ theme: Theme = ThemeWayfinder.theme, _ variant: GoldenVariant = .normal) throws {
            let d = LineProbe.draw(view, theme: theme, variant: variant)
            let png = try #require(d.png, "\(name) rendered nothing")
            try png.write(to: Self.folder.appendingPathComponent(name + ".png"))
        }
        let f05 = LabData.model(.f05, now: now), expanded = LabData.model(.f05, now: now, expanded: true)
        let platformsF05 = LabData.model(.f05, now: now, tab: .platforms)
        let stop = LineProbe.busStop(now: now)
        let flagged = LineProbe.busStop(now: now, flag: true)
        for (suffix, variant) in [("", GoldenVariant.normal), ("-F16", .highContrast), ("-F17", .largestText)] {
            try write("trip-onboard\(suffix)", LineProbe.tripScreen(LineProbe.trip(.onBoard)), ThemeWayfinder.theme, variant)
            try write("board-f05\(suffix)", LineProbe.boardScreen(f05), ThemeWayfinder.theme, variant)
        }
        try write("trip-onboard-approaching", LineProbe.tripScreen(LineProbe.trip(.approaching)))
        try write("trip-before-boarding-atstop", LineProbe.tripScreen(LineProbe.trip(.atStop)))
        try write("trip-before-boarding-planned", LineProbe.tripScreen(LineProbe.trip(.planned)))
        try write("trip-end-prompt", LineProbe.tripScreen(LineProbe.trip(.closeConfirm)))
        try write("trip-delayed-proposal", LineProbe.tripScreen(LineProbe.trip(.missedConnection)))
        try write("trip-stale", LineProbe.tripScreen(LineProbe.trip(.stale)))
        try write("trip-none", LineProbe.tripScreen(nil))
        try write("board-f05-expanded", LineProbe.boardScreen(expanded))
        try write("board-f05-platforms", LineProbe.boardScreen(platformsF05))
        try write("board-f06-offline", LineProbe.boardScreen(LabData.model(.f06, now: now)))
        try write("board-f07-failed", LineProbe.boardScreen(LabData.model(.f07, now: now)))
        try write("board-f08-empty", LineProbe.boardScreen(LabData.model(.f08, now: now)))
        try write("board-busstop-M", LineProbe.boardScreen(stop))
        try write("board-busstop-M-flag", LineProbe.boardScreen(flagged))
        if let p = LineProbe.platformScreen(platformsF05) { try write("platform-f05", p) }
        if let p = LineProbe.platformScreen(LineProbe.busStop(now: now, tab: .platforms)) { try write("platform-busstop-M", p) }
        try write("find-idle", LineProbe.findScreen(LabData.find(now: now)))
        try write("find-results", LineProbe.findScreen(LabData.find(now: now, .results)))
        try write("find-nomatch", LineProbe.findScreen(LabData.find(now: now, .noMatch)))
        try write("trip-onboard-wireframe", LineProbe.tripScreen(LineProbe.trip(.onBoard)), ThemeWireframe.theme)
        try write("board-f05-wireframe", LineProbe.boardScreen(f05), ThemeWireframe.theme)
    }
}
