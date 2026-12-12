import CoreGraphics

// A145: non-overlapping stop labels for the expanded map view. Stops are sorted by priority
// (lower value = higher priority); a label whose frame would intersect an already-placed frame
// is dropped.

/// Resolves which stop labels to show without overlap in the expanded map.
public struct MapLabelLayout {
    /// One stop to consider for labelling.
    public struct Stop {
        public let id: String
        /// The label's anchor in screen coordinates (the stop's projected map position).
        public let point: CGPoint
        /// Lower value = higher priority (0 = boarding, 1 = alighting, 2 = interchange, …).
        public let priority: Int

        public init(id: String, point: CGPoint, priority: Int) {
            self.id = id; self.point = point; self.priority = priority
        }
    }

    /// Returns the subset of stops whose labels fit without overlapping, sorted by priority.
    /// Greedy: sort by priority ascending, place each stop only if its label frame does not
    /// intersect any already-placed frame (centered on the stop's point).
    public static func layout(_ stops: [Stop], labelSize: CGSize) -> [Stop] {
        let size = CGSize(width: max(labelSize.width, 8), height: max(labelSize.height, 8))
        let sorted = stops.sorted { $0.priority < $1.priority }
        var placed: [Stop] = []
        var frames: [CGRect] = []
        for stop in sorted {
            let frame = CGRect(
                x: stop.point.x - size.width / 2,
                y: stop.point.y - size.height / 2,
                width: size.width,
                height: size.height
            )
            if !frames.contains(where: { $0.intersects(frame) }) {
                placed.append(stop)
                frames.append(frame)
            }
        }
        return placed
    }
}
