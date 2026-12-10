@testable import Presentation
@testable import Application
@testable import CommuterThemes
import SwiftUI
import Testing
@testable import TemplateCommuter
@testable import ThemeConvoy
@testable import ThemeGrid
@testable import ThemeWayfinder

// KD (JB's answers, 21 Oct ~09:16). KD-1 Wayfinder Night and KD-2 Convoy Night: FIX NOW, so both themes carry both forms and
// Day / Night (Auto: the phone) pick one; Day stays each one's own form. KD-1 extras: a thin grey edge (#2A2C31) round
// Wayfinder Night's LED board, which is as dark as the night ground; a lighter selected segment (#2A2C31, the lifted plate);
// white words on Signal Orange in both forms (KP, JB's order). KD-1 pill text (JB: "the text in the large pills is
// relatively small compared to the pill itself; correct this"): every trip control's label at title3. KD-3 (JB: "THE DAY
// VERSION IS TOO FLAT, THE NIGHT VERSION HAS A GLOW ASPECT ABOUT IT-EMULATE IDEA TO DAY AS WELL."): Grid Day keeps a daylight
// neon, a soft neon glow and a blue seam round every panel, while its words stay crisp (a text halo on the light ground
// smeared the times and outlined the official route badges), its text pairs still at least 4.5:1, and Reduce Motion / High
// Contrast still dropping the glow.
// Failure modes, each with its test: a night form left unwired (Night still shows the day paper): `wayfinderAndConvoyCarryBothForms`;
// the board melting into the night ground: `wayfinderNightEdgesItsBoardAndLiftsTheSelectedSegment` (+ the drawn edge,
// NightDayFormsKDDrawnTests); dark words on orange at night: `wayfinderNightKeepsWhiteWordsOnOrange`; a day theme gaining an
// edge it never asked for: `theBoardEdgeIsNoneUnlessDeclared`; the pill label left small: `aTripControlsLabelIsTitle3`
// (+ drawn, both templates); a flat Grid Day, or a day text halo that smears: `gridDayHasADaylightNeon`; a glow that drops a text pair under 4.5:1:
// `gridDayTextStillReads`; a glow kept under Reduce Motion / High Contrast: `gridDaysGlowGoesUnderReduceMotionAndHighContrast`.
// KD-4 (JB 21 Oct 20:5x: KD-3b FIX NOW, Grid Day glow as built; KD-4 Grid on Auto: FIX NOW): Grid carries both forms, Day by day
// and Night by night, and stays night-first (its previews, Look swatch and goldens keep the Night form). Failure modes: Grid still
// dark-only under Day / Auto, or showing its Day form where no scheme is asked: `gridWearsItsDayFormByDayAndItsNightFormByNight`.

@Suite("KD: Night / Day forms wired, KD-1 extras, pill text, Grid Day glow")
@MainActor
struct NightDayFormsKDWiringTests {
    @Test func wayfinderAndConvoyCarryBothForms() {
        for (theme, day, night) in [(ThemeWayfinder.theme, WayfinderTokens.tokens, WayfinderTokens.night),
                                    (ThemeConvoy.theme, ConvoyTokens.tokens, ConvoyTokens.night)] {
            #expect(theme.supports == .both, "\(theme.id)")
            #expect(theme.tokens(for: .light) == day, "\(theme.id): Day is the day form")
            #expect(theme.tokens(for: .dark) == night, "\(theme.id): Night is the night form")
            #expect(theme.primary == .light && theme.tokens == day, "\(theme.id): previews keep the day form")
            #expect(theme.scheme(for: .dark) == .dark && theme.scheme(for: .light) == .light, "\(theme.id)")
        }
    }

