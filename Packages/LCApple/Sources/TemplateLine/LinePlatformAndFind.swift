import Presentation
import Application
import SwiftUI
import Domain

// Line's Platform Board and Find a board (brief 4.1).
//
// Platform: the platform heads the list; the next three trains follow it (the first with its coaches, reason and calling
// points); a card offers the other platform (or stop). It reads `PlatformViewModel` and the board's `platformGroups`; at a
// bus stop the words say stop and bus, never platform and train.
// Find: the search box, then stations, nearest first (the model's order). Change 265 (K19): no rail and no node on either
// screen, the rows are different services and places, not a route; a thin divider tells one from the next.

// MARK: Platform

struct LinePlatformView: View {
    let models: PlatformScreenModels
    let ctx: SlotContext
    @Environment(\.chassisClock) private var clock

    var body: some View {
        VStack(alignment: .leading, spacing: Space.m) {
            // From the board's own state line, not from whether a theme built a skin for it.
            if models.board.stateLine(now: clock.now()) != nil { LinePlatformState(board: models.board, ctx: ctx) }
            LinePlatformHero(models: models, ctx: ctx)
        }
        .padding(.horizontal, Space.l)
        .padding(.vertical, Space.s)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

extension PlatformViewModel {
    /// "Next three trains", or buses, or services, by what the first row is.
    var lineNextThree: CopyKey {
        switch first?.mode {
        case .some(.bus), .some(.replacementBus): .lineNextThreeBuses
        case .some(.tube), .some(.dlr), .some(.overground), .some(.elizabethLine), .some(.nationalRail): .lineNextThreeTrains
        default: .lineNextThreeServices
        }
    }
}

extension BoardModel {
    /// "Other platform" at a station, "Other stop" at a bus stop or pier, "Other platform or stop" at a hub.
    var lineOtherPoint: CopyKey {
        switch points {
        case .platforms: .lineOtherPlatform
        case .stops: .lineOtherStop
        case .platformsAndStops: .lineOtherPlatformOrStop
        }
    }
}

struct LinePlatformState: View {
    let board: BoardModel
    let ctx: SlotContext

    var body: some View {
        let palette = LinePalette(ctx)
        HStack(alignment: .firstTextBaseline, spacing: Space.s) {
            Image(systemName: "clock.arrow.circlepath").foregroundStyle(palette.accent).accessibilityHidden(true)
            TickingText({ board.stateLine(now: $0)?.text() ?? "" }, spoken: { board.stateLine(now: $0)?.text(.spoken) ?? "" })
                .role(palette.tokens.type.body).fontWeight(.semibold).foregroundStyle(palette.ink)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, Space.m).padding(.vertical, Space.s)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: palette.tokens.shape.radiusM).fill(palette.card))
        .lineField(.state, ctx)
        .reportsSlot(.states)
    }
}

struct LinePlatformHero: View {
    let models: PlatformScreenModels
    let ctx: SlotContext
    @Environment(\.chassisClock) private var clock

