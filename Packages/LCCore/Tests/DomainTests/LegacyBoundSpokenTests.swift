import Application
import Domain
import Foundation
import Testing

// Change 180 (R165, P3; Ansight screen tree of the Commute journey card, 15 Oct 23:09): the legacy route strip's
// worked-out bound ("[EB]") was read aloud as "heading about EB": the abbreviation spoken letter by letter. The rule
// (CLAUDE.md, Change 124): VoiceOver says "heading east, worked out by the app"; the arrow is not read. The legacy
// card keeps its visible "[EB]" (no new features on legacy screens); only its spoken label comes from CommuterCopy.

@Suite("R165: a worked-out bound is spoken as words")
struct LegacyBoundSpokenTests {
    @Test func everyBoundIsSpokenAsTheHeadingWorkedOutByTheApp() {
        let expected: [(String, String)] = [
            ("[NB]", "north"), ("[NEB]", "north-east"), ("[EB]", "east"), ("[SEB]", "south-east"),
            ("[SB]", "south"), ("[SWB]", "south-west"), ("[WB]", "west"), ("[NWB]", "north-west"),
        ]
        for (bound, word) in expected {
            #expect(DirectionLabel.spokenWorkedOut(bound: bound) == "heading \(word), worked out by the app", "\(bound)")
            // Without the brackets, and in any case, the same words.
            let bare = String(bound.dropFirst().dropLast())
            #expect(DirectionLabel.spokenWorkedOut(bound: bare) == "heading \(word), worked out by the app", "\(bare)")
            #expect(DirectionLabel.spokenWorkedOut(bound: bare.lowercased()) == "heading \(word), worked out by the app")
        }
    }

    @Test func theSpokenLabelNeverSaysTheAbbreviationOrAbout() {
        for bound in ["[EB]", "[WB]", "[NB]", "[SB]"] {
            let spoken = DirectionLabel.spokenWorkedOut(bound: bound) ?? ""
            #expect(!spoken.contains("about") && !spoken.contains(String(bound.dropFirst().dropLast())), "\(spoken)")
        }
    }

    @Test func anythingThatIsNotABoundSaysNothing() {
        // A sign word is official signage, never "worked out"; an unknown or empty bound is never guessed.
        for raw in ["", "[]", "  ", "Eastbound", "[XB]", "E", "[IR]", "ACW", "[EB", "heading"] {
            #expect(DirectionLabel.spokenWorkedOut(bound: raw) == nil, "\(raw)")
        }
    }

    @Test func theLegacyAbbreviationsAllHaveWords() {
        // Every bound the legacy app draws (CardinalDirection, four points) is one the helper speaks.
        for d in [CardinalDirection.north, .south, .east, .west] {
            #expect(DirectionLabel.spokenWorkedOut(bound: "[" + d.abbreviation + "]")?.hasSuffix(", worked out by the app") == true)
        }
    }
}
