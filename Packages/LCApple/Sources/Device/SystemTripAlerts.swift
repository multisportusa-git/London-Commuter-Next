import Application
import Domain
import Foundation
#if os(iOS)
import UIKit
import UserNotifications
#endif

extension BackgroundTracking {
    /// The running app's own Info.plist (Device).
    public static var appDeclaresLocationMode: Bool { declaresLocationMode(Bundle.main.infoDictionary) }
}


/// The app's alerts: a local notification and a haptic (iOS). Nothing is touched until a trip starts.
@MainActor
public final class SystemTripAlerts: NSObject, TripAlerting {
    /// Trip notifications may be on the lock screen: true at launch (a trip's may survive a kill and relaunch), after a
    /// post, false once cleared. The app posts nothing but trip notifications, so a clear takes down all of them.
    private var mayBeShowing = true
    private var asked = false
    public private(set) var notificationsAllowed: Bool?

    public override init() { super.init() }

    public func tripStarted() {
        #if os(iOS)
        attach()
        refreshAuthorization()
        guard !asked else { return }
        asked = true
        // Asks only while undecided; once answered iOS returns the answer without asking again. The handler is
        // @Sendable: UserNotifications calls it off the main thread (a main-actor closure would trap there).
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { @Sendable _, _ in
            Task { @MainActor [weak self] in self?.refreshAuthorization() }
        }
        #endif
    }

    public func refreshAuthorization() {
        #if os(iOS)
        UNUserNotificationCenter.current().getNotificationSettings { @Sendable settings in
            let allowed: Bool? = switch settings.authorizationStatus {
            case .denied: false
            case .authorized, .provisional, .ephemeral: true
            default: nil
            }
            Task { @MainActor [weak self] in self?.notificationsAllowed = allowed }
        }
        #endif
    }

    public func replaceBackstop(_ backstop: TripBackstop?) {
        #if os(iOS)
        let center = UNUserNotificationCenter.current()
        center.removePendingNotificationRequests(withIdentifiers: [TripBackstop.pendingID])
        guard let backstop else { return }
        let wait = backstop.fireAt.timeIntervalSinceNow
        guard wait.isFinite, wait >= 1 else { return }
        let content = UNMutableNotificationContent()
        content.body = backstop.body
        content.sound = .default
        content.threadIdentifier = "trip"
        mayBeShowing = true
        center.add(UNNotificationRequest(identifier: TripBackstop.pendingID, content: content,
                                         trigger: UNTimeIntervalNotificationTrigger(timeInterval: wait, repeats: false))) { @Sendable _ in }
        #endif
    }

    public func deliverNotice(_ text: String) {
        #if os(iOS)
        guard !text.isEmpty else { return }
        let content = UNMutableNotificationContent()
        content.body = text
        content.sound = .default
        content.threadIdentifier = "trip"
        attach()
        mayBeShowing = true
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: "trip.notice", content: content, trigger: nil)) { @Sendable _ in }
        #endif
    }

    #if os(iOS)
    /// A banner while the app is in front on another screen (`willPresent`), also for a relaunched trip. Never prompts.
    private func attach() {
        let center = UNUserNotificationCenter.current()
        if center.delegate == nil { center.delegate = self }
    }
    #endif

    public func deliver(_ nudge: TripNudge, route: TripAlertRoute) {
        #if os(iOS)
        if route.haptic { UINotificationFeedbackGenerator().notificationOccurred(.warning) }
        guard route.notifies else { return }
        let body = nudge.line.text(.full)
        guard !body.isEmpty else { return }
        let content = UNMutableNotificationContent()
        content.body = body
        content.sound = .default
        content.threadIdentifier = "trip"
        attach()
        let center = UNUserNotificationCenter.current()
        // Only the newest moment stays on the lock screen: the earlier ones are past.
        if mayBeShowing { center.removeAllDeliveredNotifications() }
        mayBeShowing = true
        center.add(UNNotificationRequest(identifier: nudge.id, content: content, trigger: nil)) { @Sendable _ in }
        #endif
    }

    public func tripEnded() {
        guard mayBeShowing else { return }
        mayBeShowing = false
        #if os(iOS)
        let center = UNUserNotificationCenter.current()
        center.removeAllDeliveredNotifications()
        center.removeAllPendingNotificationRequests()
        #endif
    }
}

#if os(iOS)
extension SystemTripAlerts: UNUserNotificationCenterDelegate {
    /// In front: the banner shows (the session sends one only when the trip screen is not the one in front).
    public nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter,
                                                   willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        [.banner, .sound, .list]
    }
}
#endif
