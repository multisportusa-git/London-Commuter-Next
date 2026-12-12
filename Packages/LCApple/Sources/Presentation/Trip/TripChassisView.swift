import Application
import Domain
import SwiftUI

/// The trip screen in the Chassis default layout (AR3): every slot as plain stacked text in system styles. It is what
/// a theme without `TripSkins` falls back to, and what every theme falls back to above its largest declared text size.
/// It draws every field the model carries; empty and unknown fields are not drawn. The model comes down, intents go
/// up (ADR-006). With Increase Contrast or Reduce Transparency on, everything is the solid pair.
public struct TripChassisView: View {
    public let model: TripScreenModel
    public let send: (Intent) -> Void
    @Environment(\.solidContrast) private var solid
    @Environment(\.chassisStaticLayout) private var staticLayout
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.appLock) private var lock
    @Environment(\.chassisClock) private var clock

    public init(model: TripScreenModel, send: @escaping (Intent) -> Void) {
        self.model = model
        self.send = send
    }

    private var primary: Color { solid?.foreground ?? .primary }
    // R94 (Change 157): the system's `.secondary` is under 4.5:1 in light mode; this reads in both.
    private var secondary: Color { solid?.foreground ?? ChassisSystemText.secondary }

    /// Parts that fit share a line; at accessibility sizes each has its own (AR3).
    private var lineLayout: AnyLayout {
        typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: Space.xxs))
            : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: Space.s))
    }

    public var body: some View {
        ChassisScroll(isStatic: staticLayout, bringIntoView: TripScrollTarget.slot(for: model)) {
            VStack(alignment: .leading, spacing: Space.m) {
                ServiceNoticeSlot(model.notices)
                ForEach(model.slots, id: \.self) { slot in slotView(slot).id(slot) }
            }
            .foregroundStyle(primary)
            .padding(Space.l)
            .frame(maxWidth: .infinity, alignment: .topLeading)
        }
        // Its own ground, in the scheme its text is drawn in (R87): never what a host happens to paint behind it.
        .background(ChassisSystemGround(solid: solid, paper: staticLayout).ignoresSafeArea())
        .refreshable { if TripActionGate.isEnabled(lock) { send(.trip(.refresh)) } }
        .chassisA11yOverride()
    }

    @ViewBuilder private func slotView(_ slot: SlotID) -> some View {
        switch slot {
        case .tripHeader: header
        case .tripNow: nowSlot
        case .tripVehicle: vehicle
        case .tripProgress: progress
        case .tripNextStop: nextStop
        case .tripETA: eta
        case .tripFooter: footer
        default: EmptyView()
        }
    }

    // Every line at its full height; a word longer than the line shrinks a little rather than being cut.
    private func wrap<V: View>(_ view: V) -> some View {
        view.fixedSize(horizontal: false, vertical: true).minimumScaleFactor(0.6)
    }

    // The same for a name (K10): shrinks as a whole until its longest word fits, never a break inside a word.
    private func wrapName<S: View>(_ text: String, _ style: @escaping (Text) -> S) -> some View {
        WholeWordText(text, style: style).fixedSize(horizontal: false, vertical: true)
    }

    // MARK: tripHeader

    @ViewBuilder private var header: some View {
        if let h = model.header {
            VStack(alignment: .leading, spacing: Space.xs) {
                let parts = TripChassisParts.header(h)
                if let from = parts.from { wrapName(from) { $0.font(.title2.bold()) }.accessibilityAddTraits(.isHeader) }
                if let to = parts.to { wrapName(to) { $0.font(.headline) } }
                lineLayout {
                    Text(Phrase(h.mode.nounKey).text())
                    if let line = parts.line { Text(line).bold() }
                    if let d = h.direction { TripDirectionText(d) }
                }
                .font(.subheadline)
                if let legs = TripChassisParts.phrase(h.legPosition) { Text(legs).font(.footnote).foregroundStyle(secondary) }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(model.spoken(.tripHeader, now: clock.now()))
        }
    }

    // MARK: tripNow

    private var nowSlot: some View {
        VStack(alignment: .leading, spacing: Space.s) {
            if let empty = model.now.emptyState {
                Text(empty.text()).font(.title2.bold()).accessibilityLabel(empty.text(.spoken))
            } else {
                wrap(TripSentence(model.now.instruction, textStyle: .title2, weight: .bold).font(.title2.bold()))
                if let then = model.now.then { wrap(TripSentence(then, textStyle: .subheadline).font(.subheadline).foregroundStyle(secondary)) }
                if let proposal = model.now.proposal { wrap(TripSentence(proposal, textStyle: .headline, weight: .semibold).font(.headline)) }
                if let question = TripChassisParts.phrase(model.now.question) {
                    wrap(Text(question).font(.headline)).accessibilityLabel(model.now.question?.text(.spoken) ?? question)
                }
            }
            ForEach(Array(model.now.actions.enumerated()), id: \.element) { i, action in
                TripActionButton(action, send: send) {
                    Text(action.title.text()).frame(maxWidth: .infinity, minHeight: 44)
                }
                .buttonStyle(.bordered)
                .chassisControlTint()
                .padding(.top, TripActionLayout.gap(at: i, in: model.now.actions))
            }
        }
    }

    // MARK: tripVehicle

    @ViewBuilder private var vehicle: some View {
        if let v = model.vehicle {
            VStack(alignment: .leading, spacing: Space.xs) {
                let parts = TripChassisParts.vehicle(v)
                lineLayout {
                    if let line = parts.line { wrapName(line) { $0.font(.title3.bold()) } }
                    if let front = parts.frontDisplay { wrapName(front) { $0.font(.headline) } }
                }
                if let place = parts.place { Text(place).font(.headline) }
                if let side = parts.side { Text(side).font(.subheadline) }
                if let change = v.platformChange { wrap(TripSentence(change, textStyle: .subheadline, weight: .bold).font(.subheadline.bold())) }
                if let d = v.direction { TripDirectionText(d).font(.subheadline) }
                if let which = parts.whichOne { Text(which).font(.subheadline.bold()) }
                if let either = parts.eitherWorks { wrap(Text(either).font(.subheadline)) }
                if let departs = v.departs { Text(BoardFormat.clock(departs.value)).font(.title3.monospacedDigit().bold()) }
                if let honesty = parts.honesty { Text(honesty).font(.footnote).foregroundStyle(secondary) }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(model.spoken(.tripVehicle, now: clock.now()))
        }
    }

    // MARK: tripProgress

    @ViewBuilder private var progress: some View {
        if !model.progress.isEmpty {
            VStack(alignment: .leading, spacing: Space.s) {
                let keys = model.stopKeys
                ForEach(Array(model.progress.enumerated()), id: \.offset) { position, row in
                    // Change 231: a tap opens the stop in place (the Chassis's shared row; plain outside a TripScreen).
                    ExpandableStopRow(row: row, position: position, keys: keys,
                                      primary: row.status == .passed ? secondary : primary, secondary: secondary) { _ in
                    HStack(alignment: .firstTextBaseline, spacing: Space.s) {
                        Image(systemName: row.status.symbolName).accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: Space.xxs) {
                            if let name = TripChassisParts.station(row) {
                                wrap(Text(name).strikethrough(row.status == .skipped)
                                    .fontWeight(row.status == .next || row.status == .current ? .bold : .regular))
                            }
                            ForEach(Array(row.markers.enumerated()), id: \.offset) { _, m in Text(m.text()).font(.footnote.bold()) }
                            if let honesty = TripChassisParts.phrase(row.honesty) { Text(honesty).font(.footnote).foregroundStyle(secondary) }
                        }
                        Spacer(minLength: Space.s)
                        if let t = row.time { Text(BoardFormat.clock(t.value)).monospacedDigit() }
                    }
                    // A passed stop is quieter, in a colour that still reads (R94: faded to 60% it was 4.1:1).
                    .foregroundStyle(row.status == .passed ? secondary : primary)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(row.spoken(now: clock.now()))
                    }
                }
            }
        }
    }

    // MARK: tripNextStop, tripETA

    @ViewBuilder private var nextStop: some View {
        if let n = model.nextStop {
            lineLayout {
                if let label = TripChassisParts.phrase(n.label) { wrap(Text(label).font(.headline)) }
                if let at = n.at { Text(BoardFormat.clock(at.value)).font(.headline.monospacedDigit()) }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(model.spoken(.tripNextStop, now: clock.now()))
        }
    }

    @ViewBuilder private var eta: some View {
        if let e = model.eta {
            VStack(alignment: .leading, spacing: Space.xxs) {
                if let label = TripChassisParts.phrase(e.label) { Text(label).font(.title3.bold()) }
                if let u = TripChassisParts.phrase(e.uncertainty) { Text(u).font(.footnote).foregroundStyle(secondary) }
                if let left = TripChassisParts.phrase(e.stopsLeft) { Text(left).font(.subheadline) }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(model.spoken(.tripETA, now: clock.now()))
        }
    }

    // MARK: tripFooter (ticks: the age counts up)

    private var footer: some View {
        ChassisTick { date in
            VStack(alignment: .leading, spacing: Space.xxs) {
                if let line = TripChassisParts.phrase(model.footerLine(now: date)) { Text(line).font(.headline) }
                if let updated = TripChassisParts.phrase(model.updated(now: date)) { Text(updated).font(.footnote).foregroundStyle(secondary) }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(model.spoken(.tripFooter, now: date))
        }
    }
}

/// The words the Chassis layout draws, with blank or whitespace-only values removed (a placeholder never stands for a
/// field). The view draws exactly these; tests read them.
enum TripChassisParts {
    static func clean(_ s: String?) -> String? {
        guard let s, !s.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        return s
    }

    static func phrase(_ p: Phrase?) -> String? { clean(p?.text()) }

    /// A progress row's stop with its state in words ("Charlton, passed"), or the name alone when the state is unknown.
    static func station(_ r: TripProgressRowModel) -> String? {
        phrase(r.statusLine) ?? clean(r.name.value)
    }

    /// `to` is the alighting stop, or the front-display words when it is unknown.
    static func header(_ h: TripHeaderModel) -> (from: String?, to: String?, line: String?) {
        (clean(h.from.value), clean(h.to?.value) ?? clean(h.towards?.value), clean(h.line?.value))
    }

    struct Vehicle: Equatable {
        var line, frontDisplay, place, side, whichOne, eitherWorks, honesty: String?
    }

    static func vehicle(_ v: TripVehicleModel) -> Vehicle {
        Vehicle(line: clean(v.line.value), frontDisplay: clean(v.frontDisplay?.value),
                place: phrase(v.place) ?? clean(v.point?.value), side: phrase(v.side), whichOne: phrase(v.whichOne),
                eitherWorks: phrase(v.eitherWorks), honesty: phrase(v.departsHonesty))
    }
}
