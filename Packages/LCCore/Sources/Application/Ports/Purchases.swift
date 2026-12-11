/// How a purchase ended. `waiting`: someone else must approve it (Ask to Buy); it arrives later through `changes`.
public enum PurchaseOutcome: Equatable, Sendable { case bought, waiting, cancelled, failed }

/// What the app asks of the App Store (Device: `StoreKitPurchases`). Products are named by their App Store ids.
public protocol Purchases: Sendable {
    /// The prices as the App Store shows them, for the products it knows; empty when it can't be reached.
    func prices(of products: [String]) async -> [String: String]
    func buy(_ product: String) async -> PurchaseOutcome
    /// The products the rider owns now; a refunded one is not among them.
    func owned() async -> Set<String>
    /// Asks the App Store again what this account bought (the rider's Restore button).
    func restore() async -> Bool
    /// One element for each change that came from outside a `buy` call: approved later, refunded, bought on another device.
    func changes() -> AsyncStream<Void>
}
