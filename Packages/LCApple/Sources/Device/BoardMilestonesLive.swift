import Application
import Foundation
import os

/// Device's `BoardMilestones` (S3 acceptance 10): cold start to the first live board as an `os_signpost` interval `firstBoard`
/// (Instruments) and one log line with the time since the process started. Moved from Application's BoardStore (CORE rule).
public struct SignpostBoardMilestones: BoardMilestones {
    private static let signposter = OSSignposter(subsystem: "com.coresf.londoncommuter", category: "board")

    public init() {}

    public func firstBoardBegan() -> @Sendable (_ rows: Int) -> Void {
        let state = Self.signposter.beginInterval("firstBoard")
        return { rows in
            Self.signposter.endInterval("firstBoard", state)
            let ms = Int((Date().timeIntervalSince(ProcessStart.date)) * 1000)
            Logger(subsystem: "com.coresf.londoncommuter", category: "board")
                .notice("firstBoard \(ms, privacy: .public) ms since launch, \(rows, privacy: .public) rows")
            #if DEBUG
            print("[LC-VERIFY] firstBoard ms=\(ms) rows=\(rows)")
            #endif
        }
    }
}

/// When this process started (sysctl), for cold-start timings.
enum ProcessStart {
    static let date: Date = {
        var info = kinfo_proc()
        var size = MemoryLayout<kinfo_proc>.stride
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, getpid()]
        guard sysctl(&mib, 4, &info, &size, nil, 0) == 0 else { return Date() }
        let t = info.kp_proc.p_un.__p_starttime
        return Date(timeIntervalSince1970: TimeInterval(t.tv_sec) + TimeInterval(t.tv_usec) / 1_000_000)
    }()
}
