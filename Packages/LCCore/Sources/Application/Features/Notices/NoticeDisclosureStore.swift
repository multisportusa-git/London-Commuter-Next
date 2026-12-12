import Domain
import Foundation
import Observation


/// The user's collapse and expand choices, shared by every screen and kept across launches by whoever made it (the
/// composition root saves `memory` where it likes; `save` is called after each change).
@MainActor
@Observable
public final class NoticeDisclosureStore {
    public private(set) var memory: NoticeDisclosureMemory
    @ObservationIgnored private let save: (Data?) -> Void

    public init(saved: Data? = nil, save: @escaping (Data?) -> Void = { _ in }) {
        memory = NoticeDisclosureMemory.decode(saved)
        self.save = save
    }

    public func isExpanded(_ notice: ShownNotice) -> Bool { memory.isExpanded(notice) }

    /// The rider's own choice for this notice, nil when they have made none (P1-C-7).
    public func choice(for notice: ShownNotice) -> Bool? { memory.choice(for: notice) }

    /// Records the rider's choice of how this notice is shown.
    public func set(_ notice: ShownNotice, expanded: Bool) {
        memory.set(notice.id, expanded: expanded)
        save(memory.encoded())
    }

    public func toggle(_ notice: ShownNotice) {
        memory.set(notice.id, expanded: !memory.isExpanded(notice))
        save(memory.encoded())
    }
}
