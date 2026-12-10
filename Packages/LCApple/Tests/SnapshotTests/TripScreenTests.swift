@testable import Presentation
@testable import Application
@testable import Domain
@testable import TestSupport
@testable import LookFeature
@testable import Composition
import CommuterThemes
import Foundation
import SwiftUI
import Testing
@testable import ThemeWireframe

// Cycle 1 PR-B: the Commuter template trip screen (Chassis host, Chassis default layout, Wireframe skins) and its
// Theme Lab rows. Snapshot-free: the host is spied on for slot order; fields come from the same lists the views draw;
// what VoiceOver says is the model's own `spoken(_:now:)`.

/// Records which slots a host asked a theme to draw, in order.
@MainActor
final class SlotSpy {
    private(set) var drawn: [SlotID] = []
    func note(_ slot: SlotID) { if !drawn.contains(slot) { drawn.append(slot) } }

    /// A theme whose trip skins draw a visible mark and record their slot.
    func theme(base: Theme) -> Theme {
        func skin(_ slot: SlotID) -> TripSkins.Skin<TripScreenModel> {
            { _, c in
                self.note(slot)
                return AnyView(Rectangle().fill(c.tokens.colors.textPrimary).frame(height: 20))
            }
        }
        let trip = TripSkins(tripHeader: skin(.tripHeader), tripNow: skin(.tripNow), tripVehicle: skin(.tripVehicle),
                             tripProgress: skin(.tripProgress), tripNextStop: skin(.tripNextStop), tripETA: skin(.tripETA),
                             tripFooter: skin(.tripFooter))
        return Theme(id: base.id, tokens: base.tokens, skins: base.skins, maxDynamicType: base.maxDynamicType, trip: trip)
    }
}

/// Renders as Theme Lab does (390 pt wide, static layout) and says whether something was drawn: not blank, no
/// "cannot render" placeholder. `theme` nil is the Chassis layout alone.
@MainActor
func tripRender(_ view: some View, theme: Theme?, typeSize: DynamicTypeSize = .large, variant: LabVariant = .normal) throws -> Bool {
    let content = view
        .frame(width: 390)
        .environment(\.theme, theme)
        .environment(\.forcedSolidContrast, variant == .highContrast ? ThemeLabExport.solid : nil)
        .environment(\.dynamicTypeSize, typeSize)
        .environment(\.colorScheme, .light)
        .environment(\.chassisStaticLayout, true)
    let renderer = ImageRenderer(content: content)
    renderer.proposedSize = ProposedViewSize(width: 390, height: nil)
    renderer.scale = 1
    guard let image = renderer.cgImage, image.width > 0, image.height > 0 else { return false }
    return !ThemeLabExport.isBlank(image) && !ThemeLabExport.hasPlaceholder(image)
}

@MainActor
final class EnabledSink { var seen: [Bool] = [] }

struct EnabledProbe: View {
    @Environment(\.isEnabled) private var enabled
    let sink: EnabledSink
    var body: some View {
        sink.seen.append(enabled)
        return Color.black.frame(width: 20, height: 20)
    }
}

@Suite("Trip screen: host, slots, states")
@MainActor
struct TripScreenTests {
    static let canonical: [SlotID] = [.tripHeader, .tripNow, .tripVehicle, .tripProgress, .tripNextStop, .tripETA, .tripFooter]
    let all = TripFixtures.all()
    let wireframe = ThemeRegistry.theme("wireframe")
    let wayfinder = ThemeRegistry.theme("wayfinder")

    @Test func slotsComeInTheDesignOrderForEveryFixture() {
        for (f, m) in all {
            let slots = TripScreenModel.make(m).slots
            let expected = Self.canonical.filter(slots.contains)
            #expect(slots == expected, "\(f.rawValue): \(slots)")
            #expect(slots.last == .tripFooter && slots.contains(.tripNow), "\(f.rawValue): now and the footer are drawn with a trip")
        }
    }

    /// The host asks the skins for exactly the model's slots, in the model's order.
    @Test func hostDrawsTheModelsSlotsInOrder() throws {
        for fixture in [TripFixture.onBoard, .atStop, .interchange, .ended, .alightUnknown, .dlrHeld] {
            let model = TripScreenModel.make(TripFixtures.make(fixture))
            let spy = SlotSpy()
            let t = spy.theme(base: wireframe)
            #expect(try tripRender(TripScreen(model: model, send: { _ in }), theme: t), "\(fixture.rawValue) renders")
            #expect(spy.drawn == model.slots, "\(fixture.rawValue): host drew \(spy.drawn), model asks \(model.slots)")
        }
    }

