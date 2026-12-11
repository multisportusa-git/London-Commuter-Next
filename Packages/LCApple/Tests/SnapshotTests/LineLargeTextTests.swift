@testable import TestSupport
import AppKit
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

// P1b (JB's phone, 2026-10-15): with `-template line` the board and trip still drew the Chassis accessible layout at JB's
// text size, because the hosts compared the size with the THEME's largest (Wayfinder: xxLarge). Line is one vertical list,
// so it declares its own limit (the largest size) and arranges itself for accessibility sizes (the time sits above the
// place, not beside it). skins-only has no renderer and keeps the theme's limit: its goldens are unchanged.

/// The frames of the two halves of a rail row, as drawn.
@MainActor
final class RowFrames {
    var time: CGRect = .zero
    var content: CGRect = .zero
    var whole: CGRect = .zero
}

@MainActor
final class FrameBox {
    var frames: [String: CGRect] = [:]
}

private struct FrameKey: PreferenceKey {
    static let defaultValue: [String: CGRect] = [:]
    static func reduce(value: inout [String: CGRect], nextValue: () -> [String: CGRect]) { value.merge(nextValue()) { $1 } }
}

private extension View {
    func reportsFrame(_ name: String) -> some View {
        background(GeometryReader { Color.clear.preference(key: FrameKey.self, value: [name: $0.frame(in: .named("row"))]) })
    }
}

@Suite("Line: large text (P1b)")
@MainActor
struct LineLargeTextTests {
    static let sizes: [DynamicTypeSize] = [.accessibility1, .accessibility3, .accessibility5]

    /// The slots a screen must report when Line draws it.
    private func screens() -> [(name: String, view: AnyView, required: Set<SlotID>)] {
        let now = LineProbe.now
        let f05 = LabData.model(.f05, now: now), platforms = LabData.model(.f05, now: now, tab: .platforms)
        let trip = LineProbe.trip(.onBoard)
        var out: [(String, AnyView, Set<SlotID>)] = [
            ("board", LineProbe.boardScreen(f05), Set(BoardScreen.visibleSlots(f05, now: now))),
            ("find", LineProbe.findScreen(LabData.find(now: now)), [.screenTitle, .search, .stationList]),
            ("trip", LineProbe.tripScreen(trip), Set(trip.slots)),
        ]
        if let p = LineProbe.platformScreen(platforms) { out.append(("platform", p, [.platformHero])) }
        return out
    }

    @Test func lineDrawsItselfAtAccessibilitySizes() throws {
        for size in Self.sizes {
            for (themeName, theme) in LineProbe.themes {
                for (name, view, required) in screens() {
                    let line = LineProbe.draw(view, theme: theme, typeSize: size)
                    let commuter = LineProbe.draw(view, theme: theme, template: .skinsOnly, typeSize: size)
                    let label = "\(name) \(themeName) \(size)"
                    #expect(!LineProbe.isBlank(line.png), "\(label): blank")
                    // A theme may cap the template's limit (Grid, Change 156: Michroma is too wide for the largest sizes):
                    // above it the one-column layout draws, in the theme's tokens and skins, exactly as skins-only does (Change 248).
                    if let cap = theme.maxDynamicTypeInTemplates, size > cap {
                        #expect(line.png == commuter.png && required.isSubset(of: line.slots), "\(label): above the theme's cap the one-column layout draws")
                        continue
                    }
                    #expect(line.png != commuter.png, "\(label): Line fell back to the Chassis accessible layout")
                    #expect(required.isSubset(of: line.slots), "\(label): missing slots \(required.subtracting(line.slots).map(\.rawValue))")
                    // Nothing lost against the normal size: every field Line reports at .large it reports here too.
                    let normal = LineProbe.draw(view, theme: theme, typeSize: .large)
                    #expect(normal.fields.isSubset(of: line.fields), "\(label): lost fields \(normal.fields.subtracting(line.fields).map(\.rawValue))")
                    // One screen wide, however large the text.
                    #expect(line.size?.w == 780, "\(label): width \(String(describing: line.size?.w))")
                }
            }
        }
    }

