# Rules for AI work in this repository (short on purpose)

Layers, and the only direction calls go:
- `Domain` (Packages/LCCore): what things are. Foundation only.
- `Application` (Packages/LCCore): use cases, ports (protocols), screen state already worded. Foundation + Domain.
- `Device` (Packages/LCApple): implements Application's ports (network, recordings, location). No SwiftUI/UIKit.
- `Presentation` (Packages/LCApple): SwiftUI screens, `Theme` and `BoardTemplate` contracts, stores. Never Device.
- `Theme*` (Packages/LCApple): one target per theme; sees only Presentation.
- `App/`: one composition file that wires adapters and picks the theme. No features.

How to add a feature: Domain type -> Application use case + port -> Device adapter -> Presentation screen -> wire in App.
Keep it simple: no new dependency, no new target, no new framework without saying so at the top of the PR.

Right: `Presentation` calls `ShowDepartureBoard` and shows `BoardRow.due`.
Wrong: a view imports `Device` or `CoreLocation`, formats minutes itself, or calls `URLSession`.

Before a PR: `swift test --package-path Packages/LCCore` and `swift test --package-path Packages/LCApple`.
Never edit: Package.swift files, project.yml, this file, `.github/`, `LayerRulesTests` - unless the task says so; then
say so in plain words at the top of the PR.
Work on your own branch; open a pull request; never push to main.
