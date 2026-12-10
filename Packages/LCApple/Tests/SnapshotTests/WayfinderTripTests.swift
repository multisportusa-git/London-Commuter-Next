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
import Testing
@testable import TemplateCommuter
@testable import ThemeWayfinder

// P4 Commuter × Wayfinder (presentation brief section 5): Wayfinder's own `TripSkins` for the Commuter trip screen,
// drawn from the round 2/3 Wayfinder decks' "On board" and "Route tracker" (night plates with LED amber numerals over
// paper cards). Presentation only: the skins read `TripScreenModel` and draw its words. These tests ran first against
// a stub whose skins drew `EmptyView` and whose parts were empty (the failing run is quoted in the PR).

@MainActor
enum WayfinderTripSupport {
    static let now = TripFixtures.referenceNow
    static let theme = ThemeWayfinder.theme

    static func model(_ f: TripFixture) -> TripScreenModel { TripScreenModel.make(TripFixtures.make(f, now: now)) }

    static func ctx(_ solid: SolidContrast? = nil) -> SlotContext {
        SlotContext(tokens: theme.drawnTokens(.light, solid: solid, reduceMotion: false), send: { _ in })
    }

    /// The model with other progress rows (shapes no fixture has).
    static func with(_ m: TripScreenModel, progress: [TripProgressRowModel]) -> TripScreenModel {
        TripScreenModel(isActive: m.isActive, phase: m.phase, header: m.header, now: m.now, vehicle: m.vehicle, progress: progress,
                        nextStop: m.nextStop, eta: m.eta, freshness: m.freshness, generatedAt: m.generatedAt)
    }

    static func row(_ id: String, _ name: String, _ status: StopStatus, minutes: Double? = nil) -> TripProgressRowModel {
        TripProgressRowModel(id: id, name: Sourced(name, source: .liveTfL, asOf: now),
                             time: minutes.map { Sourced(now.addingTimeInterval($0 * 60), source: .liveTfL, asOf: now) },
                             status: status, isBoarding: false, isAlighting: false, honesty: nil)
    }

    /// The words the model carries for `slot` (the field-presence maps of `TripFieldPresenceTests`, fixed there).
    static func carried(_ slot: SlotID, _ m: TripScreenModel) -> [String] {
        typealias T = TripFieldPresenceTests
        func words(_ x: Any?, _ map: T.Map, _ not: [String: String]) -> [String] {
            guard let x else { return [] }
            return T.carried(x, map, not: not).words.map(\.1)
        }
        switch slot {
        case .tripHeader:
            // Like the Chassis layout, the header draws the front display only when the alighting stop is unknown; the
            // vehicle card always draws it (review 1 MUST 1: a made-up "towards …" beside the direction broke Change 124).
            guard let h = m.header else { return [] }
            let towards = h.to != nil ? h.towards?.value : nil
            return words(h, T.header, T.headerNot).filter { $0 != towards || $0 == h.to?.value } + [h.legPosition?.text()].compactMap { $0 }
        case .tripNow: return words(m.now, T.now, T.nowNot) + m.now.actions.map { $0.title.text() }
        case .tripVehicle: return words(m.vehicle, T.vehicle, T.vehicleNot)
        case .tripProgress:
            return m.progress.flatMap { r in
                // The stop is drawn with its state in words ("Charlton, passed") where it has one.
                [r.statusLine?.text() ?? r.name.value] + words(r, T.row, T.rowNot).filter { $0 != r.name.value } + r.markers.map { $0.text() }
            }
        case .tripNextStop: return words(m.nextStop, T.nextStop, [:])
        case .tripETA: return words(m.eta, T.eta, [:])
        case .tripFooter: return [m.footerLine(now: now)?.text(), m.updated(now: now)?.text()].compactMap { $0 }
        default: return []
        }
    }

