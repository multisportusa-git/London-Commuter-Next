import Application
import StoreKit

/// `Purchases` on StoreKit 2. Only transactions Apple's signature verifies count.
public struct StoreKitPurchases: Purchases {
    public init() {}

    public func prices(of products: [String]) async -> [String: String] {
        let found = (try? await Product.products(for: products)) ?? []
        return Dictionary(found.map { ($0.id, $0.displayPrice) }, uniquingKeysWith: { first, _ in first })
    }

    public func buy(_ product: String) async -> PurchaseOutcome {
        guard let found = try? await Product.products(for: [product]).first, let result = try? await found.purchase() else { return .failed }
        switch result {
        case .success(.verified(let transaction)): await transaction.finish(); return .bought
        case .pending: return .waiting
        case .userCancelled: return .cancelled
        default: return .failed
        }
    }

    public func owned() async -> Set<String> {
        var owned = Set<String>()
        for await result in Transaction.currentEntitlements {
            if case .verified(let transaction) = result, transaction.revocationDate == nil { owned.insert(transaction.productID) }
        }
        return owned
    }

    public func restore() async -> Bool { (try? await AppStore.sync()) != nil }

    /// Apple: listen from launch, or a purchase approved later is missed.
    public func changes() -> AsyncStream<Void> {
        AsyncStream { continuation in
            let listening = Task.detached {
                for await result in Transaction.updates {
                    if case .verified(let transaction) = result { await transaction.finish() }
                    continuation.yield()
                }
            }
            continuation.onTermination = { _ in listening.cancel() }
        }
    }
}

#if DEBUG
/// `-qaOwns <product,product>` (bare: nothing owned): a QA run that never asks the App Store.
public struct QAPurchases: Purchases {
    private let products: Set<String>
    public init(_ list: String) { products = Set(list.split(separator: ",").map(String.init)) }
    public func prices(of products: [String]) async -> [String: String] { [:] }
    public func buy(_ product: String) async -> PurchaseOutcome { .failed }
    public func owned() async -> Set<String> { products }
    public func restore() async -> Bool { true }
    public func changes() -> AsyncStream<Void> { AsyncStream { $0.finish() } }
}
#endif
