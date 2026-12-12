import Foundation

/// Where the suites' data lives in LC Next (R-INT, 10 Dec). v4's suites read `CommuterCoreTests/Fixtures/...` beside their
/// own folder and `docs/qa/...` at the repo root; in LC Next the core fixtures are the Domain suite's own
/// (`Packages/LCCore/Tests/DomainTests/Fixtures`, one copy, no symlink) and the QA corpus is `docs/qa/` at the tree root.
public enum TestFixtures {
    /// v4 `CommuterCoreTests/Fixtures` -> LC Next `Packages/LCCore/Tests/DomainTests/Fixtures`.
    public static let coreRoot = SourceTree.root.appendingPathComponent("Packages/LCCore/Tests/DomainTests/Fixtures", isDirectory: true)
    /// v4 `docs/qa` (repo root) -> LC Next `docs/qa` (tree root).
    public static let qaRoot = SourceTree.root.appendingPathComponent("docs/qa", isDirectory: true)

    /// A core fixture by its path under v4's `CommuterCoreTests/Fixtures/` (`broker/board-rail.json`, `replay`).
    public static func core(_ relative: String) -> URL { coreRoot.appendingPathComponent(relative) }
    /// A QA corpus file or folder by its path under v4's `docs/qa/`.
    public static func qa(_ relative: String, isDirectory: Bool = false) -> URL { qaRoot.appendingPathComponent(relative, isDirectory: isDirectory) }
}
