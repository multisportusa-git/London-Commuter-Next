import Domain
import Foundation

/// Settings › "Show fares" (Change 228, JB 17 Oct): fares help visitors and riders new to the city but bother veteran
/// commuters, so they are OFF unless the rider turns them on. One per-device value under the new key
/// `display.showFares.v1` (no renames, ADR-011); only CommuterData touches UserDefaults (F2).
///
/// Only a stored Bool counts. Nothing stored, or anything else (a string "YES", a number, a later build's shape), reads
/// as off and is left where it is: reading never writes. Every place that draws a fare asks `shown(_:showFares:)`,
/// which gives nil when the setting is off, so the screen draws no fare text and leaves no gap.
public enum FareDisplay {
    public static let key = "display.showFares.v1"

    /// The saved setting; off when absent or not a Bool.
    public static func read(_ defaults: any KeyValueStore) -> Bool {
        // `as? Bool` alone would also take NSNumber 0/1, and `bool(forKey:)` takes "YES": require a real boolean.
        guard let number = defaults.object(forKey: key) as? NSNumber,
              CFGetTypeID(number) == CFBooleanGetTypeID() else { return false }
        return number.boolValue
    }

    /// Saves the setting (only the Settings row calls this, through `AppSettings`).
    public static func write(_ on: Bool, to defaults: any KeyValueStore) {
        defaults.set(on, forKey: key)
    }

    /// The fare to draw: `fare` when the rider shows fares, nil otherwise (and nil stays nil).
    public static func shown(_ fare: JourneyFare?, showFares: Bool) -> JourneyFare? {
        showFares ? fare : nil
    }
}
