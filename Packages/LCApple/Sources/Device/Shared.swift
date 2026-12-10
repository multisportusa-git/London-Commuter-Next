import Application
import Domain
import Foundation
/// Device: the process-wide instances v4 reached as statics, built from the real stores (trial T3). In LC Next the
/// shell builds them once and injects them; these keep v4's call sites compiling during the move.
extension LabsFlags { public static let shared = LabsFlags(defaults: AppDefaults.current, launch: .current) }
extension NearbyCacheStore { public static let standard = NearbyCacheStore(defaults: UserDefaults.standard) }
extension NoticeDisclosureStore {
    /// The app's choices, kept in the app's defaults across launches (built in Device: it owns the store).
    @MainActor public static let app: NoticeDisclosureStore = {
        let choices = NoticeChoices(defaults: AppDefaults.current)
        return NoticeDisclosureStore(saved: choices.load()) { choices.save($0) }
    }()
}
