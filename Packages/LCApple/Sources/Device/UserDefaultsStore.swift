import Application
import Foundation
/// Device: UserDefaults is the KeyValueStore adapter (trial T3).
extension UserDefaults: KeyValueStore, @unchecked @retroactive Sendable {}
