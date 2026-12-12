import Observation

/// What the rider owns and what can be bought, for Settings › Look and the live look. The rule is `LookAccess`; the App
/// Store is behind `Purchases`.
@MainActor
@Observable
public final class ShopStore {
    public enum Notice: Equatable, Sendable { case waiting, failed, nothingToRestore }

    public let access: LookAccess
    /// nil until the App Store has answered once since launch.
    public private(set) var owned: Set<String>?
    public private(set) var prices: [String: String] = [:]
    public private(set) var isBusy = false
    public private(set) var notice: Notice?
    /// Told after what is owned has changed (the composition root reloads the live look).
    @ObservationIgnored public var ownedChanged: () -> Void = {}
    @ObservationIgnored private let purchases: any Purchases

    public init(access: LookAccess, purchases: any Purchases) {
        self.access = access
        self.purchases = purchases
    }

    /// For the app's whole life: what is owned now, then again after every change from outside.
    public func run() async {
        let changes = purchases.changes()
        await refresh()
        for await _ in changes { await refresh() }
    }

    /// In front again: what is owned is read once more, so a change nobody reported does not wait for the next launch.
    /// Before the first answer `run` is already asking.
    public func setActive(_ active: Bool) async {
        if active, owned != nil { await refresh() }
    }

    /// The page that sells is open: prices, and what is owned once more. An app that never left the front has had no other read.
    public func pageOpened() async {
        if owned != nil { await refresh() }
        await loadPrices()
    }

    public func refresh() async {
        let now = await purchases.owned()
        guard now != owned else { return }
        owned = now
        ownedChanged()
    }

    /// The rider has read the answer (OK on the Look page's alert).
    public func dismissNotice() { notice = nil }

    public func loadPrices() async {
        let found = await purchases.prices(of: access.products)
        if !found.isEmpty { prices = found }
    }

    /// May be picked now: only what is known to be open.
    public func isOpen(_ look: String) -> Bool { access.opens(look, owned: owned ?? []) }

    /// Is on the page at all: open, or to be had for a price.
    public func offers(_ look: String) -> Bool { isOpen(look) || access.onSale && access.product(for: look) != nil }

    /// May be drawn now: a saved look stays until the App Store has said it is no longer owned, so a paid look never flashes
    /// to the free one at launch.
    public func draws(_ look: String) -> Bool { owned.map { access.opens(look, owned: $0) } ?? true }

    /// True when the rider now owns it.
    @discardableResult
    public func buy(_ product: String) async -> Bool {
        guard !isBusy else { return false }
        isBusy = true; notice = nil
        defer { isBusy = false }
        switch await purchases.buy(product) {
        case .bought: await refresh()
        case .waiting: notice = .waiting
        case .failed: notice = .failed
        case .cancelled: break
        }
        return owned?.contains(product) ?? false
    }

    public func restore() async {
        guard !isBusy else { return }
        isBusy = true; notice = nil
        defer { isBusy = false }
        let reached = await purchases.restore()
        await refresh()
        if !reached { notice = .failed } else if owned?.isEmpty ?? true { notice = .nothingToRestore }
    }
}
