import Application
import Domain
import SwiftUI

// Wiring PR (Change 120): PR-B's trip screen in the overlay window, and the legacy screens' "Trip in progress · Open"
// row. Neutral system chrome (the composition root, not a theme); every word is a copy key.

/// The trip screen as the overlay window shows it: a Back bar (the overlay covers the app, so the screen needs its own
/// way out) above PR-B's `TripScreen` in the app's look. The overlay is a separate `UIWindow`, so the look (theme AND
/// template, through the one `.look` modifier, ADR-032) is injected here: it is not inherited from the app's view tree. The model comes down, intents go up through `send` (the
/// root's one router, the lock gate); Back is disabled while locked.
struct WiredTripScreen: View {
    let model: TripScreenModel
    let look: Look
    /// The map feed, only when the look's template places the map (ADR-033; nil: no screen has a map).
    var mapFeed: (any ChassisMapFeed)? = nil
    let send: @MainActor (Intent) -> Void
    let close: @MainActor () -> Void
    /// Change 227: the trip's rides (this leg and the next) and where their line statuses come from; nil: no notices.
    var rides: [ServiceNotices.Ride] = []
    var notices: ServiceNoticeFeed?
    /// Change 236 (R96): the trip will pause while the phone is locked (location refused): said under the Back bar.
    var pausesWhenLocked = false
    /// Change 240: further notes about the tracking (alerts off, approximate location, interrupted), each under the Back bar.
    var notes: [CopyKey] = []
    @Environment(\.appLock) private var lock

    /// The model with the service notices that affect this trip.
    var shown: TripScreenModel {
        var m = model
        m.notices = notices?.notices(rides) ?? []
        return m
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Button(action: close) {
                    // R94 (Change 157): in the theme's control tint, not the system blue (4.0:1 on white).
                    Label(CopyKey.actionBack.text(.full), systemImage: "chevron.down").foregroundStyle(.tint)
                }
                .chassisControlTint()
                .disabled(lock.isLocked)
                .accessibilityLabel(CopyKey.actionBack.text(.spoken))
                .a11yID(A11yID.tripBack)
                Spacer()
                // G4: the lock control at the bar's trailing end (every template and theme), in the theme's control tint
                // like Back. It only ever locks; while locked it is inert (only the cover's hold unlocks).
                ChassisLockControl(.trip, send: { intent in Self.deliver(intent, to: send) })
                    .chassisControlTint()
                    // Its 44 pt target reaches into the bar's own padding, so the bar is no taller than Back makes it.
                    .padding(.vertical, -8)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
            if pausesWhenLocked {
                Label(CopyKey.tripTrackingPausesLocked.text(.full), systemImage: "location.slash")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 16)
                    .padding(.bottom, 6)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(CopyKey.tripTrackingPausesLocked.text(.spoken))
            }
            ForEach(notes, id: \.self) { note in
                Label(note.text(.full), systemImage: "exclamationmark.circle")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 16)
                    .padding(.bottom, 6)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(note.text(.spoken))
            }
            TripScreen(model: shown, send: { intent in Self.deliver(intent, to: send) })
                .chassisMapFeed(mapFeed)
        }
        // Asked again every minute while the screen is up (the feed asks the broker only when due; review 1 F4).
        .task(id: ServiceNoticeFeed.key(rides.map(\.lineID))) {
            guard let notices else { return }
            let ids = rides.map(\.lineID)
            while !Task.isCancelled {
                await notices.load(ids)
                do { try await Task.sleep(for: .seconds(60)) } catch { return } // cancelled: the screen went away
            }
        }
        // R87 (Change 149): the ground under the Back bar and the screen is painted INSIDE the look, in the scheme the
        // look draws its text in. The host's own ground (`TripScreenHost`) is outside the look, in the system's scheme:
        // in dark mode with a light-only theme that was black under black text.
        .background { Rectangle().fill(.background).ignoresSafeArea() }
        .look(look)
    }

    /// The theme the screen draws in (tests).
    var theme: Theme { look.theme }

    /// Skins call `send` from button actions (the main thread). Anything else hops to the main actor: never a trap.
    nonisolated static func deliver(_ intent: Intent, to send: @escaping @MainActor (Intent) -> Void) {
        if Thread.isMainThread {
            MainActor.assumeIsolated { send(intent) }
        } else {
            Task { @MainActor in send(intent) }
        }
    }
}

