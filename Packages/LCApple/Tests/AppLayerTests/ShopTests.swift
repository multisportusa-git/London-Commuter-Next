import Foundation
import Testing
@testable import Application
@testable import LookFeature
import CommuterThemes
import Composition
import Device
import Domain
import Presentation
import TestSupport

/// An App Store that answers what the test says.
private final class FakeStore: Purchases, @unchecked Sendable {
    var ownedNow: Set<String> = []
    var outcome = PurchaseOutcome.bought
    var reachable = true
    private let pair = AsyncStream<Void>.makeStream()
    func prices(of products: [String]) async -> [String: String] { reachable ? Dictionary(uniqueKeysWithValues: products.map { ($0, "£2.99") }) : [:] }
    func buy(_ product: String) async -> PurchaseOutcome { if outcome == .bought { ownedNow.insert(product) }; return outcome }
    func owned() async -> Set<String> { ownedNow }
    func restore() async -> Bool { reachable }
    func changes() -> AsyncStream<Void> { pair.stream }
    func changed(to owned: Set<String>) { ownedNow = owned; pair.continuation.yield() }
    func end() { pair.continuation.finish() }
}

private let plus = LookAccess.lcNext.plusProduct
private func prefs(_ look: [String: String]?) throws -> UserDefaults {
    let name = "shop.\(UUID().uuidString)"
    let d = try #require(UserDefaults(suiteName: name)); d.removePersistentDomain(forName: name)
    if let look { d.set(look, forKey: LabsLook.key) }
    return d
}

@Suite("Goal 3: which look opens with which product")
struct LookAccessTests {
    private let sample = LookAccess(free: ["theme.a"], plusProduct: "p", plus: ["theme.b"], aLaCarte: ["c": "theme.c"])

    @Test func nothingOwnedOpensTheFreeLooks() {
        #expect(sample.opens("theme.a", owned: []) && !sample.opens("theme.b", owned: []) && !sample.opens("theme.c", owned: []))
        #expect(!sample.opens("theme.b", owned: ["unknown"]))
    }
    @Test func plusOpensItsSetAndAnALaCarteProductOnlyItsOwnLook() {
        #expect(sample.opens("theme.b", owned: ["p"]) && !sample.opens("theme.c", owned: ["p"]))
        #expect(sample.opens("theme.c", owned: ["c"]) && !sample.opens("theme.b", owned: ["c"]))
    }
    @Test func everyLockedLookNamesItsProduct() {
        #expect(sample.product(for: "theme.a") == nil && sample.product(for: "theme.b") == "p" && sample.product(for: "theme.c") == "c")
        #expect(sample.products == ["p", "c"])
    }
    @Test func aLookInNoSetHasNoProduct() {
        #expect(sample.product(for: "theme.z") == nil, "Plus does not open it, so Plus must not be sold for it")
    }
    /// A look that joins the registry without a line in the table fails here, so none ships unsellable or forgotten.
    @MainActor @Test func everyRegisteredLookIsInTheTableAndTheDefaultIsFree() {
        let table = LookAccess.lcNext
        let known = table.free.union(table.plus).union(table.aLaCarte.values)
        let registered = Set(TemplateRegistry.all.map { LookID.template($0.id) } + ThemeRegistry.entries.map { LookID.theme($0.theme.id) })
        #expect(known == registered)
        #expect(table.free.contains(LookID.template(TemplateRegistry.defaultTemplate.id)))
        #expect(table.free.contains(LookID.theme(ThemeRegistry.defaultTheme.id)))
    }
}

@Suite("Goal 3: the shop, the picker and the live look", .endsAHang)
@MainActor
struct ShopStoreTests {
    private let store = FakeStore()
    private func shop() -> ShopStore { ShopStore(access: .lcNext, purchases: store) }
    private func look(_ d: UserDefaults, _ shop: ShopStore) -> LiveLook {
        let live = LiveLook(args: DebugLaunch(arguments: ["app"]), store: LabsLook(defaults: d), glyphStore: GlyphColourStore(defaults: d), shop: shop)
        shop.ownedChanged = { live.reload() }
        return live
    }
    private func picker(_ d: UserDefaults, _ shop: ShopStore, _ live: LiveLook? = nil) -> LookPickerModel {
        LookPickerModel(store: LabsLook(defaults: d), glyphStore: GlyphColourStore(defaults: d), shop: shop, args: DebugLaunch(arguments: ["app"]), live: live)
    }
    private let paid = ["template": "traveler", "theme": "grid"]

    @Test func aSavedPaidLookDrawsUntilTheStoreSaysItIsNotOwned() async throws {
        let d = try prefs(paid), shop = shop(), live = look(d, shop)
        #expect(live.look.template.id.rawValue == "traveler" && live.look.theme.id.rawValue == "grid", "no flash to the free look at launch")
        await shop.refresh()
        #expect(live.look.template.id.rawValue == "line" && live.look.theme.id.rawValue == "convoy")
        #expect(LabsLook(defaults: d).read().choice == .init(template: "traveler", theme: "grid"), "the choice is kept")
    }

