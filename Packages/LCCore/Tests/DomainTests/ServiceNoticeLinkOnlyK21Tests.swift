@testable import Domain
import Foundation
import Testing

// K21 (JB's phone, 19 Oct 21:30): the Charlton rail board's notice banner showed "https://www.nationalrail.co.uk/
// service-disruptions/finsbury-park-20261019/" as its text, because that URL is all National Rail sent for the status. A
// message that is only a link is never printed as the headline or the detail: the notice is told in words, and the link is
// kept apart (`ShownNotice.link`) for the Chassis to offer as its own action.

private let nrLink = "https://www.nationalrail.co.uk/service-disruptions/finsbury-park-20261019/"

private func shown(_ text: String?, name: String = "Southeastern", description: String = "Special Service") -> [ShownNotice] {
    let s = LineStatusWire(lineId: "southeastern", lineName: name, severity: 0, severityDescription: description, reason: text,
                           isGoodService: false,
                           notices: [ServiceNoticeWire(severity: 0, severityDescription: description, text: text)])
    return ServiceNotices.shown(.statuses([s]), rides: [.init(lineID: "southeastern", ride: NoticeRide(boarding: "CTN"), onNationalRailBoard: true)])
}

@Suite("K21: a notice that is only a link is never printed as its text")
struct ServiceNoticeLinkOnlyK21Tests {
    @Test func aBareUrlIsNeitherTheHeadlineNorTheDetail() throws {
        let n = try #require(shown(nrLink).first)
        #expect(!n.headline.contains("http"), "headline: \(n.headline)")
        #expect(n.detail == nil || n.detail?.contains("http") == false, "detail: \(String(describing: n.detail))")
        #expect(!n.headline.isEmpty, "the notice still says something")
    }

    @Test func severalLinksAndSurroundingSpaceAreStillOnlyALink() throws {
        let n = try #require(shown("  \(nrLink)\n\(nrLink) ").first)
        #expect(!n.headline.contains("http") && n.detail?.contains("http") != true)
    }

    @Test func aMessageWithWordsAndALinkKeepsItsWords() throws {
        let text = "Trains between Charlton and London Bridge are delayed. More at \(nrLink)"
        let n = try #require(shown(text).first)
        #expect(n.headline == "Trains between Charlton and London Bridge are delayed.")
        #expect(n.detail == text)
    }

    @Test func plainWordsAreUntouched() throws {
        let n = try #require(shown("Lines are blocked at Lewisham.").first)
        #expect(n.headline == "Lines are blocked at Lewisham.")
    }

    @Test func theLinkIsKeptApartAndOnlyWhenItIsAWebAddress() throws {
        let n = try #require(shown(nrLink).first)
        #expect(n.link == URL(string: nrLink))
        #expect(n.detail == nil, "nothing beyond the headline to open")
        #expect(shown("Lines are blocked at Lewisham.").first?.link == nil)
        // Never offered as an action: another scheme, no host, a word that is not an address.
        for odd in ["javascript:alert(1)", "tel:0800", "https://", "nationalrail.co.uk/x", "file:///etc/hosts"] {
            #expect(ServiceNotices.linkOnly(odd) == nil, "\(odd)")
        }
        #expect(ServiceNotices.linkOnly("http://example.com/a") != nil, "an address of any web host is not printed as text")
    }

    @Test func onlyNationalRailAndTflOverHttpsAreOfferedAsALink() throws {
        #expect(shown(nrLink).first?.link != nil)
        #expect(shown("https://tfl.gov.uk/status/x").first?.link != nil)
        for bad in ["https://evilnationalrail.co.uk/x", "https://nationalrail.co.uk.evil.example/x",
                    "https://example.com/a", "http://example.com/a"] {
            let n = try #require(shown(bad).first)
            #expect(n.link == nil, "\(bad) must not be a tap target")
            #expect(!n.headline.contains("http") && n.detail == nil, "\(bad) is still never printed: \(n.headline)")
        }
    }

    @Test func anHttpAddressOnATrustedSiteIsOfferedAsItsHttpsForm() throws {
        let n = try #require(shown("http://www.nationalrail.co.uk/service-disruptions/x/").first)
        #expect(n.link == URL(string: "https://www.nationalrail.co.uk/service-disruptions/x/"))
        #expect(!n.headline.contains("http"))
    }

    @Test func wrappedAndPunctuatedAddressesAreStillOnlyALink() throws {
        for wrapped in ["<\(nrLink)>", "(\(nrLink))", "\(nrLink).", "\"\(nrLink)\"", "\u{201C}\(nrLink)\u{201D}", "\(nrLink)\u{2026}"] {
            let n = try #require(shown(wrapped).first)
            #expect(!n.headline.contains("http") && n.link == URL(string: nrLink), "\(wrapped)")
        }
    }

    @Test func aBareUrlIsNeverAReasonOnTheOtherScreensEither() {
        // Trip and Commute cautions and the Commute disruptions feed read the same upstream reason.
        #expect(LegCaution.reasonWords(nrLink) == nil && LegCaution.reasonWords("  ") == nil && LegCaution.reasonWords(nil) == nil)
        #expect(LegCaution.reasonWords("Lines are blocked.") == "Lines are blocked.")
        let s = LineStatusWire(lineId: "southeastern", lineName: "Southeastern", severity: 0, severityDescription: "Special Service",
                               reason: nrLink, isGoodService: false)
        #expect(LegCaution.disruptions([s]).first?.description == "")
    }

    @Test func aChangedLinkIsANewNoticeAndTheSameLinkTheSameOne() throws {
        let a = try #require(shown(nrLink).first), b = try #require(shown(nrLink).first)
        let c = try #require(shown(nrLink.replacingOccurrences(of: "20261019", with: "20261020")).first)
        #expect(a.id == b.id && a.id != c.id)
    }

    @Test func aMissingMessageStillFallsBackToTheLineAndStatus() throws {
        let n = try #require(shown(nil).first)
        #expect(n.headline == "Southeastern: Special Service" && n.link == nil)
    }
}