    @Test func aNilModelDrawsTheNoTripState() throws {
        let spy = SlotSpy()
        #expect(try tripRender(TripScreen(model: nil, send: { _ in }), theme: spy.theme(base: wireframe)))
        // No empty footer box, no silent VoiceOver element: the sentence alone.
        #expect(spy.drawn == [.tripNow])
        #expect(TripScreenModel.make(nil).slots == [.tripNow])
        #expect(TripScreenModel.make(nil).spoken(.tripFooter, now: .now).isEmpty && !TripScreenModel.make(nil).slots.contains(.tripFooter))

        let none = TripScreenModel.make(nil)
        #expect(none.isNoTrip && !none.isActive)
        #expect(none.now.emptyState?.text() == "No trip in progress")
        #expect(none.now.actions.isEmpty)
        // Wireframe draws that sentence, not the fallback "Trip in progress"; the footer draws nothing it cannot back.
        let fields = TripFields.now(none.now)
        #expect(fields.map(\.text) == ["No trip in progress"] && fields.first?.name == .instruction)
        #expect(none.spoken(.tripNow, now: TripFixtures.referenceNow) == "No trip in progress")
        #expect(TripFields.footer(none, now: TripFixtures.referenceNow).isEmpty && none.footerLine(now: .now) == nil)
        // Every theme and the Chassis layout render it.
        #expect(try tripRender(TripScreen(model: nil, send: { _ in }), theme: wireframe))
        #expect(try tripRender(TripScreen(model: nil, send: { _ in }), theme: wayfinder))
        #expect(try tripRender(TripScreen(model: nil, send: { _ in }), theme: nil))
    }

    /// A model that exists but has ended or been closed says so; it is not the no-trip state.
    @Test func endedAndClosedTripsAreNotTheNoTripState() {
        for f in [TripFixture.ended, .abandoned] {
            let m = TripScreenModel.make(TripFixtures.make(f))
            #expect(!m.isNoTrip && m.now.emptyState == nil)
            #expect(m.stateLine(now: TripFixtures.referenceNow) != nil)
        }
    }

