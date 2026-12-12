/// Goal 3: which looks (templates and themes, as "template.<id>" and "theme.<id>") open with which product. A pure rule on a
/// table; the table is the only thing that changes when JB moves a look or adds a product (P3 J6).
public struct LookAccess: Equatable, Sendable {
    public let free: Set<String>
    public let plusProduct: String
    public let plus: Set<String>
    public let aLaCarte: [String: String]   // product -> the one look it opens
    /// false: this release sells nothing (the Paid Apps agreement is not Active, P3 J29). What is not free is then not offered at all.
    public let onSale: Bool

    public init(free: Set<String>, plusProduct: String, plus: Set<String>, aLaCarte: [String: String], onSale: Bool = true) {
        self.free = free; self.plusProduct = plusProduct; self.plus = plus; self.aLaCarte = aLaCarte; self.onSale = onSale
    }

    /// LC Next 1.0. The free look is the default one (JB, 10 Dec: Line x Convoy); new looks join as their own product.
    public static let lcNext = LookAccess(
        free: ["template.line", "theme.convoy"],
        plusProduct: "com.coresf.londoncommuter.next.plus",
        plus: ["template.traveler", "theme.wayfinder", "theme.grid"],
        aLaCarte: [:])

    public var products: [String] { onSale ? [plusProduct] + aLaCarte.keys.sorted() : [] }

    /// The product that opens `look`: its own when it has one, Plus for a look of Plus; nil when it is free or in no set (not sold).
    public func product(for look: String) -> String? {
        if free.contains(look) { return nil }
        return aLaCarte.first { $0.value == look }?.key ?? (plus.contains(look) ? plusProduct : nil)
    }

    public func opens(_ look: String, owned: Set<String>) -> Bool {
        free.contains(look) || (plus.contains(look) && owned.contains(plusProduct))
            || aLaCarte.contains { $0.value == look && owned.contains($0.key) }
    }
}