    @Test func aBusStopBoardDrawsLineAtTheLargestSize() throws {
        let stop = LineProbe.busStop(now: LineProbe.now)
        let built = Set(BoardScreen.visibleSlots(stop, now: LineProbe.now))
        for (_, theme) in LineProbe.themes {
            // Line's slots are checked at the largest size Line itself draws: accessibility5, or a theme's lower cap
            // (Grid: accessibility1). Above a cap the Chassis accessible layout draws (proved pixel-identical to the
            // skins-only template's in the test above). That layout is the same code in every theme and reports no slots,
            // so its completeness at accessibility5 is not measured here, for Grid or for skins-only in any theme.
            let d = LineProbe.draw(LineProbe.boardScreen(stop), theme: theme, typeSize: min(.accessibility5, theme.maxDynamicTypeInTemplates ?? .accessibility5))
            #expect(built.isSubset(of: d.slots) && d.fields.contains(.destination) && d.fields.contains(.platform))
        }
    }

    // MARK: the rail row, measured

    /// How much a title3-sized text grows at each size. iOS scales the text; a Mac render draws it at one size, so the
    /// probe scales its own fonts to stand in for what the phone draws.
    private static func scale(_ size: DynamicTypeSize) -> CGFloat {
        switch size {
        case .accessibility1: 1.45
        case .accessibility2: 1.6
        case .accessibility3: 1.75
        case .accessibility4: 1.9
        case .accessibility5: 2.0
        case .xxxLarge: 1.2
        default: 1
        }
    }

