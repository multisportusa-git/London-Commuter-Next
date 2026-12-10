import Foundation
import Testing
import SourceTreeSupport  // R-INT: v4 read ../LondonCommuter/X by path; LC Next finds X by name
@testable import Application

// JB, 20 Oct 08:42, decision 7 ("B WITH TRIP"): the Labs footer names Trip. The words live in the copy catalogue
// (key `settings.labsFooter`), not as a literal in SettingsHubView. Failure modes: the footer still omits Trip (X3-1);
// the hub keeps a hard-coded literal that can drift from the catalogue (X3-2); a variant is missing so a screen shows
// the raw key (X3-3).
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

@Suite("Labs footer copy (X3, JB decision 7)")
struct LabsFooterCopyTests {
    static let wording = "The new Station Board, Trip, Commute and Near me are on by default. Turn one off to go back."

    @Test func theCatalogueHasJBsExactWording() throws {
        let c = try catalogue()
        #expect(c["settings.labsFooter"] == Self.wording)
        #expect(c["settings.labsFooter.spoken"] == Self.wording)
        #expect(c["settings.labsFooter.short"] != nil, "a short variant exists so no screen shows a raw key")
    }

    @Test func theHubReadsTheCopyKeyNotALiteral() throws {
        let hub = try SourceTree.url("SettingsHubView.swift")
        let source = try String(contentsOf: hub, encoding: .utf8)
        #expect(source.contains("CopyKey.settingsLabsFooter"))
        #expect(!source.contains("are on by default"), "no hard-coded footer text left in the hub")
    }
}
