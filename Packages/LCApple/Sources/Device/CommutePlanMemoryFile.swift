import Application
import Domain
import Foundation

extension CommutePlanMemory {
    /// `Application Support/LondonCommuter/Commute/commute-last-good.json` (`commute-last-good-qa.json` for a QA run); nil
    /// when the system gives no Application Support directory (nothing is then kept across a launch).
    public static func standard(fileManager: FileManager = .default, qa: Bool = false) -> CommutePlanMemory? {
        guard let base = fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else { return nil }
        let name = qa ? "commute-last-good-qa.json" : "commute-last-good.json"
        return CommutePlanMemory(store: FileTripSnapshotStore(url: base.appendingPathComponent("LondonCommuter/Commute/\(name)", isDirectory: false)))
    }
}
