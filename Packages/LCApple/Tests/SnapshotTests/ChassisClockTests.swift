@testable import TestSupport
@testable import Domain
@testable import Presentation
@testable import Application
import Foundation
import SwiftUI
import Testing

// P0 commit 1 (ADR-032): the Chassis clock is injectable, live by default, so nothing changes in the app; fixed, it
// stops every tick at one instant, which is what makes golden renders byte-stable.

@Suite("Chassis clock")
@MainActor
struct ChassisClockTests {
    /// Drawn through GoldenRender (Core Graphics, byte-stable); the instant set here wins over GoldenRender's own.
    private func pixels(_ v: some View) throws -> Data {
        try #require(GoldenRender.png(v.frame(width: 200, height: 40)))
    }

    @Test func liveByDefault() {
        #expect(ChassisClock.live.fixed == nil)
        #expect(EnvironmentValues().chassisClock == .live, "the app never sets it: hosts read Date() as before")
        #expect(abs(ChassisClock.live.now().timeIntervalSinceNow) < 1)
        let d = Date(timeIntervalSince1970: 1_000_000)
        #expect(ChassisClock.fixed(d).now() == d)
    }

    @Test func tickingTextDrawsTheFixedInstant() throws {
        let a = Date(timeIntervalSince1970: 1_791_961_500)
        let b = a.addingTimeInterval(3600)
        func text(_ d: Date) -> some View {
            TickingText({ String(Int($0.timeIntervalSince1970)) }).environment(\.chassisClock, .fixed(d))
        }
        #expect(try pixels(text(a)) == pixels(text(a)), "same instant, same picture")
        #expect(try pixels(text(a)) != pixels(text(b)), "the text is worked out from the fixed instant")
        let tick = ChassisTick { d in Text(String(Int(d.timeIntervalSince1970))) }
        #expect(try pixels(tick.environment(\.chassisClock, .fixed(a))) == pixels(text(a)))
    }
}
