import Foundation
import Testing
import TestSupport

// KD (L1 enabler, gap G1): the new layer carries stable accessibility identifiers so the click-through can tap by id, not by
// copy. Source-level because the package cannot walk a rendered hierarchy: the registry (Sources/CommuterChassis/A11yID.swift)
// is parsed, and every id must be well formed, unique and used by a control in the new layer or the app hosts.

private struct Entry { let name: String; let id: String; let isPrefix: Bool }


private func registry() throws -> [Entry] {
    let text = try SourceTree.read("A11yID.swift")
    var out: [Entry] = []
    for line in text.split(separator: "\n") {
        let s = String(line)
        if let m = s.firstMatch(of: /static let (\w+) = "([^"]+)"/) { out.append(Entry(name: String(m.1), id: String(m.2), isPrefix: false)) }
        if let m = s.firstMatch(of: /static func (\w+)\(_ \w+: String\) -> String \{ "([^"]+)" \+/) {
            out.append(Entry(name: String(m.1), id: String(m.2), isPrefix: true))
        }
    }
    return out
}

/// Every LC Next source (v4: the kit's Sources and the app hosts) but the registry itself.
private func swiftFiles() throws -> [URL] {
    try SourceTree.swiftFiles().filter { $0.lastPathComponent != "A11yID.swift" }
}

@Suite("KD: accessibility identifiers")
struct A11yIDTests {
    @Test func registryExistsAndCoversTheInventory() throws {
        let names = Set(try registry().map(\.name))
        let required = ["tabPlanner", "tabCommute", "tabStations", "tabBoard", "tabSettings", "commuteTrack", "commuteFlip", "commuteEndTrip",
                        "commuteChooseJourney", "commuteGoElsewhere", "boardSearch", "boardTab", "boardFilter", "boardRow", "boardStops",
                        "boardPlatform", "boardRefresh", "boardRetry", "boardPlatformBack", "findField", "findResult", "nearMeMode",
                        "nearMeSearchHere", "nearMeLocate", "nearMeOpenBoard", "settingsRow", "lookTemplate", "lookTheme", "tripBack",
                        "tripAction", "pillOpen", "pillClose", "pillConfirmEnd", "pillKeep", "replaceEnd", "replaceKeep", "lockUnlock"]
        #expect(Set(required).isSubset(of: names), "missing: \(Set(required).subtracting(names).sorted())")
    }

    @Test func idsAreLowercaseDotSeparatedAndUnique() throws {
        let entries = try registry()
        #expect(!entries.isEmpty)
        for e in entries {
            let body = e.isPrefix ? String(e.id.dropLast(e.id.hasSuffix(".") ? 1 : 0)) : e.id
            #expect(body.wholeMatch(of: /[a-z0-9]+([.\-][a-z0-9]+)*/) != nil, "bad id \(e.id)")
            if e.isPrefix { #expect(e.id.hasSuffix("."), "prefix \(e.id) must end in a dot") }
        }
        #expect(Set(entries.map(\.id)).count == entries.count, "duplicate id")
        #expect(Set(entries.map(\.name)).count == entries.count, "duplicate name")
    }

    @Test func everyIdIsUsedByAControl() throws {
        let entries = try registry()
        let files = try swiftFiles()
        let blob = try files.map { try String(contentsOf: $0, encoding: .utf8) }.joined(separator: "\n")
        for e in entries { #expect(blob.contains("A11yID.\(e.name)"), "A11yID.\(e.name) (\(e.id)) is not used by any control") }
    }
}
