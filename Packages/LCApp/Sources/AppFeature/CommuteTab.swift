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
    @EnvironmentObject var settings: AppSettings
    @EnvironmentObject var commute: CommuteStore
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
        await startDetour(commute: commute, location: location, to: station)
    }

    /// Q1: the Planner tab was tapped: open Choose journey for the current trip, once.
    private func openPlannerIfAsked() {
        guard commute.plannerPending else { return }
        commute.plannerPending = false
        if let context = commute.context(location: location.directionFix(now: AppAmbient.now())) { chooserTrip = Trip(context) }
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
                    TripPreviewScreen(target: t, send: { tripRoot?.send($0) },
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
        .liveLook(AppAmbient.liveLook)
        .task { makeStore() }
        // Saved state changed (Settings, a flip, a pin, a detour): evaluate again, after the change has landed.
        .onReceive(commute.objectWillChange) { _ in Task { @MainActor in store?.inputsChanged() } }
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
                location.directionFix(now: AppAmbient.now()).map { CommuteFix(latitude: $0.coordinate.latitude, longitude: $0.coordinate.longitude, at: $0.timestamp) }
            },
            walkFix: {
                // A fresh fix every cycle: the rider is moving, so the walk and "at the stop" must keep up.
                location.requestIfNeeded()
                return location.trustedFix(now: AppAmbient.now())
            },
            modes: { settings.enabledModesQueryParam },
            isLocked: { settings.isLocked || root?.environmentLock.isLocked == true },
            showFares: { settings.showFares },
            lineID: { d in LineColors.tflLineID(for: d.line) ?? (d.mode.lowercased() == "bus" ? d.line.lowercased() : nil) },
            isRiding: { root?.isRiding == true },
            tripAutoStart: { TripAutostart.read(AppAmbient.standard) },
            includeWalk: { WalkTimeSetting.read(AppAmbient.standard) })
        // D8: the last good plan and board are kept across a launch (a QA run keeps its own file, as the trip does: R282).
        let made = CommuteTabStore(provider: AppAmbient.provider, inputs: inputs, bridge: { root?.bridge },
                                   now: { AppAmbient.clock.now() }, deadlines: AppAmbient.deadlines, planMemory: AppAmbient.commutePlanMemory)
        made.onFlip = { commute.flip(location: location.directionFix(now: AppAmbient.now())) }
        made.onEndTrip = { action in
            switch action {
            case .endThisTripOnly: commute.clearPinned()
            case .endDetour: commute.clearDetour()
            case .flip: commute.flip(location: location.directionFix(now: AppAmbient.now()))
            }
        }
        made.onChooseJourney = { context in chooserTrip = Trip(context) }
        made.onEditPlaces = { showPlaces = true }
        made.onGoElsewhere = { pickingDetour = true }
        made.onOpenRow = { target in previewTarget = target }
        store = made
    }
}

/// R303: the one-off ("Going somewhere else today?") was planned from the commute's origin (Charlton) even with the rider
/// standing at Aldgate. The origin is the station nearest the rider's usable fix; with no fix, or no station within
/// `DetourOrigin.maxMetres`, or the lookup failing, the commute's own origin as before.
@MainActor
func startDetour(commute: CommuteStore, location: RiderLocation, to station: Station) async {
    let fix = location.directionFix(now: AppAmbient.now())
    var from = commute.trip(location: fix)?.origin ?? commute.home
    if let fix,
       let near = try? await AppAmbient.broker.fetchNearbyStations(lat: fix.coordinate.latitude, lon: fix.coordinate.longitude,
                                                                      radius: Int(DetourOrigin.maxMetres)),
       let here = DetourOrigin.nearest(to: fix, among: near) {
        from = here
    }
    if let from { commute.setDetour(origin: from, destination: station) }
}
