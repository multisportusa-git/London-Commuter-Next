import Foundation

// Total arithmetic for the engines (ledger R16, robustness audit 14 Oct).
//
// `Int(someDouble)` traps on NaN, on infinity and on anything past Int's range, and a trap kills the app. The
// tracking engines never produce such a value today (JSON carries no NaN and every division is guarded), but
// one that did get in would take the app down. These are the one place that rule lives: use them instead of
// bare `Int(_:)` on a measured Double, and test a coordinate or a chainage with them before it is used.

extension Int {
    /// The largest magnitude `init(safe:)` returns: far beyond any distance (a million km) or time (31 years)
    /// the app handles, and inside Int's range on every platform, the Watch's 32-bit Int included (10^15
    /// didn't compile for arm64_32).
    public static let safeLimit = 1_000_000_000

    /// `Int(x)` (truncating toward zero) that cannot trap: NaN is 0, and anything past `safeLimit`, infinity
    /// included, is clamped to it.
    public init(safe x: Double) {
        if x.isNaN { self = 0 }
        else if x >= Double(Int.safeLimit) { self = Int.safeLimit }
        else if x <= -Double(Int.safeLimit) { self = -Int.safeLimit }
        else { self = Int(x) }
    }
}

extension Double {
    /// self when it is a real number, else nil.
    public var finiteOrNil: Double? { isFinite ? self : nil }
}

extension Date {
    /// A Date can hold NaN or infinity (`Date(timeIntervalSinceReferenceDate: .nan)`); every comparison with
    /// one is false, which silently freezes whatever waits on it.
    public var isFiniteInstant: Bool { timeIntervalSinceReferenceDate.isFinite }
}

extension Coordinate {
    /// A place the app can use: finite, on the globe, and not the (0, 0) a missing value decodes to.
    public var isUsablePlace: Bool {
        latitude.isFinite && longitude.isFinite && abs(latitude) <= 90 && abs(longitude) <= 180
            && !(latitude == 0 && longitude == 0)
    }
}
