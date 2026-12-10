import Domain
import Foundation

/// A copy key with its placeholder values: the only way words reach a
/// theme (spec 1.2 rule 2, F3, F8). A value is either data (already
/// `Sourced` in the model it came from) or another phrase, resolved in the
/// same variant, so the spoken form of "[EB]" reads "about eastbound".
public struct Phrase: Sendable, Equatable {
    public indirect enum Value: Sendable, Equatable {
        case text(String)
        case phrase(Phrase)
    }

    public let key: CopyKey
    public let values: [String: Value]

    public init(_ key: CopyKey, _ values: [String: Value] = [:]) {
        self.key = key
        self.values = values
    }

    /// Shorthand for data values.
    public init(_ key: CopyKey, text values: [String: String]) {
        self.init(key, values.mapValues { .text($0) })
    }

    public func text(_ variant: CopyVariant = .full) -> String {
        key.text(variant, values.mapValues { v in
            switch v {
            case .text(let s): s
            case .phrase(let p): p.text(variant)
            }
        })
    }
}
