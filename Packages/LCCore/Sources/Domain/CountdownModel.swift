import Foundation

// The legacy Countdown screen's numbers and words (Change 161, ledger R113, JB's field test of 15 Oct).
//
// The view used to capture the ring's "full point" in `.onAppear` (`@State referenceSeconds`), so every time the view
// appeared or was rebuilt the ring was "full" at whatever was left, and it read as a uniform grey at 8:21 and 3:12.
// The ring is now a pure function of the time left: the remaining fraction of a fixed window. It also said "Leave now"
// when the walk was longer than the time left, in a pale colour; that is "Too tight". All of it is here, total
// (NaN, a passed time, a huge walk), so the view is only drawing.

public struct CountdownModel: Equatable, Sendable {
    /// The ring is full at this much time left or more, and empties to nothing at the departure time. Ten minutes:
    /// long enough to be a visible countdown, short enough that the arc moves a visible step every few seconds
    /// (about 1.3 pt a second on the 260 pt ring).
    public static let ringWindow: TimeInterval = 600
    /// Under this many seconds the screen says DUE.
    public static let dueBelow = 60
    /// More than this many seconds past the departure time, the screen stops saying DUE: a passed time is never shown
    /// as live (CLAUDE.md robustness rule). A minute is the board's own tolerance for a vehicle still at the stop.
    public static let departedAfter = 60
    /// What the screen says once the time has passed by more than `departedAfter`.
    public static let departedText = "Departed \u{B7} check the board"
    /// Time to get from the door to the stop on top of the walk (the app's long-standing leave-by buffer).
    public static let leaveBuffer: TimeInterval = 60

    public enum Leave: Equatable, Sendable {
        /// There is time: leave by this moment.
        case onTime(walkMinutes: Int, leaveBy: Date)
        /// The leave-by moment has passed but the walk still makes it, so go now.
        case leaveNow(walkMinutes: Int)
        /// The walk is longer than the time left: the rider will not make it on foot.
        case tooTight(walkMinutes: Int)
    }

    /// Whether the departure time could be read at all. False: the screen says "--:--", never "DUE".
    public let hasTime: Bool
    /// Whole seconds left, never negative.
    public let remainingSeconds: Int
    /// The departure time is more than a minute in the past: the vehicle has most likely left.
    public let isDeparted: Bool
    /// 0...1: the fraction of the ring still drawn.
    public let progress: Double
    /// nil with no walk estimate or no readable time: no verdict is better than a wrong one.
    public let leave: Leave?
    /// R274 (Change 201): the departure is not counting down to a time: cancelled, or delayed with no estimate.
    public let notice: Notice?

    public enum Notice: Equatable, Sendable {
        case cancelled
        case delayed(lastExpected: Date?)
    }

    /// R274 (Change 201): from the departure's timing (`Departure.timing(now:)`), as every board reads it. Cancelled
    /// and delayed-with-no-estimate draw no ring, no countdown and no walk verdict; they say what is known.
    public init(timing: DepartureTiming, now: Date, walkSeconds: Int?) {
        switch timing {
        case .due(let when), .left(let when):
            self.init(expected: when, now: now, walkSeconds: walkSeconds)
        case .unknown:
            self.init(expected: nil, now: now, walkSeconds: walkSeconds)
        case .cancelled:
            self.init(notice: .cancelled)
        case .delayed(let lastExpected):
            self.init(notice: .delayed(lastExpected: lastExpected.flatMap { $0.isFiniteInstant ? $0 : nil }))
        }
    }

    private init(notice: Notice) {
        hasTime = false
        isDeparted = false
        remainingSeconds = 0
        progress = 0
        leave = nil
        self.notice = notice
    }

    public init(expected: Date?, now: Date, walkSeconds: Int?) {
        notice = nil
        guard let expected, expected.isFiniteInstant, now.isFiniteInstant else {
            hasTime = false
            isDeparted = false
            remainingSeconds = 0
            progress = 0
            leave = nil
            return
        }
        let left = expected.timeIntervalSince(now)
        hasTime = true
        isDeparted = left < -Double(Self.departedAfter)
        remainingSeconds = max(0, Int(safe: left))
        progress = left.isFinite ? min(1, max(0, left / Self.ringWindow)) : 0
        if isDeparted {
            // A vehicle that has left has no walk verdict: "Too tight" would be a stale answer shown as live.
            leave = nil
        } else if let walkSeconds, walkSeconds >= 0 {
            let minutes = max(1, Int(safe: (Double(walkSeconds) / 60).rounded(.up)))
            if Double(walkSeconds) > left {
                leave = .tooTight(walkMinutes: minutes)
            } else {
                let leaveBy = expected.addingTimeInterval(-Double(walkSeconds) - Self.leaveBuffer)
                leave = leaveBy < now ? .leaveNow(walkMinutes: minutes) : .onTime(walkMinutes: minutes, leaveBy: leaveBy)
            }
        } else {
            leave = nil
        }
    }

