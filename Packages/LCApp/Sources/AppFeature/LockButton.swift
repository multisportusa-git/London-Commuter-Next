import Presentation
import Application
import Domain
import SwiftUI

// One shared lock toggle (AppSettings.isLocked), reused on every board
// style and drill-down screen with an active transit feed — App board,
// Split-flap, Minimal, Widget, Line Timeline, Platform board, Countdown
// — so locking on one screen stays locked across all of them (JB,
// 2026-10-04: "the lock should be available on all screens with active
// transit boards/feeds").
struct LockButton: View {
    @EnvironmentObject var settings: AppSettings
    var activeColor: Color
    var inactiveColor: Color
    var size: CGFloat = 14

    var body: some View {
        Button {
            // R136 (Change 165): unlocking is the lock badge's one-second press-and-hold (or its VoiceOver action).
            // While locked this button is behind the lock shield, so a tap can't reach it; if it ever does, the root
            // puts the flag back to locked (TripRoot.legacyLockChanged) unless no cover is installed, the fail-safe
            // that keeps a rider from being locked with no badge to hold.
            settings.isLocked.toggle()
        } label: {
            Image(systemName: settings.isLocked ? "lock.fill" : "lock.open.fill")
                .font(.system(size: size))
                .foregroundColor(settings.isLocked ? activeColor : inactiveColor)
                .frame(width: 32, height: 32)
                .background(settings.isLocked ? activeColor.opacity(0.18) : Color.clear)
                .cornerRadius(9)
        }
        .accessibilityLabel(settings.isLocked ? "Screen locked" : "Lock screen")
    }
}