    /// Draws a rail row in a hosting view at `size` and reads the frames of its time and its content.
    private func measure(_ size: DynamicTypeSize, width: CGFloat = 390) -> RowFrames {
        let frames = RowFrames()
        let ctx = SlotContext(tokens: ThemeWayfinder.theme.tokens, send: { _ in })
        let palette = LinePalette(ctx)
        let font = Font.system(size: 20 * Self.scale(size), weight: .heavy)
        let row = LineRailRow(node: .next, above: .ahead, below: .ahead, palette: palette, time: {
            Text("08:08").font(font).monospacedDigit().fixedSize().reportsFrame("time")
        }, content: {
            Text("Greenwich Peninsula North").font(font).fixedSize(horizontal: false, vertical: true).reportsFrame("content")
        })
        .padding(.horizontal, Space.l)
        .frame(width: width)
        .coordinateSpace(name: "row")
        .environment(\.dynamicTypeSize, size)
        .onPreferenceChange(FrameKey.self) { f in
            frames.time = f["time"] ?? .zero
            frames.content = f["content"] ?? .zero
        }
        let host = NSHostingView(rootView: row)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: width, height: 800), styleMask: [.titled], backing: .buffered, defer: false)
        window.contentView = host
        for _ in 0..<4 {
            host.layoutSubtreeIfNeeded()
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        }
        return frames
    }

    @Test func atAccessibilitySizesTheTimeSitsAboveThePlaceNotBesideIt() {
        for size in Self.sizes {
            let f = measure(size)
            #expect(f.time.width > 0 && f.content.width > 0, "\(size): row not laid out (\(f.time), \(f.content))")
            #expect(f.time.maxY <= f.content.minY + 0.5, "\(size): the time \(f.time) overlaps the place \(f.content)")
            #expect(f.content.minX >= 0 && f.content.maxX <= 390.5, "\(size): the place leaves the screen: \(f.content)")
            #expect(f.time.minX >= 0 && f.time.maxX <= 390.5, "\(size): the time leaves the screen: \(f.time)")
            // The place starts near the left edge (the rail is a narrow column), not after a wide time column beside it.
            #expect(f.content.minX <= 80, "\(size): the place starts \(f.content.minX) pt in: crushed beside the time")
        }
    }

    @Test func atNormalSizesTheTimeStaysBesideThePlace() {
        for size in [DynamicTypeSize.large, .xxLarge, .xxxLarge] {
            let f = measure(size)
            #expect(f.time.width > 0 && f.time.maxX <= f.content.minX + 0.5 && abs(f.time.minY - f.content.minY) < 6,
                    "\(size): \(f.time) \(f.content)")
        }
    }

    // MARK: Template.maxDynamicType

    @Test func lineDeclaresTheLargestSizeAndTheSkinsAloneDeclareNone() {
        #expect(TemplateLine.template.maxDynamicType == .accessibility5)
        #expect(Template.skinsOnly.maxDynamicType == nil)
        let wayfinder = ThemeWayfinder.theme, wireframe = ThemeWireframe.theme
        let line = TemplateLine.template
        for theme in [wayfinder, wireframe] {
            // Line has a renderer for each screen, so its limit applies; skins-only has none, so the theme's does.
            #expect(line.textLimit(line.board, theme: theme) == .accessibility5 && line.textLimit(line.trip, theme: theme) == .accessibility5)
            #expect(line.textLimit(line.platform, theme: theme) == .accessibility5 && line.textLimit(line.find, theme: theme) == .accessibility5)
            let c = Template.skinsOnly
            #expect(c.textLimit(c.board, theme: theme) == theme.maxDynamicType && c.textLimit(c.trip, theme: theme) == theme.maxDynamicType)
        }
        // A template with a limit but no renderer for a screen: that screen is the theme's call.
        let boardOnly = Template(id: TemplateID("probe"), board: ScreenTemplate(screen: { _, _, _ in AnyView(EmptyView()) }),
                                 maxDynamicType: .accessibility5)
        #expect(boardOnly.textLimit(boardOnly.board, theme: wayfinder) == .accessibility5)
        #expect(boardOnly.textLimit(boardOnly.find, theme: wayfinder) == wayfinder.maxDynamicType)
        // A template with a renderer and no limit of its own: the theme's.
        let noLimit = Template(id: TemplateID("probe"), board: ScreenTemplate(screen: { _, _, _ in AnyView(EmptyView()) }))
        #expect(noLimit.textLimit(noLimit.board, theme: wayfinder) == wayfinder.maxDynamicType)
    }

    // MARK: chips wrap, several to a line

    @Test func chipsWrapSeveralToALineWithinTheWidth() {
        let box = FrameBox()
        let names = ["All", "486", "380", "Departures", "Arrivals", "Platforms"]
        let flow = LineFlow(spacing: Space.xs) {
            ForEach(names, id: \.self) { n in
                Text(n).font(.system(size: 30, weight: .semibold)).padding(.horizontal, Space.m).reportsFrame(n)
            }
        }
        .frame(width: 358)
        .coordinateSpace(name: "row")
        .onPreferenceChange(FrameKey.self) { box.frames = $0 }
        let host = NSHostingView(rootView: flow)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 400, height: 600), styleMask: [.titled], backing: .buffered, defer: false)
        window.contentView = host
        for _ in 0..<4 {
            host.layoutSubtreeIfNeeded()
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        }
        let all = names.compactMap { box.frames[$0] }
        #expect(all.count == names.count, "\(box.frames)")
        let lines = Set(all.map { $0.minY.rounded() })
        #expect(lines.count >= 2 && lines.count < names.count, "several chips to a line, more than one line: \(lines.count) lines")
        #expect(all.allSatisfy { $0.minX >= 0 && $0.maxX <= 358.5 }, "no chip leaves the width")
        for (i, a) in all.enumerated() {
            for b in all[(i + 1)...] { #expect(!a.insetBy(dx: 0.5, dy: 0.5).intersects(b), "chips overlap: \(a) \(b)") }
        }
    }

    // MARK: a theme can cap the template's limit

    @Test func aThemeCanCapTheTemplatesLimitAndTheChassisLayoutTakesOverAboveIt() {
        let base = ThemeWayfinder.theme
        let capped = Theme(id: base.id, tokens: base.tokens, skins: base.skins, maxDynamicType: base.maxDynamicType, trip: base.trip, fonts: base.fonts,
                           maxDynamicTypeInTemplates: .accessibility1)
        let line = TemplateLine.template
        #expect(base.maxDynamicTypeInTemplates == nil && ThemeWireframe.theme.maxDynamicTypeInTemplates == nil)
        #expect(line.textLimit(line.board, theme: capped) == .accessibility1, "the lower of the template's and the theme's")
        // A cap above the template's own limit changes nothing; a template with no limit keeps the theme's own.
        let high = Theme(id: base.id, tokens: base.tokens, skins: base.skins, maxDynamicType: base.maxDynamicType, trip: base.trip, fonts: base.fonts,
                         maxDynamicTypeInTemplates: .accessibility5)
        #expect(line.textLimit(line.board, theme: high) == .accessibility5)
        #expect(Template.skinsOnly.textLimit(Template.skinsOnly.board, theme: capped) == capped.maxDynamicType)
        for (name, view, required) in screens() {
            let commuter = LineProbe.draw(view, theme: capped, template: .skinsOnly, typeSize: .accessibility3)
            let above = LineProbe.draw(view, theme: capped, typeSize: .accessibility3)
            #expect(above.png == commuter.png && required.isSubset(of: above.slots),
                    "\(name): above the theme's cap the one-column layout draws, still in the theme's skins (Change 248)")
            let within = LineProbe.draw(view, theme: capped, typeSize: .accessibility1)
            #expect(required.isSubset(of: within.slots), "\(name): at the cap Line still draws")
        }
    }

    // MARK: Theme Lab

    @Test func themeLabDrawsLineItselfAtTheLargestSize() throws {
        let shared = try SharedThemeLabExport.skinsLineAndTraveler()
        let dir = shared.dir, root = shared.root
        let line = try JSONDecoder().decode(ThemeLabExport.Report.self,
                                            from: Data(contentsOf: dir.appendingPathComponent("template-line/completeness.json")))
        #expect(line.complete && line.percent == 100 && line.tripComplete && line.tripPercent == 100,
                "board \(line.drawn)/\(line.required) trip \(line.tripDrawn)/\(line.tripRequired)")
        for theme in ["wayfinder", "wireframe"] {
            #expect(line.results[theme]?["F05-F17"]?["screen-board"] == "drawn", "Line's F17 is Line, not the Chassis layout")
            #expect(line.results[theme]?["F05-F17"]?["screen-find"] == "drawn")
            #expect(line.tripResults[theme]?["trip-onBoard-F17"]?["screen-trip"] == "drawn")
            // Slot presence is recorded at F17 for Line, like any other variant.
            #expect(line.slotsPresent[theme]?["F05-F17"]?["screen-board"]?.contains("slot:board") == true)
            #expect(line.slotsPresent[theme]?["trip-onBoard-F17"]?["screen-trip"]?.contains("slot:tripProgress") == true)
        }
        // skins-only's own export keeps the Chassis accessible layout at F17.
        #expect(root.results["wayfinder"]?["F05-F17"]?["screen-board"] == "drawn (one-column layout)")
        #expect(root.tripResults["wayfinder"]?["trip-onBoard-F17"]?["screen-trip"] == "drawn (one-column layout)")
        #expect(root.complete)
    }

    // MARK: renders for review

    /// Line x Wayfinder at .accessibility2 and .accessibility5, written when a folder exists (as `LineRenderExportTests`):
    /// `LINE_RENDER_DIR_P1B`, else the package's `.build/p1b-renders` (ignored by git).
    @Test func writeLargeTextRenders() throws {
        let build = SourceTree.package("LCApple").appendingPathComponent(".build/p1b-renders")   // rk: shared locator
        let candidates = [ProcessInfo.processInfo.environment["LINE_RENDER_DIR_P1B"], build.path].compactMap { $0 }
        var isDir: ObjCBool = false
        guard let path = candidates.first(where: { FileManager.default.fileExists(atPath: $0, isDirectory: &isDir) && isDir.boolValue })
        else { return }
        let folder = URL(fileURLWithPath: path)
        let now = LineProbe.now
        let f05 = LabData.model(.f05, now: now), platforms = LabData.model(.f05, now: now, tab: .platforms)
        let shots: [(String, AnyView?)] = [
            ("trip-onboard", LineProbe.tripScreen(LineProbe.trip(.onBoard))), ("board-f05", LineProbe.boardScreen(f05)),
            ("board-busstop-M", LineProbe.boardScreen(LineProbe.busStop(now: now))), ("platform-f05", LineProbe.platformScreen(platforms)),
            ("find-results", LineProbe.findScreen(LabData.find(now: now, .results))),
        ]
        for (suffix, size) in [("a2", DynamicTypeSize.accessibility2), ("a5", .accessibility5)] {
            for (name, view) in shots {
                let v = try #require(view, "\(name) has no screen")
                let png = try #require(LineProbe.draw(v, typeSize: size).png, "\(name) rendered nothing")
                try png.write(to: folder.appendingPathComponent("\(name)-\(suffix).png"))
            }
        }
    }
}