    var body: some View {
        let p = models.platform, board = models.board
        let palette = LinePalette(ctx)
        // Only platforms (or stops) that can be opened: the group of rows with no platform shown has no indicator.
        let others = board.platformGroups.filter { $0.platform.value != p.platform.value && board.platformView($0.platform.value) != nil }
        VStack(alignment: .leading, spacing: Space.m) {
            Button { ctx.send(.closePlatform) } label: {
                HStack(spacing: Space.xxs) {
                    Image(systemName: "chevron.left").accessibilityHidden(true)
                    Text(p.station.value).lineWraps().lineField(.station, ctx)
                }
                .role(palette.tokens.type.body).foregroundStyle(palette.accentText)
                .frame(minHeight: 44)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Phrase(.actionBack).text(.spoken))
            .a11yID(A11yID.boardPlatformBack)

            LineAdaptiveStack(spacing: Space.s) {
                Text(p.title.text()).lineDisplay(palette).foregroundStyle(palette.ink).lineWraps()
                    .accessibilityAddTraits(.isHeader).lineField(.title, ctx)
                if let d = p.direction {
                    LineDirection(direction: d, ctx: ctx).role(palette.tokens.type.body).foregroundStyle(palette.quiet)
                }
            }
            let signLine = [p.lines?.value, p.towards.map { Phrase(.boardTowards, text: ["place": $0.value]).text() }]
                .compactMap { $0 }.joined(separator: " · ")
            if !signLine.isEmpty {
                Text(signLine)
                    .role(palette.tokens.type.body)
                    .foregroundStyle(palette.quiet)
                    .lineWraps()
            }

            VStack(alignment: .leading, spacing: 0) {
                LineListRow(palette: palette, divider: !p.rows.isEmpty) {
                    VStack(alignment: .leading, spacing: Space.xxs) {
                        Text(p.platform.value).role(palette.tokens.type.title).foregroundStyle(palette.ink).lineWraps()
                            .lineField(.platformNumber, ctx)
                        // "Next three trains" is said only over three; fewer is not three.
                        if p.rows.count >= 3 {
                            Text(Phrase(p.lineNextThree).text()).role(palette.tokens.type.body).foregroundStyle(palette.quiet)
                                .lineField(.nextTrains, ctx)
                        }
                    }
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(p.title.text(.spoken))
                ForEach(Array(p.rows.enumerated()), id: \.offset) { i, r in
                    LinePlatformRow(platform: p, row: r, isFirst: i == 0, ctx: ctx, divider: i < p.rows.count - 1)
                }
            }

            VStack(alignment: .leading, spacing: Space.xxs) {
                if board.points != .stops {
                    Text(Phrase(.linePlatformChangesHere).text()).lineWraps().lineField(.hint, ctx)
                }
                TickingText({ board.updated(now: $0)?.text() ?? "" }, spoken: { board.updated(now: $0)?.text(.spoken) ?? "" })
                    .lineField(.updated, ctx)
            }
            .role(palette.tokens.type.caption).foregroundStyle(palette.quiet)

            if !others.isEmpty {
                VStack(alignment: .leading, spacing: Space.xs) {
                    Text(Phrase(board.lineOtherPoint).text()).role(palette.tokens.type.caption).foregroundStyle(palette.quiet)
                        .accessibilityLabel(Phrase(board.lineOtherPoint).text(.spoken)).accessibilityAddTraits(.isHeader)
                    ForEach(Array(others.enumerated()), id: \.offset) { _, g in
                        LineOtherPlatform(group: g, ctx: ctx)
                    }
                }
            }
        }
        .foregroundStyle(palette.ink)
        .reportsSlot(.platformHero)
    }
}

struct LinePlatformRow: View {
    let platform: PlatformViewModel
    let row: BoardRowModel
    let isFirst: Bool
    let ctx: SlotContext
    let divider: Bool
    @Environment(\.chassisClock) private var clock