extension TripRoot {
    /// The factory `wired` plugs in: PR-B's `TripScreen` for the session's output, in `look`.
    public static func tripScreenFactory(look: Look, notices: ServiceNoticeFeed? = nil,
                                          mapFeed: @escaping @MainActor () -> (any ChassisMapFeed)? = { nil },
                                          pausesWhenLocked: @escaping @MainActor () -> Bool = { false },
                                          notes: @escaping @MainActor () -> [CopyKey] = { [] }) -> TripScreenFactory {
        tripScreenFactory(look: { look }, notices: notices, mapFeed: mapFeed, pausesWhenLocked: pausesWhenLocked, notes: notes)
    }

    /// The same, with the look read each time the screen is drawn (Change 295: the live look; the overlay's host draws
    /// the factory in its body, so a change to an observed look redraws it).
    public static func tripScreenFactory(look: @escaping @MainActor () -> Look, notices: ServiceNoticeFeed? = nil,
                                          mapFeed: @escaping @MainActor () -> (any ChassisMapFeed)? = { nil },
                                          pausesWhenLocked: @escaping @MainActor () -> Bool = { false },
                                          notes: @escaping @MainActor () -> [CopyKey] = { [] }) -> TripScreenFactory {
        { now, send, close in
            let look = look()
            var screen = tripScreenView(now, look: look, notices: notices, mapFeed: Self.mapFeed(for: look, mapFeed), send: send, close: close)
            screen.pausesWhenLocked = pausesWhenLocked()
            screen.notes = notes()
            return AnyView(screen)
        }
    }

    /// The feed the trip screen gets: the session's only when the look's template places the map (ADR-033, P7; every
    /// registered template from R338), so a template that draws no map never asks the session to work one out.
    static func mapFeed(for look: Look, _ make: @MainActor () -> (any ChassisMapFeed)?) -> (any ChassisMapFeed)? {
        look.template.placesMap ? make() : nil
    }

    /// The view the factory wraps (tests read its model and look). Change 227: the notices are for the leg on screen
    /// and the next one.
    static func tripScreenView(_ now: NowModel?, look: Look, notices: ServiceNoticeFeed? = nil, mapFeed: (any ChassisMapFeed)? = nil,
                               send: @escaping @MainActor (Intent) -> Void,
                               close: @escaping @MainActor () -> Void) -> WiredTripScreen {
        let legs = now.map { [$0.leg] + ($0.nextLeg.map { [$0] } ?? []) } ?? []
        return WiredTripScreen(model: TripScreenModel.make(now), look: look, mapFeed: mapFeed, send: send, close: close,
                               rides: ServiceNotices.rides(for: legs), notices: notices)
    }

    /// `theme` in the Commuter template (tests written before templates).
    static func tripScreenView(_ now: NowModel?, theme: Theme, send: @escaping @MainActor (Intent) -> Void,
                               close: @escaping @MainActor () -> Void) -> WiredTripScreen {
        tripScreenView(now, look: Look(theme: theme), send: send, close: close)
    }
}

// MARK: The legacy screens' row

/// "Trip in progress · Open" on the screen that started a trip (Leave-by board) and on the legacy trackers while a
/// trip session runs: one line that opens the trip screen (`.trip(.openTrip)` through the root's router). Draws
/// nothing at all unless Labs `newTrip` is on and a trip is running with neither its pill nor its screen showing.
public struct TripInProgressRow: View {
    @Environment(\.tripRoot) private var root

    public init() {}

    public var body: some View {
        if let root, root.showsInProgressRow {
            Button { root.send(.trip(.openTrip)) } label: {
                HStack(spacing: 8) {
                    Image(systemName: "point.topleft.down.to.point.bottomright.curvepath").accessibilityHidden(true)
                    Text(CopyKey.tripInProgressOpen.text(.full))
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(2)
                    Spacer(minLength: 4)
                    Image(systemName: "chevron.right").font(.footnote.weight(.bold)).accessibilityHidden(true)
                }
                .padding(.horizontal, 14)
                .frame(minHeight: 44)
                .background(.regularMaterial)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(CopyKey.tripInProgressOpen.text(.spoken))
            .accessibilityAddTraits(.isButton)
            .a11yID(A11yID.tripInProgress)
        }
    }
}

extension View {
    /// The legacy trackers carry the row above their content (`shown: false` where an outer tracker already does).
    /// With `newTrip` off the inset is empty (no height, no spacing): the screen is exactly today's.
    public func tripInProgressInset(_ shown: Bool = true) -> some View {
        safeAreaInset(edge: .top, spacing: 0) {
            if shown { TripInProgressRow() }
        }
    }
}
