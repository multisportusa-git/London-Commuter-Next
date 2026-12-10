import Application
import Domain
import SwiftUI

/// Change 252b (lane N): the Stations tab's Near me in the active theme. The host (the app target) owns what only it can
/// reach: the saved list, Home / Work, opening Settings. This view turns the store into the screen's model once a
/// quarter-minute (countdowns count from the fetch time) and sends the screen's actions back to the store.
public struct NearMeSheet: View {
    let store: NearMeStore
    let appleTransit: Bool
    let walkPills: Bool
    let saved: [Station]
    /// Settings > Modes as the broker's `modes` param (nil = every mode): the list names no stop no enabled mode serves (P1-E-4).
    let modesParam: String?
    /// Home / Work offered for a station (the host knows them), in card order.
    let detours: (Station) -> [NearMeCard.Detour]
    let onDetour: (NearMeCard.Detour, Station) -> Void
    let onRemoveSaved: (String) -> Void
    let onOpenSettings: () -> Void
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var seeded = false
    @Environment(\.tripRoot) private var root

    public init(store: NearMeStore, appleTransit: Bool = false, walkPills: Bool = false, saved: [Station] = [], modesParam: String? = nil,
                detours: @escaping (Station) -> [NearMeCard.Detour] = { _ in [] },
                onDetour: @escaping (NearMeCard.Detour, Station) -> Void = { _, _ in },
                onRemoveSaved: @escaping (String) -> Void = { _ in },
                onOpenSettings: @escaping () -> Void = {}) {
        self.store = store
        self.appleTransit = appleTransit
        self.walkPills = walkPills
        self.saved = saved
        self.modesParam = modesParam
        self.detours = detours
        self.onDetour = onDetour
        self.onRemoveSaved = onRemoveSaved
        self.onOpenSettings = onOpenSettings
    }

    @Environment(\.stationGazetteer) private var gazetteer

    public var body: some View {
        TimelineView(.periodic(from: .now, by: 15)) { context in
            let inputs = NearMeModelBuilder.Inputs(saved: saved, detours: store.selected.map(detours) ?? [], now: context.date,
                                                       modesParam: modesParam, gazetteer: gazetteer)
            NearMeScreen(model: NearMeModelBuilder.build(store, inputs), find: store.find.model, appleTransit: appleTransit, walkPills: walkPills) { handle($0) }
        }
        .task {
            // At large text the list leads and the map stays behind the toggle (layout only; the theme's look is unchanged).
            guard !seeded else { return }
            seeded = true
            if typeSize >= .xxxLarge { store.mode = .list }
        }
    }

    private func station(_ id: String) -> Station? {
        store.nearby.first { $0.id == id } ?? store.selected.flatMap { $0.id == id ? $0 : nil } ?? saved.first { $0.id == id }
            ?? store.linked.values.first { $0.id == id }
    }

    /// The lock control's tap (KU): the lock is the app's, so it goes to the root's one router; with no root it goes nowhere.
    @discardableResult
    @MainActor static func routeLock(root: TripRoot?) -> Bool {
        root?.send(.toggleLock) ?? false
    }

    private func handle(_ action: NearMeAction) {
        switch action {
        case .setMode(let m): store.mode = m == .map ? .map : .list
        case .select(let id): if let s = station(id) { store.select(s) }
        case .showNearest(let id): if let s = station(id) { store.show(s) }
        case .openBoard(let id): if let s = station(id) { store.openBoard(s) }
        case .openSettings: onOpenSettings()
        case .locate: if store.pin != nil { store.backToYou() }
        case .searchHere(let c), .dropPin(let c): store.dropPin(lat: c.latitude, lon: c.longitude)
        case .backToYou: store.backToYou()
        case .detour(let d): if let s = store.selected { onDetour(d, s) }
        case .removeSaved(let id): onRemoveSaved(id)
        case .find(let intent): store.find.send(intent)
        case .toggleLock: Self.routeLock(root: root)
        case .toggleFilter(let m): store.toggleFilter(m)
        case .clearFilters: store.clearFilter()
        }
    }
}