    /// Renders `view` as Theme Lab does and says what was drawn (nil: nothing).
    static func png(_ view: some View, solid: Bool = false, typeSize: DynamicTypeSize = .large, locked: Bool = false) -> Data? {
        GoldenRender.png(view.environment(\.theme, theme).environment(\.dynamicTypeSize, typeSize)
            .appLock(AppLockState(isLocked: locked)), variant: solid ? .highContrast : .normal)
    }
}

@Suite("P4: Commuter × Wayfinder trip skins")
@MainActor
struct WayfinderTripTests {
    typealias S = WayfinderTripSupport

    @Test func wayfinderDrawsEveryTripSlot() {
        let trip = Set(SlotID.allCases.filter(\.isTrip))
        #expect(S.theme.trip != nil)
        #expect(trip.isSubset(of: S.theme.drawn), "misses \(trip.subtracting(S.theme.drawn))")
    }

    /// F4: every word the model carries for a slot is drawn by Wayfinder's skin for it, in the model's own words.
    @Test(arguments: TripFixture.allCases)
    func everyCarriedWordIsDrawn(_ f: TripFixture) {
        let m = S.model(f)
        for slot in m.slots {
            let drawn = CommuterTripParts.words(slot, m, now: S.now)
            for word in S.carried(slot, m) where !word.trimmingCharacters(in: .whitespaces).isEmpty {
                #expect(drawn.contains { $0.contains(word) }, "\(f.rawValue) \(slot.rawValue): \"\(word)\" not drawn (drew \(drawn))")
            }
        }
    }

    /// No trip at all: the empty-state words, never a blank screen.
    @Test func noTripDrawsTheEmptyStateWords() throws {
        let m = TripScreenModel.make(nil)
        let empty = try #require(m.now.emptyState).text()
        #expect(CommuterTripParts.words(.tripNow, m, now: S.now) == [empty])
        #expect(S.png(TripScreen(model: m, send: { _ in })).map { !$0.isEmpty } == true)
        let skin = try #require(S.theme.trip?.tripNow)
        let img = try #require(S.png(skin(m, S.ctx())))
        #expect(img.count > 2_000, "the empty state drew \(img.count) bytes")
    }

