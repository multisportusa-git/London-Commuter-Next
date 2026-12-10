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

// KU (L1 P2-L-1, P2-K-1; JB 21 Oct 10:1x). (1) The lock control is drawn on Stations (Near me) and on the Settings hub in every
// theme, at the default size, JB's (xxxLarge) and the largest, locked or not. (2) Settings > Look's preview card is a picture of a
// board: it draws no lock control, its content starts at the top of the card (no blank band: the Line template's board is taller
// than the 320 pt card, and the overflow used to push the card's row up) and the "Sample, not live" badge is not laid over it.

@Suite("KU: the lock on Stations and Settings; the Look preview card")
@MainActor
struct LockEverywhereKURenderTests {
    nonisolated static let sizes: [DynamicTypeSize] = [.large, .xxxLarge, .accessibility5]
    static let themes = ["wayfinder", "convoy", "grid", "wireframe"]
    let now = GoldenRender.now

    private func drawn(_ view: AnyView, theme: String, template: Template = TemplateRegistry.all[0], size: DynamicTypeSize = .large,
                       locked: Bool = false) -> (screens: Set<LockControlScreen>, png: Data?) {
        let rec = LockControlRecorder()
        let content = view
            .look(Look(theme: ThemeRegistry.theme(theme), template: template))
            .appLock(AppLockState(isLocked: locked))
            .environment(\.dynamicTypeSize, size)
            .recordingLockControls(into: rec)
        let png = GoldenRender.png(content)
        #expect(png != nil, "\(template.id) x \(theme) \(size): nothing rendered")
        return (rec.screens, png)
    }

    @Test(arguments: sizes)
    func stationsHasTheLock(size: DynamicTypeSize) {
        for theme in Self.themes {
            for mode in [NearMeModel.Mode.list, .map] {
                for locked in [false, true] {
                    let view = AnyView(NearMeScreen(model: N252b.model(mode), find: N252b.find(), send: { _ in }))
                    #expect(drawn(view, theme: theme, size: size, locked: locked).screens == [.stations], "\(theme) \(mode) \(size) locked \(locked)")
                }
            }
        }
    }

    @Test(arguments: sizes)
    func settingsHasTheLock(size: DynamicTypeSize) {
        for theme in Self.themes {
            for locked in [false, true] {
                #expect(drawn(AnyView(SettingsLockControl()), theme: theme, size: size, locked: locked).screens == [.settings], "\(theme) \(size) locked \(locked)")
            }
        }
    }

    /// P2-K-1: the preview card draws no lock control, in every template x theme.
    @Test func thePreviewCardDrawsNoLockControl() throws {
        let sample = try #require(LookPreviewSample.model(now: now))
        for template in TemplateRegistry.all {
            for theme in Self.themes {
                let look = Look(theme: ThemeRegistry.theme(theme), template: template)
                let card = AnyView(LookPreviewCard(model: sample, now: now, look: look, spoken: "sample"))
                #expect(drawn(card, theme: theme, template: template).screens.isEmpty, "\(template.id) x \(theme): the card carries a lock control")
            }
        }
    }

    /// P2-K-1: the card is 320 pt tall and its content starts at the top: some ink within the first 64 pt, and the margin beside it is
    /// one colour from the top of the card to its middle (no blank band of another colour above the content).
    @Test func thePreviewCardHasNoBlankBandAtTheTop() throws {
        let sample = try #require(LookPreviewSample.model(now: now))
        for template in TemplateRegistry.all {
            for theme in Self.themes {
                let look = Look(theme: ThemeRegistry.theme(theme), template: template)
                let card = AnyView(LookPreviewCard(model: sample, now: now, look: look, spoken: "sample"))
                let png = try #require(drawn(card, theme: theme, template: template).png, "\(template.id) x \(theme)")
                let px = try #require(GoldenRender.pixels(png))
                let name = "\(template.id) x \(theme)"
                #expect(px.h == 640, "\(name): the card is 320 pt tall (\(px.h) px)")
                func at(_ xPt: Double, _ yPt: Double) -> [Int] {
                    let i = (Int(yPt * 2) * px.w + Int(xPt * 2)) * 4
                    return [Int(px.rgba[i]), Int(px.rgba[i + 1]), Int(px.rgba[i + 2])]
                }
                func same(_ a: [Int], _ b: [Int]) -> Bool { zip(a, b).allSatisfy { abs($0 - $1) <= 6 } }
                #expect(same(at(8, 14), at(8, 160)), "\(name): the margin at the top is not the card's colour (a blank band)")
                var firstInk: Int?
                for y in 14..<160 where firstInk == nil {
                    let ground = at(8, Double(y))
                    for x in stride(from: 16.0, to: 374.0, by: 2.0) where !same(at(x, Double(y)), ground) {
                        firstInk = y
                        break
                    }
                }
                #expect((firstInk ?? 999) < 64, "\(name): content starts \(firstInk.map(String.init) ?? "never") pt from the top")
            }
        }
    }

    /// P2-K-1: the badge is the section header's, never laid over the card (it covered the chips).
    @Test func theSampleBadgeIsNotLaidOverTheCard() {
        let source = (try? SourceTree.read("LookFeature/Look/LookSettingsPage.swift")) ?? ""   // rk: shared locator
        #expect(!source.isEmpty)
        #expect(!source.contains(".overlay(alignment: .topTrailing)"), "no badge over the board")
        #expect(source.contains("LookPreviewHeader"), "the badge sits in the section header")
    }
}
