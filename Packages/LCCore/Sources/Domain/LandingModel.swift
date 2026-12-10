import Foundation

// Q4: the landing page's bubbles and greeting rules, kept free of UI so they are unit-testable. The app's `LandingConfig`
// stores these through UserDefaults.

/// One quick-destination bubble: a named group of places. "Favourites" is the fixed one (the rider's saved stations).
public struct LandingBubble: Codable, Identifiable, Hashable, Sendable {
    public var id: String
    public var name: String
    public var places: [String]

    public static let favouritesID = "favourites"
    public var isFavourites: Bool { id == Self.favouritesID }

    public init(id: String, name: String, places: [String]) {
        self.id = id
        self.name = name
        self.places = places
    }
}

public enum LandingRules {
    public static let defaultGreeting = "Heya"

    /// M0 audit U-6: whether the landing page opens this launch. Once per cold launch from the home screen; a QA launch
    /// (any catalogue argument) goes straight to the tabs unless it asks for the landing with `-qaLanding`.
    public static func showsOnLaunch(_ launch: DebugLaunch) -> Bool { launch.bool(.qaLanding) || !launch.isQASession }

    /// The greeting drawn: empty or blank falls back to "Heya".
    public static func shownGreeting(_ stored: String) -> String {
        let t = stored.trimmingCharacters(in: .whitespacesAndNewlines)
        return t.isEmpty ? defaultGreeting : t
    }

    public static func defaultBubbles() -> [LandingBubble] {
        [
            LandingBubble(id: LandingBubble.favouritesID, name: "Favourites", places: []),
            LandingBubble(id: "london-bridge", name: "London Bridge", places: ["London Bridge"]),
            LandingBubble(id: "central-london", name: "Central London", places: ["Charing Cross", "Oxford Circus", "Holborn"]),
            LandingBubble(id: "west-end", name: "West End", places: ["Leicester Square", "Piccadilly Circus", "Bond Street"]),
            LandingBubble(id: "airports", name: "Airports", places: ["Heathrow", "Gatwick", "London City", "Stansted", "Luton"]),
            LandingBubble(id: "train-stations", name: "Train Stations", places: [
                "Paddington", "Euston", "King's Cross St Pancras", "Liverpool Street", "Waterloo", "Victoria", "London Bridge", "Charing Cross",
            ]),
        ]
    }

    /// Stored bubbles made safe: nil or empty gives the defaults; duplicate ids, blank names, blank and duplicate places are
    /// dropped; Favourites is always present exactly once (put first if it was missing) and never carries places.
    public static func sanitised(_ stored: [LandingBubble]?) -> [LandingBubble] {
        guard let stored, !stored.isEmpty else { return defaultBubbles() }
        var seen = Set<String>()
        var out: [LandingBubble] = []
        for var b in stored {
            guard !b.id.isEmpty, seen.insert(b.id).inserted else { continue }
            if b.isFavourites {
                b.name = "Favourites"
                b.places = []
            } else {
                b.name = b.name.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !b.name.isEmpty else { continue }
                var places: [String] = []
                for p in b.places {
                    let t = p.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !t.isEmpty, !places.contains(t) { places.append(t) }
                }
                b.places = places
            }
            out.append(b)
        }
        if !out.contains(where: { $0.isFavourites }) {
            out.insert(LandingBubble(id: LandingBubble.favouritesID, name: "Favourites", places: []), at: 0)
        }
        return out
    }

    /// A rename: a blank name is refused (the old one stays), so saving never loses a bubble. Favourites cannot be renamed.
    public static func renamed(_ bubbles: [LandingBubble], id: String, to name: String) -> [LandingBubble] {
        let t = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty, let i = bubbles.firstIndex(where: { $0.id == id }), !bubbles[i].isFavourites else { return bubbles }
        var out = bubbles
        out[i].name = t
        return out
    }
}
