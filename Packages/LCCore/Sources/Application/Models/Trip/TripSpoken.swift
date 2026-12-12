import Domain
import Foundation

// What VoiceOver says for each trip slot (design S5/S4 section 1: one sentence per row/slot). Pure functions of the
// model, so a test can read exactly what a theme speaks; skins use these as the accessibility label and never build a
// sentence of their own. Pieces are joined with ", " (punctuation, not words); every word comes from copy
// (`.spoken` variants), so the direction label says which part is signed and which is worked out.

extension TripDirectionModel {
    /// "Eastbound, as signed, heading north, worked out by the app".
    public func spoken() -> String {
        [sign?.text(.spoken), heading?.text(.spoken)].compactMap { $0 }.joined(separator: ", ")
    }
}

extension TripProgressRowModel {
    /// The stop with its state ("Charlton, passed"), where the rider boards or gets off, its time, and why the time is
    /// not live.
    public func spoken(now: Date) -> String {
        var parts: [String] = [statusLine?.text(.spoken) ?? name.value]
        parts += markers.map { $0.text(.spoken) }
        if let time { parts.append(BoardFormat.clock(time.value)) }
        if let honesty { parts.append(honesty.text(.spoken)) }
        return parts.joined(separator: ", ")
    }
}

extension TripScreenModel {
    /// The spoken label for one slot; "" for a slot this model does not draw.
    public func spoken(_ slot: SlotID, now: Date) -> String {
        func join(_ parts: [String?]) -> String { parts.compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: ", ") }
        switch slot {
        case .tripHeader:
            guard let h = header else { return "" }
            return join([h.from.value, (h.to ?? h.towards)?.value, Phrase(h.mode.nounKey).text(.spoken), h.line?.value, h.direction?.spoken(),
                         h.legPosition?.text(.spoken)])
        case .tripNow:
            if let empty = self.now.emptyState { return empty.text(.spoken) }
            return join([self.now.instruction.text(.spoken), self.now.then?.text(.spoken), self.now.proposal?.text(.spoken),
                         self.now.question?.text(.spoken)])
        case .tripVehicle:
            guard let v = vehicle else { return "" }
            return join([v.line.value, v.frontDisplay?.value, v.place?.text(.spoken) ?? v.point?.value, v.side?.text(.spoken),
                         v.platformChange?.text(.spoken), v.direction?.spoken(), v.whichOne?.text(.spoken), v.eitherWorks?.text(.spoken),
                         v.departs.map { BoardFormat.clock($0.value) }, v.departsHonesty?.text(.spoken)])
        case .tripProgress:
            return progress.map { $0.spoken(now: now) }.joined(separator: ". ")
        case .tripNextStop:
            guard let n = nextStop else { return "" }
            return join([n.label.text(.spoken), n.at.map { BoardFormat.clock($0.value) }])
        case .tripETA:
            guard let e = eta else { return "" }
            return join([e.label?.text(.spoken), e.uncertainty?.text(.spoken), e.stopsLeft?.text(.spoken)])
        case .tripFooter:
            return join([footerLine(now: now)?.text(.spoken), updated(now: now)?.text(.spoken)])
        default: return ""
        }
    }
}