    public var isDue: Bool { hasTime && !isDeparted && remainingSeconds < Self.dueBelow }

    /// The ring's centre words: the clock while counting, "DUE" in the last minute, the departed wording once the
    /// time has passed, "--:--" when the time cannot be read.
    public var statusLabel: String {
        switch notice {
        case .cancelled?: return "Cancelled"
        case .delayed(let last?)?: return "Delayed \u{B7} last expected \(DepartureFormatting.clockTime(from: last))"
        case .delayed(nil)?: return "Delayed"
        case nil: break
        }
        if isDeparted { return Self.departedText }
        return isDue ? "DUE" : label
    }

    /// "8:21", "0:05"; "--:--" when the time cannot be read.
    public var label: String {
        guard hasTime else { return "--:--" }
        return String(format: "%d:%02d", remainingSeconds / 60, remainingSeconds % 60)
    }

    /// The walk row's words; nil when there is no verdict.
    public var leaveLabel: String? {
        switch leave {
        case nil: return nil
        case .onTime(let minutes, let leaveBy)?:
            return "\(minutes) min walk \u{B7} leave by \(DepartureFormatting.clockTime(from: leaveBy))"
        case .leaveNow(let minutes)?: return "Leave now \u{B7} \(minutes) min walk"
        case .tooTight(let minutes)?: return "Too tight \u{B7} \(minutes) min walk"
        }
    }

    /// The destination's direction on the card (CLAUDE.md: the official sign alone, else the worked-out heading from
    /// the boarding stop to where the vehicle is going). nil when neither is known: nothing is guessed.
    /// `sign` is the departure's `direction`; only an official sign word counts (TfL's "inbound" is not one).
    public static func directionLabel(sign: String?, from: Coordinate?, to: Coordinate?) -> DirectionLabel? {
        let signed = SignWord.clean(sign)
        var heading: CompassPoint8?
        if signed == nil, let from, let to, from.isUsablePlace, to.isUsablePlace,
           from.latitude != to.latitude || from.longitude != to.longitude {
            heading = CompassPoint8.from(bearing: Heading.bearing(from, to))
        }
        let label = DirectionLabel(sign: signed, heading: heading, basis: heading == nil ? .unknown : .endpoints)
        return label.isEmpty ? nil : label
    }
}

/// WCAG contrast, on hex colours ("#RRGGBB"). A colour that cannot be read is never trusted.
public enum ColorContrast: Sendable {
    private static func rgb(_ hex: String) -> (Double, Double, Double)? {
        var s = hex.trimmingCharacters(in: .whitespaces)
        if s.hasPrefix("#") { s.removeFirst() }
        guard s.count == 6, let v = UInt32(s, radix: 16) else { return nil }
        return (Double((v >> 16) & 0xFF) / 255, Double((v >> 8) & 0xFF) / 255, Double(v & 0xFF) / 255)
    }

    private static func luminance(_ c: (Double, Double, Double)) -> Double {
        func lin(_ x: Double) -> Double { x <= 0.03928 ? x / 12.92 : pow((x + 0.055) / 1.055, 2.4) }
        return 0.2126 * lin(c.0) + 0.7152 * lin(c.1) + 0.0722 * lin(c.2)
    }

    /// 1...21; 1 when either colour cannot be read.
    public static func ratio(_ a: String, _ b: String) -> Double {
        guard let ca = rgb(a), let cb = rgb(b) else { return 1 }
        let la = luminance(ca), lb = luminance(cb)
        return (max(la, lb) + 0.05) / (min(la, lb) + 0.05)
    }

    /// `hex` when it reads at `minimum`:1 against `background`, else `fallback`.
    public static func readable(_ hex: String, on background: String, fallback: String, minimum: Double) -> String {
        ratio(hex, background) >= minimum ? hex : fallback
    }
}
