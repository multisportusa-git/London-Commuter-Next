import Foundation
import SourceTreeSupport
import Testing

/// JB, 11 Dec 2026: "LC Next" is the build's name among ourselves; what a rider sees or hears says "London Commuter".
/// Read from the files as written: the words, the three names under the icons, the product's name on the App Store
/// sheet, and the pages a rider is sent to. Internal names (LCNext targets, bundle ids, file names) are not words.
@Suite("The rider never meets the name LC Next")
struct CustomerNameTests {
    /// "LC Next", and the spoken spelling "L C Next".
    private static var internalName: Regex<Substring> { /(?i)\bL\s*C[\s-]*Next\b/ }

    private static func file(_ path: String) -> URL { SourceTree.root.appendingPathComponent(path) }
    private static func json(_ path: String) throws -> [String: Any] {
        try #require(JSONSerialization.jsonObject(with: Data(contentsOf: file(path))) as? [String: Any], "\(path) is not a JSON object")
    }

    @Test func noWordOfTheCopyCatalogue() throws {
        let strings = try #require(try Self.json("Packages/LCCore/Copy/Localizable.xcstrings")["strings"] as? [String: [String: Any]])
        #expect(strings.count > 100, "the catalogue was not read")
        for (key, entry) in strings.sorted(by: { $0.key < $1.key }) {
            let unit = ((entry["localizations"] as? [String: Any])?["en"] as? [String: Any])?["stringUnit"] as? [String: Any]
            let value = try #require(unit?["value"] as? String, "\(key) has no English value")
            #expect(value.firstMatch(of: Self.internalName) == nil, "\(key) says \"\(value)\"")
        }
    }

    @Test(arguments: ["App/Info.plist", "Watch/Info.plist", "Complications/Info.plist"])
    func theNameUnderTheIcon(_ path: String) throws {
        let plist = try PropertyListSerialization.propertyList(from: Data(contentsOf: Self.file(path)), format: nil) as? [String: Any]
        #expect(plist?["CFBundleDisplayName"] as? String == "London Commuter", "\(path)")
    }

    @Test func noNameOrDescriptionOfAProduct() throws {
        let folder = Self.file("StoreTests")
        let lists = try FileManager.default.contentsOfDirectory(atPath: folder.path).filter { $0.hasSuffix(".storekit") }
        #expect(!lists.isEmpty, "no .storekit file in StoreTests")
        for list in lists {
            let doc = try Self.json("StoreTests/\(list)")
            let groups = (doc["subscriptionGroups"] as? [[String: Any]] ?? []).flatMap { $0["subscriptions"] as? [[String: Any]] ?? [] }
            let products = (doc["products"] as? [[String: Any]] ?? []) + (doc["nonRenewingSubscriptions"] as? [[String: Any]] ?? []) + groups
            #expect(!products.isEmpty, "\(list) has no product")
            for product in products {
                let words = (product["localizations"] as? [[String: Any]] ?? []).flatMap { [$0["displayName"] as? String, $0["description"] as? String] }.compactMap { $0 }
                #expect(!words.isEmpty, "\(list): \(product["productID"] ?? "?") has no name")
                for word in words { #expect(word.firstMatch(of: Self.internalName) == nil, "\(list) says \"\(word)\"") }
            }
        }
    }

    @Test(arguments: ["docs/store/listing.md", "docs/privacy.html", "docs/support.html"])
    func noLineOfAPageForRiders(_ path: String) throws {
        let text = try String(contentsOf: Self.file(path), encoding: .utf8)
        #expect(!text.isEmpty)
        for (n, line) in text.split(separator: "\n", omittingEmptySubsequences: false).enumerated() where line.firstMatch(of: Self.internalName) != nil {
            Issue.record("\(path):\(n + 1) says \"\(line.prefix(120))\"")
        }
    }
}
