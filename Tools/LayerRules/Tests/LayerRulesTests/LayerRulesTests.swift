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
    /// Comments and string literals in one pattern, read left to right: whichever starts first owns its text, so `"https://x"`
    /// opens no comment and a quote in a comment opens no string.
    static let commentOrString = try! NSRegularExpression(pattern:
        ##"/\*[\s\S]*?\*/|//[^\n]*|(#+)"[\s\S]*?"\1|"""[\s\S]*?"""|"(?:\\.|[^"\\\n])*""##)
    /// Source with comments and string literals blanked (a rule never matches text in either).
    static func code(_ source: String) -> String {
        commentOrString.stringByReplacingMatches(in: source, range: NSRange(source.startIndex..., in: source), withTemplate: " ")
    }
    /// The string literals of a source.
    static func strings(_ source: String) -> [String] {
        commentOrString.matches(in: source, range: NSRange(source.startIndex..., in: source))
            .map { (source as NSString).substring(with: $0.range) }.filter { !$0.hasPrefix("/") }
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

    /// N3 (v3.3 review): the root wires; it draws nothing. A View written there could call a port the root holds, which no view may.
    static let rootFolders = ["Packages/LCApp/Sources/AppScene/", "Packages/LCApple/Sources/Composition/"]
    static func rootViews(_ files: [(rel: String, source: String)]) -> [String] {
        files.filter { f in rootFolders.contains { f.rel.hasPrefix($0) } && code(f.source).range(of: #"\bsome\s+View\b|:\s*(?:[\w.]+\s*,\s*)*(?:SwiftUI\.)?View\b"#, options: .regularExpression) != nil }
            .map { "\($0.rel) defines a view in the root" }
    }

    func testTheRootDefinesNoView() throws {
        let files = try Self.codeFiles().map { (rel: $0.rel, source: try String(contentsOf: $0.url, encoding: .utf8)) }
        XCTAssertGreaterThan(files.filter { f in Self.rootFolders.contains { f.rel.hasPrefix($0) } }.count, 3, "root folders not found")
        XCTAssertEqual(Self.rootViews(files), [])
    }

    func testPlantedRootViewsAreCaught() {
        let s = "Packages/LCApp/Sources/AppScene/X.swift", c = "Packages/LCApple/Sources/Composition/Y.swift"
        XCTAssertEqual(Self.rootViews([(s, "struct X: View { var body: some View { Text(\"a\") } }")]), ["\(s) defines a view in the root"])
        XCTAssertEqual(Self.rootViews([(c, "struct Y: Equatable, SwiftUI.View { var body: Never }")]), ["\(c) defines a view in the root"])
        XCTAssertEqual(Self.rootViews([(s, "func make() -> some View { EmptyView() }")]), ["\(s) defines a view in the root"])
        XCTAssertEqual(Self.rootViews([(s, "var body: some Scene { WindowGroup { AppRootView() } } // some View")]), [])
        XCTAssertEqual(Self.rootViews([("Packages/LCApp/Sources/AppFeature/Z.swift", "struct Z: View {}")]), [])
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

    // MARK: the core keeps no global that can be set: an answer of Domain or Application comes from what it is handed

    static let coreFolders = ["Packages/LCCore/Sources/Domain/", "Packages/LCCore/Sources/Application/"]
    /// A `var` with the words before it on its declaration, its name and type, and what follows them (`{` and its first word, or anything else).
    static let varDeclaration = try! NSRegularExpression(pattern:
        #"\b((?:(?:static|class|final|override|public|package|internal|private|fileprivate|nonisolated|unowned|weak)(?:\s*\(\s*\w+\s*\))?\s+)*)var\s+(\w+|\([^)]*\))\s*(?::[^={}\n]*)?(\{\s*\w*)?"#)
    /// The `static`/`class` and file-level variables of a source that hold a value (computed ones hold none; `willSet`/`didSet` watch one that does).
    static func settableGlobals(in source: String) -> [String] {
        let s = code(source) as NSString; var depth = 0, at = 0, found: [String] = []
        for m in varDeclaration.matches(in: s as String, range: NSRange(location: 0, length: s.length)) {
            for c in s.substring(with: NSRange(location: at, length: m.range.location - at)).utf16 {
                if c == 123 || c == 40 { depth += 1 } else if c == 125 || c == 41 { depth -= 1 }
            }
            at = m.range.location
            let words = s.substring(with: m.range(at: 1)).split(whereSeparator: \.isWhitespace)
            guard depth == 0 || words.contains("static") || words.contains("class") else { continue }
            let body = m.range(at: 3).location == NSNotFound ? nil : s.substring(with: m.range(at: 3))
            if let body, !body.hasSuffix("willSet"), !body.hasSuffix("didSet") { continue }
            found.append(s.substring(with: m.range(at: 2)))
        }
        return found
    }

    func testTheCoreHasNoSettableGlobal() throws {
        var breaches: [String] = [], seen = 0
        for (rel, url) in Self.codeFiles() where Self.coreFolders.contains(where: { rel.hasPrefix($0) }) {
            seen += 1
            for v in Self.settableGlobals(in: try String(contentsOf: url, encoding: .utf8)) { breaches.append("\(rel) keeps a settable global: \(v)") }
        }
        XCTAssertGreaterThan(seen, 50, "the core's files are not where this rule looks")
        XCTAssertEqual(breaches, [], "hand the value in instead:\n" + breaches.joined(separator: "\n"))
    }

    func testPlantedSettableGlobalsAreCaught() {
        for (planted, name) in ["struct T { nonisolated(unsafe) public static var table: [String: Int] = [:] }": "table", "enum E { static var n = 0 }": "n",
                                "final class C { private(set) static var last: Date? }": "last", "var now: () -> Date = { Date() }": "now",
                                "import Foundation\n@MainActor public var held: Int?\nstruct S { }": "held", "struct S { }\nnonisolated(unsafe) var x = 1": "x",
                                "enum E { static var n: Int = 0 { didSet { f() } } }": "n", "enum E { static var n: Int? { didSet { f() } } }": "n",
                                "enum E { public\n static\n var split: Int = 0 }": "split", "extension T { @MainActor static var shared = T() }": "shared"] {
            XCTAssertEqual(Self.settableGlobals(in: planted), [name], planted)
        }
        for fine in ["enum E { static var n: Int { 0 } }", "enum E { static var n: [String: Int] { get { [:] } } }", "var zone: String { \"x\" }",
                     "enum E { static let n = 0 }", "struct S { var n = 0; func f() { var m = 1; m += n } }", "protocol P { static var name: String { get } }",
                     "func f(x: Int) { if var y = g(x) { y += 1 } }", "// static var n = 0\nlet s = \"static var n = 0\"", "let a = 1\nfunc f() { var b = a }"] {
            XCTAssertEqual(Self.settableGlobals(in: fine), [], fine)
        }
    }

    // MARK: links and ports: what a view can do with no name for the built-object check to see

    /// A link written in words (`[x](https://...)`, `<https://...>`, `[x]: https://...`): a `Text` made from a literal opens it on a tap.
    /// Judged in every layer: the generated copy table is a source file, so a word of the catalogue cannot carry one either.
    static func links(in source: String) -> [String] {
        strings(source).filter { $0.range(of: #"\]\(|<[A-Za-z][A-Za-z0-9+.-]*:|\]:\s*\S+:"#, options: .regularExpression) != nil }
    }
    func testNoWordsCarryALink() throws {
        let breaches = try Self.codeFiles().flatMap { f in try Self.links(in: String(contentsOf: f.url, encoding: .utf8)).map { "\(f.rel) uses a link in its words: \($0)" } }
        XCTAssertEqual(breaches, [], "a link goes through ambient.openURL:\n" + breaches.joined(separator: "\n"))
    }
    func testPlantedLinksAreCaught() {
        for s in [#"Text("Read our [privacy page](https://example.com/privacy) first.")"#, #"Text("See <https://example.com>")"#, #"Text("""\n[a][1]\n[1]: https://x\n""")"#,
                  #"Text("[a](\(url))")"#, ##"Text(#"[a](tel:1)"#)"##, #"    "about.privacy": "Our [page](https://x)","#] { XCTAssertEqual(Self.links(in: s).count, 1, s) }
        for s in ["let a = rows[0](x) // [x](https://y)", #"URL(string: "https://example.com")"#, #"Text("Stops [A] (north) <b>")"#] { XCTAssertEqual(Self.links(in: s), [], s) }
    }

    /// No file of a ui target names a port (targets.txt): not held, not passed, not declared. The built-object check refuses the
    /// names a compiled view uses, but a call through a protocol's own member (`ambient.broker.search(...)`) may leave none.
    static func portNames(in source: String, table: [String: String]) -> [String] {
        let ports = table.filter { $0.value == "port" }.keys.map { $0.split(separator: ".").last! }.sorted().joined(separator: "|"), s = code(source) as NSString
        let found = try! NSRegularExpression(pattern: "\\b(\(ports))\\b").matches(in: s as String, range: NSRange(location: 0, length: s.length))
        return Set(found.map { s.substring(with: $0.range) }).sorted()
    }
    func testNoViewNamesAPort() throws {
        let table = Self.classTable(); var breaches: [String] = []
        for (folder, path) in Self.layerFolders() where table[folder] == "ui" {
            for url in Self.swiftFiles(under: Self.root.appendingPathComponent(path)) {
                let rel = String(url.path.dropFirst(Self.root.path.count + 1))
                breaches += Self.portNames(in: try String(contentsOf: url, encoding: .utf8), table: table).map { "\(rel) uses port \($0)" }
            }
        }
        XCTAssertEqual(breaches, [], "a port in a view (a store of Application asks it):\n" + breaches.joined(separator: "\n"))
    }
    /// A protocol of Application is a port or is given to views: one with no line in the table fails, so a new port cannot pass unseen.
    static func unlistedProtocols(_ source: String, table: [String: String]) -> [String] {
        let s = code(source) as NSString
        return try! NSRegularExpression(pattern: #"\bpublic\s+protocol\s+(\w+)"#).matches(in: s as String, range: NSRange(location: 0, length: s.length))
            .map { s.substring(with: $0.range(at: 1)) }.filter { !["port", "given"].contains(table["Application.\($0)"]) }
    }
    func testEveryApplicationProtocolIsAPortOrGiven() throws {
        let files = Self.swiftFiles(under: Self.root.appendingPathComponent("Packages/LCCore/Sources/Application")), table = Self.classTable()
        XCTAssertEqual(try files.flatMap { Self.unlistedProtocols(try String(contentsOf: $0, encoding: .utf8), table: table) }, [], "no line in targets.txt")
    }
    func testPlantedPortsAreCaught() {
        let table = ["Application.Purchases": "port", "Application.Trip": "given"]
        XCTAssertEqual(Self.portNames(in: "let shop: any Purchases", table: table), ["Purchases"])
        XCTAssertEqual(Self.portNames(in: "protocol Out { var shop: any Application.Purchases { get } }; func f<P: Purchases>(_ p: P) {}", table: table), ["Purchases"])
        XCTAssertEqual(Self.portNames(in: "let t: any Trip // Purchases\nlet myPurchasesRow = \"Purchases\"", table: table), [])
        XCTAssertEqual(Self.unlistedProtocols("@MainActor\npublic protocol Radio: Sendable {}\npublic protocol Trip {}", table: table), ["Radio"])
    }

    /// N4 (v3.3 review m1): a view is given stores of Application, so none of them may hand a port on: no public member of Application
    /// has, returns or renames a port type (`public let standard: any KeyValueStore`, then `ambient.stores.standard.set(...)` in a view,
    /// names no port there). Taking one, in an initialiser or a parameter, is how the root hands it over. Members of a public protocol
    /// and of a public extension are public with no word of their own. Two forms hand one on with no port in the member's own type (v3.4 review):
    /// a value left to inference (`public lazy var standard = inner`), and a function that lends it to a closure of the caller's.
    static func handedOutPorts(in source: String, table: [String: String]) -> [String] {
        let s = code(source) as NSString, all = NSRange(location: 0, length: s.length)
        func matches(_ pattern: String, _ range: NSRange) -> [NSTextCheckingResult] { try! NSRegularExpression(pattern: pattern).matches(in: s as String, range: range) }
        /// A member's name and what it gives: after the `:` of a value, the `->` of a function or subscript, the `=` of an alias.
        let type = #"((?:[^\n{}=]|\n(?=\s*(?:&|->|[.,)\]>])))*)"#
        let arguments = #"(?:<[^{}()]*>)?\s*\((?:[^()]|\((?:[^()]|\([^()]*\))*\))*\)[^{}=;\n]*?->\s*"#
        let member = [#"(?:let|var)\s+(\w+)\s*:\s*"# + type, #"func\s+(\w+)"# + arguments + type, #"(subscript)"# + arguments + type, #"typealias\s+(\w+)[^=\n]*=\s*([^\n;]*)"#]
        let modifiers = #"\b(?:public|open)\b(?!\()(?:[ \t\n]+(?:@?\w+(?:\([^)]*\))?))*?[ \t\n]+"#
        var found = member.flatMap { matches(modifiers + $0, all) }
        for open in matches(#"\bpublic\s+(?:protocol|extension)\b[^{]*\{"#, all) {
            var depth = 1, end = open.range.upperBound
            while end < s.length, depth > 0 { let c = s.character(at: end); depth += c == 0x7B ? 1 : c == 0x7D ? -1 : 0; end += 1 }
            found += member.flatMap { matches(#"(?<![\w.])"# + $0, NSRange(location: open.range.upperBound, length: end - open.range.upperBound)) }
        }
        found = found.filter { !portNames(in: s.substring(with: $0.range(at: 2)), table: table).isEmpty }
        /// The names this file gives to something of a port type, and the public values made from one of them with no type written.
        let held = Set(matches(#"\b(\w+)\s*:\s*([^,={}\n]*)"#, all).filter { !portNames(in: s.substring(with: $0.range(at: 2)), table: table).isEmpty }.map { s.substring(with: $0.range(at: 1)) })
        found += matches(modifiers + #"(?:let|var)\s+(\w+)[ \t]*=[ \t]*([^\n;]*)"#, all).filter { m in
            held.contains { matches(#"\b\#($0)\b(?!\s*[?!]?\.)"#, m.range(at: 2)).isEmpty == false }   // the port itself, not what it answered
        }
        /// A closure parameter that is given a port: its own parameter list names one, and an arrow follows.
        let lends = #"\(((?:[^()]|\([^()]*\))*)\)\s*(?:async\s*)?(?:throws(?:\([^)]*\))?\s*)?->"#
        found += matches(modifiers + #"func\s+(\w+)(?:<[^{}()]*>)?\s*\(((?:[^()]|\((?:[^()]|\([^()]*\))*\))*)\)"#, all).filter { m in
            matches(lends, m.range(at: 2)).contains { !portNames(in: s.substring(with: $0.range(at: 1)), table: table).isEmpty }
        }
        return Set(found.map { "\(s.substring(with: $0.range(at: 1))): \(s.substring(with: $0.range(at: 2)).trimmingCharacters(in: .whitespacesAndNewlines))" }).sorted()
    }
    func testNoPublicMemberOfApplicationHandsOutAPort() throws {
        let files = Self.swiftFiles(under: Self.root.appendingPathComponent("Packages/LCCore/Sources/Application")), table = Self.classTable()
        XCTAssertGreaterThan(files.count, 100, "Application not found")
        XCTAssertEqual(try files.flatMap { f in try Self.handedOutPorts(in: String(contentsOf: f, encoding: .utf8), table: table).map { "\(f.lastPathComponent) hands out \($0)" } }, [],
                       "a view can reach a port through this; keep it private and give the store a function that says what the rider did")
    }
    func testPlantedHandedOutPortsAreCaught() {
        let table = ["Application.KeyValueStore": "port", "Application.BrokerAPI": "port", "Application.Trip": "given"]
        for (s, name) in ["public final class S { public let standard: any KeyValueStore }": "standard", "@MainActor public private(set) var b: (any BrokerAPI)?": "b",
                          "public static var all: [String: any KeyValueStore] { [:] }": "all", "public func store(for key: String) -> any KeyValueStore { s }": "store",
                          "public func make(_ f: (Int) -> Int) async throws -> (any BrokerAPI, Int) { x }": "make", "public typealias Saved = any KeyValueStore": "Saved",
                          "public protocol Given { var name: String { get }\n var store: any KeyValueStore { get } }": "store",
                          "public extension S {\n func ask() -> some BrokerAPI { b }\n}": "ask", "public subscript(i: Int) -> any BrokerAPI { b }": "subscript",
                          "public var reset: @MainActor (any KeyValueStore) -> Void": "reset",
                          "private let inner: any KeyValueStore\n public lazy var standard = inner": "standard",
                          "init(b: (any BrokerAPI)?) { broker = b }\n public static let held = Box(b)": "held",
                          "public func with<T>(_ body: (any KeyValueStore) -> T) -> T { body(inner) }": "with",
                          "public func lend(_ n: Int, to use: @escaping @Sendable (Int, any BrokerAPI) async throws -> Void) {}": "lend"] {
            XCTAssertEqual(Self.handedOutPorts(in: s, table: table).map { String($0.prefix(while: { $0 != ":" })) }, [name], s)
        }
        for s in ["public final class S { let standard: any KeyValueStore\n public let n: Int\n private var b: any BrokerAPI }", "public init(store: any KeyValueStore, b: any BrokerAPI) {}",
                  "public func show(_ t: any Trip, in store: any KeyValueStore) -> Bool { true }", "public struct Fake: BrokerAPI { public let calls: Int }",
                  "// public let standard: any KeyValueStore", "let inner: any KeyValueStore\n public var count = 0\n public let name = \"inner\"",
                  "let inner: any KeyValueStore\n public lazy var total = inner.double(forKey: k)",
                  "public func sort(by less: (Int, Int) -> Bool, in store: any KeyValueStore) {}", "public init(make: () -> any KeyValueStore) {}", "public var n: Int { (store as any KeyValueStore).n }", "public extension S { func go() { let s: Int = f() } }"] {
            XCTAssertEqual(Self.handedOutPorts(in: s, table: table), [], s)
        }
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
        case "LookFeature": return ui.union(["Presentation", "CommuterThemes", "Combine"])   // ObservableObject (LookPickerModel): Combine's, written out since MemberImportVisibility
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
            #"(?:^|[;{}\s])(?:@\w+(?:\([^)]*\))?\s+)*import\s+(?:(?:typealias|struct|class|enum|protocol|let|var|func)\s+)?`?([A-Za-z_][A-Za-z0-9_]*)"#)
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
                     "Packages/LCCore/Tests/", "Packages/LCApple/Tests/", "Packages/LCApp/Tests/", "App/", "Watch/", "Complications/", "Tools/LayerRules/", "StoreTests/"]
        let stray = Self.swiftFiles(under: Self.root).map { String($0.path.dropFirst(Self.root.path.count + 1)) }
            .filter { rel in !known.contains { rel.hasPrefix($0) } && !(rel.hasPrefix("Packages/") && rel.hasSuffix("/Package.swift")) }
        XCTAssertEqual(stray, [], "Swift files outside every layer folder")
    }

    /// The one class table (`Tools/layer_check/targets.txt`, read by the built-object check too): every target folder of every
    /// package has a line in it, so a new target fails here and in the closed world until it is given a class (v2.6 E43).
    static func classTable() -> [String: String] {
        let text = (try? String(contentsOf: root.appendingPathComponent("Tools/layer_check/targets.txt"), encoding: .utf8)) ?? ""
        return Dictionary(text.split(separator: "\n").compactMap { line -> (String, String)? in
            let fields = line.split(separator: "#", maxSplits: 1, omittingEmptySubsequences: false).first?.split(separator: " ") ?? []
            return fields.count >= 2 ? (String(fields[0]), String(fields[1])) : nil
        }, uniquingKeysWith: { first, _ in first })
    }
    static func unclassifiedFolders(_ folders: [(String, String)], table: [String: String]) -> [String] {
        folders.filter { $0.1.hasPrefix("Packages/") && table[$0.0] == nil }.map { "\($0.1): target \($0.0) has no line in targets.txt" }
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
                                                table: ["Domain": "core"]),
                       ["Packages/LCApple/Sources/ThemeProbe: target ThemeProbe has no line in targets.txt"])
        XCTAssertEqual(Self.shellBreaches(["App": ["App/LondonCommuterApp.swift", "App/Screens/X.swift"], "Watch": ["Watch/W.swift"]]),
                       ["shell App holds 2 Swift files (App/LondonCommuterApp.swift, App/Screens/X.swift); a shell is one @main file"])
    }

    /// A file sees a module's members only if it imports that module (SE-0444, `MemberImportVisibility`). Without it one file's
    /// import reaches the members of every file of its target: on 11 Dec a view file that imported Device silently moved another
    /// view's `Coordinate.cl` from Presentation's to Device's (probes.py, no-stray-refusal). Every target of every package says so.
    static func targetsWithoutMemberVisibility(_ manifest: String, package: String) -> [String] {
        let call = try! NSRegularExpression(pattern: #"\.(?:target|testTarget|executableTarget)\(\s*name:\s*"([^"]+)"((?:[^()]|\((?:[^()]|\([^()]*\))*\))*)\)"#)
        let ns = manifest as NSString
        return call.matches(in: manifest, range: NSRange(location: 0, length: ns.length)).compactMap { m in
            ns.substring(with: m.range(at: 2)).contains(#".enableUpcomingFeature("MemberImportVisibility")"#) ? nil
                : "\(package)/Package.swift: target \(ns.substring(with: m.range(at: 1))) does not enable MemberImportVisibility"
        }
    }

    func testEveryTargetSeesOnlyTheMembersItImports() throws {
        var checked = 0, breaches: [String] = []
        for package in ["LCCore", "LCApple", "LCApp", "LCTestSupport"] {
            let manifest = try String(contentsOf: Self.root.appendingPathComponent("Packages/\(package)/Package.swift"), encoding: .utf8)
            checked += manifest.components(separatedBy: "name:").count - 1
            breaches += Self.targetsWithoutMemberVisibility(manifest, package: package)
        }
        XCTAssertGreaterThanOrEqual(checked, 25, "the manifests were not read")
        XCTAssertEqual(breaches, [])
    }

    func testPlantedTargetWithoutMemberVisibilityIsCaught() {
        let m = #"""
        .target(name: "A", dependencies: ["B"], swiftSettings: [.enableUpcomingFeature("MemberImportVisibility"), .swiftLanguageMode(.v5)]),
        .target(name: "ThemeNew", dependencies: ui + ["TokenSkins"], resources: [.process("Fonts")]),
        .testTarget(name: "T", dependencies: [.product(name: "X", package: "Y")], swiftSettings: [.swiftLanguageMode(.v5)])
        """#
        XCTAssertEqual(Self.targetsWithoutMemberVisibility(m, package: "P"),
                       ["P/Package.swift: target ThemeNew does not enable MemberImportVisibility", "P/Package.swift: target T does not enable MemberImportVisibility"])
    }

    /// Planted breaches: each must be caught (the rule is not passing by reading nothing); P2's lines hold in the lists.
    func testPlantedImportBreachesAreCaught() {
        XCTAssertEqual(Self.imports(in: "import CoreLocation\n@testable import Device\nimport struct SwiftUI.Color\n  import UIKit.UIGestureRecognizerSubclass"),
                       ["CoreLocation", "Device", "SwiftUI", "UIKit"])
        XCTAssertEqual(Self.imports(in: "let a = 1; import Foundation\n// import UIKit\nlet s = \"import Network\""), ["Foundation"])
        XCTAssertEqual(Self.imports(in: "import `Device`\nimport struct `Device`.Clock\nlet s = \"https://x\"; import Network /* \" */\nimport UIKit"),
                       ["Device", "Device", "Network", "UIKit"])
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
