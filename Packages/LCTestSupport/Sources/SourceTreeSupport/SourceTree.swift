import Foundation

/// LC Next source locator for v4's source-text checks (PREP rehearsal T6 re-point).
///
/// v4's checks opened files by `#filePath`-relative paths (`../LondonCommuter/X.swift`, `Sources/CommuterChassis/...`).
/// LC Next keeps v4's file names but moves files between layer targets, so a check names a file and this finds it:
/// - `url(_:)` finds one file by name (or by a path suffix such as `Map/ChassisMapHost.swift` when the name alone is
///   shared) across `Packages/*/Sources` and `App/`, and fails loudly when there is none or more than one.
/// - `layer(_:)` / `swiftFiles(in:)` give the real layer folders for directory scans.
public enum SourceTree {
    public struct Missing: Error, CustomStringConvertible {
        public let description: String
    }

    /// The LC Next tree root: the nearest folder above this file holding both `Packages/` and `App/`.
    public static let root: URL = {
        var dir = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        let fm = FileManager.default
        while dir.path != "/" {
            if fm.fileExists(atPath: dir.appendingPathComponent("Packages").path),
               fm.fileExists(atPath: dir.appendingPathComponent("App").path) { return dir }
            dir = dir.deletingLastPathComponent()
        }
        fatalError("SourceTree: no folder holding Packages/ and App/ above \(#filePath)")
    }()

    /// Every source root: each package's `Sources/<target>` folder, plus the app shell `App/`.
    public static let sourceRoots: [URL] = {
        let fm = FileManager.default
        let packages = root.appendingPathComponent("Packages")
        let names = ((try? fm.contentsOfDirectory(atPath: packages.path)) ?? []).sorted()
        var roots: [URL] = []
        // rk: LCTestSupport (this helper's own package) holds no app source, so no scan reads it.
        for p in names where p != "LCTestSupport" {
            let sources = packages.appendingPathComponent(p).appendingPathComponent("Sources")
            for t in ((try? fm.contentsOfDirectory(atPath: sources.path)) ?? []).sorted() where !t.hasPrefix(".") {
                roots.append(sources.appendingPathComponent(t))
            }
        }
        // Wireframe, the tests' reference theme (JB, 10 Dec), lives beside the tests; the scans that covered it still do.
        roots.append(packages.appendingPathComponent("LCApple/Tests/ThemeWireframe"))
        roots.append(root.appendingPathComponent("App"))
        // R-INT: the Watch app's and complication's one-file shells (v4 LondonCommuterWatch / LondonCommuterComplications)
        for shell in ["Watch", "Complications"] where fm.fileExists(atPath: root.appendingPathComponent(shell).path) {
            roots.append(root.appendingPathComponent(shell))
        }
        return roots
    }()

    /// The folder of one layer target (`Presentation`, `AppFeature`, `Application`, ...), `App` for the shell, or a
    /// folder inside one (`Application/AppTarget`).
    public static func layer(_ name: String) throws -> URL {
        let parts = name.split(separator: "/").map(String.init)
        guard let first = parts.first, var url = sourceRoots.first(where: { $0.lastPathComponent == first }) else {
            throw Missing(description: "SourceTree: no layer folder named \(name)")
        }
        for p in parts.dropFirst() { url.appendPathComponent(p) }
        guard FileManager.default.fileExists(atPath: url.path) else { throw Missing(description: "SourceTree: no folder \(name)") }
        return url
    }

    /// Where v4's app target (`ios/LondonCommuter/`) now lives: its views, its device code, its scene wiring, the shell,
    /// and the app-target state that moved into Application.
    public static let appTargetLayers = ["AppFeature", "AppDevice", "AppScene", "App", "Application/AppTarget"]

    /// Where each v4 folder's files went, measured on the port (folder level): the LC Next folders that hold them, and
    /// any folder inside those that came from elsewhere. Theme and template folders kept their names.
    public static let v4Folders: [String: (include: [String], exclude: [String])] = [
        "LondonCommuter": (appTargetLayers, []),
        "CommuterCore": (["Domain"], []),
        "CommuterData": (["Application/Data", "Device"], []),
        "CommuterChassis": (["Presentation", "Application/Models"], ["Presentation/Features"]),
        "CommuterFeatures": (["Application/Features", "Presentation/Features", "LookFeature", "Composition"], []),
    ]

    /// The Swift files of v4 folder `name` (`CommuterChassis`, `ThemeGrid`, `LondonCommuter`, ...) as LC Next files.
    public static func swiftFiles(fromV4 name: String) throws -> [URL] {
        let map = v4Folders[name] ?? ([name], [])
        let excluded = try map.exclude.map { try layer($0).standardizedFileURL.path + "/" }
        return try swiftFiles(in: map.include).filter { u in !excluded.contains { u.path.hasPrefix($0) } }
    }

