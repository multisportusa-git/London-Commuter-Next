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
import ThemeWayfinder
import ThemeWireframe

// P0 template foundation in the Chassis (brief section 3 items 1, 5, 6, 8; ADR-032), and failure modes 9 (lock) and
// 12 (ground under High Contrast / Reduce Transparency) for the board, platform and find hosts.

@MainActor
enum Probe {
    static let now = GoldenRender.now
    static let board = LabData.model(.f05, now: now)
    static let platformBoard = LabData.model(.f05, now: now, tab: .platforms)
    static var platform: PlatformViewModel? { platformBoard.platformGroups.first.flatMap { platformBoard.platformView($0.platform.value) } }
    static let find = LabData.find(now: now)

    /// A fill no theme uses, to find a ground in a render.
    static let groundRed = Color(.sRGB, red: 1, green: 0, blue: 0)

    static func redPixels(_ png: Data) -> Int {
        guard let p = GoldenRender.pixels(png) else { return 0 }
        return PixelScan.count(p.rgba) { r, g, b, _ in r > 240 && g < 15 && b < 15 }
    }

    static func render(_ v: some View, theme: Theme = ThemeWayfinder.theme, template: Template = .skinsOnly,
                       locked: Bool = false, solid: Bool = false) -> Data? {
        GoldenRender.png(v.look(Look(theme: theme, template: template))
            .appLock(AppLockState(isLocked: locked))
            .environment(\.forcedSolidContrast, solid ? ThemeLabExport.solid : nil))
    }
}

/// Holds what a renderer was handed, so a test can use the context the host built.
@MainActor
final class ContextBox {
    var ctx: SlotContext?
    var sent: [Intent] = []
}

@Suite("Templates: with no renderer the Chassis draws the theme's skins")
@MainActor
struct TemplateStructureTests {
    @Test func theSkinsAloneDrawTheGoldens() {
        let c = Template.skinsOnly
        #expect(c.board.screen == nil && c.board.ground == nil && c.platform.screen == nil && c.platform.ground == nil)
        #expect(c.find.screen == nil && c.find.ground == nil && c.trip.screen == nil && c.trip.ground == nil)
        #expect(EnvironmentValues().template?.id == nil, "no template set: the Chassis's own column")
        // Through the one modifier, with no renderer: byte for byte the golden (the old path).
        for g in Golden.all {
            let theme = GoldenRender.theme(g.theme)
            GoldenRender.expectMatches(GoldenRender.png(GoldenRender.screen(g).look(Look(theme: theme, template: .skinsOnly)), scheme: GoldenRender.scheme(for: theme)),
                                       golden: g, "under .look(skins only)")
        }
    }

    @Test func aScreenRendererGetsTheSlotViewsAndArrangesThem() throws {
        // Footer first, then the header: a different arrangement of the same slot views.
        let flipped = Template(id: .line, board: ScreenTemplate(screen: { _, _, s in
            AnyView(VStack(alignment: .leading) { s.boardFooter; s.boardHeader; s.board })
        }))
        let base = try #require(Probe.render(BoardScreen(model: Probe.board, send: { _ in }, refresh: {})))
        let arranged = try #require(Probe.render(BoardScreen(model: Probe.board, send: { _ in }, refresh: {}), template: flipped))
        #expect(base != arranged, "the renderer's arrangement is drawn")
        // Above the theme's largest text size the Chassis accessible layout wins over any renderer (AR3).
        func big(_ t: Template) -> Data? {
            GoldenRender.png(BoardScreen(model: Probe.board, send: { _ in }, refresh: {}).look(Look(theme: ThemeWayfinder.theme, template: t))
                .environment(\.dynamicTypeSize, .accessibility5))
        }
        #expect(big(.skinsOnly) == big(flipped))
    }

    @Test func slotViewsAreNilWhenHidden() {
        let ctx = SlotContext(tokens: ThemeWayfinder.theme.tokens, send: { _ in })
        let v = BoardScreen.slotViews(Probe.board, skins: ThemeWayfinder.theme.skins, ctx: ctx, now: Probe.now)
        #expect(v.slots.first == .boardHeader && v.slots.contains(.board) && v.slots.last == .boardFooter)
        let failed = LabData.model(.f07, now: Probe.now)
        let f = BoardScreen.slotViews(failed, skins: ThemeWayfinder.theme.skins, ctx: ctx, now: Probe.now)
        #expect(f.states != nil && f.callingPoints == nil && f.boardMessages == nil)
    }