    /// Every slot the model asks for is drawn, reports itself, and is not blank: as is, High Contrast, and at
    /// Wayfinder's largest size (above it the Chassis accessible layout draws the trip).
    @Test(arguments: TripFixture.allCases)
    func everySlotIsDrawnAndReported(_ f: TripFixture) throws {
        let m = S.model(f)
        let recorder = SlotPresenceRecorder()
        _ = S.png(TripScreen(model: m, send: { _ in }).recordingSlotPresence(into: recorder))
        #expect(recorder.slots == Set(m.slots), "\(f.rawValue): reported \(recorder.slots.map(\.rawValue).sorted())")
        let skins = try #require(S.theme.trip)
        for slot in m.slots {
            let skin = try #require(skins.skin(for: slot))
            for (solid, size) in [(false, DynamicTypeSize.large), (true, .large), (false, S.theme.maxDynamicType)] {
                let ctx = S.ctx(solid ? ThemeLabExport.solid : nil)
                let view = skin(m, ctx).frame(width: 390)
                #expect(try tripRender(view, theme: S.theme, typeSize: size, variant: solid ? .highContrast : .normal),
                        "\(f.rawValue) \(slot.rawValue) blank (HC \(solid), \(size))")
            }
        }
    }

    /// Direction (CLAUDE.md, Change 124): the official sign alone, in regular type; only without one the worked-out
    /// heading, in italics with its needle. Never both.
    @Test func directionIsTheSignAloneOrTheHeading() {
        var seen = (sign: 0, heading: 0)
        for (f, nm) in TripFixtures.all(now: S.now) {
            let m = TripScreenModel.make(nm)
            for (slot, d) in [(SlotID.tripHeader, m.header?.direction), (.tripVehicle, m.vehicle?.direction)] {
                guard let d else { continue }
                let words = CommuterTripParts.words(slot, m, now: S.now)
                if let sign = d.sign {
                    seen.sign += 1
                    #expect(words.contains(sign.text()), "\(f.rawValue) \(slot.rawValue): sign not drawn")
                    #expect(d.heading == nil)
                } else if let h = d.heading {
                    seen.heading += 1
                    #expect(words.contains(h.text()), "\(f.rawValue) \(slot.rawValue): heading not drawn")
                }
            }
        }
        #expect(seen.sign > 0 && seen.heading > 0, "the fixtures exercise both: \(seen)")
    }

    /// Progress shapes no fixture has: none, one, 200, a loop route's repeated id. Every row is drawn, keyed by
    /// position + id, and the long list renders.
    @Test func progressShapes() throws {
        let base = S.model(.onBoard)
        func longRow(_ i: Int) -> TripProgressRowModel {
            let status: StopStatus = i < 50 ? .passed : (i == 50 ? .next : .upcoming)
            return S.row("s\(i)", "Stop \(i)", status, minutes: Double(i - 50))
        }
        let loop: [TripProgressRowModel] = [S.row("a", "Aldgate", .passed, minutes: -4), S.row("b", "Tower Hill", .next, minutes: 1),
                                            S.row("a", "Aldgate", .upcoming, minutes: 30)]
        let long: [TripProgressRowModel] = (0..<200).map(longRow)
        let shapes: [String: [TripProgressRowModel]] = ["one": [S.row("a", "Charlton", .next, minutes: 2)], "loop": loop, "long": long]
        for (name, rows) in shapes {
            let m = S.with(base, progress: rows)
            let drawn = CommuterTripParts.rows(m)
            #expect(drawn.count == rows.count, "\(name): \(drawn.count) of \(rows.count) rows")
            #expect(Set(drawn.map(\.id)).count == rows.count, "\(name): row ids repeat")
        }
        let skin = try #require(S.theme.trip?.tripProgress)
        #expect(try tripRender(skin(S.with(base, progress: long), S.ctx()), theme: S.theme))
        #expect(CommuterTripParts.rows(S.with(base, progress: [])).isEmpty)
    }

    /// The highlighted row is where the rider is: the `current` stop, else the first `next` one; none without either
    /// (never a guessed position). Skipped stops are named as not calling; a blank name never draws a blank row label.
    @Test func theFocusRowAndStopStates() {
        let base = S.model(.onBoard)
        func focus(_ rows: [TripProgressRowModel]) -> [Int] { CommuterTripParts.rows(S.with(base, progress: rows)).filter(\.isFocus).map(\.index) }
        #expect(focus([S.row("a", "A", .passed), S.row("b", "B", .current), S.row("c", "C", .next)]) == [1])
        #expect(focus([S.row("a", "A", .passed), S.row("b", "B", .next), S.row("c", "C", .next)]) == [1])
        #expect(focus([S.row("a", "A", .passed), S.row("b", "B", .passed)]).isEmpty)
        #expect(focus([S.row("a", "A", .unknown), S.row("b", "B", .upcoming)]).isEmpty)
        let rows = CommuterTripParts.rows(S.with(base, progress: [S.row("a", "Woolwich", .skipped), S.row("b", "  ", .upcoming, minutes: 3)]))
        #expect(rows.first?.station == S.row("a", "Woolwich", .skipped).statusLine?.text())
        #expect(rows.last?.station == nil && rows.last?.time != nil, "a blank name is not drawn; its time is")
    }

    /// How loudly `tripNow` speaks: the bar beside the instruction.
    @Test func theEmphasisBar() {
        #expect(CommuterTripParts.bar(.calm) == .none)
        #expect(CommuterTripParts.bar(.now) == .now)
        #expect(CommuterTripParts.bar(.alert) == .alert)
    }

    /// The one filled button is the rider's first step on offer (I'm on, I made it, take it, keep tracking); ending a
    /// trip, declining and undoing are outlined, so a stray tap is never on the loudest control.
    @Test func whichActionIsFilled() {
        #expect(TripAction.allCases.filter(CommuterTripParts.isPrimary) == [.imOn, .madeIt, .accept, .keep])
        // Two answers compete (I made it / Take it): neither is filled, the rider reads both (review 1).
        #expect(CommuterTripParts.filled(S.model(.missedConnection).now.actions) == nil)
        #expect(CommuterTripParts.filled(S.model(.boarding).now.actions) == .imOn)
        #expect(CommuterTripParts.filled(S.model(.closeConfirm).now.actions) == .keep)
        #expect(CommuterTripParts.filled(S.model(.onBoard).now.actions) == nil)
    }

    /// Review 1 MUST 1: the only "towards …" on the trip screen is a stop flag's, as the direction's sign (Change 124:
    /// the sign alone, never beside a worked-out heading). The header never adds one of its own.
    @Test func noTowardsWordsBesideTheDirection() {
        var checked = 0
        for (f, nm) in TripFixtures.all(now: S.now) {
            let m = TripScreenModel.make(nm)
            guard let h = m.header, let towards = h.towards?.value else { continue }
            let made = Phrase(.boardTowards, text: ["place": towards]).text()
            for slot in [SlotID.tripHeader, .tripVehicle] {
                let sign = (slot == .tripHeader ? h.direction : m.vehicle?.direction)?.sign?.text()
                let words = CommuterTripParts.words(slot, m, now: S.now).filter { $0 != sign }
                #expect(!words.contains { $0.contains(made) }, "\(f.rawValue) \(slot.rawValue): \"\(made)\" drawn: \(words)")
                checked += 1
            }
        }
        #expect(checked > 10)
    }

    /// A blank origin or destination never leaves the arrow on its own.
    @Test func theArrowNeedsBothEnds() throws {
        let h = try #require(S.model(.onBoard).header)
        func header(from: String, to: String?) -> TripHeaderModel {
            TripHeaderModel(from: Sourced(from, source: .liveTfL, asOf: S.now), to: to.map { Sourced($0, source: .liveTfL, asOf: S.now) },
                            towards: nil, mode: h.mode, lineID: h.lineID, line: h.line, direction: h.direction, legIndex: 0, legCount: 1)
        }
        #expect(CommuterTripParts.header(header(from: "Charlton", to: "Woolwich")).showsArrow)
        #expect(!CommuterTripParts.header(header(from: " ", to: "Woolwich")).showsArrow)
        #expect(!CommuterTripParts.header(header(from: "Charlton", to: nil)).showsArrow)
    }

    /// Lock (CLAUDE.md): nothing on Wayfinder's trip screen is tappable but `TripActionButton`, which is disabled while
    /// locked; no gesture of its own (only ScrollView pans pass the shield). Read from the source.
    @Test func theOnlyControlsAreTripActionButtons() throws {
        let source = try SourceTree.read("TemplateCommuter/CommuterTripSkins.swift")   // rk: shared locator
        let code = source.split(separator: "\n").filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("//") }.joined(separator: "\n")
        #expect(code.contains("TripActionButton("))
        let stripped = code.replacingOccurrences(of: "TripActionButton(", with: "")
        for banned in ["Button(", "Button {", "onTapGesture", "onLongPressGesture", ".gesture(", "highPriorityGesture", "simultaneousGesture", "Toggle(", "Link("] {
            #expect(!stripped.contains(banned), "CommuterTripSkins.swift has \(banned)")
        }
    }

    /// Locked: the trip's controls draw dimmed (they are disabled through `TripActionButton`); unlocked they don't.
    @Test(arguments: [TripFixture.atStop, .closeConfirm, .missedConnection])
    func lockedControlsDraw(_ f: TripFixture) throws {
        let skin = try #require(S.theme.trip?.tripNow)
        let m = S.model(f)
        #expect(!m.now.actions.isEmpty)
        let locked = try #require(S.png(skin(m, S.ctx()), locked: true))
        let unlocked = try #require(S.png(skin(m, S.ctx()), locked: false))
        #expect(locked != unlocked, "\(f.rawValue): the controls look the same locked")
    }
}

