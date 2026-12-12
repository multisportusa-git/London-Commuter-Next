/// The app's key-value preferences, as a port (trial T3): Application reads and writes settings through it; Device's
/// `UserDefaults` is the adapter. The methods are the ones v4's settings code uses, with UserDefaults' meaning.
public protocol KeyValueStore: AnyObject, Sendable {
    func object(forKey key: String) -> Any?
    func data(forKey key: String) -> Data?
    func string(forKey key: String) -> String?
    func stringArray(forKey key: String) -> [String]?
    func bool(forKey key: String) -> Bool
    func double(forKey key: String) -> Double
    func set(_ value: Any?, forKey key: String)
    func set(_ value: Bool, forKey key: String)
    func removeObject(forKey key: String)
}
import Foundation