    var body: some View {
        let palette = LinePalette(ctx)
        let r = row
        LineListRow(palette: palette, divider: divider, time: {
            LineRailTime(text: BoardFormat.clock(r.scheduled.value), label: nil, palette: palette,
                         color: r.isCancelled ? palette.quiet : (isFirst ? palette.accentText : palette.ink), struck: r.isCancelled,
                         field: .scheduled, ctx: ctx)
        }, content: {
            VStack(alignment: .leading, spacing: Space.xxs) {
                WholeWordText(r.destination.value) { $0.role(palette.tokens.type.title).foregroundStyle(r.isCancelled ? palette.quiet : palette.ink) }
                    .lineWraps().lineField(.destination, ctx)
                // The platform's own direction is in the title; a row that differs says its own.
                if platform.direction == nil, let d = r.direction {
                    LineDirection(direction: d, ctx: ctx).role(palette.tokens.type.body).foregroundStyle(palette.quiet)
                }
                LineStatus(row: r, isFirst: isFirst, ctx: ctx)
                if isFirst {
                    VStack(alignment: .leading, spacing: Space.xxs) {
                        if let c = LineTripPlan.clean(platform.coaches?.text()) { Text(c).lineField(.coaches, ctx) }
                        if let reason = LineTripPlan.clean(r.reason?.value) {
                            Text(reason).foregroundStyle(r.isCancelled ? palette.danger : palette.warningText).lineField(.reason, ctx)
                        }
                        let calls = r.callingPoints.filter { !$0.cancelled }.map(\.name.value)
                        if !calls.isEmpty {
                            let list = Phrase(.boardCallingAt, text: ["stops": calls.joined(separator: LineGlue.spoken)])
                            Text(list.text()).lineWraps()
                                .accessibilityLabel(list.text(.spoken))
                                .lineField(.callingPoints, ctx)
                        }
                    }
                    .role(palette.tokens.type.body).foregroundStyle(palette.quiet)
                }
            }
        })
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(r.spokenLabel(now: clock.now(), source: platform.provider))
    }
}

/// The other platform (or stop): a card that opens its indicator.
struct LineOtherPlatform: View {
    let group: PlatformGroupModel
    let ctx: SlotContext

    var body: some View {
        let palette = LinePalette(ctx)
        Button { ctx.send(.openPlatform(group.platform.value)) } label: {
            HStack(alignment: .top, spacing: Space.s) {
                VStack(alignment: .leading, spacing: Space.xxs) {
                    Text(group.heading.text()).role(palette.tokens.type.body).fontWeight(.semibold).foregroundStyle(palette.ink)
                        .lineWraps().multilineTextAlignment(.leading).lineField(.platformNumber, ctx)
                    if let d = group.direction {
                        LineDirection(direction: d, ctx: ctx).role(palette.tokens.type.body).foregroundStyle(palette.quiet)
                    }
                }
                Spacer(minLength: Space.xs)
                Image(systemName: "chevron.right").foregroundStyle(palette.quiet).accessibilityHidden(true)
            }
            .padding(Space.m)
            .frame(maxWidth: .infinity, alignment: .leading)
            .frame(minHeight: 44)
            .background(RoundedRectangle(cornerRadius: palette.tokens.shape.radiusM).fill(palette.card))
            .overlay(RoundedRectangle(cornerRadius: palette.tokens.shape.radiusM).stroke(palette.separator, lineWidth: palette.tokens.shape.stroke))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(group.spoken())
        .accessibilityAddTraits(.isButton)
        .a11yID(A11yID.boardPlatform(group.platform.value))
    }
}

// MARK: Find a board

struct LineFindView: View {
    let model: FindBoardModel
    let ctx: SlotContext
    @Environment(\.self) private var env

