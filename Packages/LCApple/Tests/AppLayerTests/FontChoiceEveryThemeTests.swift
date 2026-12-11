@testable import Presentation
@testable import Application
@testable import CommuterThemes
import CoreText
import Foundation
import SwiftUI
import Testing
import TestSupport

// Fonts on every theme (owner, 11 Dec): "all themes should allow for font selection; you have the theme default font or choose a
// different font". The first row (stored value still `system`) reads "Theme default"; each of the other faces replaces every type
// role of every theme. The names are read from the app's own list, so a face added there is judged here.

@Suite("Fonts: theme default or a chosen face, in every theme")
@MainActor
struct FontChoiceEveryThemeTests {
    /// iOS's own fonts, so the app bundles no file for them. `builtInIsOnIOS` reads each from the font files of the iOS simulator
    /// runtimes on the Mac that runs it. A name that is neither here nor a bundled file is no font on the phone: the row would draw
    /// the system face under another name, as "Arial Narrow" did until 11 Dec (the Mac has that font, the phone never had).
    private static let builtIn: Set<String> = ["ArialMT", "Arial-BoldMT", "CourierNewPSMT", "CourierNewPS-BoldMT", "AvenirNextCondensed-Regular",
                                               "AvenirNextCondensed-DemiBold"]

    /// The PostScript names in the font files of each iOS simulator runtime mounted on this Mac, by runtime.
    private nonisolated static let runtimeFaces: [String: Set<String>] = {
        let fm = FileManager.default, volumes = URL(fileURLWithPath: "/Library/Developer/CoreSimulator/Volumes")
        var out: [String: Set<String>] = [:]
        for volume in (try? fm.contentsOfDirectory(at: volumes, includingPropertiesForKeys: nil)) ?? [] where volume.lastPathComponent.hasPrefix("iOS") {
            let runtimes = volume.appendingPathComponent("Library/Developer/CoreSimulator/Profiles/Runtimes")
            for runtime in (try? fm.contentsOfDirectory(at: runtimes, includingPropertiesForKeys: nil)) ?? [] {
                let fonts = runtime.appendingPathComponent("Contents/Resources/RuntimeRoot/System/Library/Fonts")
                var names: Set<String> = []
                guard let files = fm.enumerator(at: fonts, includingPropertiesForKeys: nil) else { continue }
                for case let file as URL in files where ["ttf", "ttc", "otf"].contains(file.pathExtension.lowercased()) {
                    for d in (CTFontManagerCreateFontDescriptorsFromURL(file as CFURL) as? [CTFontDescriptor]) ?? [] {
                        if let n = CTFontDescriptorCopyAttribute(d, kCTFontNameAttribute) as? String { names.insert(n) }
                    }
                }
                if !names.isEmpty { out[runtime.deletingPathExtension().lastPathComponent] = names }
            }
        }
        return out
    }()

