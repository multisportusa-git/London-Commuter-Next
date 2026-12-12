import Foundation
import Testing
@testable import Domain

// Q5 review 1: the standard button bar order is stored as comma-separated raw values; anything that is not each of the
// five exactly once reads as the default order, and a valid order round-trips.

@Suite("Q5 button bar order")
struct ButtonBarTests {
    private let defaults: [TabBarItem] = [.nearMe, .planner, .commute, .board, .settings]

    @Test func missingValueIsDefault() { #expect(TabBarItem.parse(nil) == defaults) }
    @Test func emptyValueIsDefault() { #expect(TabBarItem.parse("") == defaults) }
    @Test func fourItemsIsDefault() { #expect(TabBarItem.parse("nearMe,planner,commute,board") == defaults) }
    @Test func sixItemsIsDefault() { #expect(TabBarItem.parse("nearMe,planner,commute,board,settings,board") == defaults) }
    @Test func duplicateIsDefault() { #expect(TabBarItem.parse("nearMe,nearMe,commute,board,settings") == defaults) }
    @Test func unknownNameIsDefault() { #expect(TabBarItem.parse("nearMe,planner,commute,board,bogus") == defaults) }
    @Test func corruptTextIsDefault() { #expect(TabBarItem.parse("§§¤,,,") == defaults) }

    @Test func trailingCommaKeepsTheStoredOrder() {
        #expect(TabBarItem.parse("settings,board,commute,planner,nearMe,") == [.settings, .board, .commute, .planner, .nearMe])
    }

    @Test func validReorderRoundTrips() {
        let reversed: [TabBarItem] = [.settings, .board, .commute, .planner, .nearMe]
        #expect(TabBarItem.parse(TabBarItem.encode(reversed)) == reversed)
        #expect(TabBarItem.encode(defaults) == "nearMe,planner,commute,board,settings")
    }

    @Test func moveSwapsWithNeighbourAndRefusesEdges() {
        #expect(ButtonBarOrder.move(defaults, index: 0, by: -1) == nil)
        #expect(ButtonBarOrder.move(defaults, index: 4, by: 1) == nil)
        #expect(ButtonBarOrder.move(defaults, index: 2, by: 1) == [.nearMe, .planner, .board, .commute, .settings])
    }

    @Test func titlesAndKeysAreStable() {
        #expect(TabBarItem.storageKey == "tabbar.order")
        #expect(TabBarItem.commute.title == "Commute")
    }

    // M0-K81-theme-3: the landing page's bar marks the button of the open tab, as the main tab bar does.
    @Test func theOpenTabSelectsItsButton() {
        #expect(TabBarItem.selected(by: .nearby) == .nearMe)
        #expect(TabBarItem.selected(by: .planner) == .planner)
        #expect(TabBarItem.selected(by: .board) == .board)
        #expect(TabBarItem.selected(by: .settings) == .settings)
        for tab in [AppTab.commute, .toWork, .toHome, .weather] { #expect(TabBarItem.selected(by: tab) == .commute, "\(tab)") }
    }

    @Test func everyTabSelectsExactlyOneButton() {
        for tab in [AppTab.commute, .nearby, .board, .weather, .settings, .planner, .toWork, .toHome] {
            #expect(TabBarItem.selected(by: tab) != nil, "\(tab)")
        }
    }
}
