import Domain
import Presentation
import Application
import SwiftUI

// Wireframe's trip screen (S5 design section 1 + plan decision 4): every trip slot as a labelled box, every field
// the model carries named and drawn, none dropped (F4). Skins read `TripScreenModel` and send intents; they hold no
// logic and write no words: a sentence is drawn from `TripLine.runs` (sign word regular and first, computed heading
// italic), every other word is a `Phrase`, and VoiceOver reads the model's `spoken(_:now:)`. Field and state names
// printed in grey are the wireframe's own labels (hidden from VoiceOver), like the board's.

/// One named field of a trip slot: styled runs (so the sign word and the computed heading can differ), its spoken
/// form, and a stable id (numbered when a name repeats).
struct TripField: Identifiable {
    let name: SlotField
    let runs: [TripTextRun]
    let spoken: String
    /// The arrow after a computed heading (nil for every other field).
    var arrow: HeadingArrow?
    var id = ""

    var text: String { runs.map(\.text).joined() }

    init(_ name: SlotField, _ text: String, spoken: String? = nil, style: TripTextStyle = .plain) {
        self.name = name
        self.runs = [TripTextRun(text, style)]
        self.spoken = spoken ?? text
    }

    init(_ name: SlotField, runs: [TripTextRun], spoken: String) {
        self.name = name
        self.runs = runs
        self.spoken = spoken
    }
}

/// Every field of every trip slot, in drawing order. The views draw exactly these lists, and the field-presence test
/// (F4) checks them against what the model and the fixtures carry, so a field cannot be dropped unnoticed.
enum TripFields {
    static func numbered(_ fields: [TripField?]) -> [TripField] {
        var seen: [SlotField: Int] = [:]
        return fields.compactMap { f in
            guard var f else { return nil }
            f.id = "\(f.name.rawValue)#\(seen[f.name, default: 0])"
            seen[f.name, default: 0] += 1
            return f
        }
    }

    /// A field with words; an empty or blank value is not drawn (a placeholder never stands for a field).
    static func phrase(_ name: SlotField, _ p: Phrase?) -> TripField? {
        guard let p, !p.text().trimmingCharacters(in: .whitespaces).isEmpty else { return nil }
        return TripField(name, p.text(), spoken: p.text(.spoken))
    }

    static func text(_ name: SlotField, _ s: String?) -> TripField? {
        guard let s, !s.trimmingCharacters(in: .whitespaces).isEmpty else { return nil }
        return TripField(name, s)
    }

    static func clock(_ name: SlotField, _ d: Date?) -> TripField? {
        d.map { TripField(name, BoardFormat.clock($0)) }
    }

    /// A sentence in styled runs (`TripLine.runs()`), with the words VoiceOver says for it (`text(.spoken)`): the sign
    /// word is regular and first, the computed heading italic, and the spoken form says which is which.
    static func sentence(_ name: SlotField, _ line: ([TripTextRun], String)?) -> TripField? {
        line.map { TripField(name, runs: $0.0, spoken: $0.1) }
    }

    static func direction(_ d: TripDirectionModel?) -> [TripField?] {
        [d?.sign.map { TripField(.sign, $0.text(), spoken: $0.text(.spoken), style: .sign) },
         d?.heading.map {
             var f = TripField(.heading, $0.text(), spoken: $0.text(.spoken), style: .computed)
             f.arrow = HeadingArrow(d?.headingPoint)
             return f
         }]
    }

    static func header(_ h: TripHeaderModel) -> [TripField] {
        numbered([
            text(.from, h.from.value), text(.to, h.to?.value), text(.towards, h.towards?.value),
            TripField(.mode, Phrase(h.mode.nounKey).text(), spoken: Phrase(h.mode.nounKey).text(.spoken)),
            text(.line, h.line?.value),
        ] + direction(h.direction) + [phrase(.legs, h.legPosition)])
    }

    static func now(_ n: TripNowSlotModel) -> [TripField] {
        if let empty = n.emptyState { return numbered([phrase(.instruction, empty)]) }
        return numbered([sentence(.instruction, (n.instruction.runs(), n.instruction.text(.spoken))),
                   sentence(.nextStep, n.then.map { ($0.runs(), $0.text(.spoken)) }),
                   sentence(.proposal, n.proposal.map { ($0.runs(), $0.text(.spoken)) }), phrase(.prompt, n.question)])
    }

