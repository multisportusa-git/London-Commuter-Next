import Foundation

/// A file in `CommuterCoreTests/Fixtures/` (K16, Change 257). The replay suites that moved to `CommuterReplayTests` read the
/// recordings in place by path, as the app-layer replay suites already did, so no recording was copied or moved and the
/// scripts that write them (`scripts/live-journey-fixture.py`, `scripts/live-journey-osm.py`) are unchanged.
func coreFixtureURL(_ name: String, _ ext: String) -> URL {
    TestFixtures.core("\(name).\(ext)")
}
