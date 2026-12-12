import Application
import SwiftUI

// ADR-025 (accepted by JB 2026-10-14 21:42, presentation brief decision 7): a theme's id is open. Each theme target
// declares its own (`extension ThemeID { public static let convoy = ThemeID("convoy") }`), so a new theme never edits
// the Chassis (F10). The list of themes lives only in `ThemeRegistry.entries` (CommuterThemes; each theme with the
// templates it is built for, Change 217); an unknown stored or launch-argument id falls back there. Raw values are
// stable: a stored preference and `-theme <id>` keep working (ADR-011, no key renames).

/// A theme's stable id (like `TemplateID`).
public struct ThemeID: RawRepresentable, Hashable, Sendable, CustomStringConvertible {
    public let rawValue: String

    public init(rawValue: String) { self.rawValue = rawValue }
    public init(_ rawValue: String) { self.rawValue = rawValue }

    public var description: String { rawValue }
}

/// One appearance a theme's tokens are drawn in (ADR-026 point 1).
public enum Appearance: Sendable, Hashable, CaseIterable {
    case light, dark

    /// The appearance for a SwiftUI colour scheme (the system setting; nothing in the app sets a day/night scheme for
    /// these screens, and `.look()` pins a one-appearance theme's own). A scheme SwiftUI adds later reads as light.
    public init(_ scheme: ColorScheme) {
        switch scheme {
        case .dark: self = .dark
        case .light: self = .light
        @unknown default: self = .light
        }
    }
}

/// The appearances a theme supports (spec 1.3 `supports: Appearances`).
public struct Appearances: OptionSet, Sendable, Hashable {
    public let rawValue: Int
    public init(rawValue: Int) { self.rawValue = rawValue }

    public static let light = Appearances(rawValue: 1 << 0)
    public static let dark = Appearances(rawValue: 1 << 1)
    public static let both: Appearances = [.light, .dark]

    public init(_ appearance: Appearance) {
        self = appearance == .light ? .light : .dark
    }

    public func contains(_ appearance: Appearance) -> Bool { contains(Appearances(appearance)) }
}
