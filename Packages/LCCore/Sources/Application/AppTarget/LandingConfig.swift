import Domain
import Foundation
import Observation

/// The landing page's saved settings: the greeting and the bubbles' names, places and order. Robust to bad stored data.
@Observable
@MainActor
public final class LandingConfig {
    static let greetingKey = "landing.greeting"
    static let bubblesKey = "landing.bubbles"

    @ObservationIgnored private let defaults: any KeyValueStore

    public var greeting: String {
        didSet { defaults.set(greeting, forKey: Self.greetingKey) }
    }
    public var bubbles: [LandingBubble] {
        didSet {
            if let data = try? JSONEncoder().encode(bubbles) { defaults.set(data, forKey: Self.bubblesKey) }
        }
    }

    public init(defaults: any KeyValueStore) {
        self.defaults = defaults
        greeting = defaults.string(forKey: Self.greetingKey) ?? LandingRules.defaultGreeting
        let stored = defaults.data(forKey: Self.bubblesKey).flatMap { try? JSONDecoder().decode([LandingBubble].self, from: $0) }
        bubbles = LandingRules.sanitised(stored)
    }

    /// The greeting drawn: empty or blank falls back to "Heya".
    public var shownGreeting: String { LandingRules.shownGreeting(greeting) }

    public func rename(_ id: String, to name: String) { bubbles = LandingRules.renamed(bubbles, id: id, to: name) }

    /// Moves the bubble at `index` one place up (-1) or down (+1); out of range changes nothing.
    public func move(_ index: Int, by delta: Int) {
        let target = index + delta
        guard bubbles.indices.contains(index), bubbles.indices.contains(target) else { return }
        bubbles.swapAt(index, target)
    }

    /// Adds a trimmed place to a bubble, once; blank adds nothing.
    public func addPlace(_ name: String, to id: String) {
        let t = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty, let i = bubbles.firstIndex(where: { $0.id == id }), !bubbles[i].places.contains(t) else { return }
        bubbles[i].places.append(t)
    }

    public func resetToDefaults() {
        greeting = LandingRules.defaultGreeting
        bubbles = LandingRules.defaultBubbles()
    }

    /// Hands the chosen place to the Planner, which looks it up and clears the keys; the start only when the rider
    /// changed it from the current location.
    public func sendToPlanner(_ place: String, from start: String?) {
        defaults.set(place, forKey: PlannerStore.prefillKey)
        if let start, !start.isEmpty { defaults.set(start, forKey: PlannerStore.prefillStartKey) }
        else { defaults.removeObject(forKey: PlannerStore.prefillStartKey) }
    }
}