    @Test func aRefundTakesTheLookAwayAndABuyBringsItBack() async throws {
        store.ownedNow = [plus]
        let d = try prefs(paid), shop = shop(), live = look(d, shop)
        let running = Task { await shop.run() }
        await waitUntil { shop.owned != nil }
        #expect(live.look.theme.id.rawValue == "grid")
        store.changed(to: [])
        await waitUntil { shop.owned == [] }
        #expect(live.look.theme.id.rawValue == "convoy")
        #expect(await shop.buy(plus))
        #expect(live.look.theme.id.rawValue == "grid")
        store.end(); await running.value
    }

    /// The same for an app that stays in front: opening the page that sells reads it.
    @Test func aChangeNobodyReportedIsReadWhenTheLookPageOpens() async throws {
        store.ownedNow = [plus]
        let d = try prefs(paid), shop = shop(), live = look(d, shop)
        await shop.refresh()
        store.ownedNow = []
        #expect(shop.owned == [plus] && live.look.theme.id.rawValue == "grid")
        await shop.pageOpened()
        #expect(shop.owned == [] && live.look.theme.id.rawValue == "convoy")
    }

    /// 11 Dec: StoreKit can lose a report (a refund that meets another change). The look is right again when the app is in front.
    @Test func aChangeNobodyReportedIsReadWhenTheAppIsInFrontAgain() async throws {
        store.ownedNow = [plus]
        let d = try prefs(paid), shop = shop(), live = look(d, shop)
        await shop.setActive(true)
        #expect(shop.owned == nil, "the first answer is `run`'s to ask for")
        await shop.refresh()
        store.ownedNow = []
        await shop.setActive(false)
        #expect(shop.owned == [plus] && live.look.theme.id.rawValue == "grid")
        await shop.setActive(true)
        #expect(shop.owned == [] && live.look.theme.id.rawValue == "convoy", "not left open")
        store.ownedNow = [plus]
        await shop.setActive(true)
        #expect(shop.owned == [plus] && live.look.theme.id.rawValue == "grid", "not left locked")
    }

    @Test func aLockedOptionSaysSoAndIsNotPicked() async throws {
        let d = try prefs(nil), shop = shop(); await shop.refresh()
        let m = picker(d, shop)
        let traveler = try #require(m.templateOptions.first { $0.id.rawValue == "traveler" })
        #expect(traveler.locked == plus && traveler.spoken.contains("locked"))
        #expect(m.templateOptions.first { $0.id.rawValue == "line" }?.locked == nil)
        m.choose(template: traveler.id)
        m.choose(theme: ThemeID("grid"))
        #expect(m.template.id.rawValue == "line" && m.theme.id.rawValue == "convoy")
        #expect(LabsLook(defaults: d).read() == .absent, "nothing is saved")
    }

    /// Traveler and Wayfinder in no set: neither open nor sold, so not on the page and not to be picked, with Plus owned or not.
    @Test(arguments: [false, true]) func aLookInNoSetIsNotOfferedAndNotPicked(ownsPlus: Bool) async throws {
        let table = LookAccess(free: ["template.line", "theme.convoy"], plusProduct: plus, plus: ["theme.grid"], aLaCarte: [:])
        let shop = ShopStore(access: table, purchases: ShopStore.purchases(DebugLaunch(arguments: ["app", "-qaOwns"] + (ownsPlus ? [plus] : []))))
        await shop.refresh()
        let m = picker(try prefs(nil), shop)
        #expect(m.templateOptions.map(\.id.rawValue) == ["line"] && !m.themeOptions.contains { $0.id.rawValue == "wayfinder" })
        #expect(m.themeOptions.contains { $0.id.rawValue == "grid" }, "a look of Plus stays on the page")
        m.choose(template: TemplateID(rawValue: "traveler")); m.choose(theme: ThemeID(rawValue: "wayfinder"))
        #expect(m.template.id.rawValue == "line" && m.theme.id.rawValue == "convoy")
    }
    @Test func buyingFromALockedOptionPicksIt() async throws {
        let d = try prefs(nil), shop = shop(), live = look(d, shop); await shop.refresh()
        let m = picker(d, shop, live)
        await m.buy(plus, then: { $0.choose(template: TemplateID("traveler")) }, locked: false)
        #expect(m.template.id.rawValue == "traveler" && live.look.template.id.rawValue == "traveler")
        #expect(m.themeOptions.allSatisfy { $0.locked == nil })
    }

