import Testing
@testable import Domain

// WCAG contrast on hex colours (R113, JB's field test of 15 Oct: a pale accent read as disabled).

@Suite("Colour contrast (R113)")
struct ColorContrastTests {
    @Test func monochromeAccentOnWhiteIsTooPaleForTextAndFallsBack() {
        // The palette JB had on: #C9C9C1 on white is about 1.6:1, "Directions" read as disabled.
        let ratio = ColorContrast.ratio("#C9C9C1", "#FFFFFF")
        #expect(ratio > 1.4 && ratio < 1.9, "ratio \(ratio)")
        #expect(ColorContrast.readable("#C9C9C1", on: "#FFFFFF", fallback: "#14171C", minimum: 4.5) == "#14171C")
    }

    @Test func aStrongAccentIsKept() {
        #expect(ColorContrast.readable("#FFFFFF", on: "#000000", fallback: "#FFFFFF", minimum: 4.5) == "#FFFFFF")
        #expect(ColorContrast.readable("#1C8F52", on: "#FFFFFF", fallback: "#14171C", minimum: 3) == "#1C8F52")
    }

    @Test func theFallbackItselfMeetsTheTextStandardInEveryTheme() {
        #expect(ColorContrast.ratio("#14171C", "#FFFFFF") >= 4.5)   // day ink on surface
        #expect(ColorContrast.ratio("#F5F1E8", "#242426") >= 4.5)   // night ink on surface
        #expect(ColorContrast.ratio("#FFFFFF", "#000000") >= 4.5)   // high contrast
    }

    @Test func aColourThatCannotBeReadIsNeverTrusted() {
        #expect(ColorContrast.ratio("nonsense", "#FFFFFF") == 1)
        #expect(ColorContrast.readable("nonsense", on: "#FFFFFF", fallback: "#14171C", minimum: 4.5) == "#14171C")
    }
}
