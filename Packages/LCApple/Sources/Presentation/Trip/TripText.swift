import Application
import Domain
import SwiftUI

// The trip screen's text helpers, shared by the Chassis default layout and every theme. They style words; they never
// write them (a sentence comes from `TripLine.runs`, a label from a `Phrase`).

public enum TripText {
    /// A sentence's runs as one styled string: the sign word regular and first, the computed heading italic
    /// (CLAUDE.md "direction label"). Plain and sign runs carry no style, so the surrounding type role shows through.
    /// `slanted`: the theme's slanted face for a custom font with no italic (JB, 20 Oct, decision 6); the computed run is
    /// drawn in it instead of the emphasis.
    public static func attributed(_ runs: [TripTextRun], slanted: Font? = nil) -> AttributedString {
        var out = AttributedString()
        for run in runs {
            var piece = AttributedString(run.text)
            if run.style == .computed {
                if let slanted { piece.font = slanted } else { piece.inlinePresentationIntent = .emphasized }
            }
            out += piece
        }
        return out
    }
}

/// One trip sentence: styled for the eye, spoken (sign vs computed said aloud) for VoiceOver. A worked-out heading is
/// followed by its compass needle (Change 132), sized and weighted from `textStyle` and `weight`: pass the Dynamic
/// Type style and weight of the font the caller applies (`.font(.title2.bold())` → `.title2`, `.bold`).
public struct TripSentence: View {
    let runs: [TripTextRun]
    let spoken: String
    let textStyle: Font.TextStyle
    let weight: Font.Weight

    public init(_ line: TripLine, _ variant: CopyVariant = .full, textStyle: Font.TextStyle = .body,
                weight: Font.Weight = .regular) {
        runs = line.runs(variant)
        spoken = line.text(.spoken)
        self.textStyle = textStyle
        self.weight = weight
    }

    /// Already-styled runs with their own spoken form (a theme's labelled field).
    public init(runs: [TripTextRun], spoken: String, textStyle: Font.TextStyle = .body, weight: Font.Weight = .regular) {
        self.runs = runs
        self.spoken = spoken
        self.textStyle = textStyle
        self.weight = weight
    }

    public var body: some View {
        TripRunsText(runs, textStyle: textStyle, weight: weight).accessibilityLabel(spoken)
    }
}

/// The direction label: sign word (regular) first, computed heading (italic) after it, then its arrow; VoiceOver
/// says which is signed and which is worked out (the arrow is not read: the spoken heading already says it). Used by
/// the trip screen and the Station Board, in the Chassis layout and in every theme that draws the label as one piece.
public struct TripDirectionText: View {
    let direction: TripDirectionModel

    public init(_ direction: TripDirectionModel) { self.direction = direction }

    public var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: Space.xs) {
            if let sign = direction.sign { Text(sign.text()) }
            if let heading = direction.heading {
                HStack(alignment: .firstTextBaseline, spacing: Space.xxs) {
                    Text(heading.text()).boundItalic()
                    HeadingArrow(direction.headingPoint)
                }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(direction.spoken())
    }
}

extension CompassPoint8 {
    /// How far the arrow after a computed heading is turned from north, clockwise (JB, 14 Oct: one solid arrowhead,
    /// `location.north.fill`, rotated to the heading). nil for `.unknown`: no arrow.
    public var arrowDegrees: Double? {
        switch self {
        case .n: 0
        case .ne: 45
        case .e: 90
        case .se: 135
        case .s: 180
        case .sw: 225
        case .w: 270
        case .nw: 315
        case .unknown: nil
        }
    }
}

/// The arrow drawn after a computed heading ("*NB* ▲"-style; JB 14 Oct): the solid navigation arrowhead, turned to
/// the heading. It is a symbol, not a word: sized by the surrounding font (so it grows with Dynamic Type), coloured
/// by the surrounding foreground style (the heading text's), and hidden from VoiceOver. Draws nothing for no point.
public struct HeadingArrow: View {
    /// The SF Symbol every theme uses for it.
    public static let symbolName = "location.north.fill"
    /// The compass point it is turned to (nil: nothing drawn).
    public let point: CompassPoint8?

    public init(_ point: CompassPoint8?) { self.point = point }

    public var body: some View {
        if let degrees = point?.arrowDegrees {
            Image(systemName: Self.symbolName)
                .imageScale(.small)
                .rotationEffect(.degrees(degrees))
                .accessibilityHidden(true)
        }
    }
}

