@testable import Domain
import Foundation
import Testing

// K82A (device, build 53): two Core rules.
//  - D4 the same disruption text listed by TfL under two severities (Severe Delays and Minor Delays share one reason) was shown
//    twice. One reason on one line is one notice, however many severities carry it.
//  - D6 Near Me listed a station with the label of a mode switched OFF in Settings > Transit Modes ("Woolwich Arsenal DLR · Bus ·
//    National Rail" with DLR off). `ModeSelection.visibleModes` is what a label may name.
// Failure modes: F1 same text two severities; F2 same text, different spacing; F3 genuinely different texts stay two;
// F4 every mode off / station with only off modes keeps its modes (never an empty label); F5 nil param keeps all; F6 rail naming.

private let reason = "Jubilee Line: Severe delays west/northbound only due to an earlier faulty train at Westminster.\nMINOR DELAYS on the rest of the line due to an earlier faulty train at Finchley Road."

private func status(_ notices: [ServiceNoticeWire]) -> LineStatusWire {
    LineStatusWire(lineId: "jubilee", lineName: "Jubilee", severity: 6, severityDescription: "Severe Delays", reason: reason,
                   isGoodService: false, notices: notices, routes: nil)
}

@Suite("K82A D4: one disruption text is one notice")
struct DuplicateNoticeK82Tests {
    private let ride = [ServiceNotices.Ride(lineID: "jubilee", ride: NoticeRide(boarding: "NGW"))]

    @Test("F1: the same text under two severities shows once")
    func sameTextTwoSeverities() {
        let s = status([ServiceNoticeWire(severity: 6, severityDescription: "Severe Delays", text: reason),
                        ServiceNoticeWire(severity: 9, severityDescription: "Minor Delays", text: reason)])
        #expect(ServiceNotices.shown(.statuses([s]), rides: ride).count == 1)
    }

    @Test("F2: the same text with different spacing or line breaks shows once")
    func sameTextDifferentSpacing() {
        let spaced = reason.replacingOccurrences(of: "\n", with: "  ") + " "
        let s = status([ServiceNoticeWire(severity: 6, severityDescription: "Severe Delays", text: reason),
                        ServiceNoticeWire(severity: 9, severityDescription: "Minor Delays", text: spaced)])
        #expect(ServiceNotices.shown(.statuses([s]), rides: ride).count == 1)
    }

    @Test("F1b: the worst severity is kept whichever is listed first")
    func worstSeverityWins() {
        for order in [[9, 6], [6, 9]] {
            let desc = [6: "Severe Delays", 9: "Minor Delays"]
            let s = status(order.map { ServiceNoticeWire(severity: $0, severityDescription: desc[$0], text: reason) })
            let shown = ServiceNotices.shown(.statuses([s]), rides: ride)
            #expect(shown.count == 1 && shown.first?.status == "Severe Delays", "order \(order)")
        }
    }

    @Test("F3: two different messages stay two")
    func differentTexts() {
        let s = status([ServiceNoticeWire(severity: 6, severityDescription: "Severe Delays", text: reason),
                        ServiceNoticeWire(severity: 9, severityDescription: "Minor Delays", text: "Jubilee Line: lift out of use at Canning Town.")])
        #expect(ServiceNotices.shown(.statuses([s]), rides: ride).count == 2)
    }
}

@Suite("K82A D6: a label never names a mode that is switched off")
struct VisibleModesK82Tests {
    @Test("F5: nil param keeps every mode")
    func nilKeeps() { #expect(ModeSelection.visibleModes(["dlr", "bus", "national-rail"], param: nil) == ["dlr", "bus", "national-rail"]) }

    @Test("DLR and Underground off drop only those labels")
    func dropsOff() {
        #expect(ModeSelection.visibleModes(["dlr", "bus", "national-rail"], param: "bus,rail,overground") == ["bus", "national-rail"])
        #expect(ModeSelection.visibleModes(["tube", "bus"], param: "bus") == ["bus"])
    }

    @Test("F6: rail is the app's word for the broker's national-rail")
    func railNaming() {
        #expect(ModeSelection.visibleModes(["national-rail", "dlr"], param: "rail") == ["national-rail"])
        #expect(ModeSelection.visibleModes(["national-rail", "dlr"], param: "dlr") == ["dlr"])
    }

    @Test("F4: a station with only off modes, or every mode off, keeps what it has (never an empty label)")
    func neverEmpty() {
        #expect(ModeSelection.visibleModes(["dlr"], param: "bus") == ["dlr"])
        #expect(ModeSelection.visibleModes(["dlr", "tube"], param: ModeSelection.noneParam) == ["dlr", "tube"])
        #expect(ModeSelection.visibleModes([], param: "bus").isEmpty)
    }
}