    /// Every fixture, in every theme, above the theme's largest text size (the Chassis accessible layout) and at a
    /// normal size in Wireframe, renders something that is not blank.
    @Test func everyFixtureRendersAboveMaxDynamicType() throws {
        for theme in [wireframe, wayfinder] {
            for (f, m) in all {
                let screen = TripScreen(model: TripScreenModel.make(m), send: { _ in })
                #expect(try tripRender(screen, theme: theme, typeSize: .accessibility5, variant: .largestText),
                        "\(theme.id) \(f.rawValue) at accessibility5 is blank")
            }
        }
    }

    @Test func everyFixtureRendersInWireframeAndWithTheChassisLayout() throws {
        for (f, m) in all {
            let screen = TripScreen(model: TripScreenModel.make(m), send: { _ in })
            #expect(try tripRender(screen, theme: wireframe), "wireframe \(f.rawValue)")
            #expect(try tripRender(screen, theme: wireframe, variant: .highContrast), "wireframe HC \(f.rawValue)")
            #expect(try tripRender(screen, theme: wireframe, typeSize: wireframe.maxDynamicType, variant: .themeMaxText), "wireframe max \(f.rawValue)")
            #expect(try tripRender(screen, theme: nil), "chassis \(f.rawValue)")
        }
    }

    /// With no TripSkins the Chassis layout draws the trip, so the screen is never empty. A test-only theme (Wayfinder's
    /// board without trip skins), so the check outlives each theme getting its own (Wayfinder P4, Convoy P5, Grid P6).
    @Test func aThemeWithoutTripSkinsFallsBackToTheChassisLayout() throws {
        let noTrip = Theme(id: wayfinder.id, tokens: wayfinder.tokens, skins: wayfinder.skins, maxDynamicType: wayfinder.maxDynamicType)
        #expect(noTrip.trip == nil && wayfinder.trip != nil && wireframe.trip != nil)
        for (f, m) in all {
            #expect(try tripRender(TripScreen(model: TripScreenModel.make(m), send: { _ in }), theme: noTrip), "\(f.rawValue)")
        }
    }

    /// Renders a view and says nothing about it; used to let a probe read the environment its parent set.
    private func renderOnly(_ view: some View) { _ = ImageRenderer(content: view.frame(width: 60, height: 60)).cgImage }

    /// The shared trip button really is disabled while locked, and enabled when not (its label sees `isEnabled`).
    @Test func lockedActionButtonsAreActuallyDisabled() {
        // R44: the answers to "End this trip?" on the screen are inert while locked too.
        for action in [TripAction.accept, .confirmEnd, .keep] {
            for locked in [true, false] {
                let sink = EnabledSink()
                renderOnly(TripActionButton(action, send: { _ in }) { EnabledProbe(sink: sink) }.appLock(AppLockState(isLocked: locked)))
                #expect(!sink.seen.isEmpty, "the probe was drawn")
                #expect(sink.seen.allSatisfy { $0 == !locked }, "\(action) locked \(locked): the button's enabled state was \(sink.seen)")
            }
        }
        // Without the composition root's value the app is unlocked.
        let sink = EnabledSink()
        renderOnly(TripActionButton(.end, send: { _ in }) { EnabledProbe(sink: sink) })
        #expect(sink.seen.allSatisfy { $0 })
    }

    @Test func locksDisableTheActions() {
        #expect(TripActionGate.isEnabled(AppLockState(isLocked: false)))
        #expect(!TripActionGate.isEnabled(AppLockState(isLocked: true)))
        // The offered controls exist to be disabled: a fixture with a proposal, "I'm on", undo and end.
        let m = TripScreenModel.make(TripFixtures.make(.missedConnection))
        #expect(m.now.actions.count >= 3)
        for a in m.now.actions { guard case .trip = a.intent else { Issue.record("\(a) is not a trip intent"); continue } }
    }

    @Test func lockedScreensStillRender() throws {
        for (f, m) in all {
            let s = TripScreen(model: TripScreenModel.make(m), send: { _ in }).appLock(AppLockState(isLocked: true))
            #expect(try tripRender(s, theme: wireframe), "\(f.rawValue)")
        }
    }

    @Test func emphasisChangesTheOutlineWithoutColour() {
        let calm = TripEmphasisMark.width(.calm, base: 1), now = TripEmphasisMark.width(.now, base: 1), alert = TripEmphasisMark.width(.alert, base: 1)
        #expect(calm < now && now == alert)
        #expect(!TripEmphasisMark.isDoubled(.calm) && !TripEmphasisMark.isDoubled(.now) && TripEmphasisMark.isDoubled(.alert))
        #expect(TripScreenModel.make(TripFixtures.make(.skipsYourStop)).now.emphasis == .alert)
        #expect(TripScreenModel.make(TripFixtures.make(.boarding)).now.emphasis == .now)
        #expect(TripScreenModel.make(TripFixtures.make(.onBoard)).now.emphasis == .calm)
    }

    // MARK: Honest rendering of every state and issue

    private func footer(_ f: TripFixture) -> [String: String] {
        let m = TripScreenModel.make(TripFixtures.make(f))
        return Dictionary(uniqueKeysWithValues: TripFields.footer(m, now: TripFixtures.referenceNow).map { ($0.name.rawValue, $0.text) })
    }

    @Test func footerSaysWhyTheDataIsNotLive() {
        #expect(footer(.onBoard)["state"] == "Live")
        #expect(footer(.stale)["state"] == "Updated 2\u{00A0}min\u{00A0}ago")
        #expect(footer(.offline)["state"]?.hasPrefix("Offline · last updated") == true)
        #expect(footer(.offlineNoData)["state"] == "Offline · nothing loaded yet")
        #expect(footer(.offlineFromGPS)["state"] == "Offline · from your GPS")
        #expect(footer(.timetable)["state"] == "Timetable")
        #expect(footer(.loading)["state"] == "Loading…")
        // R53 (Change 134): the fixture's refusal is "no_journey" (TfL was reached and said no): never "Couldn't reach TfL".
        #expect(footer(.refused)["state"] == "Can't follow this bus live" && footer(.refused)["reason"] == nil)
        #expect(footer(.ended)["state"] == "Trip ended, app has stopped following this trip" && footer(.abandoned)["state"] == "Trip closed", "R55: the footer does not repeat the instruction")
        // A model from a newer build is not claimed to be live.
        #expect(footer(.futureUnknown)["state"] != "Live" && footer(.futureUnknown)["state"] != nil)
        for (f, m) in all {
            let fields = TripFields.footer(TripScreenModel.make(m), now: TripFixtures.referenceNow)
            #expect(fields.contains { $0.name == .state }, "\(f.rawValue): no state in the footer")
            // One age only: the state line carries it when the data is not live.
            #expect(fields.contains { $0.name == .updated } == (m.freshness.kind == .live),
                    "\(f.rawValue): the footer's own age shows only while live")
        }
    }

    @Test func nationalRailNamesItselfWhenRefused() {
        var m = TripFixtures.make(.refused)
        m.freshness.isNationalRail = true
        // A provider that could not be reached (5xx) names itself (R53: only then is "Couldn't reach" true).
        m.freshness.reasonCode = "upstream"
        let s = TripScreenModel.make(m)
        #expect(s.stateLine(now: TripFixtures.referenceNow)?.text() == "Couldn't reach National Rail")
        m.freshness.reasonCode = nil
        #expect(TripScreenModel.make(m).stateLine(now: TripFixtures.referenceNow)?.text() == "Couldn't reach National Rail",
                "no reason known: as before")
        for code in ["notFound", "badRequest", "no_journey", "decoding"] {
            m.freshness.reasonCode = code
            #expect(TripScreenModel.make(m).stateLine(now: TripFixtures.referenceNow)?.text() == "Can't follow this bus live", "\(code)")
        }
    }

    @Test func staleWithNoTimeIsNotClaimedLive() {
        var m = TripFixtures.make(.stale)
        m.freshness.asOf = nil
        let s = TripScreenModel.make(m)
        #expect(s.stateLine(now: TripFixtures.referenceNow)?.text() == "Estimated")
        #expect(s.footerLine(now: TripFixtures.referenceNow)?.text() != "Live")
    }

    @Test func timesThatAreNotLiveSayWhy() throws {
        // Delayed with an estimate kept, delayed with none, timetable, estimated, carried.
        let delayed = TripScreenModel.make(TripFixtures.make(.delayed))
        #expect(delayed.vehicle?.departsHonesty?.text().hasPrefix("Delayed · last expected") == true)
        #expect(TripScreenModel.make(TripFixtures.make(.delayedNoEstimate)).vehicle?.departsHonesty?.text() == "Delayed · no estimate yet")
        #expect(TripScreenModel.make(TripFixtures.make(.timetable)).vehicle?.departsHonesty?.text() == "Timetable")
        #expect(TripScreenModel.make(TripFixtures.make(.dlrHeld)).eta?.uncertainty?.text() == "Estimated")
        #expect(TripScreenModel.make(TripFixtures.make(.noGPSUnderground)).eta?.uncertainty?.text() == "Estimated")
        #expect(TripScreenModel.make(TripFixtures.make(.onBoard)).vehicle?.departsHonesty == nil)
        let fields = TripFields.vehicle(try #require(delayed.vehicle))
        #expect(fields.contains { $0.name == .honesty }, "the delayed departure's honesty is drawn")
    }

    @Test func everyMurphyInstructionIsDrawnInFull() {
        for kind in TripFixture.allCases {
            let m = TripFixtures.make(kind)
            let s = TripScreenModel.make(m)
            let drawn = TripFields.now(s.now).first { $0.name == .instruction }
            #expect(drawn?.text == m.instruction.text(), "\(kind.rawValue)")
            #expect(drawn?.spoken == m.instruction.text(.spoken), "\(kind.rawValue)")
            for issue in m.issues where issue.kind != .unknown {
                #expect(!issue.message.text().isEmpty)
            }
        }
        let platform = TripScreenModel.make(TripFixtures.make(.platformChange))
        #expect(TripFields.vehicle(platform.vehicle!).contains { $0.name == .platform && $0.text == "Now platform 2 (was 1)" })
        #expect(TripFields.now(TripScreenModel.make(TripFixtures.make(.cancelled)).now).contains { $0.name == .proposal })
        #expect(TripFields.now(TripScreenModel.make(TripFixtures.make(.missedConnection)).now).contains { $0.name == .proposal })
    }

    // MARK: Direction label and VoiceOver

    /// JB, 14 Oct: the official sign takes precedence; the worked-out direction is drawn only with no sign.
    @Test func theSignWordIsRegularAndAloneTheComputedHeadingItalicOnlyWithoutOne() throws {
        let m = TripScreenModel.make(TripFixtures.make(.interchange))
        let runs = m.now.instruction.runs()
        let sign = try #require(runs.firstIndex { $0.style == .sign })
        #expect(runs[sign].text == "Eastbound" && !runs.contains { $0.style == .computed })
        #expect(runs.map(\.text).joined() == m.now.instruction.text())

        let field = try #require(TripFields.now(m.now).first { $0.name == .instruction })
        #expect(field.runs == runs)
        let vehicle = TripFields.vehicle(try #require(m.vehicle))
        #expect(vehicle.first { $0.name == .sign }?.runs.first?.style == .sign)
        #expect(!vehicle.contains { $0.name == .heading }, "a sign word alone: no NB, no arrow")

        // With no sign word, the computed run is the italic one.
        let unsigned = TripLine(.changeTo, TripLineArgs(time: TripFixtures.referenceNow, minutes: 6, point: "3", pointKind: .platform,
                                                       line: "DLR", direction: DirectionLabel(heading: .n, basis: .routeGeometry)))
        let attributed = TripText.attributed(unsigned.runs())
        let italic = attributed.runs.filter { $0.inlinePresentationIntent == .emphasized }.map { String(attributed[$0.range].characters) }
        #expect(italic == ["NB"])
        let bus = TripFields.vehicle(try #require(TripScreenModel.make(TripFixtures.make(.atStop)).vehicle))
        #expect(bus.first { $0.name == .heading }?.runs.first?.style == .computed)
    }

    @Test func voiceOverSaysWhichPartIsSignedAndWhichIsWorkedOut() throws {
        let m = TripScreenModel.make(TripFixtures.make(.interchange))
        let now = TripFixtures.referenceNow
        for slot in [SlotID.tripNow, .tripVehicle, .tripHeader] {
            #expect(m.spoken(slot, now: now).contains("Eastbound, as signed"))
            #expect(!m.spoken(slot, now: now).contains("worked out"), "the sign takes precedence")
        }
        let vehicle = TripFields.vehicle(try #require(m.vehicle))
        #expect(vehicle.first { $0.name == .sign }?.spoken == "Eastbound, as signed")
        // No sign word (the 486 at Stop M): the worked-out heading is said as one.
        let bus = TripScreenModel.make(TripFixtures.make(.atStop))
        #expect(bus.spoken(.tripVehicle, now: now).contains("heading north, worked out by the app"))
        #expect(TripFields.vehicle(try #require(bus.vehicle)).first { $0.name == .heading }?.spoken == "heading north, worked out by the app")
        // A heading taken from the sign word is not repeated, aloud or on screen.
        let rail = TripScreenModel.make(TripFixtures.make(.eitherWorks))
        #expect(rail.spoken(.tripVehicle, now: now).contains("worked out") == false)
        #expect(!TripFields.vehicle(try #require(rail.vehicle)).contains { $0.name == .heading })
    }

    @Test func eachSlotSpeaksAtLeastItsMainSentence() {
        let now = TripFixtures.referenceNow
        for (f, m) in all {
            let s = TripScreenModel.make(m)
            for slot in s.slots {
                #expect(!s.spoken(slot, now: now).isEmpty, "\(f.rawValue) \(slot.rawValue) is silent")
                #expect(!s.spoken(slot, now: now).contains("{"), "\(f.rawValue) \(slot.rawValue)")
            }
        }
        let s = TripScreenModel.make(TripFixtures.make(.onBoard))
        #expect(s.spoken(.tripNow, now: now).hasPrefix("Stay on to North Greenwich, 5 stops"))
        #expect(s.spoken(.tripNextStop, now: now).hasPrefix("Next stop, Charlton Village"))
        #expect(s.spoken(.tripETA, now: now).hasPrefix("Arriving at "))
        // Wiring PR: a progress row speaks its state in words ("Charlton Village, next"), not "Next stop, …".
        let nextRow = s.progress.first { $0.status == .next }
        #expect(nextRow.map { $0.spoken(now: Date()).hasPrefix("\($0.name.value), ") && $0.spoken(now: Date()).contains(Phrase(.tripStopNext, text: ["stop": $0.name.value]).text(.spoken)) } == true)
    }

    @Test func dlrAndNationalRailRowsAreSpokenWithTheirTimes() {
        let s = TripScreenModel.make(TripFixtures.make(.onBoard))
        #expect(s.progress.allSatisfy { $0.spoken(now: Date()).contains($0.name.value) })
        #expect(s.progress.allSatisfy { r in r.time.map { r.spoken(now: Date()).contains(BoardFormat.clock($0.value)) } ?? true })
    }

    // MARK: Long names are never cut

    @Test func aLongStopOrFrontDisplayIsDrawnWholeInTheIdentificationSlot() throws {
        let longFront = "Woolwich Arsenal Station for the Docklands Light Railway and Royal Arsenal Riverside"
        var m = TripFixtures.make(.atStop)
        m.vehicle?.frontDisplay = longFront
        m.vehicle?.line = LineRef(id: "486", name: "486 Express Service Via Charlton Church Lane")
        let s = TripScreenModel.make(m)
        let fields = TripFields.vehicle(try #require(s.vehicle))
        #expect(fields.first { $0.name == .frontDisplay }?.text == longFront, "the front display is never shortened")
        #expect(fields.first { $0.name == .line }?.text == "486 Express Service Via Charlton Church Lane")
        #expect(s.spoken(.tripVehicle, now: .now).contains(longFront))
        // And it renders in every layout.
        let screen = TripScreen(model: s, send: { _ in })
        #expect(try tripRender(screen, theme: wireframe))
        #expect(try tripRender(screen, theme: wireframe, typeSize: .accessibility2, variant: .themeMaxText))
        #expect(try tripRender(screen, theme: wireframe, typeSize: .accessibility5, variant: .largestText))
        #expect(try tripRender(screen, theme: nil))
    }

    @Test func emptyOrBlankFieldsAreNotDrawn() throws {
        var m = TripFixtures.make(.atStop)
        m.vehicle?.frontDisplay = "   "
        m.vehicle?.line = LineRef(id: "", name: "")
        m.vehicle?.boardingPoint.point = nil
        let s = TripScreenModel.make(m)
        let names = TripFields.vehicle(try #require(s.vehicle)).map(\.name)
        #expect(!names.contains(.frontDisplay) && !names.contains(.line) && !names.contains(.place))
        #expect(names.contains(.mode))
        for f in TripFields.vehicle(try #require(s.vehicle)) { #expect(!f.text.trimmingCharacters(in: .whitespaces).isEmpty) }

        // The Chassis layout draws no blank or whitespace-only field either.
        let parts = TripChassisParts.vehicle(try #require(s.vehicle))
        #expect(parts.line == nil && parts.frontDisplay == nil && parts.place == nil)
        #expect(TripChassisParts.clean("  \n ") == nil && TripChassisParts.clean("") == nil && TripChassisParts.clean("486") == "486")
        var blankHeader = TripFixtures.make(.atStop)
        blankHeader.leg.board.name = " "
        blankHeader.leg.line = LineRef(id: "x", name: "")
        let h = try #require(TripScreenModel.make(blankHeader).header)
        let hp = TripChassisParts.header(h)
        #expect(hp.from == nil && hp.line == nil)
        var blankRow = TripFixtures.make(.onBoard)
        blankRow.progress?.stops[0].name = "\t"
        let row = try #require(TripScreenModel.make(blankRow).progress.first)
        #expect(TripChassisParts.clean(row.name.value) == nil)
        #expect(try tripRender(TripScreen(model: TripScreenModel.make(blankRow), send: { _ in }), theme: nil))
    }
}

@Suite("Theme ids: trip skins")
@MainActor
struct TripSkinRegistryTests {
    @Test func wireframeDrawsEveryTripSlotAndTheDispatchFindsEachSkin() {
        let w = ThemeRegistry.theme("wireframe")
        let trip = Set(SlotID.allCases.filter(\.isTrip))
        #expect(trip.isSubset(of: w.drawn))
        for slot in SlotID.allCases {
            #expect((w.trip?.skin(for: slot) != nil) == slot.isTrip, "\(slot.rawValue)")
        }
    }
}
