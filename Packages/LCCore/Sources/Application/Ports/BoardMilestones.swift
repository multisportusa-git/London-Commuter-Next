/// Port (S3 acceptance 10): cold start to the first live board. A board store begins the interval when it is made and ends it
/// once, at its first live board, with the row count. Device's adapter is the `firstBoard` signpost interval and one log line
/// with the time since the process started; the default records nothing.
public protocol BoardMilestones: Sendable {
    /// Begins the interval; the returned closure ends it (called at most once).
    func firstBoardBegan() -> @Sendable (_ rows: Int) -> Void
}

/// Records nothing (tests, previews).
public struct NoBoardMilestones: BoardMilestones {
    public init() {}
    public func firstBoardBegan() -> @Sendable (_ rows: Int) -> Void { { _ in } }
}
