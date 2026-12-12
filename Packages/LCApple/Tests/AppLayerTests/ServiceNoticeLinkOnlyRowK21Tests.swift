@testable import Presentation
@testable import Application
@testable import Domain
import Foundation
import Testing

// K21: the banner's row text for a notice that is only a link: words, never the URL (display, label, VoiceOver).

@Suite("K21: the banner row never prints a bare link")
struct ServiceNoticeLinkOnlyRowK21Tests {
    private static let link = "https://www.nationalrail.co.uk/service-disruptions/finsbury-park-20261019/"

    private func notice() throws -> ShownNotice {
        let s = LineStatusWire(lineId: "southeastern", lineName: "Southeastern", severity: 0, severityDescription: "Special Service",
                               reason: Self.link, isGoodService: false,
                               notices: [ServiceNoticeWire(severity: 0, severityDescription: "Special Service", text: Self.link)])
        let shown = ServiceNotices.shown(.statuses([s]), rides: [.init(lineID: "southeastern", ride: NoticeRide(boarding: "CTN"),
                                                                       onNationalRailBoard: true)])
        return try #require(shown.first)
    }

    @Test func noPartOfTheRowIsTheUrl() throws {
        for expanded in [false, true] {
            let t = ServiceNoticeRowText(try notice(), expanded: expanded)
            for part in [t.headline, t.detail ?? "", t.label, t.value ?? "", t.hint ?? ""] {
                #expect(!part.contains("http") && !part.contains("nationalrail.co.uk"), "expanded \(expanded): \(part)")
            }
        }
    }

    @Test func theRowSaysItInWordsAndOffersTheLinkAsItsOwnAction() throws {
        let t = ServiceNoticeRowText(try notice(), expanded: false)
        #expect(t.headline == "Disruption on this line. Details from National Rail.")
        #expect(t.label == "Service notice, Disruption on this line. Details are on the National Rail site.")
        #expect(t.link == URL(string: Self.link) && t.linkAction == "Open the details")
        #expect(t.linkSpoken == "Open the details, Southeastern")
        #expect(t.hint == nil && t.value == nil, "nothing to open: no chevron")
    }

    @Test func aTflLinkDoesNotNameNationalRail() throws {
        let s = LineStatusWire(lineId: "southeastern", lineName: "Southeastern", severity: 0, severityDescription: "Special Service",
                               reason: "https://www.tfl.gov.uk/a", isGoodService: false,
                               notices: [ServiceNoticeWire(severity: 0, severityDescription: "Special Service", text: "https://www.tfl.gov.uk/a")])
        let n = try #require(ServiceNotices.shown(.statuses([s]), rides: [.init(lineID: "southeastern", ride: NoticeRide(boarding: "CTN"),
                                                                              onNationalRailBoard: true)]).first)
        #expect(ServiceNoticeRowText(n, expanded: false).headline == "Disruption on this line. Details online.")
    }

    @Test func wordsAreNeverGivenALinkAction() {
        let n = ShownNotice(id: "x", lineID: "x", lineName: "X", status: "S", headline: "Lines are blocked.", detail: nil, display: .collapsed)
        let t = ServiceNoticeRowText(n, expanded: false)
        #expect(t.link == nil && t.linkAction == nil && t.headline == "Lines are blocked.")
    }

    @Test func anAddressOutsideTheTrustedSitesIsWordsOnlyWithNoAction() throws {
        let s = LineStatusWire(lineId: "southeastern", lineName: "Southeastern", severity: 0, severityDescription: "Special Service",
                               reason: "https://evilnationalrail.co.uk/x", isGoodService: false,
                               notices: [ServiceNoticeWire(severity: 0, severityDescription: "Special Service", text: "https://evilnationalrail.co.uk/x")])
        let n = try #require(ServiceNotices.shown(.statuses([s]), rides: [.init(lineID: "southeastern", ride: NoticeRide(boarding: "CTN"),
                                                                              onNationalRailBoard: true)]).first)
        let t = ServiceNoticeRowText(n, expanded: false)
        #expect(t.link == nil && t.linkAction == nil && !t.headline.contains("http") && !t.headline.contains("National Rail."))
    }
}
