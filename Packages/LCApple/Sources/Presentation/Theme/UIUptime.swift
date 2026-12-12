// UI time without device calls (UI review, 10 Dec): seconds on the suspending clock (the same base as the phone's uptime:
// it stops while the phone sleeps), counted from the first use in this process. Only differences are meaningful, as they
// were with `ProcessInfo.systemUptime`, which a UI target may not read.
public enum UIUptime {
    private static let origin = SuspendingClock.now

    /// Seconds since the first use in this process.
    public static var seconds: Double {
        let d = origin.duration(to: SuspendingClock.now).components
        return Double(d.seconds) + Double(d.attoseconds) / 1e18
    }
}