    @Test func wayfinderNightEdgesItsBoardAndLiftsTheSelectedSegment() {
        let night = SlotContext(tokens: WayfinderTokens.night, send: { _ in })
        #expect(night.declared(.boardEdge) == Color(hex: "#2A2C31"), "the grey edge round the LED board")
        #expect(night.selectedFill == Color(hex: "#2A2C31"), "the selected segment is the lifted plate, not the card")
        #expect(CommuterContrast.ratio(night.selectedText, night.selectedFill) >= 4.5, "its words still read")
        #expect(CommuterContrast.ratio(Color(hex: "#2A2C31"), WayfinderTokens.night.colors.boardBackground) > 1.3,
                "the edge is lighter than the board it frames")
    }

    @Test func wayfinderNightKeepsWhiteWordsOnOrange() {
        #expect(WayfinderTokens.night.colors.accent == Color(hex: "#FF6A00"))
        #expect(WayfinderTokens.night.colors.textOnAccent == Color(hex: "#FFFFFF"), "KP: white on Signal Orange, by JB's order")
        #expect(SlotContext(tokens: WayfinderTokens.night, send: { _ in }).actionText == Color(hex: "#FFFFFF"))
    }

    @Test func theBoardEdgeIsNoneUnlessDeclared() {
        for tokens in [WayfinderTokens.tokens, ConvoyTokens.tokens, ConvoyTokens.night, GridTokens.tokens, GridTokens.day] {
            #expect(SlotContext(tokens: tokens, send: { _ in }).declared(.boardEdge) == nil)
        }
    }

    @Test func aTripControlsLabelIsTitle3() {
        for body in [WayfinderTokens.tokens.type.body, ConvoyTokens.tokens.type.body, GridTokens.tokens.type.body] {
            let label = TripActionLayout.label(body)
            #expect(label.style == .title3, "larger than the body (\(body.style))")
            #expect(label.weight == .semibold)
            #expect(label.family == body.family, "the theme's own face")
        }
    }

    @Test func gridWearsItsDayFormByDayAndItsNightFormByNight() {
        let g = ThemeGrid.theme
        #expect(g.supports == .both)
        #expect(g.tokens(for: .light) == GridTokens.day, "Day (and Auto in a light system) is the daylight neon")
        #expect(g.tokens(for: .dark) == GridTokens.tokens, "Night is the original Grid")
        #expect(g.primary == .dark && g.tokens == GridTokens.tokens, "night-first: previews and goldens keep the Night form")
        #expect(g.scheme(for: .light) == .light && g.scheme(for: .dark) == .dark, "the look no longer pins dark")
    }

    @Test func gridDayHasADaylightNeon() throws {
        let day = GridTokens.day
        #expect(day.motion.glowAllowed)
        let panel = try #require(day.shape.offsetShadow, "a soft glow round every panel")
        #expect(panel.radius > 0 && panel.x == 0 && panel.y == 0, "soft and centred: a glow, not a sticker shadow")
        #expect(day.shape.outline?.color == GridTokens.dayNeonSeam, "the blue seam round every panel")
        #expect(day.colors.glow != nil)
        // The words stay crisp by day: a neon halo and hairline on the light ground smeared the times into blue blobs
        // ("Arrive 08:33", "08:13") and drew a blue edge round the official red of a bus badge.
        // (KG4: the display and numerals roles carry a plate for panel-less screens, but no outline or glow on the words.)
        #expect(day.type.display.effect?.outline == nil && day.type.display.effect?.glow == nil, "no text halo on the display type by day")
        #expect(day.type.numerals.effect?.outline == nil && day.type.numerals.effect?.glow == nil,
                "nor on the numerals (route badges keep their official colour)")
    }

    @Test func gridDayTextStillReads() {
        let c = GridTokens.day.colors
        let grounds = [c.background, c.surface, c.surfaceRaised]
        for (name, ink) in [("textPrimary", c.textPrimary), ("textSecondary", c.textSecondary), ("accent", c.accent),
                            ("live", c.live), ("warning", c.warning), ("danger", c.danger), ("info", c.info)] {
            for g in grounds { #expect(CommuterContrast.ratio(ink, g) >= 4.5, "\(name)") }
        }
        #expect(CommuterContrast.ratio(c.boardText, c.boardBackground) >= 4.5)
        #expect(CommuterContrast.ratio(.white, GridTokens.f1Red) >= 4.5)
    }

    @Test func gridDaysGlowGoesUnderReduceMotionAndHighContrast() {
        let calm = GridTokens.day.resolved(nil, reduceMotion: true)
        #expect(calm.type.display.effect?.glow == nil && calm.type.numerals.effect?.glow == nil && calm.colors.glow == nil)
        let solid = GridTokens.day.resolved(SolidContrast(foreground: .black, background: .white))
        #expect(solid.type.display.effect == nil && solid.shape.offsetShadow == nil)
    }
}
