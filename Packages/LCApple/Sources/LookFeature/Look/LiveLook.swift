import Presentation
import Domain
import Application
import CommuterThemes
import Observation
import SwiftUI

/// The look the app draws in NOW (Change 295; JB, 22 Oct: a Look change that waits for the next launch is a "DEFECT, NEED
/// TO CORRECT"). One live value for both windows (the app's tabs and the overlay's trip screen), so they can never
/// differ: `AppLook.make` worked out from the same launch arguments and stores, again after every Settings › Look save
/// (`reload()`), so a new template, theme or glyph colour choice redraws every new-layer screen at once.
///
/// What stays as it was for the run: the launch arguments (`-themeSafeMode` keeps Wireframe; in DEBUG `-theme` and
/// `-template` still replace their half), and the Classic switch (`LabsFlags.isClassicRun` decides which screens exist,
/// so going into or out of Classic applies at the next launch; the Look page says so). Observable: a view that reads
/// `look` redraws when it changes; a reload that resolves to the same look publishes nothing.
@MainActor
@Observable
public final class LiveLook {
    /// The app's one live look (the composition root and Settings › Look use it; tests make their own).

    /// The look to draw in now.
    public private(set) var look: Look
    /// How many times `look` has changed since launch (tests: a reload to the same look publishes nothing).
    @ObservationIgnored public private(set) var changes = 0
    @ObservationIgnored private let make: @MainActor () -> Look

    /// The look for these launch arguments and these stores, as `AppLook.make` works it out (tests pass their own).
    public convenience init(args: DebugLaunch, store: LabsLook, glyphStore: GlyphColourStore,
                            templates: [Template] = TemplateRegistry.all, entries: [ThemeEntry] = ThemeRegistry.entries) {
        self.init { AppLook.make(args: args, store: store, glyphStore: glyphStore, templates: templates, entries: entries) }
    }

    public init(make: @escaping @MainActor () -> Look) {
        self.make = make
        self.look = make()
    }

    /// Works the look out again from what is stored now; publishes only a real change (template, theme or glyph colours),
    /// so a save that resolves to the same look redraws nothing. Unreadable stored values resolve to the defaults
    /// (`AppLook.make`), never trap.
    public func reload() {
        let next = make()
        guard next.theme.id != look.theme.id || next.template.id != look.template.id || next.glyphColours != look.glyphColours else { return }
        look = next
        changes += 1
    }
}

extension View {
    /// Draws everything below in `live`'s look (Change 295): the app's tabs and sheets use this instead of a look read
    /// once at launch, so a Settings › Look change redraws them at once. The rider's Appearance choice applies as with
    /// `.look(_:)`; `appearance` fixes it instead (tests and drawn checks).
    public func liveLook(_ live: LiveLook, appearance: AppearanceChoice? = nil) -> some View {
        modifier(LiveLookModifier(live: live, appearance: appearance))
    }
}

struct LiveLookModifier: ViewModifier {
    let live: LiveLook
    let appearance: AppearanceChoice?

    func body(content: Content) -> some View {
        // Reading `live.look` here is what makes this view redraw when it changes (Observation).
        if let appearance {
            content.look(live.look, appearance: appearance).pinLookScheme(live.look, appearance: appearance)
        } else {
            content.look(live.look).pinLookScheme(live.look)
        }
    }
}