    static func vehicle(_ v: TripVehicleModel) -> [TripField] {
        numbered([
            TripField(.mode, Phrase(v.mode.nounKey).text(), spoken: Phrase(v.mode.nounKey).text(.spoken)),
            text(.line, v.line.value), text(.frontDisplay, v.frontDisplay?.value),
            // "Stop M" / "Platform 3"; the bare point when its kind is unknown.
            phrase(.place, v.place) ?? text(.place, v.point?.value),
            phrase(.sideOfRoad, v.side),
            sentence(.platform, v.platformChange.map { ($0.runs(), $0.text(.spoken)) }),
        ] + direction(v.direction) + [
            phrase(.whichOne, v.whichOne), phrase(.eitherWorks, v.eitherWorks),
            clock(.departs, v.departs?.value), phrase(.honesty, v.departsHonesty),
        ])
    }

    static func row(_ r: TripProgressRowModel, index: Int) -> [TripField] {
        numbered([
            TripField(.callingPoint, String(index + 1)),
            // The stop with its state in words ("Charlton, passed"); the symbol (StopStatus.symbolName) beside it.
            phrase(.station, r.statusLine) ?? text(.station, r.name.value), clock(.time, r.time?.value),
            r.isBoarding ? phrase(.boarding, Phrase(.tripMarkerBoard)) : nil,
            r.isAlighting ? phrase(.alighting, Phrase(.tripMarkerAlight)) : nil,
            phrase(.honesty, r.honesty),
        ])
    }

    static func nextStop(_ n: TripNextStopModel) -> [TripField] {
        numbered([phrase(.nextStop, n.label), clock(.time, n.at?.value)])
    }

    static func eta(_ e: TripETAModel) -> [TripField] {
        numbered([phrase(.eta, e.label), phrase(.uncertainty, e.uncertainty), phrase(.stopsLeft, e.stopsLeft)])
    }

    static func footer(_ m: TripScreenModel, now: Date) -> [TripField] {
        numbered([
            // The state line says why the data is not live; an identifier (a reason code) is never drawn.
            phrase(.state, m.footerLine(now: now)), phrase(.updated, m.updated(now: now)),
        ])
    }
}

/// How hard a box's outline speaks (Wireframe is monochrome): calm 1x, "now" 3x, an alert 3x and doubled.
enum TripEmphasisMark {
    static func width(_ e: TripEmphasis, base: CGFloat) -> CGFloat {
        switch e {
        case .calm: base
        case .now, .alert: base * 3
        }
    }

    static func isDoubled(_ e: TripEmphasis) -> Bool { e == .alert }
}

/// A labelled box whose outline carries the slot's emphasis.
struct TripBox<Content: View>: View {
    let slot: SlotID
    let c: SlotContext
    let emphasis: TripEmphasis
    @ViewBuilder let content: Content

    init(_ slot: SlotID, _ c: SlotContext, emphasis: TripEmphasis = .calm, @ViewBuilder content: () -> Content) {
        self.slot = slot
        self.c = c
        self.emphasis = emphasis
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Space.xs) {
            Text(slot.rawValue).role(c.tokens.type.caption).foregroundStyle(c.tokens.colors.textSecondary)
                .accessibilityHidden(true)
            content
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(Space.s)
        .overlay(Rectangle().stroke(c.tokens.colors.separator, lineWidth: TripEmphasisMark.width(emphasis, base: c.tokens.shape.stroke)))
        .overlay {
            if TripEmphasisMark.isDoubled(emphasis) {
                Rectangle().stroke(c.tokens.colors.separator, lineWidth: c.tokens.shape.stroke).padding(Space.xs)
            }
        }
        .foregroundStyle(c.tokens.colors.textPrimary)
    }
}

/// "name: value", the name in grey. A long value wraps at its words and shrinks a little rather than being cut.
struct TripFieldView: View {
    let f: TripField
    let c: SlotContext

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: Space.xs) {
            Text(f.name.rawValue).role(c.tokens.type.caption).foregroundStyle(c.tokens.colors.textSecondary)
                .accessibilityHidden(true)
            HStack(alignment: .firstTextBaseline, spacing: Space.xxs) {
                // A sentence's worked-out heading carries its needle inline (Change 132); the direction fields'
                // runs carry no point, so their needle is `f.arrow`, never both.
                TripRunsText(f.runs, textStyle: c.tokens.type.body.style, weight: c.tokens.type.body.weight)
                    .fixedSize(horizontal: false, vertical: true)
                    .minimumScaleFactor(0.7)
                f.arrow
            }
            .role(c.tokens.type.body).foregroundStyle(c.tokens.colors.textPrimary)
        }
    }
}

