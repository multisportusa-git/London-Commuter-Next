import Application
import SwiftUI

/// The clock the Chassis hosts and every ticking view read (P0, ADR-032). Live by default: `Date()` and a one-second
/// tick, exactly as before it existed. Fixed (golden renders, tests): every read gives the same instant and nothing
/// ticks, so two renders of one screen are identical. The app never sets it; a theme or template never reads it
/// directly (it gets the time through `TickingText` / `ChassisTick`).
public struct ChassisClock: Sendable, Equatable {
    /// nil: live.
    public let fixed: Date?

    public static let live = ChassisClock(fixed: nil)
    public static func fixed(_ date: Date) -> ChassisClock { ChassisClock(fixed: date) }

    /// The time to draw with now.
    public func now() -> Date { fixed ?? Date() }
}

private struct ChassisClockKey: EnvironmentKey {
    static let defaultValue = ChassisClock.live
}

extension EnvironmentValues {
    /// The Chassis clock (live unless a test or render fixes it).
    public var chassisClock: ChassisClock {
        get { self[ChassisClockKey.self] }
        set { self[ChassisClockKey.self] = newValue }
    }
}

/// The one tick (ADR-004): its content is worked out again every second from the Chassis clock, or once, at the
/// fixed instant, when the clock is fixed. Themes and the Chassis layouts use this instead of their own
/// `TimelineView`, so a fixed clock reaches every countdown and age.
public struct ChassisTick<Content: View>: View {
    @Environment(\.chassisClock) private var clock
    let content: (Date) -> Content

    public init(@ViewBuilder _ content: @escaping (Date) -> Content) {
        self.content = content
    }

    public var body: some View {
        if let fixed = clock.fixed {
            content(fixed)
        } else {
            TimelineView(.periodic(from: .now, by: 1)) { context in content(context.date) }
        }
    }
}
