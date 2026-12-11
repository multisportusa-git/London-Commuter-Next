import XCTest
import Foundation

/// Layer rules as a test (seconds). rk (10 Dec) ports v2.6's import allowlist (rule 3) to the three-package layout.
/// R-INT carries two from the v3.1 rehearsal set:
/// 1. `installAmbient` hands the screens their outside values (T6): only the scene root (`Packages/LCApp/Sources/AppScene/`)
///    calls it. Nothing else can write them: every member of the `AppAmbient` protocol is read-only, so the compiler refuses.
/// 2. No layer binds a Swift name to a C symbol (`@_silgen_name`, `@_cdecl`, `@_extern`): that skips every import rule.
/// 3. Each layer folder imports only the modules on its list (P2 S2, S3a): Domain/Application import Foundation,
///    Observation and each other only; no UI target imports a Device-layer target; no Device target imports SwiftUI (UIKit
///    only in the reviewed haptics file, W2). A folder with no list fails, so every new target gets a rule.
final class LayerRulesTests: XCTestCase {
    static let root = URL(fileURLWithPath: #filePath)            // <tree>/Tools/LayerRules/Tests/LayerRulesTests/x.swift
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent()

    /// Folders whose Swift files are shipped code (every package's Sources, and each program's one-file shell).
    static let codeFolders = ["Packages/LCCore/Sources", "Packages/LCApple/Sources", "Packages/LCApp/Sources", "App", "Watch", "Complications"]
    /// Source with comments and string literals blanked (a rule never matches text in either).
    static func code(_ source: String) -> String {
        var s = source
        for pattern in [#"/\*[\s\S]*?\*/"#, #"//[^\n]*"#, #"\"\"\"[\s\S]*?\"\"\""#, #"\"(?:\\.|[^\"\\\n])*\""#] {
            s = s.replacingOccurrences(of: pattern, with: " ", options: .regularExpression)
        }
        return s
    }

    static func swiftFiles(under dir: URL) -> [URL] {
        let skip: Set<String> = [".build", ".git", ".swiftpm", "DerivedData", "build"]
        guard let e = FileManager.default.enumerator(at: dir, includingPropertiesForKeys: nil) else { return [] }
        var out: [URL] = []
        for case let u as URL in e {
            if skip.contains(u.lastPathComponent) || u.pathExtension == "xcodeproj" { e.skipDescendants(); continue }
            if u.pathExtension == "swift" { out.append(u) }
        }
        return out.sorted { $0.path < $1.path }
    }
    static func codeFiles() -> [(rel: String, url: URL)] {
        codeFolders.flatMap { swiftFiles(under: root.appendingPathComponent($0)) }
            .map { (String($0.path.dropFirst(root.path.count + 1)), $0) }
    }

    /// The files naming `installAmbient` outside its declaration and the scene root (called or aliased: any mention).
    static func installers(_ files: [(rel: String, source: String)]) -> [String] {
        files.filter { $0.rel != "Packages/LCApp/Sources/AppFeature/AppAmbient.swift" && !$0.rel.hasPrefix("Packages/LCApp/Sources/AppScene/")
            && code($0.source).range(of: #"\binstallAmbient\b"#, options: .regularExpression) != nil }.map { "\($0.rel) names installAmbient" }
    }

    func testOnlyTheSceneRootInstallsAmbient() throws {
        let files = try Self.codeFiles().map { (rel: $0.rel, source: try String(contentsOf: $0.url, encoding: .utf8)) }
        XCTAssertGreaterThan(files.count, 300, "code folders not found under \(Self.root.path)")
        XCTAssertEqual(Self.installers(files), [])
        XCTAssertEqual(files.filter { $0.rel.hasPrefix("Packages/LCApp/Sources/AppScene/") && Self.code($0.source).contains("installAmbient(") }.count, 1)
    }

    func testPlantedInstallsAreCaught() {
        let x = "Packages/LCApp/Sources/AppFeature/X.swift"
        XCTAssertEqual(Self.installers([(x, "func f() { installAmbient(v) }")]), ["\(x) names installAmbient"])
        XCTAssertEqual(Self.installers([(x, "let g = installAmbient")]), ["\(x) names installAmbient"])
        XCTAssertEqual(Self.installers([(x, "let t = ambient.now() // installAmbient(v)")]), [])
        XCTAssertEqual(Self.installers([("Packages/LCApp/Sources/AppScene/S.swift", "installAmbient(v)")]), [])
    }

    static let linkerAttributes = ["@_silgen_name", "@_cdecl", "@_extern"]
    static func linkerAttributes(in source: String) -> [String] {
        let s = code(source)
        return linkerAttributes.filter { s.contains($0) }
    }

    func testNoLayerBindsANameToASymbol() throws {
        var breaches: [String] = []
        for (rel, url) in Self.codeFiles() {
            for a in Self.linkerAttributes(in: try String(contentsOf: url, encoding: .utf8)) { breaches.append("\(rel) uses \(a)") }
        }
        XCTAssertEqual(breaches, [], "linker attribute in a layer:\n" + breaches.joined(separator: "\n"))
    }

    func testPlantedLinkerAttributesAreCaught() {
        XCTAssertEqual(Self.linkerAttributes(in: "@_silgen_name(\"fopen\") func f()"), ["@_silgen_name"])
        XCTAssertEqual(Self.linkerAttributes(in: "@_cdecl(\"x\") public func g() {}"), ["@_cdecl"])
        XCTAssertEqual(Self.linkerAttributes(in: "@_extern(c, \"open\") func h()"), ["@_extern"])
        XCTAssertEqual(Self.linkerAttributes(in: "// @_silgen_name in a comment\nlet s = \"@_cdecl\""), [])
    }

    // MARK: rule 3, imports per layer folder (v2.6's allowlist, on LCCore / LCApple / LCApp + the three shells)

    static let core: Set<String> = ["Foundation", "Observation"]        // P2 S2 (+ each other, below)
    /// Core files that may import CoreGraphics, each reviewed (rk, 10 Dec; decision D-CG for P2 S2): geometry VALUES only
    /// (CGPoint/CGSize/CGRect/CGFloat and their Equatable conformances, which on macOS come only with CoreGraphics: removing
    /// the import fails the build, `FlowLayoutMath.Arrangement` loses Equatable). Members are held by the CORE closed world.
    static let coreCoreGraphicsFiles: [String: String] = [
        "Packages/LCCore/Sources/Domain/FlowLayoutMath.swift": "FlowRow wrap arithmetic (v4 CommuterCore, same import)",
        "Packages/LCCore/Sources/Application/Features/Root/OverlayHitPolicy.swift": "lock overlay hit rule on CGPoint/CGRect",
        "Packages/LCCore/Sources/Application/Features/Root/PillInsetPolicy.swift": "pill inset on CGRect/CGFloat",
        "Packages/LCCore/Sources/Application/Models/Map/MapLabelLayout.swift": "map label placement on CGPoint",
    ]
    /// The modules of the Device layer: no UI folder may import one.
    static let deviceTargets: Set<String> = ["Device", "WatchDevice", "AppDevice"]
    /// Shared by the UI folders (Presentation class, P2): SwiftUI and the core; each folder adds what it measured needs.
    static let ui: Set<String> = ["SwiftUI", "Foundation", "Observation", "Domain", "Application"]

    /// The only modules each layer folder may import. Measured on this tree (rk, 10 Dec), each set checked against P2's
    /// table; a folder not listed here has no rule and fails.
    static func allowed(for folder: String) -> Set<String>? {
        switch folder {
        // Core (LCCore)
        case "Domain": return core
        case "Application": return core.union(["Domain"])
        // Device class: adapters, never SwiftUI (UIKit: see deviceUIKitFiles)
        case "Device": return core.union(["Domain", "Application", "Dispatch", "os", "CoreLocation", "MetricKit", "StoreKit", "UserNotifications"])
        case "WatchDevice": return core.union(["Domain", "Application", "WatchConnectivity", "WidgetKit"])   // W1: timeline API
        case "AppDevice": return core.union(["Domain", "Application", "Device", "CoreLocation", "MapKit", "WatchConnectivity", "WeatherKit"])
        // UI class: views and view state, never a Device-layer target
        case "Presentation": return ui.union(["Combine", "CoreGraphics", "CoreText", "CoreLocation", "MapKit", "UIKit", "AppKit", "os"])
        case "BrandMark": return ["SwiftUI"]
        case "WatchPresentation": return ui.union(["WidgetKit", "BrandMark"])
        case "TokenSkins", "TemplateLine": return ui.union(["Presentation"])
        case "TemplateTraveler": return ui.union(["Presentation", "TokenSkins"])
        case _ where folder.hasPrefix("Theme"): return ui.union(["Presentation", "TokenSkins"])
        case "CommuterThemes": return ui.union(["Presentation"]).union(themeAndTemplateTargets())
        case "LookFeature": return ui.union(["Presentation", "CommuterThemes"])
        case "AppFeature": return ui.union(["Presentation", "CommuterThemes", "LookFeature", "BrandMark", "Combine", "CoreLocation",
                                            "MapKit", "QuartzCore", "UIKit"])
        // Shells: build the graph once (P2)
        case "Composition": return ui.union(["Presentation", "Device", "LookFeature"])
        case "AppScene": return ui.union(["Presentation", "Device", "AppDevice", "AppFeature", "CommuterThemes", "Composition",
                                          "LookFeature", "UIKit"])
        case "App": return ["SwiftUI", "AppScene"]
        case "Watch": return ["SwiftUI", "Domain", "Application", "WatchDevice", "WatchPresentation"]
        case "Complications": return ["SwiftUI", "WidgetKit", "WatchDevice", "WatchPresentation"]
        // Test-only helper package (LCTestSupport): no app product links it
        case "SourceTreeSupport": return ["Foundation"]
        default: return nil
        }
    }
    /// Device files that may import UIKit, each a reviewed decision (W2: the haptic generator, no view).
    static let deviceUIKitFiles: [String: String] = [
        "Packages/LCApple/Sources/Device/SystemTripAlerts.swift": "W2: UINotificationFeedbackGenerator (haptics), no view",
    ]

    static func themeAndTemplateTargets() -> Set<String> {
        let dir = root.appendingPathComponent("Packages/LCApple/Sources")
        let names = (try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? []
        return Set(names.filter { ($0.hasPrefix("Theme") || $0.hasPrefix("Template")) })
    }

    /// Module names a source file imports (any import form: `@testable`, `import struct X.Y`, `import UIKit.Sub`, mid-line),
    /// with comments and string literals removed first (v2.6, review m4). `#if` branches all count.
    static func imports(in source: String) -> [String] {
        let s = code(source)
        let re = try! NSRegularExpression(pattern:
            #"(?:^|[;{}\s])(?:@\w+(?:\([^)]*\))?\s+)*import\s+(?:(?:typealias|struct|class|enum|protocol|let|var|func)\s+)?([A-Za-z_][A-Za-z0-9_]*)"#)
        let ns = s as NSString
        return re.matches(in: s, range: NSRange(location: 0, length: ns.length)).map { ns.substring(with: $0.range(at: 1)) }
    }

    /// Every layer folder: (folder name, path from the tree root). Each package's Sources/<target>, plus the shells.
    static func layerFolders() -> [(String, String)] {
        var out: [(String, String)] = []
        let packages = root.appendingPathComponent("Packages")
        for pkg in ((try? FileManager.default.contentsOfDirectory(atPath: packages.path)) ?? []).sorted() where !pkg.hasPrefix(".") {
            let sources = "Packages/\(pkg)/Sources"
            for t in ((try? FileManager.default.contentsOfDirectory(atPath: root.appendingPathComponent(sources).path)) ?? []).sorted()
            where !t.hasPrefix(".") { out.append((t, "\(sources)/\(t)")) }
        }
        for shell in ["App", "Watch", "Complications"] { out.append((shell, shell)) }
        return out
    }

    static func importBreaches(folder: String, rel: String, source: String) -> [String] {
        guard let allowed = allowed(for: folder) else { return ["\(rel): folder \(folder) has no layer rule"] }
        return imports(in: source).filter { m in
            !allowed.contains(m) && m != folder                     // a file never needs its own module; see the self check
                && !(m == "UIKit" && deviceUIKitFiles[rel] != nil)
                && !(m == "CoreGraphics" && coreCoreGraphicsFiles[rel] != nil)
        }.map { "\(rel) imports \($0)" } + (imports(in: source).contains(folder) ? ["\(rel) imports its own module \(folder)"] : [])
    }

    func testEveryLayerImportsOnlyWhatItMay() throws {
        var breaches: [String] = [], files = 0
        let folders = Self.layerFolders()
        XCTAssertGreaterThanOrEqual(folders.count, 20, "layer folders not found under \(Self.root.path)")
        for (folder, path) in folders {
            for url in Self.swiftFiles(under: Self.root.appendingPathComponent(path)) {
                files += 1
                let rel = String(url.path.dropFirst(Self.root.path.count + 1))
                breaches += Self.importBreaches(folder: folder, rel: rel, source: try String(contentsOf: url, encoding: .utf8))
            }
        }
        XCTAssertGreaterThan(files, 300, "the rule read too few files")
        XCTAssertEqual(breaches, [], "layer import rule broken:\n" + breaches.joined(separator: "\n"))
    }

    /// Every Swift file sits in a folder that has a rule (v2.6 M1b): a new source folder fails until it is given one.
    func testEverySwiftFileHasALayer() throws {
        let known = ["Packages/LCCore/Sources/", "Packages/LCApple/Sources/", "Packages/LCApp/Sources/", "Packages/LCTestSupport/Sources/",
                     "Packages/LCCore/Tests/", "Packages/LCApple/Tests/", "App/", "Watch/", "Complications/", "Tools/LayerRules/", "StoreTests/"]
        let stray = Self.swiftFiles(under: Self.root).map { String($0.path.dropFirst(Self.root.path.count + 1)) }
            .filter { rel in !known.contains { rel.hasPrefix($0) } && !(rel.hasPrefix("Packages/") && rel.hasSuffix("/Package.swift")) }
        XCTAssertEqual(stray, [], "Swift files outside every layer folder")
    }

    /// The one class table (`Tools/layer_check/targets.txt`, read by the built-object check too): every target folder of every
    /// package has a line in it, so a new target fails here and in the closed world until it is given a class (v2.6 E43).
    static func classTable() -> Set<String> {
        let text = (try? String(contentsOf: root.appendingPathComponent("Tools/layer_check/targets.txt"), encoding: .utf8)) ?? ""
        return Set(text.split(separator: "\n").compactMap { line -> String? in
            let fields = line.split(separator: "#", maxSplits: 1, omittingEmptySubsequences: false).first?.split(separator: " ") ?? []
            return fields.count >= 2 ? String(fields[0]) : nil
        })
    }
    static func unclassifiedFolders(_ folders: [(String, String)], table: Set<String>) -> [String] {
        folders.filter { $0.1.hasPrefix("Packages/") && !table.contains($0.0) }.map { "\($0.1): target \($0.0) has no line in targets.txt" }
    }
    /// A program's shell folder is its one `@main` file (v2.6 E44): a second file, at any depth, fails.
    static func shellBreaches(_ counts: [String: [String]]) -> [String] {
        counts.sorted { $0.key < $1.key }.filter { $0.value.count != 1 }
            .map { "shell \($0.key) holds \($0.value.count) Swift files (\($0.value.joined(separator: ", "))); a shell is one @main file" }
    }

    func testEveryTargetHasAClassAndEveryShellIsOneFile() throws {
        let table = Self.classTable()
        XCTAssertGreaterThanOrEqual(table.count, 20, "targets.txt not read")
        XCTAssertEqual(Self.unclassifiedFolders(Self.layerFolders(), table: table), [])
        var counts: [String: [String]] = [:]
        for shell in ["App", "Watch", "Complications"] {
            counts[shell] = Self.swiftFiles(under: Self.root.appendingPathComponent(shell)).map { String($0.path.dropFirst(Self.root.path.count + 1)) }
        }
        XCTAssertEqual(Self.shellBreaches(counts), [])
    }

    func testPlantedTargetAndShellBreachesAreCaught() {
        XCTAssertEqual(Self.unclassifiedFolders([("ThemeProbe", "Packages/LCApple/Sources/ThemeProbe"), ("Domain", "Packages/LCCore/Sources/Domain")],
                                                table: ["Domain"]),
                       ["Packages/LCApple/Sources/ThemeProbe: target ThemeProbe has no line in targets.txt"])
        XCTAssertEqual(Self.shellBreaches(["App": ["App/LondonCommuterApp.swift", "App/Screens/X.swift"], "Watch": ["Watch/W.swift"]]),
                       ["shell App holds 2 Swift files (App/LondonCommuterApp.swift, App/Screens/X.swift); a shell is one @main file"])
    }

    /// Planted breaches: each must be caught (the rule is not passing by reading nothing); P2's lines hold in the lists.
    func testPlantedImportBreachesAreCaught() {
        XCTAssertEqual(Self.imports(in: "import CoreLocation\n@testable import Device\nimport struct SwiftUI.Color\n  import UIKit.UIGestureRecognizerSubclass"),
                       ["CoreLocation", "Device", "SwiftUI", "UIKit"])
        XCTAssertEqual(Self.imports(in: "let a = 1; import Foundation\n// import UIKit\nlet s = \"import Network\""), ["Foundation"])
        let d = "Packages/LCCore/Sources/Domain/X.swift"
        XCTAssertEqual(Self.importBreaches(folder: "Domain", rel: d, source: "import Foundation\nimport CoreGraphics"), ["\(d) imports CoreGraphics"])
        XCTAssertEqual(Self.importBreaches(folder: "Domain", rel: d, source: "import UIKit"), ["\(d) imports UIKit"])
        XCTAssertEqual(Self.importBreaches(folder: "Domain", rel: "Packages/LCCore/Sources/Domain/FlowLayoutMath.swift",
                                           source: "import CoreGraphics"), [])
        let a = "Packages/LCCore/Sources/Application/X.swift"
        XCTAssertEqual(Self.importBreaches(folder: "Application", rel: a, source: "import Application\nimport Domain"),
                       ["\(a) imports its own module Application"])
        XCTAssertEqual(Self.importBreaches(folder: "Application", rel: a, source: "import Observation\nimport Domain\nimport Foundation"), [])
        let p = "Packages/LCApple/Sources/Presentation/X.swift"
        XCTAssertEqual(Self.importBreaches(folder: "Presentation", rel: p, source: "import Device"), ["\(p) imports Device"])
        let dv = "Packages/LCApple/Sources/Device/X.swift"
        XCTAssertEqual(Self.importBreaches(folder: "Device", rel: dv, source: "import SwiftUI"), ["\(dv) imports SwiftUI"])
        XCTAssertEqual(Self.importBreaches(folder: "Device", rel: dv, source: "#if os(iOS)\nimport UIKit\n#endif"), ["\(dv) imports UIKit"])
        XCTAssertEqual(Self.importBreaches(folder: "Device", rel: "Packages/LCApple/Sources/Device/SystemTripAlerts.swift",
                                           source: "import UIKit"), [])
        XCTAssertEqual(Self.importBreaches(folder: "Payments", rel: "x", source: ""), ["x: folder Payments has no layer rule"])
        // P2's lines, on the lists themselves
        for c in ["Domain", "Application"] { XCTAssertTrue(Self.allowed(for: c)!.isSubset(of: Self.core.union(["Domain"]))) }
        for uiFolder in ["Presentation", "TokenSkins", "TemplateLine", "TemplateTraveler", "ThemeGrid", "ThemeConvoy",
                         "ThemeWayfinder", "CommuterThemes", "LookFeature",
                         "BrandMark", "WatchPresentation", "AppFeature"] {
            XCTAssertTrue(Self.allowed(for: uiFolder)!.isDisjoint(with: Self.deviceTargets), "\(uiFolder) may import a Device target")
        }
        for dev in Self.deviceTargets { XCTAssertFalse(Self.allowed(for: dev)!.contains("SwiftUI")); XCTAssertFalse(Self.allowed(for: dev)!.contains("UIKit")) }
    }
}