/// The fixtures the contrast and golden checks draw in Commuter × Wayfinder (the C149 cases already cover atStop,
/// onBoard and offline).
enum WayfinderTripCase: String, CaseIterable, CustomTestStringConvertible, Sendable {
    case boarding, approaching, closeConfirm, skipsYourStop, platformChange, cancelled, missedConnection, stale, refused, didYouBoard, arrived, ended
    var fixture: TripFixture { TripFixture(rawValue: rawValue) ?? .onBoard }
    var testDescription: String { rawValue }
}

@Suite("P4: Commuter × Wayfinder trip reads (4.5:1) and matches its goldens")
@MainActor
struct WayfinderTripContrastTests {
    typealias S = WayfinderTripSupport

    /// Light (Wayfinder's one appearance) at the default size and at Wayfinder's largest: every piece of text reads.
    @Test(arguments: WayfinderTripCase.allCases)
    func readsInLightMode(_ c: WayfinderTripCase) throws {
        for size in [DynamicTypeSize.large, S.theme.maxDynamicType] {
            let img = try C149.hosted(C149.overlayTrip(c.fixture, look: Look(theme: S.theme)).buttonStyle(.borderless), appearance: .aqua,
                                      typeSize: size, name: "p4-\(c.rawValue)-\(size == .large ? "large" : "max")")
            let v = R94.verdict(img, tokens: S.theme.tokens)
            #expect(v.text.count >= 3, "\(c.rawValue) \(size): only \(v.text.count) pieces of text")
            #expect(v.failing.isEmpty, "\(c.rawValue) \(size): under 4.5:1: \(v.failing)")
            // KP: white on Signal Orange (2.87:1) is JB's order; it may only appear as the named pending pair.
            #expect(v.pending.allSatisfy { $0.contrast >= 2.8 }, "\(c.rawValue) \(size): \(v.pending)")
        }
    }

