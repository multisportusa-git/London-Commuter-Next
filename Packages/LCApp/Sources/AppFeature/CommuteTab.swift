import Presentation
import Application
import Domain
import LookFeature
import CoreLocation
import SwiftUI

/// The Commute tab's wiring (Change 237): the store (CommuterFeatures' `CommuteTabStore`, drawn by the Chassis in the live
/// Look) reads this app's saved commute (`CommuteStore.commuteSaved`, read only), its direction and walk fixes, the
/// Transit-mode toggles, the lock and the fares setting; the controls it doesn't own open this app's own screens (Choose
/// journey, Home and Work, the detour picker) and the flip and end write through `CommuteStore`. Track starts the trip
/// (`TripBridge`).
struct CommuteTab: View {
    @Environment(AppSettings.self) var settings
    @Environment(CommuteStore.self) var commute
    @Environment(RiderLocation.self) var location
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.tripRoot) private var tripRoot
    @State private var store: CommuteTabStore?
    @State private var chooserTrip: Trip?
    // FLOW-3: the themed pre-board preview the trip opens for "Track".
    @State private var previewTarget: TripPreviewTarget?
    @State private var pickingDetour = false
    @State private var showPlaces = false

    /// R303: a one-off trip starts where the rider is (the station nearest a usable fix), else from the commute's origin.
    private func setDetour(to station: Station) async {
        await commute.startDetour(to: station, at: location.directionFix(now: ambient.now()), nearest: ambient.stores.nearestStation)
    }

    /// Q1: the Planner tab was tapped: open Choose journey for the current trip, once.
    private func openPlannerIfAsked() {
        guard commute.plannerPending else { return }
        commute.plannerPending = false
        if let context = commute.context(location: location.directionFix(now: ambient.now())) { chooserTrip = Trip(context) }
    }

    var body: some View {
        NavigationStack {
            Group {
                if let store {
                    NewCommuteScreen(store: store, isActive: scenePhase == .active)
                } else {
                    ProgressView()
                }
            }
            .toolbar(.hidden, for: .navigationBar)
            .onChange(of: commute.plannerPending) { _ in openPlannerIfAsked() }
            .onAppear { openPlannerIfAsked() }
            .navigationDestination(isPresented: Binding(get: { chooserTrip != nil }, set: { if !$0 { chooserTrip = nil } })) {
                if let trip = chooserTrip { JourneyChooserView(trip: trip) { chooserTrip = nil } }
            }
            // FLOW-3: "Track" opens the themed pre-board preview in the chosen Look (pushed). "I'm on this" hands over to the trip session; Back leaves, having started nothing.
            .navigationDestination(isPresented: Binding(get: { previewTarget != nil }, set: { if !$0 { previewTarget = nil } })) {
                if let t = previewTarget {
                    TripPreviewScreen(target: t, trip: { ambient.stores.tripPreview($0) }, send: { tripRoot?.send($0) },
                                      onImOnThis: { startImOnThis($0) },
                                      onBack: { previewTarget = nil })
                    .toolbar(.hidden, for: .navigationBar)
                }
            }
            .navigationDestination(isPresented: $showPlaces) { PlacesScreen() }
            .sheet(isPresented: $pickingDetour) {
                StationSearchView { station in
                    Task { await setDetour(to: station) }
                }
            }
        }
        .liveLook(ambient.liveLook)
        .task { makeStore() }
        // Saved state changed (Settings, a flip, a pin, a detour): evaluate again.
        .onChange(of: commute.commuteSaved) { _, _ in store?.inputsChanged() }
        // K82A: boarding or ending a ride re-evaluates the tab at once (no wrong "Too tight" / stale verdict until the next poll).
        .onChange(of: tripRoot?.isRiding) { _, _ in store?.inputsChanged() }
        // The Board tab shows the stop the Commute tab boards at, when it isn't the trip's origin (Change 96).
        .onChange(of: store?.screen.needs.board?.id) { _, _ in followBoardingStop() }
    }

    /// FLOW-3: "I'm on this" on the themed preview. Hands the row to the trip session (with the whole route and journey
    /// context, Change 166/168), then leaves the preview: the
    /// started trip takes over in the overlay. Locked or nothing-to-start: the preview stays (the bridge is a no-op).
    private func startImOnThis(_ t: TripPreviewTarget) {
        guard let bridge = tripRoot?.bridge else { previewTarget = nil; return }
        let outcome = bridge.imOnThis(station: t.station, departure: t.departure, lineID: t.lineID, alight: t.alight,
                                      route: t.route, context: t.context)
        if outcome.closesAskingScreen { previewTarget = nil }
    }

    private func followBoardingStop() {
        guard let screen = store?.screen, let context = screen.context else { return }
        let trip = Trip(context)
        let stop = screen.needs.board
        commute.setBoardingStop(stop?.id == trip.origin.id ? nil : stop, for: trip)
    }

    private func makeStore() {
        guard store == nil else { return }
        let commute = commute, location = location, settings = settings, root = tripRoot
        let inputs = CommuteStoreInputs(
            saved: { commute.commuteSaved },
            directionFix: {
                location.directionFix(now: ambient.now()).map { CommuteFix(latitude: $0.coordinate.latitude, longitude: $0.coordinate.longitude, at: $0.timestamp) }
            },
            walkFix: {
                // A fresh fix every cycle: the rider is moving, so the walk and "at the stop" must keep up.
                location.requestIfNeeded()
                return location.trustedFix(now: ambient.now())
            },
            modes: { settings.enabledModesQueryParam },
            isLocked: { settings.isLocked || root?.environmentLock.isLocked == true },
            showFares: { settings.showFares },
            lineID: { TfLLine.id(for: $0) },
            isRiding: { root?.isRiding == true })
        let made = ambient.stores.commuteTab(inputs, bridge: { root?.bridge })
        made.onFlip = { commute.flip(location: location.directionFix(now: ambient.now())) }
        made.onEndTrip = { action in
            switch action {
            case .endThisTripOnly: commute.clearPinned()
            case .endDetour: commute.clearDetour()
            case .flip: commute.flip(location: location.directionFix(now: ambient.now()))
            }
        }
        made.onChooseJourney = { context in chooserTrip = Trip(context) }
        made.onEditPlaces = { showPlaces = true }
        made.onGoElsewhere = { pickingDetour = true }
        made.onOpenRow = { target in previewTarget = target }
        store = made
    }
}

