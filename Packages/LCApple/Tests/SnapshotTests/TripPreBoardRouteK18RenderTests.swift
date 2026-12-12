@testable import Presentation
@testable import Application
@testable import Domain
@testable import LookFeature
@testable import Composition
@testable import CommuterThemes
@testable import TestSupport
import Foundation
import SwiftUI
import Testing
@testable import TemplateLine
import ThemeWayfinder

// Change 266 (K18): before boarding the trip screen draws the leg's route under the instruction (Line keeps its rail: one
// vehicle's route, JB's K19 no-rail rule for boards and lists does not apply), with no rider's dot and no "Next:".
// `K18_RENDER_DIR` (a folder that exists) also writes the 486 Nadine Street renders at JB's text size (XXXL) for the
// before/after sheet; an ordinary run writes nothing.

@Suite("K18: the route before boarding, drawn (Change 266)")
@MainActor
struct TripPreBoardRouteK18RenderTests {
    static let templates: [(name: String, template: Template)] = [("line", TemplateLine.template), ("traveler", TemplateRegistry.template("traveler")), ("skins", .skinsOnly)]

    @Test(arguments: [TripFixture.planned, .atStop, .boarding, .didYouBoard])
    func theRouteIsDrawnUnderTheInstructionWithNoNext(_ f: TripFixture) {
        let m = LineProbe.trip(f)
        for (name, template) in Self.templates {
            let d = LineProbe.draw(LineProbe.tripScreen(m), theme: ThemeWayfinder.theme, template: template)
            #expect(d.slots.contains(.tripProgress), "\(name) \(f.rawValue): the route's stops are drawn")
            #expect(d.slots.contains(.tripNow), "\(name) \(f.rawValue): the instruction stays")
            #expect(!d.slots.contains(.tripNextStop), "\(name) \(f.rawValue): no next-stop slot before boarding")
            #expect(!d.fields.contains(.nextStop), "\(name) \(f.rawValue): no \"Next:\" before boarding")
            #expect(!LineProbe.isBlank(d.png))
        }
    }

    @Test func atStopStillOffersImOn() {
        let m = LineProbe.trip(.atStop)
        #expect(m.now.actions.contains(.imOn))
        #expect(m.progress.count == 7 && m.progress.allSatisfy { $0.status == .upcoming })
    }

    @Test func writeRenders() throws {
        guard let dir = ProcessInfo.processInfo.environment["K18_RENDER_DIR"] else { return }
        let folder = URL(fileURLWithPath: dir)
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: folder.path, isDirectory: &isDir), isDir.boolValue else { return }
        for (name, template) in Self.templates {
            for f in [TripFixture.planned, .atStop] {
                let d = LineProbe.draw(LineProbe.tripScreen(LineProbe.trip(f)), theme: ThemeWayfinder.theme, template: template,
                                       typeSize: .xxxLarge)
                let png = try #require(d.png, "\(name) \(f.rawValue) rendered nothing")
                try png.write(to: folder.appendingPathComponent("\(name)-wayfinder-\(f.rawValue)-xxxl.png"))
            }
        }
    }
}