    /// v4's app target folder, as LC Next files.
    public static func appTargetSwiftFiles() throws -> [URL] { try swiftFiles(in: appTargetLayers) }

    /// v4's `CommuterKit/Sources` (every package layer), as LC Next files: every source file outside the app target layers.
    public static func kitSwiftFiles() throws -> [URL] {
        let app = try appTargetLayers.map { try layer($0).standardizedFileURL.path + "/" }
        return try swiftFiles().filter { u in !app.contains { u.path.hasPrefix($0) } }
    }

    /// Every file (any extension) under the given folders, skipping hidden folders.
    public static func files(under roots: [URL]) -> [URL] {
        var out: [URL] = []
        for r in roots {
            guard let walker = FileManager.default.enumerator(at: r, includingPropertiesForKeys: nil,
                                                              options: [.skipsHiddenFiles]) else { continue }
            for case let u as URL in walker where !u.hasDirectoryPath { out.append(u.standardizedFileURL) }
        }
        return out
    }

    /// Every Swift file in the named layers (all layers and the app shell when empty).
    public static func swiftFiles(in layers: [String] = []) throws -> [URL] {
        let roots = layers.isEmpty ? sourceRoots : try layers.map(layer)
        return files(under: roots).filter { $0.pathExtension == "swift" }
    }

    /// The one file whose path ends with `/<nameOrSuffix>`; throws when none or several match.
    public static func url(_ nameOrSuffix: String) throws -> URL {
        let hits = files(under: sourceRoots).filter { $0.path.hasSuffix("/" + nameOrSuffix) }
        guard hits.count == 1 else {
            let list = hits.map { relative($0) }.joined(separator: ", ")
            throw Missing(description: hits.isEmpty ? "SourceTree: no file \(nameOrSuffix) in LC Next sources"
                                                    : "SourceTree: \(nameOrSuffix) is ambiguous: \(list)")
        }
        return hits[0]
    }

    /// v4 files the port split across layers: a check that named the v4 file reads every part (in this order), so it
    /// finds its text wherever the split put it. Measured on the port by reading the code, one entry per split.
    public static let v4Splits: [String: [String]] = [
        // v4's @main app struct: the shell, the scene and its graph, the root view (its modifiers and onChange hooks).
        "LondonCommuterApp.swift": ["App/LondonCommuterApp.swift", "AppScene/LondonCommuterScene.swift",
                                    "AppScene/AppServicesApp.swift", "AppFeature/AppRootView.swift"],
        // v4's RideRecorder.swift: the file writer (device) and RideRecorder state + TripRideRecording owner (Application).
        "RideRecorder.swift": ["AppDevice/RideRecorder.swift", "Application/AppTarget/RideRecording.swift"],
        // v4's AppSettings.swift: the stored settings (Application), their words and the fonts' faces (the views).
        "AppSettings.swift": ["Application/AppTarget/AppSettings.swift", "AppFeature/SettingsWords.swift"],
        // v4's CommuterFeatures/Trip/LocationSource.swift: the protocol and policy (Application), the CoreLocation source (Device).
        "LocationSource.swift": ["Application/Features/Trip/LocationSource.swift", "Device/SystemLocationSource.swift"],
    ]

    /// The text of one file found by name (`url(_:)`), or of every part of a v4 file the port split (`v4Splits`).
    public static func read(_ nameOrSuffix: String) throws -> String {
        if let parts = v4Splits[nameOrSuffix] {
            return try parts.map { try String(contentsOf: url($0), encoding: .utf8) }.joined(separator: "\n")
        }
        return try String(contentsOf: url(nameOrSuffix), encoding: .utf8)
    }

    /// Path from the package's `Sources/` (`TemplateLine/LineBoardScreen.swift`), as v4's kit-relative paths read.
    public static func targetRelative(_ url: URL) -> String {
        let p = url.standardizedFileURL.path
        guard let r = p.range(of: "/Sources/", options: .backwards) ?? p.range(of: "/LCApple/Tests/") else { return relative(url) }
        return String(p[r.upperBound...])
    }

    /// Path from the tree root, for messages.
    public static func relative(_ url: URL) -> String {
        let r = root.standardizedFileURL.path + "/"
        let p = url.standardizedFileURL.path
        return p.hasPrefix(r) ? String(p.dropFirst(r.count)) : p
    }
}

// rk (10 Dec): one package folder (`LCApple`), for scans that cover a package's whole `Sources/` (v4's kit-wide scans) and
// for its `.build` output folders, so no suite locates anything from its own file path.
extension SourceTree {
    public static func package(_ name: String) -> URL { root.appendingPathComponent("Packages").appendingPathComponent(name) }
}
