import Foundation

/// The word for the thing the rider is on, from a leg's raw mode string ("bus", "national-rail"...). The legacy route
/// view's pill said "Your train" for a bus (R392, Change 231): every sentence that names the vehicle takes it from here.
/// Same words as `WireMode.nounKey` (train, bus, tram, boat, cabin), as plain text for the tracker's headline, which has
/// no copy catalogue. An unknown mode is "service", never "train".
public enum VehicleWord {
    public static func word(forMode mode: String?) -> String {
        guard let mode else { return "service" }
        switch WireMode(wire: mode) {
        case .bus, .replacementBus: return "bus"
        case .tube, .dlr, .overground, .elizabethLine, .nationalRail: return "train"
        case .tram: return "tram"
        case .riverBus: return "boat"
        case .cableCar: return "cabin"
        case .walking, .unknown: return "service"
        }
    }

    /// "buses", "trains": for "Changing trains".
    public static func plural(_ word: String) -> String { word.hasSuffix("s") ? word + "es" : word + "s" }
}

extension VehicleWord {
    /// "Train", "Bus": a sentence's first word.
    public static func capitalised(_ word: String) -> String { word.prefix(1).uppercased() + word.dropFirst() }

    /// Where the vehicle waits: a train at a platform, a bus or tram at a stop, a boat at a pier (CLAUDE.md: a bus, tram or
    /// pier boarding point is never a "Platform").
    public static func boardingPlace(_ word: String) -> String {
        switch word {
        case "train": "platform"
        case "boat": "pier"
        default: "stop"
        }
    }
}