    /// System dark: Wayfinder draws its Night form (KD-1, JB 21 Oct), and every piece of text reads on it (4.5:1).
    @Test(arguments: [WayfinderTripCase.closeConfirm, .skipsYourStop, .stale])
    func darkModeDrawsTheNightFormAndItReads(_ c: WayfinderTripCase) throws {
        let look = Look(theme: S.theme)
        let dark = try C149.hosted(C149.overlayTrip(c.fixture, look: look).buttonStyle(.borderless), appearance: .darkAqua, name: "p4-\(c.rawValue)-dark")
        let light = try C149.hosted(C149.overlayTrip(c.fixture, look: look).buttonStyle(.borderless), appearance: .aqua, name: "p4-\(c.rawValue)-light")
        #expect(dark.px != light.px, "\(c.rawValue): dark mode drew the Day form")
        let v = R94.verdict(dark, tokens: S.theme.tokens(for: .dark))
        #expect(v.failing.isEmpty, "\(c.rawValue): under 4.5:1 on the Night form: \(v.failing)")
    }

    /// Goldens of the trip states the decks draw, fixed clock (see GoldenRenderTests for how to regenerate).
    @Test(arguments: [WayfinderTripCase.boarding, .closeConfirm, .skipsYourStop, .platformChange, .missedConnection, .ended])
    func matchesItsGolden(_ c: WayfinderTripCase) {
        let g = Golden(theme: "wayfinder", screen: "trip-\(c.rawValue)")
        let view = TripScreen(model: S.model(c.fixture), send: { _ in }).environment(\.theme, S.theme)
        GoldenRender.expectMatches(GoldenRender.png(view), golden: g, "Commuter × Wayfinder")
    }
}
