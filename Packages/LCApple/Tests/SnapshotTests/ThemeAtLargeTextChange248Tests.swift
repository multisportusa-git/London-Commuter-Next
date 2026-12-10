import AppKit
@testable import Presentation
@testable import Application
@testable import Domain
@testable import LookFeature
@testable import Composition
@testable import TestSupport
import CommuterThemes
import Foundation
import SwiftUI
@testable import TemplateCommuter
import Testing
import ThemeConvoy
@testable import ThemeGrid
import ThemeWayfinder

// Change 248 (P0, JB rejected Beta 1, 2026-10-18 20:5x): at JB's own text size (xxxLarge) every screen drew the plain
// Chassis look whatever he picked in Settings › Look, because each host fell back to ChassisDefaults' tokens (Commute) or
// the system-styled Chassis views (Board, Trip) once the size passed the theme's limit (xxLarge). Every earlier render
// was at .large, so it never showed. The rule now: a chosen theme always draws in its own tokens and skins; above the
// limit only the arrangement changes (the template's renderer gives way to the one-column order).

@Suite("Change 248: the chosen theme draws at every text size")
@MainActor
struct ThemeAtLargeTextChange248Tests {
    /// JB's size (measured on his phone, 18 Oct 20:59: the XXXL launch matches his screenshot) and the largest.
    nonisolated static let sizes: [DynamicTypeSize] = [.xxxLarge, .accessibility1, .accessibility5]
    let now = GoldenRender.now

    /// One render in `theme` (nil: no theme, the Chassis defaults) and `template`, with the slots it reported.
    private func draw(_ view: AnyView, theme: Theme?, template: Template, size: DynamicTypeSize) -> LineDrawn {
        let rec = SlotPresenceRecorder()
        let looked = theme.map { AnyView(view.look(Look(theme: $0, template: template))) }
            ?? AnyView(view.environment(\.theme, nil).environment(\.template, template))
        let content = AnyView(looked.environment(\.dynamicTypeSize, size).recordingSlotPresence(into: rec))
        return LineDrawn(png: GoldenRender.png(content), slots: rec.slots, fields: [])
    }

    /// Every themed screen, with the slots the theme's skins must report there (Commute reports none: its parts are the
    /// Chassis's own, built in the theme's tokens).
    private func screens() -> [(name: String, view: AnyView, required: Set<SlotID>)] {
        let f05 = LabData.model(.f05, now: now), platforms = LabData.model(.f05, now: now, tab: .platforms)
        let trip = LineProbe.trip(.onBoard)
        let live = C237.liveScreen(now: now)
        var out: [(String, AnyView, Set<SlotID>)] = [
            ("commute", AnyView(CommuteScreenView(model: CommuteScreenModel.make(live, fare: live.route?.fare, now: now),
                                                  send: { _ in }, refresh: {}).environment(\.chassisClock, .fixed(now))), []),
            ("board", LineProbe.boardScreen(f05), Set(BoardScreen.visibleSlots(f05, now: now))),
            ("find", LineProbe.findScreen(LabData.find(now: now)), [.screenTitle, .search, .stationList]),
            ("trip", LineProbe.tripScreen(trip), Set(trip.slots)),
        ]
        if let p = LineProbe.platformScreen(platforms) { out.append(("platform", p, [.platformHero])) }
        return out
    }

    private func pairs() -> [(tag: String, theme: Theme, template: Template)] {
        ThemeRegistry.entries.flatMap { entry in
            entry.builtFor.map { id in
                ("\(id.rawValue) x \(entry.theme.id.rawValue)", entry.theme, TemplateRegistry.all.first { $0.id == id } ?? .commuter)
            }
        }
    }

