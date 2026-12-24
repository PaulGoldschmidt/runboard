# Runboard for iOS

Runboard turns every weekly run into a head-to-head competition with the people you actually care about beating. Create a board, share a code, and watch the leaderboard come alive — powered by the runs you're already tracking in Apple Health.

<a href="https://loc-history.com/?repos=PaulGoldschmidt/runboard&style=sketch">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="https://loc-history.com/svg?repos=PaulGoldschmidt/runboard&style=sketch&theme=dark">
    <source media="(prefers-color-scheme: light)" srcset="https://loc-history.com/svg?repos=PaulGoldschmidt/runboard&style=sketch&theme=light">
    <img alt="Lines of code in this repository over time" src="https://loc-history.com/svg?repos=PaulGoldschmidt/runboard&style=sketch&theme=light">
  </picture>
</a>

## How it works

1. Create a board and get a 6-character invite code.
2. Share the code with friends.
3. Each member's running data syncs from Apple Health automatically.
4. A live leaderboard ranks everyone by weekly kilometers or VO2 Max.

All data flows through Apple CloudKit (public database) and Apple HealthKit. There is no custom backend.

## Features

- **Weekly leaderboard** ranked by distance (km) or VO2 Max, with pull-to-refresh; tied values share a rank
- **Fair weeks across time zones** -- each runner's week ends at their own Monday midnight, not the viewer's
- **Accurate history** -- every sync re-reads the past weeks from Apple Health, so a deleted or edited run also corrects the chart
- **Adaptive layout** -- one column on iPhone and iPhone Duo's outer display; leaderboard and history side by side on iPhone Duo's inner display, split around the fold when it is partially open
- **Board management** -- create, join via code, leave, or remove members (creator only); a removed member is told and stops syncing to the board
- **Historical stats chart** -- line graph of weekly snapshots across all members
- **Home screen widgets** -- small (top 3), medium (top 5), and large (top 8) sizes, configurable between distance and VO2 Max
- **Offline support** -- cached member data via App Groups shared between app and widget

## Tech stack

| Layer | Technology |
|---|---|
| Language | Swift |
| UI | SwiftUI |
| Backend | Apple CloudKit (public database) |
| Health data | Apple HealthKit |
| Widgets | WidgetKit + AppIntents |
| Charts | Swift Charts |
| Min. target | iOS 18.6 (iPhone Duo layout APIs on iOS 27.1+) |

No third-party dependencies.

## Project structure

```
runboard/
  runboard/                  # Main app
    runboardApp.swift        # Entry point
    AppState.swift           # Observable state
    ContentView.swift        # Root view / onboarding gate
    DashboardView.swift      # Leaderboard UI (stacked / scrolling / two-pane)
    BoardSettingsView.swift  # Board code, members, leave board
    BoardSetupView.swift     # Create / join board
    Layout/
      AdaptiveLayout.swift   # Size-class layout modes, two-pane split (ArrangementView on iPhone Duo)
    CloudKitManager.swift    # CloudKit read/write
    HealthKitManager.swift   # HealthKit queries
    StatsGraphView.swift     # Historical line chart
    Theme.swift              # Colors, fonts, design tokens
    Background/              # BGTaskScheduler + HealthKit observer sync
    Shared/
      SharedModels.swift     # BoardMember, WeeklySnapshot, ranking
      SharedDataStore.swift  # UserDefaults (App Groups)
  RunboardWidget/            # Widget extension
    RunboardWidget.swift     # Widget config & entry
    WidgetViews.swift        # Small / Medium / Large layouts
    RunboardTimelineProvider.swift
    RunboardWidgetIntent.swift
  runboardTests/             # Unit tests (Swift Testing)
scripts/
  ci/                        # CI helpers (simulator picker)
  logo-converter/            # Python icon generation
assets/font/GeistPixel/      # Custom pixel font (GeistPixel-Circle)
```

## Building

**Requirements:** Xcode 27.1+ (CI uses 27.2), Apple Developer account (for CloudKit and HealthKit entitlements). Builds from Xcode 26 or earlier don't use iPhone Duo's full screen.

```bash
git clone https://github.com/PaulGoldschmidt/runboard.git
open runboard/runboard.xcodeproj
```

1. Select the `runboard` scheme.
2. Enable the CloudKit and HealthKit capabilities under Signing & Capabilities.
3. Build and run. HealthKit works in the simulator, but it has no workout data until you add some in the Health app.
4. To check the iPhone Duo layouts, run on the "iPhone Duo" simulator (iOS 27.1+ runtime) and try its poses in Xcode's Device Hub: closed, open wide and tall, and partially folded.

The CloudKit container ID is `iCloud.p3g3.runboard` and the App Group is `group.p3g3.runboard`, both referenced in `SharedDataStore.swift`.

## Releasing

GitHub Actions (`.github/workflows/appstore.yml`, which calls the shared
pipeline in [PaulGoldschmidt/.github](https://github.com/PaulGoldschmidt/.github)) owns versions
and build numbers; the values in the Xcode project are only what local builds show.

- TestFlight: "Run workflow" on the App Store workflow in the Actions tab (or
  `gh workflow run appstore.yml`) runs the unit tests and uploads a build,
  versioned one patch above the latest release tag.
- App Store: pushing a tag `vX.Y.Z` ships that version. The build is
  submitted for review and released on approval. What's New is the tag's
  message (`git tag -a v1.0.5 -m "..."`) or the GitHub Release text
  (`gh release create v1.0.5 --notes "..."`), else a generic line. It is
  plain text, so skip Markdown.

## Data model

Two CloudKit record types:

- **Board** -- board code, creator name, list of member record IDs
- **BoardMember** -- display name, weekly kilometers, VO2 Max, last updated timestamp, stats history (weekly snapshots)

Locally, board state is cached in `UserDefaults` (via App Groups) so the widget can read it without a network call.

## License

MIT -- see [LICENSE](LICENSE).
