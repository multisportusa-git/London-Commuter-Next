import Foundation

/// M0-P2-planner-1: the colours of the Planner's Search button. The label is always black or white, whichever reads better on
/// the plate (never the page ground, which is the accent's own neighbour in some looks); a disabled button dims the plate
/// toward the ground instead of fading the whole button, so its label stays legible.
public enum PlannerSearchButtonColours: Sendable {
    public struct Result: Equatable, Sendable {
        public let plateHex: String
        public let labelHex: String
    }

    private static let fallbackAccent = "#767676"
    private static let fallbackGround = "#FFFFFF"

    public static func resolve(accentHex: String, groundHex: String, enabled: Bool) -> Result {
        let accent = rgb(accentHex) != nil ? accentHex : fallbackAccent
        let ground = rgb(groundHex) != nil ? groundHex : fallbackGround
        let plate = enabled ? accent : mix(accent, ground, towardSecond: 0.6)
        let label = ColorContrast.ratio("#000000", plate) >= ColorContrast.ratio("#FFFFFF", plate) ? "#000000" : "#FFFFFF"
        return Result(plateHex: plate, labelHex: label)
    }

    private static func rgb(_ hex: String) -> (Int, Int, Int)? {
        var s = hex.trimmingCharacters(in: .whitespaces)
        if s.hasPrefix("#") { s.removeFirst() }
        guard s.count == 6, let v = UInt32(s, radix: 16) else { return nil }
        return (Int((v >> 16) & 0xFF), Int((v >> 8) & 0xFF), Int(v & 0xFF))
    }

    private static func mix(_ a: String, _ b: String, towardSecond t: Double) -> String {
        guard let x = rgb(a), let y = rgb(b) else { return a }
        func m(_ p: Int, _ q: Int) -> Int { Int((Double(p) * (1 - t) + Double(q) * t).rounded()) }
        return String(format: "#%02X%02X%02X", m(x.0, y.0), m(x.1, y.1), m(x.2, y.2))
    }
}