/// A slot's fields as one VoiceOver element reading the model's own sentence.
struct TripFieldStack: View {
    let fields: [TripField]
    let spoken: String
    let c: SlotContext

    var body: some View {
        VStack(alignment: .leading, spacing: Space.xxs) {
            ForEach(fields) { TripFieldView(f: $0, c: c) }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(spoken)
    }
}

/// The proposal's choices and the trip's controls: each sends one trip intent, and none responds while locked.
struct TripActionList: View {
    let actions: [TripAction]
    let c: SlotContext

    var body: some View {
        TripLockReader { locked in content(locked: locked) }
    }

    @ViewBuilder private func content(locked: Bool) -> some View {
        if !actions.isEmpty {
            VStack(alignment: .leading, spacing: Space.xs) {
                Text(SlotField.actions.rawValue).role(c.tokens.type.caption).foregroundStyle(c.tokens.colors.textSecondary)
                    .accessibilityHidden(true)
                ForEach(Array(actions.enumerated()), id: \.element) { i, action in
                    TripActionButton(action, send: c.send) {
                        Text(action.title.text()).role(c.tokens.type.body)
                            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                            .padding(.horizontal, Space.s)
                            .overlay(Rectangle().stroke(c.tokens.colors.separator,
                                                        style: StrokeStyle(lineWidth: c.tokens.shape.stroke, dash: locked ? [4] : [])))
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(c.tokens.colors.textPrimary)
                    .padding(.top, TripActionLayout.gap(at: i, in: actions))
                }
            }
        }
    }
}

/// One stop on the rail: its marker, then every field.
struct TripProgressRow: View {
    let r: TripProgressRowModel
    let index: Int
    let c: SlotContext
    @Environment(\.chassisClock) private var clock

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: Space.s) {
            Image(systemName: r.status.symbolName).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: Space.xxs) {
                ForEach(TripFields.row(r, index: index)) { f in
                    TripFieldView(f: f, c: c).strikethrough(r.status == .skipped && f.name == .station)
                }
            }
        }
        .opacity(r.status == .passed ? c.tokens.dim(0.6) : 1)
        .padding(.vertical, Space.xxs)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(r.spoken(now: clock.now()))
    }
}

extension ThemeWireframe {
    @MainActor static var tripSkins: TripSkins {
        TripSkins(
            tripHeader: { m, c in AnyView(TripBox(.tripHeader, c) {
                TripFieldStack(fields: m.header.map(TripFields.header) ?? [], spoken: m.spoken(.tripHeader, now: Date()), c: c)
            }) },
            tripNow: { m, c in AnyView(TripBox(.tripNow, c, emphasis: m.now.emphasis) {
                TripFieldStack(fields: TripFields.now(m.now), spoken: m.spoken(.tripNow, now: Date()), c: c)
                TripActionList(actions: m.now.actions, c: c)
            }) },
            tripVehicle: { m, c in AnyView(TripBox(.tripVehicle, c) {
                TripFieldStack(fields: m.vehicle.map(TripFields.vehicle) ?? [], spoken: m.spoken(.tripVehicle, now: Date()), c: c)
            }) },
            tripProgress: { m, c in AnyView(TripBox(.tripProgress, c) {
                let keys = m.stopKeys
                ForEach(Array(m.progress.enumerated()), id: \.offset) { i, r in
                    // Change 231: the row opens in place (the Chassis's shared row and panel).
                    ExpandableStopRow(row: r, position: i, keys: keys, primary: c.tokens.colors.textPrimary,
                                      secondary: c.tokens.colors.textSecondary) { _ in TripProgressRow(r: r, index: i, c: c) }
                }
            }) },
            tripNextStop: { m, c in AnyView(TripBox(.tripNextStop, c) {
                TripFieldStack(fields: m.nextStop.map(TripFields.nextStop) ?? [], spoken: m.spoken(.tripNextStop, now: Date()), c: c)
            }) },
            tripETA: { m, c in AnyView(TripBox(.tripETA, c) {
                TripFieldStack(fields: m.eta.map(TripFields.eta) ?? [], spoken: m.spoken(.tripETA, now: Date()), c: c)
            }) },
            tripFooter: { m, c in AnyView(TripBox(.tripFooter, c) {
                ChassisTick { date in
                    TripFieldStack(fields: TripFields.footer(m, now: date), spoken: m.spoken(.tripFooter, now: date), c: c)
                }
            }) })
    }
}