    /// (case, PostScript name) pairs of one of `AppFont`'s tables.
    private static func table(_ name: String) throws -> [(String, String)] {
        let s = try SourceTree.read("AppSettings.swift")
        let body = s.components(separatedBy: "fileprivate var \(name): String {")[1].components(separatedBy: "\n    }\n")[0]
        return body.matches(of: #/case \.(\w+): return "([^"]+)"/#).map { (String($0.1), String($0.2)) }
    }

    /// The app's bundled files, registered as Info.plist's UIAppFonts does on the phone.
    private static let bundled: Set<String> = {
        let folder = SourceTree.package("LCApple").deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("AppResources/Fonts")
        let files = ((try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []).filter { $0.pathExtension == "ttf" }
        return Set(files.compactMap { url in
            CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil)
            return (CTFontManagerCreateFontDescriptorsFromURL(url as CFURL) as? [CTFontDescriptor])?.first
                .flatMap { CTFontDescriptorCopyAttribute($0, kCTFontNameAttribute) as? String }
        })
    }()

    @Test("every row of the font list draws a real face: a file the app bundles or a font of iOS, in both weights")
    func facesExist() throws {
        let regular = try Self.table("regularPostScriptName"), heavy = try Self.table("emphasizedPostScriptName")
        #expect(regular.count == 12 && heavy.count == 12, "\(regular.count), \(heavy.count)")
        for (name, face) in regular + heavy {
            #expect(Self.bundled.contains(face) || Self.builtIn.contains(face), "\(name): \(face) is no file of the app and no font of iOS: the row draws the system face")
        }
        let plist = try String(contentsOf: SourceTree.package("LCApple").deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("App/Info.plist"), encoding: .utf8)
        #expect(plist.components(separatedBy: ".ttf</string>").count - 1 == Self.bundled.count, "every bundled file is in UIAppFonts")
    }

    @Test("the fonts called iOS's own are in every iOS simulator runtime on this Mac",
          .enabled(if: !runtimeFaces.isEmpty, "no iOS simulator runtime is mounted on this Mac: not checked here"))
    func builtInIsOnIOS() {
        for (runtime, faces) in Self.runtimeFaces {
            for face in Self.builtIn { #expect(faces.contains(face), "\(face) is not a font of \(runtime)") }
        }
    }

    @Test("each face reaches every role of every theme, Day and Night, and the registry finds it")
    func everyThemeTakesEveryFace() throws {
        let heavy = Dictionary(uniqueKeysWithValues: try Self.table("emphasizedPostScriptName"))
        for (name, face) in try Self.table("regularPostScriptName") where name != "system" {
            let font = AppearanceFont(regular: face, emphasized: try #require(heavy[name]))
            if Self.bundled.contains(face) {
                #expect(FontRegistry().isAvailable(face) && FontRegistry().isAvailable(font.emphasized), "\(name)")
            }
            for theme in ThemeRegistry.entries.map(\.theme) {
                for scheme in [ColorScheme.light, .dark] {
                    let t = theme.drawnTokens(scheme, solid: nil, reduceMotion: false, appearance: AppearanceChoice(font: font))
                    for r in [t.type.display, t.type.title, t.type.body, t.type.caption, t.type.numerals, t.type.board] {
                        #expect(r.family == font.family(weight: r.weight), "\(name) x \(theme.id.rawValue)")
                    }
                    #expect(t.colors == theme.drawnTokens(scheme, solid: nil, reduceMotion: false).colors, "\(name): colours stay the theme's")
                }
            }
        }
    }

    @Test("the first row reads Theme default; the stored value and the default are unchanged")
    func firstRow() throws {
        let s = try SourceTree.read("AppSettings.swift")
        #expect(s.contains("case .system: return \"Theme default\""))
        #expect(s.contains("\"Each theme's own lettering\""))
        #expect(s.contains("case system, rounded, serif, atkinson, mono, lexend, avenirNextCondensed = \"arialNarrow\""))
        #expect(s.contains("font = load(\"appearance.font\", AppFont.system)"))
        #expect(s.contains("guard self != .system else { return nil }"), "Theme default applies nothing")
    }

    /// The row that read "Arial Narrow" (no font of iOS: it drew the system face) is Avenir Next Condensed from 11 Dec (owner). Its
    /// stored value is unchanged, so a rider who had chosen the narrow row has the new row chosen, and now sees a narrow face.
    @Test("the twelve stored values are v4's; the one stored for Arial Narrow is the Avenir Next Condensed row")
    func storedValues() throws {
        #expect(AppFont.allCases.map(\.rawValue) == ["system", "rounded", "serif", "atkinson", "mono", "lexend", "arialNarrow", "arial", "courierNew",
                                                     "ebGaramond", "montserrat", "roboto"])
        let row = try #require(AppFont(rawValue: "arialNarrow"))
        let s = try SourceTree.read("AppSettings.swift")
        #expect(s.contains("case .\(row): return \"Avenir Next Condensed\""), "the row is named for the face it draws")
        #expect(s.contains("case .\(row): return \"AvenirNextCondensed-Regular\"") && s.contains("case .\(row): return \"AvenirNextCondensed-DemiBold\""))
        #expect(!s.contains("Arial Narrow\"") && !s.contains("\"ArialNarrow"), "the old name is drawn nowhere")
    }

    @Test("words a screen draws outside the theme's roles ask for the rider's font too (banner, trip bar and notes, an open stop)")
    func chassisWords() throws {
        for (file, n) in [("ChassisBanner.swift", 2), ("WiredTripScreen.swift", 4), ("StopExpansionHost.swift", 1)] {
            #expect(try SourceTree.read(file).components(separatedBy: ".chassisFont(").count - 1 == n, "\(file)")
        }
    }
}
