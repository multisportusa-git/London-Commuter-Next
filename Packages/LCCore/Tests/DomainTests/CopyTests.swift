import Foundation
import Testing
@testable import Application

/// The catalogue as written in the source file (not through the bundle), so a missing variant or a
/// stray key fails here rather than showing a raw key on a screen.
private func catalogue() throws -> [String: String] {
    let url = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("Copy/Localizable.xcstrings")  // v4: Sources/CommuterCopy/Resources/; LC Next: the generator's source
    let json = try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any]
    let strings = try #require(json?["strings"] as? [String: [String: Any]])
    return strings.compactMapValues { entry in
        ((entry["localizations"] as? [String: Any])?["en"] as? [String: Any])
            .flatMap { ($0["stringUnit"] as? [String: Any])?["value"] as? String }
    }
}

@Suite("Copy catalogue")
struct CopyTests {
    @Test func everyKeyHasThreeVariants() throws {
        let c = try catalogue()
        for key in CopyKey.allCases {
            #expect(c[key.rawValue] != nil, "\(key.rawValue) has no full wording")
            #expect(c[key.rawValue + ".short"] != nil, "\(key.rawValue) has no short wording")
            #expect(c[key.rawValue + ".spoken"] != nil, "\(key.rawValue) has no spoken wording")
        }
    }

    @Test func noOrphanEntries() throws {
        let known = Set(CopyKey.allCases.map(\.rawValue))
        for entry in try catalogue().keys {
            let base = entry.replacingOccurrences(of: ".short", with: "").replacingOccurrences(of: ".spoken", with: "")
            #expect(known.contains(base), "\(entry) is in the catalogue but not in CopyKey")
        }
    }

    @Test func shortAndSpokenUseOnlyFullPlaceholders() {
        for key in CopyKey.allCases {
            let full = Set(key.placeholders(.full))
            for variant in [CopyVariant.short, .spoken] {
                #expect(Set(key.placeholders(variant)).isSubset(of: full), "\(key.rawValue) \(variant.rawValue) invents a placeholder")
            }
        }
    }

    @Test func compiledBundleMatchesTheSource() throws {
        let c = try catalogue()
        for key in CopyKey.allCases {
            for (variant, suffix) in [(CopyVariant.full, ""), (.short, ".short"), (.spoken, ".spoken")] {
                #expect(key.text(variant) == c[key.rawValue + suffix], "\(key.rawValue)\(suffix) differs in the built bundle")
            }
        }
    }

    @Test func fillsPlaceholders() {
        #expect(CopyKey.boardOnTime.text() == "On time")
        #expect(CopyKey.boardExpected.text(.full, ["time": "08:15"]) == "Exp 08:15")
        #expect(CopyKey.boardPlatformChanged.text(.spoken, ["p": "3"]) == "Platform changed to 3")
        #expect(CopyKey.boardSource.text(.short, ["time": "08:15"]) == "Live · 08:15")
        #expect(CopyKey.boardExpected.placeholders() == ["time"])
    }

    @Test func missingValuesStayVisible() {
        #expect(CopyKey.boardExpected.text() == "Exp {time}", "an unfilled placeholder must show, not vanish")
    }
}
