import Application
import Domain
import Foundation

/// Which build is running: marketing version, build number and the git SHA the Xcode "Stamp build info"
/// phase wrote into Info.plist as `GitSHA` (scripts/git-sha.sh; a trailing "+" means uncommitted changes).
/// Shown in Settings > About and written into every diagnostics file, so a screenshot or a log says exactly
/// which installed build it came from.
public struct BuildInfo: Equatable, Sendable {
    public let version: String
    public let build: String
    public let sha: String

    public init(version: String, build: String, sha: String) {
        self.version = version; self.build = build; self.sha = sha
    }

    public init(info: [String: Any]?) {
        self.init(version: info?["CFBundleShortVersionString"] as? String ?? "?",
                  build: info?["CFBundleVersion"] as? String ?? "?",
                  sha: info?["GitSHA"] as? String ?? "unknown")
    }

    public static var main: BuildInfo { BuildInfo(info: Bundle.main.infoDictionary) }

    /// "v1.0 (14)": the short label used on the Settings hub row.
    public var label: String { "v\(version) (\(build))" }

    /// "v1.0 (14) · ad45154": label plus SHA, for About and diagnostics.
    public var longLabel: String { "\(label) · \(sha)" }
}