    @Test(arguments: sizes)
    func everyScreenDrawsTheChosenThemeNotTheChassisDefaults(size: DynamicTypeSize) {
        for (tag, theme, template) in pairs() {
            for (name, view, required) in screens() {
                let themed = draw(view, theme: theme, template: template, size: size)
                let plain = draw(view, theme: nil, template: template, size: size)
                #expect(!LineProbe.isBlank(themed.png), "\(tag) \(name) \(size): drew nothing")
                #expect(themed.png != plain.png, "\(tag) \(name) \(size): drawn in the Chassis defaults, not the theme")
                #expect(required.isSubset(of: themed.slots),
                        "\(tag) \(name) \(size): the theme's skins must draw (missing \(required.subtracting(themed.slots)))")
            }
        }
    }

    /// Grid's Michroma is too wide for a long name at the accessibility sizes (measured: "Southeastern" overflows the
    /// Commuter header from accessibility4). Above the largest size a template draws Grid at, its Michroma roles take
    /// Grid's own Titillium Web; every other token stays the theme's. (The Mac renderer does not scale text styles with
    /// Dynamic Type, so fit is measured with CoreText here and checked on the phone.)
    @Test func gridSwapsMichromaForItsNarrowFaceAboveItsTemplateSize() throws {
        _ = ThemeRegistry.all  // registers the faces CoreText measures
        let grid = ThemeGrid.theme
        #expect(grid.largeTextFrom == .accessibility1)
        func faces(_ size: DynamicTypeSize) -> [String?] {
            let t = grid.drawnTokens(.dark, solid: nil, reduceMotion: false, typeSize: size).type
            return [t.display, t.title, t.numerals].map(GridType.postScript)
        }
        for size in [DynamicTypeSize.large, .xxxLarge, .accessibility1] {
            #expect(faces(size).allSatisfy { $0 == GridTokens.michroma }, "\(size): Michroma up to Grid's template size")
        }
        for size in GridType.sizes where size > grid.largeTextFrom {
            #expect(faces(size).allSatisfy { $0 == GridTokens.titilliumSemiBold }, "\(size): Grid's narrow face")
            let drawn = grid.drawnTokens(.dark, solid: nil, reduceMotion: false, typeSize: size)
            #expect(drawn.colors == grid.drawnTokens(.dark, solid: nil, reduceMotion: false).colors, "\(size): the colours are Grid's")
            // The Commuter header: the name beside the mode glyph and the 44 pt search button, inside a padded panel.
            let role = drawn.type.title
            let room = GridFitTests.screenWidth - 2 * Space.l - 2 * Space.m - GridType.points(.body, size) * 1.3 - 44 - 2 * Space.m
            for word in GridFitTests.longWords {
                let w = GridType.width(word, role, size) * (role.minimumScale ?? 1)
                #expect(w <= room, "header \(size): \(word) is \(w) pt in \(room) pt")
            }
        }
        // A theme with no large-text face is the same at every size.
        let w = ThemeWayfinder.theme
        #expect(w.drawnTokens(.light, solid: nil, reduceMotion: false, typeSize: .accessibility5)
                == w.drawnTokens(.light, solid: nil, reduceMotion: false))
    }

    /// The Commuter board row fits the narrowest phone (375 pt) at every size: its time, platform and status columns
    /// scale with the footnote style, so from some size the four columns in one line leave the destination no room
    /// (review of #341: ~82 pt at xxxLarge, JB's size, ~34 pt at accessibility1, and from accessibility2 the status
    /// column is pushed off the screen). Each arrangement must fit. (The Mac renderer does not scale with Dynamic Type,
    /// so this is the columns' arithmetic, with Apple's point sizes per text size.)
    @Test func theCommuterBoardRowFitsTheNarrowestPhoneAtEverySize() {
        _ = ThemeRegistry.all  // registers the faces CoreText measures
        let row: CGFloat = 375 - 2 * Space.l - 2 * Space.m  // the screen less the slot's and the panel's padding
        let b = CommuterBoardColumns.base
        for size in GridType.sizes {
            let f = GridType.points(.footnote, size) / 13
            let columns = (b.time + b.platform + b.expected) * f
            switch CommuterBoardRowArrangement.at(size) {
            case .columns:
                let room = row - columns - 3 * Space.s
                #expect(room >= CommuterBoardColumns.minDestination, "\(size): the destination has \(room) pt beside the columns")
            case .destinationBelow:
                #expect(columns + 2 * Space.s <= row, "\(size): time, platform and status need \(columns) pt of \(row) pt")
                // The platform is its phrase here ("Plat 4", "Stop K"; review r2 B3), at its own width beside the status column.
                for theme in Self.rowThemes {
                    let role = theme.drawnTokens(.dark, solid: nil, reduceMotion: false, typeSize: size).type.board
                    for point in ["Plat 10B", "Stop KK", "Stand 12"] {
                        let need = (b.time + b.expected) * f + Self.width(point, role, size) + 2 * Space.s
                        #expect(need <= row, "\(theme.id.rawValue) \(size): time, \(point) and status need \(Int(need)) pt of \(Int(row)) pt")
                    }
                }
            case .stacked:
                break  // each part on its own line: measured with the real faces in aStackedRowsTimeAndStatusFitTheRowOrWrap
            }
        }
        // JB's size keeps the board's look as far as it fits: the time, platform and status still share a line.
        #expect(CommuterBoardRowArrangement.at(.xxxLarge) != .stacked)
        // The accessibility sizes stack every part, as the accessible layout does (AR3, spec 4).
        #expect(DynamicTypeSize.allCases.filter(\.isAccessibilitySize).allSatisfy { CommuterBoardRowArrangement.at($0) == .stacked })
    }

    /// The themes that draw the Commuter board row (Wireframe draws its own board skin).
    static let rowThemes: [Theme] = [ThemeWayfinder.theme, ThemeConvoy.theme, ThemeGrid.theme]
    /// The row inside the board panel on the narrowest phone (375 pt): the screen less the slot's and the panel's padding.
    static let boardRow: CGFloat = 375 - 2 * Space.l - 2 * Space.m

    /// The longest words a row's time and status column shows.
    static var statuses: [String] {
        [Phrase(.boardDueChecking).text(), Phrase(.boardCancelled).text(.short), Phrase(.boardDelayed).text(),
         Phrase(.boardDelayedLastExpected, text: ["time": "23:59"]).text(), Phrase(.boardExpected, text: ["time": "23:59"]).text(),
         Phrase(.boardMinutes, text: ["min": "59"]).text(), Phrase(.boardOnTime).text(), "23:59"]
    }

    /// Advance width of `text` in a board `role` at `size`, by CoreText: the theme's own face, or the system face of the
    /// role's design and weight (Wayfinder's board is SF Mono).
    static func width(_ text: String, _ role: TypeRole, _ size: DynamicTypeSize) -> CGFloat {
        let points = GridType.points(role.style, size)
        let weights: [(Font.Weight, NSFont.Weight)] = [(.regular, .regular), (.medium, .medium), (.semibold, .semibold),
                                                        (.bold, .bold), (.heavy, .heavy), (.black, .black), (.light, .light)]
        let weight = weights.first { $0.0 == role.weight }?.1 ?? .regular
        let font: NSFont? = switch role.family {
        case let .custom(name, _): NSFont(name: name, size: points)
        case .monospaced: .monospacedSystemFont(ofSize: points, weight: weight)
        case .system, .rounded, .serif: .systemFont(ofSize: points, weight: weight)
        }
        guard let font else { return .infinity }
        return ((role.uppercase ? text.uppercased() : text) as NSString).size(withAttributes: [.font: font]).width
    }

    /// Review r2 of #341, B2: in the stacked row the time and status are no longer framed to a column, so their own
    /// width is what counts. "DUE, CHECKING" in Wayfinder's SF Mono at accessibility5 is ~359 pt in a 319 pt row: on one
    /// line it runs off the screen, an incomplete status shown as if whole. Each word fits the row or the part wraps.
    @Test func aStackedRowsTimeAndStatusFitTheRowOrWrap() {
        _ = ThemeRegistry.all  // registers the faces CoreText measures
        for size in GridType.sizes where CommuterBoardRowArrangement.at(size) == .stacked {
            let arrangement = CommuterBoardRowArrangement.at(size)
            for theme in Self.rowThemes {
                let role = theme.drawnTokens(.dark, solid: nil, reduceMotion: false, typeSize: size).type.board
                for text in Self.statuses {
                    let w = Self.width(text, role, size)
                    #expect(w.isFinite, "\(theme.id.rawValue): no face to measure \(role.family)")
                    #expect(w <= Self.boardRow || arrangement.timeAndStatusWrap,
                            "\(theme.id.rawValue) \(size): \"\(text)\" is \(Int(w)) pt on one line in a \(Int(Self.boardRow)) pt row")
                    for word in text.split(separator: " ") {
                        let ww = Self.width(String(word), role, size)
                        #expect(ww <= Self.boardRow, "\(theme.id.rawValue) \(size): the word \(word) is \(Int(ww)) pt")
                    }
                }
            }
        }
    }

    /// Review r3 of #341, B1: at xxLarge and xxxLarge (JB's size) the row is "time · platform · status" on one line, and
    /// the status was one line at its own width (`fixedSize`) in a trailing frame of the EXPECTED column's width. A status
    /// wider than that frame does not stay in it: it runs left, over the platform ("DUE, CHECKING" in Wayfinder's SF Mono
    /// at xxxLarge is ~148 pt in a ~108 pt frame, covering the "T 4" of "PLAT 4"), and the R22 status over the time too.
    /// So measure the drawn TEXT, not the frame: with the time's column and the widest platform phrase beside it, each
    /// status fits the room left on one line, or the status wraps there and each of its words fits that room.
    @Test func atJBsSizeTheStatusNeverCoversThePlatformOrTheTime() {
        _ = ThemeRegistry.all  // registers the faces CoreText measures
        let b = CommuterBoardColumns.base
        for size in GridType.sizes where CommuterBoardRowArrangement.at(size) == .destinationBelow {
            let arrangement = CommuterBoardRowArrangement.at(size)
            let f = GridType.points(.footnote, size) / 13
            for theme in Self.rowThemes {
                let role = theme.drawnTokens(.dark, solid: nil, reduceMotion: false, typeSize: size).type.board
                for point in ["Plat 10B", "Stop KK", "Stand 12"] {
                    let room = Self.boardRow - b.time * f - Space.s - Self.width(point, role, size) - Space.s
                    for text in Self.statuses {
                        let w = Self.width(text, role, size)
                        #expect(w.isFinite, "\(theme.id.rawValue): no face to measure \(role.family)")
                        if w <= room { continue }
                        #expect(arrangement.timeAndStatusWrap,
                                "\(theme.id.rawValue) \(size): \"\(text)\" is \(Int(w)) pt on one line beside the time and \"\(point)\", with \(Int(room)) pt left: it covers the platform")
                        for word in text.split(separator: " ") {
                            let ww = Self.width(String(word), role, size)
                            #expect(ww <= room, "\(theme.id.rawValue) \(size): the word \(word) is \(Int(ww)) pt beside \"\(point)\", with \(Int(room)) pt left")
                        }
                    }
                }
            }
        }
        // KB2 (Change 296): the default sizes' columns wrap the status inside its column too (it used to stay on one line and
        // run left over the platform, the older overflow of r3 N2); the time is one token at every arrangement.
        #expect(CommuterBoardRowArrangement.columns.timeAndStatusWrap)
        #expect(CommuterBoardRowArrangement.stacked.timeAndStatusWrap)
    }

    /// Review r2 of #341, B3: from xxLarge the column headings are gone ("Plat"/"Stop" headed the number), so a row read
    /// "08:42  4  ON TIME" with nothing saying what the 4 is, and a bus row "08:42  K  3 MIN" lost the "Stop" (a bus
    /// boarding point is a Stop, never a Platform). Without headings the row draws the point's own phrase.
    @Test func withoutColumnHeadingsTheRowSaysPlatformOrStop() throws {
        let train = try #require(LabData.model(.f05, now: now).rows.first { $0.platform != nil })
        let bus = try #require(try busBoard(nadine486).rows.first)
        let number = try #require(train.platform?.value), letter = try #require(bus.platform?.value)
        for size in [DynamicTypeSize.large, .xxLarge, .xxxLarge, .accessibility1, .accessibility5] {
            let a = CommuterBoardRowArrangement.at(size)
            let t = CommuterBoardRow.platformText(train, a), b = CommuterBoardRow.platformText(bus, a)
            if a == .columns {
                #expect(t == number && b == letter, "\(size): under its heading the column shows the number alone")
            } else {
                #expect(t == "Plat \(number)", "\(size): the train row draws \"\(t)\"")
                #expect(b == "Stop \(letter)", "\(size): the bus row draws \"\(b)\"")
            }
        }
    }

    /// Every theme brings TripSkins: TripScreen falls back to the system-styled TripChassisView for a theme without them
    /// above the limit (where no template renderer draws), which would bring K1 back on the trip.
    @Test func everyThemeHasTripSkins() {
        for theme in ThemeRegistry.all { #expect(theme.trip != nil, "\(theme.id.rawValue) has no TripSkins") }
    }

    /// The template's own renderer still draws at JB's size: every theme's limit is at least xxxLarge (the largest
    /// non-accessibility size), so only accessibility sizes switch to the one-column order.
    @Test func everyThemesLimitCoversJBsSize() {
        for theme in ThemeRegistry.all {
            #expect(theme.maxDynamicType >= .xxxLarge, "\(theme.id.rawValue): limit \(theme.maxDynamicType)")
            if let cap = theme.maxDynamicTypeInTemplates { #expect(cap >= .xxxLarge, "\(theme.id.rawValue): cap \(cap)") }
        }
    }
}
