import Foundation
import Testing
import TestSupport

// FLOW-6 (2026-10-27): Landing → Planner tab left the rider at a bare form.
// LandingPage.open(_:) writes planner.prefillDestination (and planner.prefillStart when
// a GPS name is available) before switching to the Planner tab.  PlannerView.onAppear
// resolved both keys but never called search(), forcing the rider to tap Search manually.
// Fix: after both prefill tasks finish, if a destination prefill was set and both ends are
// now resolved, call search() automatically.
//
// Race fix (2026-10-30): .task { fillOriginFromLocation() } and .onAppear { Task { … } }
// start concurrently; for destination-only prefill the GPS origin may not resolve before
// the auto-search guard fires.  Fix: await fillOriginFromLocation() inside the onAppear
// task, before takePrefillStart/takePrefill/search, so GPS origin is serialised before
// the origin != nil check.
//
// Failure modes, each tested below:
//   F1  onAppear awaits fillOriginFromLocation() before checking origin, so GPS-sourced
//       origin is resolved; search() is guarded by both fields being non-nil
//   F2  search is only called when the destination prefill was actually set (no spurious fire)
//   F3  destination-only prefill with GPS-sourced origin: fillOriginFromLocation is awaited
//       before the origin != nil guard (ordering check)
//   F4  origin != nil guard is retained so form stays usable when GPS is unavailable

@Suite("FLOW-6: landing prefill auto-runs search when both ends are known")
struct PlannerPrefillAutoSearchFlow6Tests {
    private static func plannerSource() throws -> String {
        try SourceTree.read("CommuteRoutes.swift")
    }

    // Returns the text of the .onAppear { … } closure inside PlannerView, or nil with an
    // Issue recorded if the structural markers are not found (guards against fatal [1] crash).
    private static func onAppearBlock(in source: String) -> String? {
        let parts = source.components(separatedBy: "struct PlannerView")
        guard parts.count >= 2 else {
            Issue.record("struct PlannerView not found in CommuteRoutes.swift")
            return nil
        }
        let plannerBody = parts[1]
        let afterParts = plannerBody.components(separatedBy: ".onAppear")
        guard afterParts.count >= 2 else {
            Issue.record(".onAppear not found inside PlannerView in CommuteRoutes.swift")
            return nil
        }
        return afterParts[1].components(separatedBy: "\n        }").first ?? afterParts[1]
    }

    @Test("F1: onAppear awaits GPS fill before search — both fields must be non-nil after prefill resolves")
    func onAppearAwaitsGPSFillBeforeSearch() throws {
        let src = try Self.plannerSource()
        guard let block = Self.onAppearBlock(in: src) else { return }
        #expect(block.contains("await fillOriginFromLocation()"),
                "onAppear must await fillOriginFromLocation() so GPS-sourced origin resolves before the auto-search check — block: \(block.prefix(400))")
        #expect(block.contains("origin != nil") && block.contains("destination != nil"),
                "search must be guarded by both origin and destination being non-nil — block: \(block.prefix(400))")
    }

    @Test("F2: the search() call is guarded by a prefill-key check, not fired on every onAppear")
    func searchIsGuardedByPrefillPresence() throws {
        let src = try Self.plannerSource()
        guard let block = Self.onAppearBlock(in: src) else { return }
        #expect(block.contains("prefillKey") || block.contains("hadPrefill"),
                "search() must be conditioned on prefillKey presence — block: \(block.prefix(400))")
    }

    @Test("F3: destination-only prefill with GPS-sourced origin — fillOriginFromLocation awaited before origin check")
    func gpsOriginAwaitedBeforeAutoSearchCheck() throws {
        let src = try Self.plannerSource()
        guard let block = Self.onAppearBlock(in: src) else { return }
        guard let fillRange = block.range(of: "await fillOriginFromLocation()") else {
            Issue.record("onAppear must await fillOriginFromLocation() for the GPS-origin / destination-only-prefill path — block: \(block.prefix(400))")
            return
        }
        #expect(block.contains("origin != nil"),
                "origin != nil guard not found in onAppear block — block: \(block.prefix(400))")
        if let originCheckRange = block.range(of: "origin != nil") {
            #expect(fillRange.lowerBound < originCheckRange.lowerBound,
                    "fillOriginFromLocation() must be awaited before the origin != nil check so GPS origin resolves first")
        }
    }

    @Test("F4: search guard retains origin != nil so form stays usable when GPS is unavailable")
    func searchGuardRequiresOriginNonNil() throws {
        let src = try Self.plannerSource()
        guard let block = Self.onAppearBlock(in: src) else { return }
        #expect(block.contains("origin != nil"),
                "auto-search guard must keep origin != nil so the form stays usable when GPS is off — block: \(block.prefix(500))")
    }
}
