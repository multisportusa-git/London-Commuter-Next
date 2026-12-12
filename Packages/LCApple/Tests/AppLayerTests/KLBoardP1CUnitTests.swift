@testable import Presentation
@testable import Application
@testable import Domain
import Foundation
import Testing

// KL (L1 click-through of Line x Wayfinder, JB's phone at his text size, 20 Oct): the board header wrapped its age as
// "9" / "s ago" (P1-C-2), and the Find sheet drew an OUTLINE star for a station that is a favourite (P1-C-4; VoiceOver said
// nothing of it either). A written age never breaks between its number, its unit and "ago"; a favourite is spoken as one.

@Suite("KL P1-C-2/4: ages stay whole; a favourite row says so")
struct KLBoardP1CUnitTests {
    /// Every bucket BoardFormat.age words differently (seconds, tens of seconds, one minute, minutes, one hour, hours).
    static let seconds: [TimeInterval] = [0, 5, 9, 10, 29, 45, 59, 60, 61, 119, 120, 3_599, 3_600, 7_200, 86_400]

    /// An ASCII space between a digit and its unit ("9 s", "2 min", "24 h"), or before "ago", is a place a line can break.
    private func breakable(_ text: String) -> Bool {
        text.range(of: #"[0-9] (s|min|h)(\b|$)"#, options: .regularExpression) != nil || text.contains(" ago")
    }

    @Test func aWrittenAgeNeverBreaksBetweenNumberUnitAndAgo() {
        for s in Self.seconds {
            let age = Phrase.Value.phrase(BoardFormat.age(s))
            let phrases: [(String, Phrase)] = [
                ("age", BoardFormat.age(s)),
                ("sourceAge", Phrase(.boardSourceAge, ["provider": .text("National Rail"), "age": age])),
                ("updated", Phrase(.boardUpdated, ["age": age])),
                ("stale", Phrase(.stateStale, ["age": age])),
            ]
            for (name, p) in phrases {
                for variant in [CopyVariant.full, .short] {
                    #expect(!breakable(p.text(variant)), "\(name) \(variant) at \(s) s breaks between number, unit and ago: \(p.text(variant).debugDescription)")
                }
            }
        }
    }

    @Test func theHeaderAgeAtJBsSizeKeepsNineSecondsAndAgoTogether() {
        // The line from the phone, "Live · National Rail · 9 s ago": the only places a line may break are around the dots.
        let line = Phrase(.boardSourceAge, ["provider": .text("National Rail"), "age": .phrase(BoardFormat.age(9))]).text()
        let breakPoints = line.split(separator: " ", omittingEmptySubsequences: true).map(String.init)
        #expect(breakPoints == ["Live", "·", "National", "Rail", "·", "9\u{00A0}s\u{00A0}ago"], "got \(breakPoints)")
    }

    @Test func aFavouriteRowIsSpokenAsAFavourite() {
        let charlton = Station(id: "CTN", name: "Charlton", modes: ["national-rail"])
        let model = FindBoardModel.make(query: "", results: .empty(Reason("noQuery")), favourites: [charlton], nearby: [],
                                        favouriteIDs: ["CTN"], now: Date())
        let favourite = model.sections.first { $0.section == .favourites }?.rows.first
        #expect(favourite?.isFavourite == true)
        #expect(favourite?.accessibilityLabel.lowercased().contains("favourite") == true, "spoken: \(favourite?.accessibilityLabel ?? "nil")")
    }

    @Test func aStationThatIsNotAFavouriteIsNotSpokenAsOne() {
        let charlton = Station(id: "CTN", name: "Charlton", modes: ["national-rail"])
        let model = FindBoardModel.make(query: "Charl", results: .loaded([charlton]), favourites: [], nearby: [], favouriteIDs: [], now: Date())
        let row = model.sections.first?.rows.first
        #expect(row?.isFavourite == false)
        #expect(row?.accessibilityLabel.lowercased().contains("favourite") == false, "spoken: \(row?.accessibilityLabel ?? "nil")")
    }
}
