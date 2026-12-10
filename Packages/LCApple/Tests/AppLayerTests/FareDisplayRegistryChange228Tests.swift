@testable import Presentation
@testable import Application
@testable import CommuterThemes
import Foundation
import Testing
import TestSupport

/// Change 228 (R380): Show fares (default off) holds in every registered template × theme. Spec 2.1 lists `fare` as an
/// OPTIONAL slot ("empty (hidden)", SPEC_v2.1 slot table), so no theme is required to draw it. Today no template or
/// theme draws a fare (the new layer's Board and Trip carry none), so this is a guard for the day one does. Themes,
/// templates and the Chassis cannot see CommuterData (F1), so the setting is applied where CommuterFeatures fills a
/// screen model (`FareDisplay.shown(_:showFares:)`, nil when off) and presentation draws only that model's fare:
/// (i) every fare read in CommuterFeatures goes through the rule; (ii) a registered pair, or the Chassis, reads a fare
/// only once CommuterFeatures applies the rule; (iii) a fare slot is optional (passes trivially today: there is none).
@Suite("Show fares in every template × theme (Change 228, R380)")
@MainActor
struct FareDisplayRegistryChange228Tests {
    /// `wayfinder` → `ThemeWayfinder`, `commuter` → `TemplateCommuter`.
    private static func folder(_ prefix: String, _ id: String) -> String { prefix + id.prefix(1).uppercased() + id.dropFirst() }

    /// v4 folder `folder`'s files, as LC Next files (`SourceTree.swiftFiles(fromV4:)`).
    private static func swiftSources(in folder: String) throws -> [(String, String)] {
        try SourceTree.swiftFiles(fromV4: folder).sorted { $0.path < $1.path }
            .map { (SourceTree.relative($0), try String(contentsOf: $0, encoding: .utf8)) }
    }

    /// Every registered pair, as `ThemeRegistry.entries` builds them (a template a theme isn't built for is never shown).
    private static var pairs: [(template: String, theme: String)] {
        ThemeRegistry.entries.flatMap { entry in
            TemplateRegistry.all.map(\.id).filter(entry.builtFor.contains).map { ($0.rawValue, entry.theme.id.rawValue) }
        }
    }

    /// Code lines (a `//` comment removed) that read a fare, as "path:line".
    private static func fareReads(in folder: String) throws -> [String] {
        let files = try swiftSources(in: folder)
        #expect(!files.isEmpty, "\(folder) must exist (a registered template or theme moved?)")
        return files.flatMap { name, source in
            source.split(separator: "\n", omittingEmptySubsequences: false).enumerated().compactMap { n, line in
                let code = line.range(of: "//").map { line[..<$0.lowerBound] } ?? line
                return code.range(of: #"\.fare\b"#, options: .regularExpression) == nil ? nil : "\(name):\(n + 1) \(code)"
            }
        }
    }

    @Test func everyRegisteredPairDrawsOnlyAFareTheSettingLetThrough() throws {
        #expect(!Self.pairs.isEmpty)
        let features = try Self.fareReads(in: "CommuterFeatures")
        for read in features { #expect(read.contains("FareDisplay.shown("), "\(read) fills a fare without Show fares") }
        let applied = !features.isEmpty
        var folders: Set<String> = ["CommuterChassis"]
        for pair in Self.pairs {
            folders.insert(Self.folder("Template", pair.template))
            folders.insert(Self.folder("Theme", pair.theme))
        }
        for folder in folders.sorted() {
            for read in try Self.fareReads(in: folder) {
                #expect(applied, "\(read): CommuterFeatures must fill this fare through FareDisplay.shown first")
            }
        }
    }

    @Test func aFareSlotIsAlwaysOptional() {
        for slot in SlotID.allCases where slot.rawValue.lowercased().contains("fare") {
            #expect(slot.isOptional, "\(slot) must be optional: with Show fares off it is not drawn (spec: fare O)")
        }
    }
}
