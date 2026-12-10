import AppKit
@testable import Presentation
@testable import Application
@testable import Domain
@testable import LookFeature
@testable import Composition
@testable import TestSupport
import Foundation
import SwiftUI
import Testing
import ThemeWayfinder
import ThemeWireframe

// P0 review fixes (lock gate): while locked only scrolling a page up and down and the lock respond (CLAUDE.md "Lock";
// R136: a sideways chip row no longer pans); the gate must not swap the content's identity when the lock
// changes (search focus, VoiceOver focus and a skin's @State would reset); and the accessible layout is gated too.

/// What `isEnabled` each probe saw while drawing.
@MainActor
final class EnabledLog {
    var seen: [String: Bool] = [:]
}

struct PanEnabledProbe: View {
    @Environment(\.isEnabled) private var isEnabled
    let name: String
    let log: EnabledLog

    var body: some View {
        let _ = (log.seen[name] = isEnabled)
        Color.blue.frame(width: 10, height: 10)
    }
}

/// The tokens each probe instance was drawn with: a new token means SwiftUI made a new view (state reset).
@MainActor
final class TokenLog {
    var tokens: [UUID] = []
    var enabled: [Bool] = []
}

struct TokenProbe: View {
    @State private var token = UUID()
    /// Read so the body is drawn again on every lock change (the gate disables the content).
    @Environment(\.isEnabled) private var isEnabled
    let log: TokenLog

    var body: some View {
        let _ = log.tokens.append(token)
        let _ = log.enabled.append(isEnabled)
        Color.blue.frame(width: 40, height: 40)
    }
}

@Suite("Lock gate: review fixes")
@MainActor
struct LockReviewTests {
    /// R136 (JB, 15 Oct) replaces MUST 1: while locked a chip row does NOT pan sideways (only a page scrolls up and
    /// down). The row takes the lock gate's disabled state with its chips (a disabled ScrollView doesn't pan); the
    /// shield's sideways rule is `LockShieldR136Tests.aChipRowOrCarouselDoesNotPan`.
    @Test func aChipRowIsInertWhileLocked() {
        for locked in [true, false] {
            let log = EnabledLog()
            _ = GoldenRender.png(ChassisHorizontalScroll {
                PanEnabledProbe(name: "chip", log: log)
            }.disabled(locked))
            #expect(log.seen["chip"] == !locked, "locked \(locked): the row and its chips take the state from above")
        }
    }

    /// SHOULD 3: locking and unlocking keeps the content's identity (a renderer's or skin's @State survives).
    @Test func contentStateSurvivesLockAndUnlock() throws {
        let log = TokenLog()
        let template = Template(id: .line, board: ScreenTemplate(screen: { _, _, _ in AnyView(TokenProbe(log: log)) }))
        func root(_ locked: Bool) -> AnyView {
            AnyView(BoardScreen(model: Probe.board, send: { _ in }, refresh: {})
                .look(Look(theme: ThemeWayfinder.theme, template: template))
                .appLock(AppLockState(isLocked: locked))
                .environment(\.chassisStaticLayout, true))
        }
        let host = NSHostingView(rootView: root(false))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 390, height: 600), styleMask: [.titled], backing: .buffered, defer: false)
        window.contentView = host
        func settle() {
            host.layoutSubtreeIfNeeded()
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        }
        settle()
        host.rootView = root(true)
        settle()
        host.rootView = root(false)
        settle()
        #expect(log.enabled.contains(false) && log.enabled.last == true, "drawn locked, then unlocked: \(log.enabled)")
        #expect(Set(log.tokens).count == 1, "a lock change made a new view: \(Set(log.tokens).count) identities")
    }

    /// SHOULD 4: at the largest text size (the Chassis accessible layout) the gate applies too: controls dim while
    /// locked; unlocked is the golden. (SwiftUI builds no accessibility tree on the Mac without an assistive client,
    /// so a button can't be pressed here; the accessible layouts get the host's gated send in code.)
    @Test(arguments: ["board", "platform", "find"])
    func theAccessibleLayoutIsGatedToo(_ screen: String) throws {
        let g = Golden(theme: "wayfinder", screen: screen, variant: .largestText)
        let view = GoldenRender.screen(g).look(Look(theme: ThemeWayfinder.theme))
        GoldenRender.expectMatches(GoldenRender.png(view.appLock(AppLockState(isLocked: false)), variant: .largestText), golden: g, "unlocked")
        let locked = try #require(GoldenRender.png(view.appLock(AppLockState(isLocked: true)), variant: .largestText))
        let unlocked = try #require(GoldenRender.png(view.appLock(AppLockState(isLocked: false)), variant: .largestText))
        #expect(locked != unlocked, "\(screen): the accessible layout's controls dim while locked")
    }

    /// SHOULD 4: no ground at the largest text size (the Chassis accessible layout is plain).
    @Test func noGroundInTheAccessibleLayout() throws {
        let screens: [(String, AnyView, Theme)] = [
            ("board", AnyView(BoardScreen(model: Probe.board, send: { _ in }, refresh: {})), ThemeWayfinder.theme),
            ("platform", AnyView(PlatformScreen(model: try #require(Probe.platform), board: Probe.platformBoard, send: { _ in }, refresh: {})), ThemeWayfinder.theme),
            ("find", AnyView(FindBoardScreen(model: Probe.find, send: { _ in })), ThemeWayfinder.theme),
            ("trip", AnyView(TripScreen(model: TripScreenModel.make(TripFixtures.make(.onBoard, now: Probe.now)), send: { _ in })), ThemeWireframe.theme),
        ]
        for (name, view, theme) in screens {
            let big = try #require(GoldenRender.png(view.look(Look(theme: theme, template: TemplateGroundTests.red)), variant: .largestText))
            #expect(Probe.redPixels(big) == 0, "\(name): no ground in the accessible layout")
        }
    }
}
