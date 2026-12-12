import Foundation

/// A store that keeps values in memory only: previews, tests, and the app's default before the composition root
/// hands in Device's stores.
public final class MemoryKeyValueStore: KeyValueStore, @unchecked Sendable {
    private var values: [String: Any] = [:]
    private let lock = NSLock()
    public init(_ values: [String: Any] = [:]) { self.values = values }
    public func object(forKey key: String) -> Any? { lock.withLock { values[key] } }
    public func data(forKey key: String) -> Data? { object(forKey: key) as? Data }
    public func string(forKey key: String) -> String? { object(forKey: key) as? String }
    public func stringArray(forKey key: String) -> [String]? { object(forKey: key) as? [String] }
    public func bool(forKey key: String) -> Bool { object(forKey: key) as? Bool ?? false }
    public func double(forKey key: String) -> Double { object(forKey: key) as? Double ?? 0 }
    public func set(_ value: Any?, forKey key: String) { lock.withLock { values[key] = value } }
    public func set(_ value: Bool, forKey key: String) { lock.withLock { values[key] = value } }
    public func removeObject(forKey key: String) { lock.withLock { _ = values.removeValue(forKey: key) } }
}
