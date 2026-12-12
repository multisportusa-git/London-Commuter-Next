# Rules for work in this repository (short on purpose)

One target per layer; calls go down only. The class of every target is in `Tools/layer_check/targets.txt`.

| Layer | Where | Holds | Right | Wrong |
|---|---|---|---|---|
| Domain | `LCCore/Domain` | what things are, time and distance rules | `func minutes(to due: Date, now: Date) -> Int` | `Date()`, `TimeZone.current`, `print`: now and zone are passed in |
| Application | `LCCore/Application` | stores, screen models, words, ports (protocols) | a store asks its `TransitProvider` port and a `DeadlineScheduler` | `URLSession.shared`, `UserDefaults.standard`, `Task.sleep` as a deadline |
| Device | `LCApple/Device`, `LCApple/WatchDevice`, `LCApp/AppDevice` | adapters that implement the ports: network, storage, location, alerts, logs | `struct GCDDeadlineScheduler: DeadlineScheduler` | `import SwiftUI`, wording a message for the rider |
| Presentation | `LCApple/Presentation`, `LCApp/AppFeature`, themes, `WatchPresentation` | views and view state | a view draws `row.due` and calls `store.send(.refresh)` | `import Device`, naming a port (`any KeyValueStore`), fetching, reading files or defaults, a link inside words |
| Root | `LCApple/Composition`, `LCApp/AppScene` | builds adapters and stores once, hands the screens their `AppAmbient` | `let clock = Clock.live` in `LiveAmbient` | any rule, format or decision; `Date()`, `URLSession` |
| Shell | `App/`, `Watch/`, `Complications/` | one `@main` file each | `WindowGroup { WatchHomeView(model: model) }` | a second Swift file |

Adding a feature: Domain type, Application store and port, Device adapter, Presentation view, then wire it in the root.

## Run the checks (the same scripts as CI)
- After each change (seconds): `swift test --package-path Tools/LayerRules`, and the test module of what you changed:
  `cd Packages/LCApple && swift test --no-parallel --filter '^AppLayerTests\.'` (`--no-parallel`: see `Tools/suites.sh`).
  `Packages/LCApp` (its adapters, screens and root) is iOS only: `Tools/suites.sh <out> app`, on a simulator it makes and deletes. A new
  view in `AppFeature` needs a case in `Tests/AppFeatureTests/Screens.swift`.
- Once, on the finished change: `Tools/ci.sh layers <out>` and `Tools/ci.sh suites <out>`.
- Views changed: also `Tools/ci.sh snapshot <out>` (about 27 min; CI runs it nightly).
- Before a release, and after a redrawn screen: the picture walk against v4, `Tools/walk/parity_walk.py` (about an hour; how, at its top).
- Purchases changed: also `Tools/ci.sh store <out>` (needs a simulator; the table of products is `LookAccess.lcNext`).
- A checker file (`python3 Tools/layer_check/probes.py --judged` lists them), `project.yml` or a `Package.swift` changed: also
  `Tools/ci.sh probes <out>`, as the LAST step, after the last edit and merge: it stamps the files as they are (`PROBES_PASS`),
  and any later edit of one makes the stamp stale. `checks.sh` names the files that changed since.
- Words: edit `Packages/LCCore/Copy/Localizable.xcstrings`, then `python3 Tools/gen_copy_table.py`. Never the generated file.
- Project: edit `project.yml`, then `Tools/ci.sh project`, and commit `LCNext.xcodeproj` with it. Never the project itself.

## When the layer check refuses a name
1. First ask whether the code is in the wrong layer. Usually it is: move the work to a Device adapter behind a port.
2. A value or a drawing name that is right for the whole layer: add the exact name, as the check printed it, to
   `core_members_reviewed.txt` or `ui_members_reviewed.txt` (both in `Tools/layer_check/`), with the reason in a `#` line.
3. Device work (a name that matches `excluded_names.txt`) is never allowed for a whole layer. One object may use it with a line
   in `scoped_exceptions.txt`: `<Target>/<file> <name> # reason`.
4. `layers` judges every probe again on the new lists. A change of a checker file (above) needs `Tools/ci.sh probes`;
   only that run writes `PROBES_PASS`, never a hand.
5. Lists, checks, `project.yml`, `Package.swift`, shells, the root, `.github/` and this file are JB's to approve
   (`.github/CODEOWNERS`): change them in their own pull request and say so in its first line.

No check sees a Device adapter that words a message for the rider or decides a rule: names cannot show it, the review of the PR must.
A new protocol in Application needs a line in `targets.txt`: `port` (asks the outside world) or `given` (what a view is handed).

## Always
- A fix starts with a test that fails because of the cause. No retries, raised limits or weakened assertions.
- A test waits on an event or an injected clock, never on elapsed time.
- v4's saved keys (`UserDefaults`, files) are a contract: never rename one.
- Work on a branch, open a pull request, never push to `main`.
