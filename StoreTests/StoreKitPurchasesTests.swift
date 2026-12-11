import Application
import Device
import StoreKitTest
import XCTest

/// Puts the local product list in place and asks nothing of StoreKit. `Tools/ci.sh store` runs it alone, in a process of its own,
/// before the purchase tests: StoreKit settles a process's store (Apple's or the local one) when that process first connects, so
/// on a new simulator a process that starts before the list is there stays on Apple's sandbox.
final class StoreListSetup: XCTestCase {
    func testTheListIsPutInPlace() throws {
        let products = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "LCNext", withExtension: "storekit"))
        _ = try SKTestSession(contentsOf: products)
    }
}

/// Goal 3 against Apple's own StoreKit, with a local product list (StoreTests/LCNext.storekit, in this test bundle only).
/// It runs inside the app on a simulator: buying is refused to a process with no app.
final class StoreKitPurchasesTests: XCTestCase {
    private let plus = LookAccess.lcNext.plusProduct
    private var session: SKTestSession!
    private let purchases = StoreKitPurchases()

    override func setUp() async throws {
        let products = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "LCNext", withExtension: "storekit"))
        session = try SKTestSession(contentsOf: products)
        session.resetToDefaultState()
        session.disableDialogs = true
        session.clearTransactions()
    }
    override func tearDown() { session.clearTransactions() }

    /// The first state of what is owned that fits, read again at each change StoreKit reports. XCTest's own limit ends a hang.
    private func owned(after act: () async throws -> Void, until fits: (Set<String>) -> Bool) async throws -> Set<String> {
        let changes = purchases.changes()
        try await act()
        var now = await purchases.owned()
        if fits(now) { return now }
        for await _ in changes { now = await purchases.owned(); if fits(now) { break } }
        return now
    }

    func testEveryProductOfTheTableIsOnSaleWithAPrice() async {
        let prices = await purchases.prices(of: LookAccess.lcNext.products)
        XCTAssertEqual(Set(prices.keys), Set(LookAccess.lcNext.products))
        XCTAssertEqual(prices[plus], "£2.99")
    }

    func testBuyingPlusOwnsItAndARefundTakesItAway() async throws {
        let before = await purchases.owned()
        XCTAssertEqual(before, [])
        let outcome = await purchases.buy(plus)
        XCTAssertEqual(outcome, .bought)
        let after = await purchases.owned()
        XCTAssertEqual(after, [plus])
        let bought = try XCTUnwrap(session.allTransactions().first)
        // Read after a sync, not after a report: StoreKit loses the report of a refund that falls while the app is still taking in
        // the purchase (it asks for changes since the end of its last look, and that look ended before it knew of the refund).
        try session.refundTransaction(identifier: bought.identifier)
        let synced = await purchases.restore()
        XCTAssertTrue(synced)
        let refunded = await purchases.owned()
        XCTAssertEqual(refunded, [])
    }

    func testAPurchaseMadeElsewhereArrives() async throws {
        let plus = plus
        let now = try await owned(after: { _ = try await session.buyProduct(identifier: plus) }, until: { $0.contains(plus) })
        XCTAssertEqual(now, [plus])
    }

    func testAnApprovalThatIsWaitedFor() async throws {
        session.askToBuyEnabled = true
        let outcome = await purchases.buy(plus)
        XCTAssertEqual(outcome, .waiting)
        let asked = try XCTUnwrap(session.allTransactions().first)
        let now = try await owned(after: { try session.approveAskToBuyTransaction(identifier: asked.identifier) }, until: { !$0.isEmpty })
        XCTAssertEqual(now, [plus])
    }

    func testAnUnknownProductFails() async {
        let outcome = await purchases.buy("no.such.product")
        XCTAssertEqual(outcome, .failed)
    }
}