    /// Slot presence (item 6): each slot view reports its SlotID; a renderer that drops one is caught.
    @Test func slotPresenceIsReportedAndADroppedSlotIsCaught() throws {
        let rec = SlotPresenceRecorder()
        _ = GoldenRender.png(BoardScreen(model: Probe.board, send: { _ in }, refresh: {})
            .look(Look(theme: ThemeWayfinder.theme)).recordingSlotPresence(into: rec))
        let ctx = SlotContext(tokens: ThemeWayfinder.theme.tokens, send: { _ in })
        let built = Set(BoardScreen.slotViews(Probe.board, skins: ThemeWayfinder.theme.skins, ctx: ctx, now: Probe.now).slots)
        #expect(!built.isEmpty && rec.slots == built, "reported \(rec.slots.map(\.rawValue).sorted()) built \(built.map(\.rawValue).sorted())")

        let dropsBoard = Template(id: .line, board: ScreenTemplate(screen: { _, _, s in AnyView(VStack { s.boardHeader; s.boardFooter }) }))
        let rec2 = SlotPresenceRecorder()
        _ = GoldenRender.png(BoardScreen(model: Probe.board, send: { _ in }, refresh: {})
            .look(Look(theme: ThemeWayfinder.theme, template: dropsBoard)).recordingSlotPresence(into: rec2))
        #expect(!rec2.slots.contains(.board) && rec2.slots.contains(.boardHeader))

        // A field view reports its SlotField (Line's renderers print them).
        let rec3 = SlotPresenceRecorder()
        _ = GoldenRender.png(Text(verbatim: "x").reportsField(.station).recordingSlotPresence(into: rec3))
        #expect(rec3.reported == [.field(.station)] && SlotPresence.field(.station).name == "field:station")

        // Trip, platform and find report theirs too.
        for (name, view, theme) in [
            ("trip", AnyView(TripScreen(model: TripScreenModel.make(TripFixtures.make(.onBoard, now: Probe.now)), send: { _ in })), ThemeWireframe.theme),
            ("platform", AnyView(PlatformScreen(model: try #require(Probe.platform), board: Probe.platformBoard, send: { _ in }, refresh: {})), ThemeWayfinder.theme),
            ("find", AnyView(FindBoardScreen(model: Probe.find, send: { _ in })), ThemeWayfinder.theme),
        ] {
            let r = SlotPresenceRecorder()
            _ = GoldenRender.png(view.look(Look(theme: theme)).recordingSlotPresence(into: r))
            #expect(!r.slots.isEmpty, "\(name) reports its slots")
        }
    }

    @Test func printsFieldNamesIsAWireframeToken() {
        #expect(ThemeWireframe.theme.tokens.printsFieldNames)
        #expect(!ThemeWayfinder.theme.tokens.printsFieldNames)
        #expect(ThemeWireframe.theme.tokens.resolved(ThemeLabExport.solid).printsFieldNames, "High Contrast keeps it")
    }
}

@Suite("Templates: ground renderer (failure mode 12)")
@MainActor
struct TemplateGroundTests {
    static let red = Template(
        id: .line,
        board: ScreenTemplate(ground: { _ in AnyView(Probe.groundRed) }),
        platform: ScreenTemplate(ground: { _ in AnyView(Probe.groundRed) }),
        find: ScreenTemplate(ground: { _ in AnyView(Probe.groundRed) }),
        trip: ScreenTemplate(ground: { _ in AnyView(Probe.groundRed) }))

    @Test func groundIsDrawnNormallyAndReplacedBySolidUnderHighContrast() throws {
        let screens: [(String, AnyView, Theme)] = [
            ("board", AnyView(BoardScreen(model: Probe.board, send: { _ in }, refresh: {})), ThemeWayfinder.theme),
            ("platform", AnyView(PlatformScreen(model: try #require(Probe.platform), board: Probe.platformBoard, send: { _ in }, refresh: {})), ThemeWayfinder.theme),
            ("find", AnyView(FindBoardScreen(model: Probe.find, send: { _ in })), ThemeWayfinder.theme),
            ("trip", AnyView(TripScreen(model: TripScreenModel.make(TripFixtures.make(.onBoard, now: Probe.now)), send: { _ in })), ThemeWireframe.theme),
        ]
        for (name, view, theme) in screens {
            let normal = try #require(Probe.render(view, theme: theme, template: Self.red))
            let solid = try #require(Probe.render(view, theme: theme, template: Self.red, solid: true))
            let plainSolid = try #require(Probe.render(view, theme: theme, template: .skinsOnly, solid: true))
            #expect(Probe.redPixels(normal) > 1000, "\(name): the ground is drawn")
            #expect(Probe.redPixels(solid) == 0, "\(name): no ground under High Contrast / Reduce Transparency")
            #expect(solid == plainSolid, "\(name): exactly the solid background, as with no ground")
        }
    }
}

@Suite("Templates: lock gate on board, platform and find (failure mode 9)")
@MainActor
struct ChassisLockGateTests {
    @Test func theGateDropsIntentsAndRefreshesOnlyWhileLocked() async {
        var sent: [Intent] = []
        let send: (Intent) -> Void = { sent.append($0) }
        ChassisLockGate.send(send, lock: AppLockState(isLocked: true))(.retry)
        #expect(sent.isEmpty)
        ChassisLockGate.send(send, lock: AppLockState(isLocked: false))(.retry)
        #expect(sent == [.retry])
        #expect(ChassisLockGate.hint(AppLockState(isLocked: true)) == Phrase(.lockInertHint).text(.spoken))
        #expect(ChassisLockGate.hint(AppLockState(isLocked: false)) == nil)
        let counter = RefreshCounter()
        await ChassisLockGate.refresh({ await counter.bump() }, lock: AppLockState(isLocked: true))()
        #expect(await counter.count == 0, "pull to refresh does nothing while locked")
        await ChassisLockGate.refresh({ await counter.bump() }, lock: AppLockState(isLocked: false))()
        #expect(await counter.count == 1)
    }

    /// The context every skin and renderer gets from the host: its send is dead while locked.
    @Test func hostsHandTheirSkinsAGatedSend() throws {
        for locked in [true, false] {
            let box = ContextBox()
            let capture = Template(
                id: .line,
                board: ScreenTemplate(screen: { _, c, s in box.ctx = c; return s.board }),
                platform: ScreenTemplate(screen: { _, c, s in box.ctx = c; return s.platformHero }),
                find: ScreenTemplate(screen: { _, c, s in box.ctx = c; return s.stationList }))
            let views: [AnyView] = [
                AnyView(BoardScreen(model: Probe.board, send: { box.sent.append($0) }, refresh: {})),
                AnyView(PlatformScreen(model: try #require(Probe.platform), board: Probe.platformBoard, send: { box.sent.append($0) }, refresh: {})),
                AnyView(FindBoardScreen(model: Probe.find, send: { box.sent.append($0) })),
            ]
            for v in views {
                box.ctx = nil
                box.sent = []
                _ = Probe.render(v, template: capture, locked: locked)
                let ctx = try #require(box.ctx)
                ctx.send(.retry)
                #expect(box.sent == (locked ? [] : [.retry]), "locked \(locked)")
            }
        }
    }

    /// Controls are disabled (dimmed) while locked, and nothing else changes; unlocked is the golden.
    @Test(arguments: ["board", "platform", "find"])
    func controlsAreDisabledWhileLockedAndUnchangedUnlocked(_ screen: String) throws {
        for theme in ["wayfinder", "wireframe"] {
            let g = Golden(theme: theme, screen: screen)
            let view = GoldenRender.screen(g).look(Look(theme: GoldenRender.theme(theme)))
            GoldenRender.expectMatches(GoldenRender.png(view.appLock(AppLockState(isLocked: false))), golden: g, "unlocked")
            let locked = try #require(GoldenRender.png(view.appLock(AppLockState(isLocked: true))))
            let unlocked = try #require(GoldenRender.png(view.appLock(AppLockState(isLocked: false))))
            #expect(locked != unlocked, "\(g.name): controls dim while locked")
            // Same size: the gate changes no layout, so scrolling content is the same content.
            let a = try #require(GoldenRender.pixels(locked)), b = try #require(GoldenRender.pixels(unlocked))
            #expect(a.w == b.w && a.h == b.h)
        }
    }
}

actor RefreshCounter {
    var count = 0
    func bump() { count += 1 }
}
