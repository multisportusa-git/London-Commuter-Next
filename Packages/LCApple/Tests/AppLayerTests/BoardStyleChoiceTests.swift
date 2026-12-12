@testable import Presentation
@testable import Application
@testable import CommuterThemes
import Foundation
import Testing
import TestSupport

// Board style (owner, 11 Dec): "within settings the board will have the theme as the default, with option to select different board
// styles". Failure modes, each with a test: B1 the setting does not come back; B2 nothing, or a value this build does not know, is
// stored; B3 v4's `appearance.boardStyle` (no effect on v4's new Board) changes an upgrading rider's board; B4 the setting never
// reaches the board.

@Suite("Board style: the stored choice")
struct BoardStyleChoiceTests {
    private func fresh() -> UserDefaults {
        let name = "BoardStyleChoiceTests.\(UUID().uuidString)"
        let d = UserDefaults(suiteName: name)!
        d.removePersistentDomain(forName: name)
        return d
    }

    @Test("B1: every style comes back as it was stored", arguments: BoardStyle.allCases)
    func roundTrip(_ style: BoardStyle) {
        let d = fresh()
        d.set(style.rawValue, forKey: BoardStyle.key)
        #expect(BoardStyle(stored: d.string(forKey: BoardStyle.key)) == style)
        #expect(AppearanceChoice(storedMode: nil, textScale: 100, boardStyle: style).boardStyle == style)
    }

    @Test("B2: nothing stored, or an unknown value, is the theme's own board", arguments: [nil, "", "app", "hologram"] as [String?])
    func theDefault(_ stored: String?) {
        #expect(BoardStyle(stored: stored) == .theme)
        #expect(AppearanceChoice.system.boardStyle == .theme)
    }

    @Test("B3: a stored v4 board style or palette changes nothing and is left in the store")
    func v4KeysAreNotRead() throws {
        let d = fresh()
        d.set("widget", forKey: "appearance.boardStyle"); d.set("monochrome", forKey: "appearance.palette")
        #expect(BoardStyle(stored: d.string(forKey: BoardStyle.key)) == .theme)
        #expect(BoardStyle.key != "appearance.boardStyle")
        for url in try SourceTree.swiftFiles() {
            let code = try String(contentsOf: url, encoding: .utf8)
            #expect(!code.contains("\"appearance.boardStyle\"") && !code.contains("\"appearance.palette\""), "\(url.lastPathComponent) reads a v4 key")
        }
    }

    @Test("B4: the app stores the style under its own key and hands it to the board with the rest of the choice")
    func wiring() throws {
        let s = try SourceTree.read("AppSettings.swift")
        #expect(s.contains("boardStyle = BoardStyle(stored: defaults.string(forKey: BoardStyle.key))"))
        #expect(s.contains("defaults.set(boardStyle.rawValue, forKey: BoardStyle.key)"))
        #expect(s.contains("font: font.appearanceFont, boardStyle: boardStyle)"))
        let pages = try SourceTree.read("SettingsPages.swift")
        #expect(pages.contains("SettingsBoardStyleSection(tokens: tokens)"))
    }

    @Test("the words: four names, Theme first")
    func names() {
        #expect(BoardStyle.allCases.map { $0.name.text() } == ["Theme", "Split-flap", "Minimal", "Widget"])
        #expect(CopyKey.boardShowAll.text(.full, ["n": "14"]) == "All 14 departures")
    }
}