/// Whether the trip's controls respond. Nothing but scrolling and the lock itself responds while locked
/// (CLAUDE.md "Lock"): the cover (PR-C) stops taps, and these controls are also disabled, so they read as dimmed to
/// VoiceOver and nothing fires under a pocket tap even where scrolling is let through.
public enum TripActionGate {
    public static func isEnabled(_ lock: AppLockState) -> Bool { !lock.isLocked }
}

private struct LockGate: ViewModifier {
    @Environment(\.appLock) private var lock

    func body(content: Content) -> some View {
        content
            .disabled(!TripActionGate.isEnabled(lock))
            .accessibilityHint(lock.isLocked ? Phrase(.lockInertHint).text(.spoken) : "")
    }
}

/// A trip control: one button that sends the action's trip intent and does nothing while the app is locked (it is
/// disabled, so VoiceOver reads it as dimmed). Both the Chassis layout and every theme draw their actions through it;
/// the caller supplies the label and the button style.
public struct TripActionButton<Label: View>: View {
    let action: TripAction
    let send: (Intent) -> Void
    let label: Label

    public init(_ action: TripAction, send: @escaping (Intent) -> Void, @ViewBuilder label: () -> Label) {
        self.action = action
        self.send = send
        self.label = label()
    }

    public var body: some View {
        Button { send(action.intent) } label: { label }
            .accessibilityLabel(action.title.text(.spoken))
            .a11yID(A11yID.tripAction(action.a11yKey))
            .lockGated()
    }
}

extension TripAction {
    /// The id tail for the action's button; `end` and `confirmEnd` differ (the same words, two steps).
    var a11yKey: String {
        switch self {
        case .imOn: "im-on"
        case .madeIt: "made-it"
        case .undo: "undo"
        case .accept: "accept"
        case .decline: "decline"
        case .end: "end"
        case .confirmEnd: "confirm-end"
        case .keep: "keep"
        }
    }
}

/// Hands a theme whether the app is locked, so it can mark its controls (a theme names no Core type).
public struct TripLockReader<Content: View>: View {
    @Environment(\.appLock) private var lock
    let content: (Bool) -> Content

    public init(@ViewBuilder content: @escaping (Bool) -> Content) { self.content = content }

    public var body: some View { content(lock.isLocked) }
}

extension View {
    /// Disables a trip control while the app is locked.
    public func lockGated() -> some View { modifier(LockGate()) }
}

extension TripSkins {
    /// The skin that draws `slot`; nil for a slot that isn't a trip slot.
    public func skin(for slot: SlotID) -> Skin<TripScreenModel>? {
        switch slot {
        case .tripHeader: tripHeader
        case .tripNow: tripNow
        case .tripVehicle: tripVehicle
        case .tripProgress: tripProgress
        case .tripNextStop: tripNextStop
        case .tripETA: tripETA
        case .tripFooter: tripFooter
        default: nil
        }
    }
}

extension StopStatus {
    /// A mark for each stop state on the progress rail (symbols, not words; the rail's words are the stop names).
    public var symbolName: String {
        switch self {
        case .passed: "checkmark.circle"
        case .current: "circle.inset.filled"
        case .next: "arrow.right.circle.fill"
        case .upcoming: "circle"
        case .skipped: "xmark.circle"
        case .unknown: "questionmark.circle"
        }
    }
}

extension WireMode {
    /// The own-drawn glyph for a leg's mode (no operator logos): the same symbols as a find-a-board row's
    /// (`StationGlyph`), so one mode is one glyph across the app, in every template and theme; a walking leg has its own.
    public var glyphSymbolName: String {
        switch self {
        case .bus, .replacementBus: StationGlyph.bus.symbolName
        case .tube: StationGlyph.tube.symbolName
        case .dlr: StationGlyph.dlr.symbolName
        case .overground: StationGlyph.overground.symbolName
        case .elizabethLine: StationGlyph.elizabethLine.symbolName
        case .nationalRail: StationGlyph.nationalRail.symbolName
        case .tram: StationGlyph.tram.symbolName
        case .riverBus: StationGlyph.riverBus.symbolName
        case .cableCar: StationGlyph.cableCar.symbolName
        case .walking: "figure.walk"
        case .unknown: StationGlyph.neutral.symbolName
        }
    }
}
