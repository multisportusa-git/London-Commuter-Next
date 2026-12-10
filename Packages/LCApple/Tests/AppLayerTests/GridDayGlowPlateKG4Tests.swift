@testable import Presentation
@testable import Application
@testable import CommuterThemes
import SwiftUI
import Testing
@testable import ThemeGrid

// KG4 (J3 phone retest 22 Oct, JB 21 Oct KD-3: "THE DAY VERSION IS TOO FLAT, THE NIGHT VERSION HAS A GLOW ASPECT ABOUT IT-EMULATE
// IDEA TO DAY AS WELL."): #442 put Grid Day's glow on panels only, and Line draws no panel on the trip screen, so by day nothing
// glowed there. The times and headings of a panel-less screen now sit on the Day panel treatment (a white plate, the blue seam,
// the soft neon glow); the words stay crisp (no text halo by day), contrast is unchanged, High Contrast drops the plate and
// Reduce Motion its glow, and Night keeps its text halo and has no plate.
// Failure modes, each with its test: Day times/headings without a plate (flat): `gridDayPlatesItsTimesAndHeadings`; a text halo
// back on the words (smeared times): same test; a plate that costs a text pair its 4.5:1: `gridDayPlateTextStillReads`; the glow
// kept under Reduce Motion / the plate kept under High Contrast: `theGlowPlateGoesUnderReduceMotionAndHighContrast`; Night
// gaining a plate: `gridNightHasNoPlate`. Drawn: GridDayGlowPlateKG4DrawnTests.

@Suite("KG4: Grid Day glow plate behind times and headings")
@MainActor
struct GridDayGlowPlateKG4Tests {
    @Test func gridDayPlatesItsTimesAndHeadings() throws {
        let day = GridTokens.day
        for (name, role) in [("numerals", day.type.numerals), ("display", day.type.display)] {
            let effect = try #require(role.effect, "\(name): the plate rides on the role's effect")
            let plate = try #require(effect.plate, "\(name): a plate on the bare ground")
            #expect(plate.fill == GridTokens.dayRaised, "\(name): the Day panel's white")
            #expect(plate.seam == GridTokens.dayNeonSeam, "\(name): the blue seam")
            let glow = try #require(plate.glow, "\(name): the soft neon glow")
            #expect(glow.color == day.shape.offsetShadow?.color, "\(name): the panels' own glow colour")
            #expect(glow.radius == day.shape.offsetShadow?.radius, "\(name): the panels' own glow radius")
            #expect(effect.outline == nil && effect.glow == nil, "\(name): the words stay crisp, no text halo by day")
        }
    }

    @Test func gridNightHasNoPlate() {
        #expect(GridTokens.tokens.type.numerals.effect?.plate == nil)
        #expect(GridTokens.tokens.type.display.effect?.plate == nil)
        #expect(GridTokens.tokens.type.numerals.effect?.glow != nil, "Night keeps its text halo")
    }

    @Test func gridDayPlateTextStillReads() throws {
        let c = GridTokens.day.colors
        let fill = try #require(GridTokens.day.type.numerals.effect?.plate?.fill)
        for (name, ink) in [("textPrimary", c.textPrimary), ("textSecondary", c.textSecondary), ("accentText", c.accentText),
                            ("liveText", c.liveText), ("warningText", c.warningText), ("danger", c.danger), ("info", c.info)] {
            #expect(CommuterContrast.ratio(ink, fill) >= 4.5, "\(name) on the plate")
        }
    }

    @Test func theGlowPlateGoesUnderReduceMotionAndHighContrast() {
        let calm = GridTokens.day.resolved(nil, reduceMotion: true)
        #expect(calm.type.numerals.effect?.plate != nil, "Reduce Motion keeps the still plate")
        #expect(calm.type.numerals.effect?.plate?.glow == nil && calm.type.display.effect?.plate?.glow == nil, "but not its glow")
        let solid = GridTokens.day.resolved(SolidContrast(foreground: .black, background: .white))
        #expect(solid.type.numerals.effect == nil && solid.type.display.effect == nil, "High Contrast: no plate")
    }
}
