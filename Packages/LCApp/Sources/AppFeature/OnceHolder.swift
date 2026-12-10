import Combine
import SwiftUI

/// Keeps one value for a view's lifetime under `@StateObject` (made once, on first use), for an `@Observable` model whose
/// making has side effects (a location driver): `@State` would make and drop one on every view init. SwiftUI tracks the
/// model's own properties through Observation.
final class OnceHolder<Value>: ObservableObject {
    let value: Value
    init(_ make: () -> Value) { value = make() }
}
