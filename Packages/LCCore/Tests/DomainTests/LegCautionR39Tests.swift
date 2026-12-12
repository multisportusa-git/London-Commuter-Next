@testable import Domain
import Application
import Foundation
import Testing

// Change 196 (R39, P1): JB's TO WORK plan (Southeastern Charlton → Woolwich Dockyard, then the 380 from Woolwich Dockyard
// Station to Nadine Street) used a stop the 380 isn't serving: TfL has the 380 on diversion until 30 October, and the
// app showed the plan as a clean one. A planned ride on a line TfL doesn't report as a good service carries a caution
// with TfL's reason; when the status can't be checked, the card says so.

private func ride(_ line: String?, mode: String = "bus", name: String? = nil) -> JourneyLeg {
    var leg = JourneyLeg(label: name ?? line ?? "?", color: "", mode: mode)
    leg.lineId = line
    leg.lineName = name ?? line
    return leg
}

private let walk = JourneyLeg(label: "Walk", color: "", mode: "walking")
private let southeastern = ride("southeastern", mode: "national-rail", name: "Southeastern")
private let bus380 = ride("380")

private let diversion = "WOODLAND TERRACE, SE7: Route 380 is on diversion in both directions until 17:00 on Friday 30 October due to an unsafe structure."

@Suite("R39: a planned ride on a disrupted line is never shown as clean")
struct LegCautionR39Tests {
    let toWork = [walk, southeastern, walk, bus380, walk]

    @Test func theLinesAskedAboutAreTheRides() {
        #expect(LegCaution.lineIDs(toWork) == ["southeastern", "380"])
        // Once each, lower-cased; walks, missing ids and ids the broker would refuse are left out.
        #expect(LegCaution.lineIDs([ride("380"), ride("380"), ride("DLR", mode: "dlr"), ride(nil), ride(""), ride("a/b"), walk])
                == ["380", "dlr"])
        // At most 20.
        #expect(LegCaution.lineIDs((1...30).map { ride(String($0)) }).count == 20)
    }

    @Test func theDivertedBusCarriesTfLsReason() {
        let answer = LineStatusAnswer.statuses([
            LineStatusWire(lineId: "southeastern", lineName: "Southeastern", severity: 10, severityDescription: "Good Service",
                           isGoodService: true),
            LineStatusWire(lineId: "380", lineName: "380", severity: 0, severityDescription: "Special Service",
                           reason: diversion, isGoodService: false),
        ])
        #expect(LegCaution.cautions(for: toWork, answer: answer)
                == [.line(name: "380", status: "Special Service", reason: diversion)])
    }

    @Test func aGoodServiceSaysNothing() {
        let answer = LineStatusAnswer.statuses([
            LineStatusWire(lineId: "380", severity: 10, severityDescription: "Good Service", isGoodService: true),
        ])
        #expect(LegCaution.cautions(for: [bus380], answer: answer).isEmpty)
    }

    @Test func aStatusNotGoodByItsSeverityAloneIsACaution() {
        // An older wire without `isGoodService`: the severity decides (10 is good). Neither: not claimed good.
        let bySeverity = LineStatusAnswer.statuses([LineStatusWire(lineId: "380", severity: 6, severityDescription: "Severe Delays")])
        #expect(LegCaution.cautions(for: [bus380], answer: bySeverity) == [.line(name: "380", status: "Severe Delays", reason: nil)])
        for good in [10, 18, 19] {
            let goodBySeverity = LineStatusAnswer.statuses([LineStatusWire(lineId: "380", severity: good)])
            #expect(LegCaution.cautions(for: [bus380], answer: goodBySeverity).isEmpty, "severity \(good)")
        }
        // Review 1 (F1): above 10 the numbers aren't ordered: 15 Diverted, 16 Not Running are cautions.
        for bad in [15, 16, 20, 11] {
            let bySev = LineStatusAnswer.statuses([LineStatusWire(lineId: "380", severity: bad, severityDescription: "x")])
            #expect(LegCaution.cautions(for: [bus380], answer: bySev).count == 1, "severity \(bad)")
        }
        let unknown = LineStatusAnswer.statuses([LineStatusWire(lineId: "380")])
        #expect(LegCaution.cautions(for: [bus380], answer: unknown) == [.line(name: "380", status: "Service status unknown", reason: nil)])
    }

    @Test func idsMatchWhateverTheCase() {
        let answer = LineStatusAnswer.statuses([LineStatusWire(lineId: "DLR", severity: 9, severityDescription: "Minor Delays")])
        #expect(LegCaution.cautions(for: [ride("dlr", mode: "dlr", name: "DLR")], answer: answer)
                == [.line(name: "DLR", status: "Minor Delays", reason: nil)])
    }

    @Test func aLineTfLDidNotAnswerForIsNotClaimed() {
        // TfL answered for the 380 only: the Southeastern leg gets no caution and no claim.
        let answer = LineStatusAnswer.statuses([LineStatusWire(lineId: "380", severity: 10, isGoodService: true)])
        #expect(LegCaution.cautions(for: toWork, answer: answer).isEmpty)
    }

    @Test func aCheckThatFailedIsSaidOnce() {
        #expect(LegCaution.cautions(for: toWork, answer: .couldNotCheck) == [.couldNotCheck])
        // Nothing to ride (a walk): nothing to check.
        #expect(LegCaution.cautions(for: [walk], answer: .couldNotCheck).isEmpty)
    }

    @Test func anOlderBrokerClaimsNothing() {
        #expect(LegCaution.cautions(for: toWork, answer: .notAvailable).isEmpty)
    }

    @Test func blankWordsFromTheWireAreNotShown() {
        let answer = LineStatusAnswer.statuses([
            LineStatusWire(lineId: "380", lineName: "  ", severity: 0, severityDescription: "  ", reason: "   ", isGoodService: false),
        ])
        #expect(LegCaution.cautions(for: [bus380], answer: answer) == [.line(name: "380", status: "Service status unknown", reason: nil)])
    }

    @Test func theCommuteModelGetsTheSameAsDisruptions() throws {
        let list = LegCaution.disruptions([
            LineStatusWire(lineId: "380", lineName: "380", severity: 0, severityDescription: "Special Service", reason: diversion,
                           isGoodService: false),
            LineStatusWire(lineId: "486", severity: 10, severityDescription: "Good Service", isGoodService: true),
        ])
        #expect(list.count == 1)
        let d = try #require(list.first)
        #expect(d.category == "380: Special Service" && d.description == diversion)
    }

    @Test func theWordsSayTheLineTheStatusAndTfLsReason() {
        let c = LegCaution.line(name: "380", status: "Special Service", reason: diversion)
        #expect(c.text() == "380: Special Service. \(diversion) Check before you go.")
        #expect(c.text(.short) == "380: Special Service")
        #expect(c.text(.spoken).hasPrefix("Caution: 380, Special Service."))
        #expect(LegCaution.line(name: "DLR", status: "Minor Delays", reason: nil).text() == "DLR: Minor Delays. Check before you go.")
        #expect(LegCaution.couldNotCheck.text() == "Couldn't check service status. Check before you go.")
    }

    @Test func theWireDecodesTolerantly() throws {
        let json = #"[{"lineId":"380","lineName":"380","severity":0,"severityDescription":"Special Service","reason":"x","isGoodService":false},{"lineId":"486"}]"#
        let list = try JSONDecoder().decode([LineStatusWire].self, from: Data(json.utf8))
        #expect(list.count == 2 && list[1].severity == nil && list[1].isGoodService == nil)
    }
}
