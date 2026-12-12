import Foundation
import Testing

@testable import Domain

// K20 (phone check PC4, 19 Oct, dc95f5a4): Nadine Street's 180 and 486 rows to Erith and Bexleyheath drew a stop badge with "-" in
// it. TfL's bus platformName/stopLetter is a mark, not a letter, where a stop has none: the broker drops "->E" for the Near me
// search (`stopLetter` in internal/tfl/client.go) but passes platformName through for a board row, so a dash, an arrow, or an
// arrow with a compass letter ("->E") reached the badge. Every screen that draws a stop letter reads it through
// `Placeholder.platform`, so a mark that is no letter is missing there (nil), and nothing draws a badge for it.

@Suite("A stop with no letter has no badge (K20)")
struct NoLetterStopMarkK20Tests {
    /// What TfL writes where a bus stop has no letter, and the dashes and arrows near it.
    private static let marks = [
        "-", "--", "->", "->E", "->W", "-> ", " - ", "<-", "<-E", "→", "←", "⇒", "–", "—", "‑", "−", "―", "*", "?", ".",
        "Platform ->", "Platform -", "Stop ->", "Stop -", "Stop ->W", "platform →", "- ", "\u{00A0}-\u{00A0}",
    ]

    @Test func aMarkThatIsNoLetterIsMissing() {
        for raw in Self.marks {
            #expect(Placeholder.platform(raw) == nil, "\"\(raw)\" is no stop letter")
        }
    }

    @Test func aRealLetterIsKept() {
        for raw in ["M", "G", "NL", "KJ", "A", "9", "Stop M", "3", "Platform 3", "Eastbound - Platform 3", "1-2", "A-B", "Stop K"] {
            #expect(Placeholder.platform(raw) != nil, "\"\(raw)\" is a stop letter or a platform")
        }
    }

    @Test func aBoardRowWithNoLetterAnnouncesNoPlatform() {
        for raw in Self.marks {
            #expect(PlatformFormatting.announced(raw) == "", "\"\(raw)\"")
            #expect(PlatformFormatting.cleanPlatform(raw) == "", "\"\(raw)\"")
        }
        #expect(PlatformFormatting.announced("G") == "G")
    }
}
