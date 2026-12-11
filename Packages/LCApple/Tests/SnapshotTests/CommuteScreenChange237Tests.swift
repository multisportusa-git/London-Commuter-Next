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

// Change 237: the new Commute screen draws in every built template x theme (no per-theme code: the Chassis builds its
// parts in the theme's tokens), light and dark, at a normal and an accessibility text size, live and in setup, locked
// and not. A crash or an empty render anywhere fails (robustness: a crash is a P0).

@Suite("Commute screen renders (Change 237)")
@MainActor
struct CommuteScreenChange237Tests {
    let now = C237.london("08:00")

    private func height(_ view: some View, theme: Theme, template: Template, scheme: ColorScheme, size: DynamicTypeSize,
                        locked: Bool = false) -> CGFloat? {
        let content = view
            .frame(width: 390)
            .look(Look(theme: theme, template: template))
            .environment(\.dynamicTypeSize, size)
            .environment(\.colorScheme, scheme)
            .environment(\.chassisStaticLayout, true)
            .environment(\.chassisClock, .fixed(now))
            .environment(\.appLock, AppLockState(isLocked: locked))
        let renderer = ImageRenderer(content: content)
        renderer.proposedSize = ProposedViewSize(width: 390, height: nil)
        renderer.scale = 1
        guard let image = renderer.cgImage else { return nil }
        return CGFloat(image.height)
    }

    @Test func liveAndSetupDrawInEveryBuiltTemplateAndTheme() {
        let live = CommuteScreenModel.make(C237.liveScreen(now: now), fare: C237.liveScreen(now: now).route?.fare, now: now)
        let setup = CommuteScreenModel.make(C237.setupScreen(now: now), fare: C237.setupScreen(now: now).route?.fare, now: now)
        #expect(live.phase == .trip && !live.departures.isEmpty)
        for entry in ThemeRegistry.entries {
            for id in entry.builtFor {
                let template = TemplateRegistry.all.first { $0.id == id } ?? .skinsOnly
                for scheme in [ColorScheme.light, .dark] {
                    for size in [DynamicTypeSize.large, .accessibility3] {
                        let tag = "\(id) x \(entry.theme.id) \(scheme) \(size)"
                        let h = height(CommuteScreenView(model: live, send: { _ in }, refresh: {}), theme: entry.theme,
                                       template: template, scheme: scheme, size: size)
                        #expect((h ?? 0) > 300, "live \(tag)")
                        let s = height(CommuteScreenView(model: setup, send: { _ in }, refresh: {}), theme: entry.theme,
                                       template: template, scheme: scheme, size: size)
                        #expect((s ?? 0) > 40, "setup \(tag)")
                    }
                }
                let locked = height(CommuteScreenView(model: live, send: { _ in }, refresh: {}), theme: entry.theme,
                                    template: template, scheme: .light, size: .large, locked: true)
                #expect((locked ?? 0) > 300, "locked \(id) x \(entry.theme.id)")
            }
        }
    }

    @Test func thePartsFollowTheModel() {
        let ctx = SlotContext(tokens: ThemeRegistry.defaultTheme.tokens, send: { _ in })
        let live = CommuteParts(model: CommuteScreenModel.make(C237.liveScreen(now: now), fare: C237.liveScreen(now: now).route?.fare, now: now), ctx: ctx, solid: false,
                                lineColour: nil).slotViews()
        #expect(live.parts == ["header", "states", "hero", "card", "departures", "footer"])
        let setup = CommuteParts(model: CommuteScreenModel.make(C237.setupScreen(now: now), fare: C237.setupScreen(now: now).route?.fare, now: now), ctx: ctx, solid: false,
                                 lineColour: nil).slotViews()
        #expect(setup.parts == ["hero"], "setup: only the way to set Home and Work")
    }

    @Test func wordsComeFromTheCatalogue() {
        let live = CommuteScreenModel.make(C237.liveScreen(now: now), fare: C237.liveScreen(now: now).route?.fare, now: now)
        #expect(live.header?.chip == CopyKey.journeyChipToWork.text())
        #expect(live.elsewhere == CopyKey.commuteElsewhereToday.text())
        let row = live.departures[0]
        #expect(CommuteScreenModel.countdown(row, now: now) == Phrase(.boardMinutes, text: ["min": "7"]))
        #expect(CommuteScreenModel.spoken(row, now: now).contains("486"))
        // A row the walk can make says when to leave.
        #expect(row.reach?.key == .commuteRowLeaveBy)
        guard case .leave(let hero) = live.hero else { Issue.record("no hero"); return }
        #expect(hero.label == Phrase(.commuteHeroLeaveBy) && hero.isLive)
        #expect(live.stateLine(now: now) == nil, "live: no state line")
    }
}
