import Domain
import Foundation

// Change 231: what an open stop shows. Built from the same `NowModel` as the rest of the trip screen, so it can only say
// what the data has: the platform, stop letter or pier at the stop (the boarding stop's from the vehicle, the others' only
// when the data carries one: National Rail gives a platform at every calling point), the side of the road, the direction
// (signage takes precedence, Change 124), where the vehicle is heading, the lines, and the stop's time with its source.
// A stop code or step-free access is not in the data yet, so it is not here (never a placeholder standing for one).

/// `tripProgress` > one stop, opened. Words are `Phrase`s from CommuterCopy; a theme never builds a sentence.
public struct TripStopDetailModel: Sendable, Equatable {
    /// "Platform 3" / "Stop M"; nil when the kind is unknown (the raw `point` is then drawn).
    public let place: Phrase?
    /// The raw point ("M", "3").
    public let point: Sourced<String>?
    public let side: Phrase?
    /// Only on the boarding stop: the direction from there (sign word alone, else the computed heading).
    public let direction: TripDirectionModel?
    /// "Towards North Greenwich".
    public let towards: Phrase?
    /// "Served by bus 486" (R392: the vehicle word, from the leg's mode; unknown mode says "service").
    public let servedBy: Phrase?
    /// "Departs 11:00" / "Arrives 11:03" / "Called at 11:03".
    public let when: Phrase?

    public init(place: Phrase? = nil, point: Sourced<String>? = nil, side: Phrase? = nil, direction: TripDirectionModel? = nil,
                towards: Phrase? = nil, servedBy: Phrase? = nil, when: Phrase? = nil) {
        self.place = place; self.point = point; self.side = side; self.direction = direction
        self.towards = towards; self.servedBy = servedBy; self.when = when
    }

    public static let empty = TripStopDetailModel()

    /// The lines of the panel, in reading order. The direction is drawn apart (it has a sign word and an arrow).
    public var lines: [Phrase] {
        [place ?? point.map { Phrase(.tripPointPier, text: ["point": $0.value]) }, side, towards, servedBy, when].compactMap { $0 }
    }

    /// Nothing to say beyond the stop's name and time: the panel says so, in words.
    public var hasNothingMore: Bool { lines.isEmpty && (direction?.isEmpty ?? true) }

    /// What VoiceOver reads for the open panel, in order ("Platform 3, This side of the road, Eastbound, as signed, ...").
    public func spoken() -> String {
        if hasNothingMore { return Phrase(.tripStopDetailNothingMore).text(.spoken) }
        var parts: [String] = []
        if let place { parts.append(place.text(.spoken)) } else if let point { parts.append(point.value) }
        if let side { parts.append(side.text(.spoken)) }
        if let direction, !direction.isEmpty { parts.append(direction.spoken()) }
        for p in [towards, servedBy, when] { if let p { parts.append(p.text(.spoken)) } }
        return parts.joined(separator: ", ")
    }
}

extension TripStopDetailModel {
    /// The detail of one stop of the current leg. Pure: the same stop and model give the same detail.
    static func make(_ s: TripProgressStop, in m: NowModel, nationalRail nr: Bool) -> TripStopDetailModel {
        let ref: StopRef? = s.isBoarding ? m.leg.board : (s.isAlighting ? m.leg.alight : nil)
        // The rider boards at the vehicle's own point (a platform change lands there); else the plan's; else the stop's.
        let rawPoint: String?
        let kind: BoardingPointKind
        if s.isBoarding, let p = m.vehicle?.boardingPoint.point {
            rawPoint = p; kind = m.vehicle?.boardingPoint.pointKind ?? .unknown
        } else if let p = ref?.point {
            rawPoint = p; kind = ref?.pointKind ?? .unknown
        } else {
            rawPoint = s.point; kind = s.pointKind
        }
        let at = m.generatedAt
        let sourced = rawPoint.map { Sourced($0, source: TripScreenModel.source(s.time?.basis ?? .live, nr), asOf: at) }
        let place = rawPoint.flatMap { p in kind.copyKey.map { Phrase($0, text: ["point": p]) } }

        let direction = s.isBoarding ? m.leg.direction.map(TripDirectionModel.init).flatMap { $0.isEmpty ? nil : $0 } : nil
        let towards = s.status == .passed ? nil : m.leg.towards.flatMap { t in
            StationSearchCleanup.shownName(t).isEmpty ? nil : Phrase(.tripStopDetailTowards, text: ["place": StationSearchCleanup.shownName(t)])
        }
        // The lines the data names: the leg's own, and (at the boarding stop) the look-alikes it says also work.
        var lines: [String] = []
        if let line = m.leg.line?.name, !line.isEmpty { lines.append(line) }
        if s.isBoarding {
            let have = lines
            lines += (m.vehicle?.lookAlikes ?? []).map(\.name).filter { !$0.isEmpty && !have.contains($0) }
        }
        let servedBy = lines.isEmpty ? nil : Phrase(.tripStopDetailServedBy, ["lines": .text(lines.joined(separator: " · ")), "vehicle": .phrase(Phrase(m.leg.mode.nounKey))])

        let when: Phrase? = s.time?.best.map { t in
            let key: CopyKey = s.status == .passed ? .tripStopDetailCalled : (s.isBoarding ? .tripStopDetailDeparts : .tripStopDetailArrives)
            return Phrase(key, text: ["time": BoardFormat.clock(t)])
        }
        return TripStopDetailModel(place: place, point: sourced, side: ref.flatMap { TripScreenModel.side($0.side) }, direction: direction,
                                   towards: towards, servedBy: servedBy, when: when)
    }
}
