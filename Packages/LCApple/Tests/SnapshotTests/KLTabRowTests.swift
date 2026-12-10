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
@testable import TemplateCommuter
@testable import TemplateLine
import Testing
import ThemeWayfinder
import ThemeWireframe

// KL, P1-C-3: the board's tab row never cuts, hides or scrolls a label. The layout is measured here (the Mac render does not
// scale text with Dynamic Type, so a narrower line stands in for a larger text size); the real skins are measured at a narrow
// width, where they must stack or wrap instead of clipping.

@MainActor private final class Frames { var all: [String: CGRect] = [:] }

private struct TabFrameKey: PreferenceKey {
    static let defaultValue: [String: CGRect] = [:]
    static func reduce(value: inout [String: CGRect], nextValue: () -> [String: CGRect]) { value.merge(nextValue()) { $1 } }
}

@MainActor
@Suite("KL P1-C-3: the tab row")
struct KLTabRowTests {
    // MARK: the plan

    @Test func equalTabsShareOneLineOnlyWhileTheWidestFitsItsShare() {
        let ideal: [CGFloat] = [100, 80, 95]
        let share: CGFloat = 374.0 / 3.0
        let shared: [CGFloat] = [share, share, share]
        #expect(ChassisTabRow.plan(idealWidths: ideal, width: 390, spacing: 8) == .row(widths: shared))
        #expect(ChassisTabRow.plan(idealWidths: ideal, width: 300, spacing: 8) == .row(widths: [103, 83, 98]), "P3: the three fit 300 together")
        let hundreds: [CGFloat] = [100, 100, 100]
        #expect(ChassisTabRow.plan(idealWidths: ideal, width: .infinity, spacing: 8) == .row(widths: hundreds))
    }

    // P3 (board row stacks at Wayfinder/M on Charlton rail): the labels share one line whenever together they fit the line,
    // even when the widest is wider than an equal share; each keeps its label and an equal share of the spare width.
    @Test func equalTabsShareOneLineWhileTheirLabelsTogetherFit() {
        let ideal: [CGFloat] = [100, 80, 95]
        #expect(ChassisTabRow.plan(idealWidths: ideal, width: 300, spacing: 8) == .row(widths: [103, 83, 98]))
        #expect(ChassisTabRow.plan(idealWidths: ideal, width: 290, spacing: 8) == .stacked, "the labels and gaps are 291: stack")
    }

    @Test func bareTabsShareALineWhileTheirSumFits() {
        let ideal: [CGFloat] = [100, 80, 95]
        #expect(ChassisTabRow.plan(idealWidths: ideal, width: 300, spacing: 8, equalWidths: false) == .row(widths: ideal))
        #expect(ChassisTabRow.plan(idealWidths: ideal, width: 280, spacing: 8, equalWidths: false) == .stacked)
        #expect(ChassisTabRow.plan(idealWidths: [], width: 280, spacing: 8) == .row(widths: []))
    }

    // MARK: drawn

    private func host(_ view: some View, width: CGFloat) -> NSHostingView<AnyView> {
        let host = NSHostingView(rootView: AnyView(view.frame(width: width)))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: width, height: 1200), styleMask: [.titled], backing: .buffered, defer: false)
        window.contentView = host
        for _ in 0..<4 {
            host.layoutSubtreeIfNeeded()
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        }
        return host
    }

    private func probe(_ names: [String], font: Font, width: CGFloat, spacing: CGFloat = 8, equal: Bool = true) -> [String: CGRect] {
        let frames = Frames()
        let row = ChassisTabRow(spacing: spacing, equalWidths: equal) {
            ForEach(names, id: \.self) { n in
                Text(n).font(font).multilineTextAlignment(.center).frame(maxWidth: .infinity)
                    .background(GeometryReader { Color.clear.preference(key: TabFrameKey.self, value: [n: $0.frame(in: .named("tabs"))]) })
            }
        }
        .coordinateSpace(name: "tabs")
        .onPreferenceChange(TabFrameKey.self) { frames.all = $0 }
        _ = host(row, width: width)
        return frames.all
    }

    @Test func everyLabelIsInsideTheLineAtEveryWidthAndNeverBrokenMidWord() {
        let names = ["Departures", "Arrivals", "Platforms"]
        // 30 pt text stands in for JB's size on a 358 pt line; the narrow widths for the largest sizes.
        for width in [358, 300, 220, 150] as [CGFloat] {
            let f = probe(names, font: .system(size: 30, weight: .semibold), width: width)
            #expect(f.count == 3, "width \(width): not laid out \(f)")
            for (n, r) in f {
                #expect(r.minX >= -0.5 && r.maxX <= width + 0.5, "width \(width): \(n) leaves the line: \(r)")
                #expect(r.width > 0 && r.height > 0, "width \(width): \(n) has no size")
            }
            // No two tabs overlap.
            let sorted = f.values.sorted { $0.minY == $1.minY ? $0.minX < $1.minX : $0.minY < $1.minY }
            for (a, b) in zip(sorted, sorted.dropFirst()) {
                #expect(!a.insetBy(dx: 0.5, dy: 0.5).intersects(b.insetBy(dx: 0.5, dy: 0.5)), "width \(width): tabs overlap \(a) \(b)")
            }
        }
    }

    @Test func labelsStackWhenTheyDoNotShareALine() {
        let names = ["Departures", "Arrivals", "Platforms"]
        let font = Font.system(size: 30, weight: .semibold)
        let wide = probe(names, font: font, width: 700)
        let narrow = probe(names, font: font, width: 300)
        #expect(Set(wide.values.map { $0.minY.rounded() }).count == 1, "wide: one line \(wide)")
        #expect(Set(narrow.values.map { $0.minY.rounded() }).count == 3, "narrow: one tab per line \(narrow)")
        // A label wider than the whole line (a long name at the largest size) wraps onto a second line, it is not cut.
        let tooWide = probe(["Platforms & stops", "Arrivals"], font: font, width: 200)
        #expect((tooWide["Platforms & stops"]?.height ?? 0) > (tooWide["Arrivals"]?.height ?? 0) * 1.5, "the long label wraps: \(tooWide)")
    }

    // MARK: the real skins

    private func board() -> BoardModel { LabData.model(.f05, now: GoldenRender.now) }

    @Test func theRealTabRowsStackOrWrapAtANarrowWidthInsteadOfClipping() {
        let m = board()
        #expect(m.tabs.count > 1)
        let ctx = SlotContext(tokens: ThemeWayfinder.theme.tokens, send: { _ in })
        func height(_ v: some View, _ w: CGFloat, theme: Theme = ThemeWayfinder.theme, template: Template) -> CGFloat {
            host(v.look(Look(theme: theme, template: template)), width: w).fittingSize.height
        }
        // Commuter (segmented and capsules) and Line, one line at a normal width, more than one line when narrow.
        for variant in [CommuterVariants.Tabs.segmented, .capsules] {
            let one = height(CommuterTabs(m: m, c: ctx, variant: variant), 390, template: .commuter)
            let narrow = height(CommuterTabs(m: m, c: ctx, variant: variant), 120, template: .commuter)
            #expect(narrow > one * 1.8, "Commuter \(variant): \(narrow) at 120 pt vs \(one) at 390: squeezed onto one line")
        }
        let one = height(LineBoardTabs(model: m, ctx: ctx), 390, template: TemplateLine.template)
        let narrow = height(LineBoardTabs(model: m, ctx: ctx), 190, template: TemplateLine.template)
        #expect(narrow > one * 1.5, "Line: \(narrow) at 190 pt vs \(one) at 390: scrolls instead of wrapping")
    }
}
