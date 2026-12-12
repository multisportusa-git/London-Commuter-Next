@testable import TestSupport
import Foundation
import Testing

// SNAPB: B-3 tile 1 (#600) left Expand written in two places (TripMapBand in the Chassis, TravelerSheetHost in a template).
// Expand is the Chassis's: the one `@State` lives in TripMapExpandHost, and a template only arranges. These are source scans,
// as TravelerTemplateTests' structure test is: they read the code (comments removed) of every file under Sources.

@Suite("SNAPB: the Chassis owns Expand")
struct ExpandOwnerTests {
    /// K = ios/CommuterKit (v4) = the LCApple package, from the shared locator (rk).
    static var kit: URL { SourceTree.package("LCApple") }

    /// Every `.swift` file under `Sources`, its path relative to `Sources` and its code with the `//` comments removed.
    static func sources() -> [(path: String, code: String)] {
        let root = kit.appendingPathComponent("Sources")
        guard let walk = FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil) else { return [] }
        var out: [(String, String)] = []
        for case let url as URL in walk where url.pathExtension == "swift" {
            guard let text = try? String(contentsOf: url, encoding: .utf8) else { continue }
            let code = text.split(separator: "\n", omittingEmptySubsequences: false).map { line -> String in
                if let r = line.range(of: "//") { return String(line[..<r.lowerBound]) }
                return String(line)
            }.joined(separator: "\n")
            out.append((String(url.path.dropFirst(root.path.count + 1)), code))
        }
        return out.sorted { $0.0 < $1.0 }
    }

    /// (a) The Expand binding is handed to the map in one file only: the Chassis's TripMapExpandHost. A template, or a second
    /// place in the Chassis, that keeps its own `@State` and hands it down is the two-owner defect of #600.
    @Test func theExpandBindingIsProvidedInOneFile() {
        let all = Self.sources()
        #expect(all.count > 50, "the sources were found (\(all.count))")
        let owners = all.filter { $0.code.contains("chassisMapExpanded, $") }.map(\.path)
        #expect(owners == ["Presentation/Map/TripMapExpandHost.swift"], "provided in: \(owners)")
    }

    /// (b) Safety floor: the line saying why there is no position dot is placed by every trip screen that places the map.
    @Test func everyScreenThatPlacesTheMapPlacesItsCaptions() {
        let all = Self.sources()
        for file in ["TripScreen.swift", "LineTripScreen.swift", "TravelerSheetHost.swift"] {
            let hit = all.first { $0.path.hasSuffix("/" + file) }
            #expect(hit != nil, "\(file) found")
            #expect(hit?.code.contains("TripMapCaptions(") == true, "\(file) places TripMapCaptions")
        }
    }
}
