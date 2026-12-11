import Application
import Presentation
import SwiftUI

// TemplateLine (presentation brief P1, ADR-030, ADR-032): the journey as a line diagram in time. Times sit on a left
// rail, places on the right, and the rider is the dot; content hangs off the line's nodes. It supplies a screen
// renderer for the four screens whose models exist (trip, station board, platform board, find a board) and draws each
// from the model with its own slot renderers, reading the theme's tokens only. It declares CommuterChassis and
// CommuterCopy and nothing else (F1), writes no word, hex, system font or stored value (F2), adds no gesture, timer or
// motion, and draws no ground, so there is nothing to move under Reduce Motion and nothing to replace under High
// Contrast. The Chassis keeps scrolling, refresh, ticking, the accessibility override, the accessible layout above
// the template's largest text size (every size: `maxDynamicType`), and the lock gate.
//
// Resolution order (ADR-032 consequences): Line's renderers draw every slot themselves; a theme's own slot skins are
// not consulted for Line, with one exception: when the rider chose a board style (Settings › Boards), the departures list is
// the `board` slot the host built, which draws that style, so a style is drawn once for both templates.

public enum TemplateLine {
    @MainActor public static let template = Template(
        id: .line,
        board: ScreenTemplate(screen: { model, ctx, slots in
            AnyView(LineBoardView(model: model, ctx: ctx, styled: slots.board))
        }),
        platform: ScreenTemplate(screen: { models, ctx, _ in
            AnyView(LinePlatformView(models: models, ctx: ctx))
        }),
        find: ScreenTemplate(screen: { model, ctx, _ in
            AnyView(LineFindView(model: model, ctx: ctx))
        }),
        // R338: the Chassis's map, as a band after what to do now; only on a live trip (an ended one keeps no map running, F9).
        trip: ScreenTemplate(screen: { model, ctx, slots in
            AnyView(LineTripView(model: model, ctx: ctx, map: model.isActive ? slots.map : nil))
        }),
        // One vertical list lays out at any size (the time stacks above the place from the accessibility sizes), so Line
        // keeps drawing itself at the largest instead of handing over to the Chassis accessible layout (P1b).
        maxDynamicType: .accessibility5,
        placesMap: true)
}
