@testable import Domain
@testable import Application
@testable import Device
import Foundation
import Testing

// Change 262 (K15; JB, 19 Oct: a setting to toggle the glyph colours between theme and standard glyphs (red bus, et al); JB, 20 Oct:
// "THE DEFAULT WILL BE STANDARD"). The pref: absent, unreadable or unknown is always `.standard`; reading never writes.

private func fresh() throws -> UserDefaults {
    let name = "c262-glyph-\(UUID().uuidString)"
    let d = try #require(UserDefaults(suiteName: name))
    d.removePersistentDomain(forName: name)
    return d
}

@Suite("Glyph colour pref (Change 262)")
struct GlyphColourStoreChange262Tests {
    @Test func absentIsStandard() throws {
        let d = try fresh()
        #expect(GlyphColourStore(defaults: d).read() == .standard)
        #expect(d.object(forKey: GlyphColourStore.key) == nil, "reading must not write")
    }

    @Test func standardRoundTrips() throws {
        let d = try fresh()
        let store = GlyphColourStore(defaults: d)
        store.write(.theme)
        #expect(store.read() == .theme)
        store.write(.standard)
        #expect(store.read() == .standard)
    }

    @Test func garbageDecodesToStandard() throws {
        let garbage: [Any] = ["banana", "", "STANDARD ", 7, 1.5, true, ["standard"], ["mode": "standard"], Data([1, 2, 3]), Date()]
        for value in garbage {
            let d = try fresh()
            d.set(value, forKey: GlyphColourStore.key)
            #expect(GlyphColourStore(defaults: d).read() == .standard, "\(value)")
            #expect(d.object(forKey: GlyphColourStore.key) != nil, "reading must not remove what is stored")
        }
    }

    @Test func theModeDecodesFromItsStoredWord() {
        #expect(GlyphColourMode(stored: "standard") == .standard)
        #expect(GlyphColourMode(stored: "theme") == .theme)
        #expect(GlyphColourMode(stored: nil) == .standard)
        #expect(GlyphColourMode(stored: 3 as Int) == .standard)
        #expect(GlyphColourMode.default == .standard)
        #expect(GlyphColourMode.allCases == [.standard, .theme])
    }

    /// It is its own key: the saved Look (`labs.look.v1`) is untouched either way, so an older build still reads it.
    @Test func itNeverTouchesTheLook() throws {
        let d = try fresh()
        d.set(["template": "line", "theme": "convoy"], forKey: LabsLook.key)
        GlyphColourStore(defaults: d).write(.theme)
        #expect(LabsLook(defaults: d).read() == .value(.init(template: "line", theme: "convoy")))
        // A garbage Look neither erases a saved glyph choice nor makes a rider with none read anything but Standard.
        d.set("garbage", forKey: LabsLook.key)
        #expect(GlyphColourStore(defaults: d).read() == .theme)
        let other = try fresh()
        other.set("garbage", forKey: LabsLook.key)
        #expect(GlyphColourStore(defaults: other).read() == .standard)
    }
}