    @Test func theAppLockStopsABuy() async throws {
        let shop = shop(); await shop.refresh()
        await picker(try prefs(nil), shop).buy(plus, locked: true)
        #expect(shop.owned == [])
    }

    @Test(arguments: [(PurchaseOutcome.waiting, ShopStore.Notice?.some(.waiting)), (.failed, .some(.failed)), (.cancelled, nil)])
    func aBuyThatDoesNotEndInOwningSaysWhy(outcome: PurchaseOutcome, notice: ShopStore.Notice?) async throws {
        store.outcome = outcome
        let d = try prefs(nil), shop = shop(); await shop.refresh()
        let m = picker(d, shop)
        await m.buy(plus, then: { $0.choose(template: TemplateID("traveler")) }, locked: false)
        #expect(shop.notice == notice && m.template.id.rawValue == "line" && !shop.isBusy)
        #expect((m.shopNotice != nil) == (notice != nil))
    }

    /// The answer to a buy or a restore is shown where the rider is (11 Dec, by hand: a buy from a locked Template or Theme row that failed
    /// said so only in the LC Plus section's footer, out of view): an alert over the Look page, gone with OK.
    @Test func theShopsAnswerIsAnAlertOverThePageAndOKClearsIt() async throws {
        store.outcome = .failed
        let shop = shop(); await shop.refresh()
        let m = picker(try prefs(nil), shop)
        await m.buy(plus, locked: false)
        #expect(m.shopNotice == CopyKey.shopFailed.text())
        shop.dismissNotice()
        #expect(shop.notice == nil && m.shopNotice == nil)
        let page = try SourceTree.read("LookSettingsPage.swift")
        #expect(page.contains(".alert(model.shopNotice ?? \"\", isPresented:"), "the answer is an alert over the whole page")
        #expect(page.contains(".dismissNotice()") && page.contains("CopyKey.shopNoticeOK"), "OK clears it")
        #expect(!page.contains("if let notice = model.shopNotice"), "no copy of it left in one section's footer")
    }

    @Test func restoreSaysWhenThereIsNothingAndWhenTheStoreIsAway() async {
        let shop = shop()
        await shop.restore(); #expect(shop.notice == .nothingToRestore)
        store.reachable = false
        await shop.restore(); #expect(shop.notice == .failed)
        store.reachable = true; store.ownedNow = [plus]
        await shop.restore(); #expect(shop.notice == nil && shop.owned == [plus])
    }

    @Test func thePriceIsTheStoresOwnOrNotShown() async throws {
        let shop = shop(), m = picker(try prefs(nil), shop)
        #expect(m.plusButton == CopyKey.shopBuyNoPrice.text())
        await shop.loadPrices()
        #expect(m.plusButton.contains("£2.99"))
        #expect(m.plusLine == "Opens Traveler, Wayfinder, Grid. One payment, yours to keep.")
    }

    /// JB, 12 Dec ("ship free first"): while the paid product cannot be sold, the table's one switch takes LC Plus off the page: no buy
    /// button that can only fail, no locked look, nothing asked of the App Store's price list. On sale again, all of it is back.
    @Test func withNothingOnSaleTheRiderSeesOnlyWhatIsFree() async throws {
        func table(_ onSale: Bool) -> LookAccess {
            let t = LookAccess.lcNext; return LookAccess(free: t.free, plusProduct: t.plusProduct, plus: t.plus, aLaCarte: ["x.new": "theme.new"], onSale: onSale)
        }
        let free = ShopStore(access: table(false), purchases: store), m = picker(try prefs(nil), free)
        await free.pageOpened()
        #expect(m.templateOptions.map(\.id.rawValue) == ["line"] && m.themeOptions.map(\.id.rawValue) == ["convoy"])
        #expect(m.sellingShop == nil && table(false).products == [] && free.prices.isEmpty)
        let selling = ShopStore(access: table(true), purchases: store), n = picker(try prefs(nil), selling)
        #expect(n.sellingShop === selling && n.templateOptions.contains { $0.locked == plus } && table(true).products == [plus, "x.new"])
        // Who owns Plus already (a tester's sandbox purchase) keeps it.
        store.ownedNow = [plus]; await free.refresh()
        #expect(m.templateOptions.count == TemplateRegistry.all.count && m.sellingShop == nil)
        #expect(try SourceTree.read("LookSettingsPage.swift").contains("if let shop = model.sellingShop { plusSection(shop) }"))
    }

    @Test func aQARunCanSayWhatIsOwned() async {
        let qa = ShopStore(access: .lcNext, purchases: ShopStore.purchases(DebugLaunch(arguments: ["app", "-qaOwns", plus])))
        await qa.refresh(); #expect(qa.isOpen("theme.grid"))
        #expect(ShopStore.purchases(DebugLaunch(arguments: ["app"])) is StoreKitPurchases)
    }
}