    var body: some View {
        let palette = LinePalette(ctx)
        VStack(alignment: .leading, spacing: Space.l) {
            VStack(alignment: .leading, spacing: Space.xxs) {
                Text(model.title.text()).lineDisplay(palette).foregroundStyle(palette.ink).lineWraps().lineField(.title, ctx)
                Text(model.subtitle.text()).role(palette.tokens.type.body).foregroundStyle(palette.quiet).lineWraps().lineField(.subtitle, ctx)
            }
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isHeader)
            .reportsSlot(.screenTitle)

            VStack(alignment: .leading, spacing: Space.s) {
                HStack(spacing: Space.s) {
                    Image(systemName: "magnifyingglass").foregroundStyle(palette.quiet).accessibilityHidden(true)
                    // The placeholder in the theme's readable secondary on the card (Change 164): left to the system it is
                    // the system's own fainter colour (under 2:1 on a white card on the phone), never the theme's.
                    ChassisSearchField(model: model, send: ctx.send, promptColor: palette.tokens.readableSecondary(on: palette.card, in: env))
                        .foregroundStyle(palette.ink)
                        .lineField(.query, ctx)
                }
                .role(palette.tokens.type.body)
                .padding(Space.m)
                .frame(minHeight: 44)
                .background(RoundedRectangle(cornerRadius: palette.tokens.shape.radiusM).fill(palette.card))
                .overlay(RoundedRectangle(cornerRadius: palette.tokens.shape.radiusM).stroke(palette.separator, lineWidth: palette.tokens.shape.stroke))
                if let s = model.searchState {
                    Text(s.text()).role(palette.tokens.type.body).foregroundStyle(palette.quiet).lineWraps()
                        .accessibilityLabel(s.text(.spoken)).lineField(.state, ctx)
                }
            }
            .reportsSlot(.search)

            VStack(alignment: .leading, spacing: Space.l) {
                Color.clear.frame(height: 0)
                ForEach(Array(model.sections.enumerated()), id: \.offset) { _, section in
                    LineStationSection(section: section.section, rows: section.rows, ctx: ctx)
                }
            }
            .reportsSlot(.stationList)
        }
        .padding(.horizontal, Space.l)
        .padding(.vertical, Space.s)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct LineStationSection: View {
    let section: FindBoardSection
    let rows: [StationRowModel]
    let ctx: SlotContext

    var body: some View {
        let palette = LinePalette(ctx)
        VStack(alignment: .leading, spacing: Space.xs) {
            if let t = section.title {
                Text(t.text()).role(palette.tokens.type.caption).foregroundStyle(palette.quiet)
                    .accessibilityAddTraits(.isHeader)
                    .lineField(section == .nearby ? .nearby : .favourites, ctx)   // Recent (Change 229) is a saved-kind list: the favourites field
            }
            VStack(alignment: .leading, spacing: 0) {
                ForEach(Array(rows.enumerated()), id: \.offset) { i, r in
                    LineStationRow(row: r, nearby: section == .nearby, ctx: ctx, divider: i < rows.count - 1)
                }
            }
        }
    }
}

struct LineStationRow: View {
    let row: StationRowModel
    let nearby: Bool
    let ctx: SlotContext
    let divider: Bool

    var body: some View {
        let palette = LinePalette(ctx)
        Button { ctx.send(.openBoard(stationID: row.id, name: row.name.value)) } label: {
            LineListRow(palette: palette, divider: divider, time: {
                // The row's own mode glyph (Change 133), not one icon for every station.
                LineModeChip(symbol: row.glyph.symbolName, key: ChassisGlyphKey(row.glyph), palette: palette, compact: true)
            }, content: {
                HStack(alignment: .top, spacing: Space.s) {
                    VStack(alignment: .leading, spacing: Space.xxs) {
                        Text(row.name.value).role(palette.tokens.type.title).foregroundStyle(palette.ink).lineWraps()
                            .lineField(.station, ctx)
                        // A bus stop's letter and the flag's "towards" (Change 143), as the board draws them: signage in regular
                        // type, the flag alone.
                        if let stop = row.stop {
                            Text(stop.text()).role(palette.tokens.type.body).foregroundStyle(palette.quiet).lineWraps().lineField(.stop, ctx)
                        }
                        if let d = row.direction {
                            TripDirectionText(d).role(palette.tokens.type.body).foregroundStyle(palette.quiet).lineWraps().lineField(.direction, ctx)
                        }
                        if let walk = LineTripPlan.clean(row.walk?.text()) {
                            Text(walk).role(palette.tokens.type.body).foregroundStyle(palette.quiet).lineWraps().lineField(.walk, ctx)
                        }
                        if let lines = LineTripPlan.clean(row.lines?.value) {
                            Text(lines).role(palette.tokens.type.body).foregroundStyle(palette.quiet).lineWraps().lineField(.lines, ctx)
                        }
                    }
                    Spacer(minLength: Space.xs)
                    Image(systemName: nearby ? "location" : (row.isFavourite ? "star.fill" : "chevron.right"))
                        .foregroundStyle(palette.quiet).accessibilityHidden(true)
                }
            })
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(row.accessibilityLabel)
        .accessibilityAddTraits(.isButton)
        .a11yID(A11yID.findResult(row.id))
    }
}
