import Foundation

/// Change 227: where the rider's service-notice collapse choices are kept (`NoticeDisclosureMemory`'s JSON), under the
/// new key `serviceNoticeDisclosure.v1`. Only CommuterData touches UserDefaults (F2). Unreadable data is read as none
/// by the decoder, never a crash.
public struct NoticeChoices: @unchecked Sendable {
    public static let key = "serviceNoticeDisclosure.v1"
    private let defaults: any KeyValueStore

    public init(defaults: any KeyValueStore) {
        self.defaults = defaults
    }

    public func load() -> Data? { defaults.data(forKey: Self.key) }

    public func save(_ data: Data?) { defaults.set(data, forKey: Self.key) }
}
