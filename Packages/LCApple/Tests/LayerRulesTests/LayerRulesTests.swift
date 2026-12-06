import XCTest
import Foundation

/// The layer rules as a test (seconds). Package.swift already stops one layer importing another it does not declare;
/// this also stops Apple's UI and device frameworks being imported into the wrong layer, and makes every new target
/// get a rule. Each rule: the only modules a layer may import.
final class LayerRulesTests: XCTestCase {
    static let root = URL(fileURLWithPath: #filePath)            // .../Packages/LCApple/Tests/LayerRulesTests/x.swift
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent()

    static func allowed(for layer: String) -> Set<String>? {
        switch layer {
        case "Domain": return ["Foundation", "CoreLocation", "UIKit"]
        case "Application": return ["Foundation", "Domain"]
        case "Device": return ["Foundation", "Domain", "Application", "CoreLocation", "MapKit", "WeatherKit", "Network", "os"]
        case "Presentation": return ["SwiftUI", "Foundation", "Observation", "Domain", "Application"]
        case _ where layer.hasPrefix("Theme"): return ["SwiftUI", "Presentation"]
        case "App": return Set(["SwiftUI", "Foundation", "Domain", "Application", "Device", "Presentation"])
                    .union(themeTargets())
        default: return nil
        }
    }

    static func themeTargets() -> Set<String> {
        let dir = root.appendingPathComponent("Packages/LCApple/Sources")
        let names = (try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? []
        return Set(names.filter { $0.hasPrefix("Theme") })
    }

    /// Module names a source file imports (any import form, including `@testable` and `import struct X.Y`).
    static func imports(in source: String) -> [String] {
        let re = try! NSRegularExpression(pattern:
            #"^\s*(?:@\w+(?:\([^)]*\))?\s+)*import\s+(?:(?:typealias|struct|class|enum|protocol|let|var|func)\s+)?([A-Za-z_][A-Za-z0-9_]*)"#,
            options: [.anchorsMatchLines])
        let ns = source as NSString
        return re.matches(in: source, range: NSRange(location: 0, length: ns.length)).map { ns.substring(with: $0.range(at: 1)) }
    }

    /// Every layer folder: (layer name, folder).
    static func layers() -> [(String, URL)] {
        var out: [(String, URL)] = []
        for pkg in ["Packages/LCCore/Sources", "Packages/LCApple/Sources"] {
            let dir = root.appendingPathComponent(pkg)
            for name in (try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? [] where !name.hasPrefix(".") {
                out.append((name, dir.appendingPathComponent(name)))
            }
        }
        out.append(("App", root.appendingPathComponent("App")))
        return out
    }

    func testEveryLayerImportsOnlyWhatItMay() throws {
        var breaches: [String] = []
        let layers = Self.layers()
        XCTAssertGreaterThanOrEqual(layers.count, 7, "layer folders not found under \(Self.root.path)")
        for (layer, dir) in layers {
            guard let allowed = Self.allowed(for: layer) else {
                breaches.append("\(layer): a new target with no layer rule; add it to LayerRulesTests.allowed")
                continue
            }
            let files = FileManager.default.enumerator(atPath: dir.path)?.compactMap { $0 as? String }.filter { $0.hasSuffix(".swift") } ?? []
            for file in files {
                let text = try String(contentsOf: dir.appendingPathComponent(file), encoding: .utf8)
                for module in Self.imports(in: text) where !allowed.contains(module) {
                    breaches.append("\(layer)/\(file) imports \(module)")
                }
            }
        }
        XCTAssertEqual(breaches, [], "layer rule broken:\n" + breaches.joined(separator: "\n"))
    }

    func testTheAppShellOnlyWires() throws {
        let dir = Self.root.appendingPathComponent("App")
        let files = (try FileManager.default.contentsOfDirectory(atPath: dir.path)).filter { $0.hasSuffix(".swift") }
        XCTAssertEqual(files.count, 1, "the app shell is one composition file; features go in the layers")
        let lines = try String(contentsOf: dir.appendingPathComponent(files[0]), encoding: .utf8).split(separator: "\n").count
        XCTAssertLessThanOrEqual(lines, 80, "the app shell grew past wiring")
    }

    /// Planted breaches: the rule must catch each one (proves the test is not passing by reading nothing).
    func testPlantedBreachesAreCaught() {
        XCTAssertEqual(Self.imports(in: "import CoreLocation\n@testable import Device\nimport struct SwiftUI.Color\n  import UIKit"),
                       ["CoreLocation", "Device", "SwiftUI", "UIKit"])
        XCTAssertFalse(Self.allowed(for: "Domain")!.contains("CoreLocation"))
        XCTAssertFalse(Self.allowed(for: "Presentation")!.contains("Device"))
        XCTAssertFalse(Self.allowed(for: "Presentation")!.contains("CoreLocation"))
        XCTAssertFalse(Self.allowed(for: "ThemeNight")!.contains("Application"))
        XCTAssertNil(Self.allowed(for: "Payments"))
    }
}
