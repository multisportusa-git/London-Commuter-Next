import Foundation

// Cycle 1 trip contract: the resume-after-kill file (A1; S5.2). Shape only: PR-A3 writes it atomically (file
// protection until first unlock), reads it at launch, and applies the ghost-trip expiry. Decoding never throws to
// the caller: a corrupt file gives nil (discard it), an unknown enum value from a newer build gives `.unknown`
// and the rest of the snapshot is kept. Recovery never touches JB's saved Home/Work.

/// What TripSession remembers about one leg across polls and launches.
public struct LegMemory: Codable, Sendable, Hashable {
    public var legID: String
    public var phase: LegPhase
    /// The run being followed (nil until found; `.held` for DLR).
    public var run: RunKey?
    /// The last estimate before it was dropped ("Delayed · last expected 09:17").
    public var lastExpected: Date?
    public var boardedAt: Date?
    public var alightedAt: Date?
    /// "I'm on" was tapped (so auto on-board never undoes it).
    public var userConfirmedBoarded: Bool
    public var issues: [TripIssueKind]
    // PR-A3 (additive; a file without them decodes as before):
    /// The departure time shown for the run at the boarding stop (the held DLR train's time, too).
    public var departure: Date?
    /// The first time seen for this run: the "was" of "Now 08:11, was 08:13".
    public var firstSeen: Date?
    /// The last platform or stop letter the data named (kept through a poll that hides it, R27).
    public var platform: String?
    /// The platform before a change ("Now platform 2 (was 1)").
    public var wasPlatform: String?
    // Change 168 (additive; a file without them decodes as before):
    /// Why the app ended this leg (nil while it runs). `.unconfirmed` / `.atNextStop`: no arrival was seen, and
    /// `alightedAt` stays nil (no arrival time is claimed).
    public var ended: LegEndReason?
    /// When the leg is reckoned to have ended (the arrival, the fix at the next stop, or the expected arrival for an
    /// unconfirmed end): where the next leg's walk counts from (`LegHandover.readyAt`).
    public var endedAt: Date? { didSet { endedAt = endedAt.flatMap { $0.isFiniteInstant ? $0 : nil } } }

    public init(legID: String, phase: LegPhase, run: RunKey? = nil, lastExpected: Date? = nil, boardedAt: Date? = nil,
                alightedAt: Date? = nil, userConfirmedBoarded: Bool = false, issues: [TripIssueKind] = [],
                departure: Date? = nil, firstSeen: Date? = nil, platform: String? = nil, wasPlatform: String? = nil,
                ended: LegEndReason? = nil, endedAt: Date? = nil) {
        self.legID = legID; self.phase = phase; self.run = run; self.lastExpected = lastExpected
        self.boardedAt = boardedAt; self.alightedAt = alightedAt
        self.userConfirmedBoarded = userConfirmedBoarded; self.issues = issues
        self.departure = departure; self.firstSeen = firstSeen
        self.platform = Placeholder.platform(platform); self.wasPlatform = Placeholder.platform(wasPlatform)
        self.ended = ended; self.endedAt = endedAt.flatMap { $0.isFiniteInstant ? $0 : nil }
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(legID: try c.decode(String.self, forKey: .legID), phase: c.tolerant(LegPhase.self, .phase) ?? .unknown,
                  run: c.tolerant(RunKey.self, .run), lastExpected: c.tolerant(Date.self, .lastExpected),
                  boardedAt: c.tolerant(Date.self, .boardedAt), alightedAt: c.tolerant(Date.self, .alightedAt),
                  userConfirmedBoarded: c.tolerant(Bool.self, .userConfirmedBoarded) ?? false,
                  issues: c.lossy(TripIssueKind.self, .issues),
                  departure: c.tolerant(Date.self, .departure), firstSeen: c.tolerant(Date.self, .firstSeen),
                  platform: c.tolerant(String.self, .platform), wasPlatform: c.tolerant(String.self, .wasPlatform),
                  ended: c.tolerant(LegEndReason.self, .ended), endedAt: c.tolerant(Date.self, .endedAt))
    }
}

/// The versioned trip file.
public struct TripSnapshot: Codable, Sendable, Hashable {
    /// Bump on a change an older reader would misread; additive fields don't need a bump.
    public static let currentVersion = 1
    /// A ghost trip expires this long after arrival (plan section 5).
    public static let ghostExpiry: TimeInterval = 15 * 60

    public var version: Int
    public var savedAt: Date
    public var plan: PlannedTrip
    public var legIndex: Int
    /// What the session remembers per leg, matched to the plan by `legID` (`memory(for:)`), never by position: a
    /// dropped unreadable element can't shift one leg's memory onto another.
    public var legs: [LegMemory]
    /// The last model shown, so a relaunch draws it (with its age) before the first poll.
    public var lastNow: NowModel?
    public var arrivedAt: Date?

    public init(savedAt: Date, plan: PlannedTrip, legIndex: Int, legs: [LegMemory], lastNow: NowModel? = nil, arrivedAt: Date? = nil) {
        self.version = Self.currentVersion
        self.savedAt = savedAt; self.plan = plan
        self.legIndex = min(max(0, legIndex), max(0, plan.legs.count - 1))
        self.legs = legs; self.lastNow = lastNow; self.arrivedAt = arrivedAt
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        // A newer file may mean something this build would misread: refuse it (the caller discards it, the rider
        // sees no trip rather than a wrong one).
        let version = c.tolerant(Int.self, .version) ?? 0
        if version > Self.currentVersion {
            throw DecodingError.dataCorruptedError(forKey: .version, in: c, debugDescription: "snapshot v\(version) is newer than v\(Self.currentVersion)")
        }
        self.init(savedAt: c.tolerant(Date.self, .savedAt) ?? .distantPast, plan: try c.decode(PlannedTrip.self, forKey: .plan),
                  legIndex: c.tolerant(Int.self, .legIndex) ?? 0, legs: c.lossy(LegMemory.self, .legs),
                  lastNow: c.tolerant(NowModel.self, .lastNow), arrivedAt: c.tolerant(Date.self, .arrivedAt))
        self.version = version
    }

    /// The memory of one plan leg, by id; nil when none was kept (or it was unreadable).
    public func memory(for legID: String) -> LegMemory? { legs.first { $0.legID == legID } }

    /// The one encoder and decoder for the file (and the Watch relay of `NowModel`).
    public static func encoder() -> JSONEncoder {
        let e = JSONEncoder()
        e.dateEncodingStrategy = .millisecondsSince1970
        e.outputFormatting = [.sortedKeys]
        return e
    }

    public static func decoder() -> JSONDecoder {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .millisecondsSince1970
        return d
    }

    public func encoded() -> Data? { try? Self.encoder().encode(self) }

    /// nil for anything unreadable (corrupt, truncated, missing the plan) or newer than `currentVersion`: the caller
    /// discards the file.
    public static func decode(_ data: Data) -> TripSnapshot? { try? decoder().decode(TripSnapshot.self, from: data) }
}
