import Foundation
import Testing
@testable import Domain

@Suite("Landing page model (Q4)")
struct LandingModelTests {
    @Test func greetingFallsBackToHeya() {
        #expect(LandingRules.shownGreeting("") == "Heya")
        #expect(LandingRules.shownGreeting("   \n") == "Heya")
        #expect(LandingRules.shownGreeting(" Morning ") == "Morning")
    }

    @Test func nilOrEmptyStoredGivesDefaults() {
        #expect(LandingRules.sanitised(nil) == LandingRules.defaultBubbles())
        #expect(LandingRules.sanitised([]) == LandingRules.defaultBubbles())
    }

    @Test func defaultsAreInJBsOrderWithFavouritesFirst() {
        let names = LandingRules.defaultBubbles().map(\.name)
        #expect(names == ["Favourites", "London Bridge", "Central London", "West End", "Airports", "Train Stations"])
    }

    @Test func missingFavouritesIsAddedFirst() {
        let out = LandingRules.sanitised([LandingBubble(id: "a", name: "A", places: ["X"])])
        #expect(out.map(\.id) == [LandingBubble.favouritesID, "a"])
    }

    @Test func favouritesHasNoPlacesAndOnlyOnce() {
        let out = LandingRules.sanitised([
            LandingBubble(id: LandingBubble.favouritesID, name: "Mine", places: ["X"]),
            LandingBubble(id: LandingBubble.favouritesID, name: "Again", places: []),
        ])
        #expect(out.count == 1)
        #expect(out[0].name == "Favourites" && out[0].places.isEmpty)
    }

    @Test func duplicateIdsBlankNamesAndBlankOrRepeatedPlacesAreDropped() {
        let out = LandingRules.sanitised([
            LandingBubble(id: "a", name: " A ", places: [" X ", "", "X", "Y"]),
            LandingBubble(id: "a", name: "Dup", places: []),
            LandingBubble(id: "b", name: "  ", places: ["Z"]),
            LandingBubble(id: "", name: "NoID", places: []),
        ])
        #expect(out.map(\.id) == [LandingBubble.favouritesID, "a"])
        #expect(out[1].name == "A" && out[1].places == ["X", "Y"])
    }

    @Test func blankRenameKeepsTheOldNameAndFavouritesCannotBeRenamed() {
        let base = LandingRules.defaultBubbles()
        #expect(LandingRules.renamed(base, id: "west-end", to: "   ") == base)
        #expect(LandingRules.renamed(base, id: LandingBubble.favouritesID, to: "Faves") == base)
        #expect(LandingRules.renamed(base, id: "west-end", to: " Soho ").first { $0.id == "west-end" }?.name == "Soho")
    }

    @Test func badStoredDataDecodesToDefaults() {
        let data = Data("not json".utf8)
        let stored = try? JSONDecoder().decode([LandingBubble].self, from: data)
        #expect(LandingRules.sanitised(stored) == LandingRules.defaultBubbles())
    }
}
