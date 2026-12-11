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
    /// iOS's own fonts (`System/Library/Fonts/WebFonts` of the iOS 26.5 runtime), so the app bundles no file for them.
    private static let builtIn: Set<String> = ["ArialMT", "Arial-BoldMT", "CourierNewPSMT", "CourierNewPS-BoldMT"]
    /// Not a font of iOS (no file of that name in the iOS 26.5 runtime, none in the app): the row draws the system face, as in v4.
    /// Reported to the owner, 11 Dec; a face added for it must leave this list.
    private static let notOnIOS: Set<String> = ["ArialNarrow", "ArialNarrow-Bold"]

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

    @Test("every face of the twelve is a file the app bundles or a font of iOS (Arial Narrow is neither)")
    func facesExist() throws {
        let regular = try Self.table("regularPostScriptName"), heavy = try Self.table("emphasizedPostScriptName")
        #expect(regular.count == 12 && heavy.count == 12, "\(regular.count), \(heavy.count)")
        for (name, face) in regular + heavy {
            #expect(Self.bundled.contains(face) || Self.builtIn.contains(face) || Self.notOnIOS.contains(face), "\(name): \(face) is nowhere")
        }
        let plist = try String(contentsOf: SourceTree.package("LCApple").deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("App/Info.plist"), encoding: .utf8)
        #expect(plist.components(separatedBy: ".ttf</string>").count - 1 == Self.bundled.count, "every bundled file is in UIAppFonts")
    }

    @Test("each face reaches every role of every theme, Day and Night, and the registry finds it")
    func everyThemeTakesEveryFace() throws {
        let heavy = Dictionary(uniqueKeysWithValues: try Self.table("emphasizedPostScriptName"))
        for (name, face) in try Self.table("regularPostScriptName") where name != "system" && !Self.notOnIOS.contains(face) {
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
        #expect(s.contains("case system, rounded, serif, atkinson, mono, lexend, arialNarrow"))
        #expect(s.contains("font = load(\"appearance.font\", AppFont.system)"))
        #expect(s.contains("guard self != .system else { return nil }"), "Theme default applies nothing")
    }

    @Test("words a screen draws outside the theme's roles ask for the rider's font too (banner, trip bar and notes, an open stop)")
    func chassisWords() throws {
        for (file, n) in [("ChassisBanner.swift", 2), ("WiredTripScreen.swift", 4), ("StopExpansionHost.swift", 1)] {
            #expect(try SourceTree.read(file).components(separatedBy: ".chassisFont(").count - 1 == n, "\(file)")
        }
    }
}
