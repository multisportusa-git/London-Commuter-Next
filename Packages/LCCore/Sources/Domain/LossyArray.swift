import Foundation

/// A JSON array that decodes element by element: an element that cannot be
/// read is dropped and counted, and the rest are kept (robustness R23, plan
/// section 8: "decoding tolerates a bad row"). A JSON `null` or a missing
/// key is the caller's call (`decodeIfPresent`); anything that is not an
/// array still throws, so a malformed answer is never mistaken for an empty
/// one.
public struct LossyArray<Element: Decodable & Sendable>: Decodable, Sendable {
    public let elements: [Element]
    /// How many elements were dropped as unreadable.
    public let dropped: Int

    public init(elements: [Element] = [], dropped: Int = 0) {
        self.elements = elements
        self.dropped = dropped
    }

    public init(from decoder: Decoder) throws {
        var container = try decoder.unkeyedContainer()
        var kept: [Element] = []
        var dropped = 0
        while !container.isAtEnd {
            do {
                kept.append(try container.decode(Element.self))
            } catch {
                dropped += 1
                // Move past the bad element: a failed decode leaves the
                // container where it was, and `Skip` reads anything.
                _ = try container.decode(Skip.self)
            }
        }
        self.elements = kept
        self.dropped = dropped
    }

    private struct Skip: Decodable {}
}
