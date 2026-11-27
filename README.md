# PowerKits ⚡️

![PowerKits: where your iPhone's battery really goes, per app, per hour, on your Mac](docs/hero.jpg)

A small native macOS app (SwiftUI + Swift Charts) that shows your **iPhone's per-app battery energy**, read from the power log iOS keeps inside a sysdiagnose.

## Features

All analysis runs on the history collected from your iPhone; there is no other data source.

- **Collect from iPhone**: pick your paired iPhone in the toolbar and click Collect. The Mac asks it for a sysdiagnose over Wi‑Fi or USB (Xcode's `devicectl`), reads the power log, and deletes the archive.
- **Import a file**: drop a `sysdiagnose_….tar.gz` (or an extracted `.PLSQL`) on the window or the Dock icon, use Open With ▸ PowerKits in Finder, or File ▸ Import (⌘O).
- **Growing history**: iOS keeps about two weeks of hourly data. Each collection is merged into the saved history (newer data wins where they overlap), so collecting every week or so builds an unbroken timeline.

Analysis pages (each for the last 24 hours, 7 days, 30 days or all history):

| Page | What it shows |
| --- | --- |
| **Overview** | Total energy and change vs the previous period, average power, screen-on time, top app; typical (median) and heaviest day; estimated standby and continuous screen-on battery life; stacked chart of the top apps; daily-energy distribution (min, quartiles, P90, max, σ, coefficient of variation); a donut of each app's share of energy (top 5 + other); on-screen vs background split. |
| **Apps** | Sortable, searchable table with share, change vs previous period, on-screen and background energy, screen time. The detail panel adds rank, active (on-screen) power, average background power, background share, energy per day, a daily or hourly on-screen/background chart, the app's hour-of-day rhythm, and its background incidents. |
| **Patterns** | Weekday × hour heatmap of average power (single-hue scale capped at the 95th percentile, hover a cell for its value), hour-of-day profile split into on-screen and background, weekday averages and the weekend-vs-weekday difference, for all apps or any single app. |
| **Trends** | Daily energy with a 7-day moving average, a least-squares trend line (slope per week and R²), median line, on-screen vs background share over time, and a dumbbell chart of the biggest movers (each app's previous period → this period). |
| **Insights** | Background incidents (hours where an app's background drain exceeds its usual level for that hour of day by more than 6 × MAD) as a dumbbell of usual vs actual drain, overnight drain (00:00–06:00) per night with a donut of who uses it, a regression of hourly energy on screen-on minutes (screen-off power, extra cost of the screen, R²), and apps that use most of their energy off screen. |

Also: **Export CSV** (hourly per-app energy) from the toolbar, and **Settings ▸ Battery capacity** for the battery-life estimates (13.9 Wh, an iPhone 16 Pro, by default).

## Collecting from the iPhone

Requirements: Xcode installed (for `devicectl`), and the iPhone paired with this Mac (it shows in Xcode ▸ Devices), unlocked and on the same Wi‑Fi or plugged in.

Before collecting, `devicectl` shows Apple's diagnostics privacy notice and then asks for your Mac login password on its terminal. PowerKits shows the notice in a sheet with a password field; when you click **Agree and Collect**, it runs `devicectl` under a pseudo-terminal and types your password only when the `Password:` prompt appears. The password is never saved or logged, and a rejected password stops the run instead of retrying. Collection takes about 5–10 minutes; the status bar's Details button shows `devicectl`'s output.

You can still take a sysdiagnose on the phone instead (press both volume buttons and the side button briefly, wait ~10 minutes, then Settings ▸ Privacy & Security ▸ Analytics & Improvements ▸ View Analytics Logs) and AirDrop it to the Mac.

## How the power log is read

The importer streams the archive (hundreds of MB), extracts only `logs/powerlogs/*.PLSQL`, and reads (verified on iOS 27):

| Table | Used for |
| --- | --- |
| `PLAccountingOperator_Aggregate_RootNodeEnergy` | Per-app energy per hardware component, **µWh, hourly**; the timestamp marks the end of the hour. Overlapping daily rows are skipped. |
| `PLAccountingOperator_EventNone_Nodes` | Node ID → bundle ID / process name |
| `PLAppTimeService_Aggregate_AppRunTime` | On-screen vs background seconds per app, used to split on-screen/background energy (display energy counts as on-screen only while the app was on screen) |
| `PLStorageOperator_EventForward_TimeOffset` | Offset from the power log's clock to Unix time |

Units were checked against the battery gauge: hourly energy ÷ 1000 matches the measured discharge within ~2%. Consumers under 0.1% of total energy are grouped as "Other processes"; component energy with no owning process is shown as "Hardware (unattributed)". The parsed history is saved to `~/Library/Application Support/PowerKits/iphone-powerlog.json`; Delete History in the toolbar removes it.

## Project layout

```
PowerKits/
  App/       App entry, menu commands, Finder "Open With" handling
  Device/    devicectl wrapper: list paired devices, collect a sysdiagnose
  Import/    Streaming tar/gzip reader, read-only SQLite, power-log parser, saved dataset + merging
  Model/     App state (Library), aggregations (EnergyQuery), statistics (Analytics), friendly app names
  Views/     Window, toolbar, consent sheet, and the Overview / Apps / Patterns / Trends / Insights pages
PowerKitsTests/  Parser, archive, merge, query, statistics and device-list tests with synthetic fixtures
Scripts/   make_sample_data.py: synthetic demo data (Debug builds: -sampleData <file>)
           make_hero.swift: renders the README banner (docs/hero.jpg)
```

## Build & run

```bash
xcodegen generate
open PowerKits.xcodeproj
```

Or from the command line:

```bash
xcodebuild -project PowerKits.xcodeproj -scheme PowerKits -destination 'platform=macOS' test
```

The app isn't sandboxed, because it runs `xcrun devicectl`. It targets macOS 15 or later.

By default the app is signed ad hoc ("Sign to Run Locally"), so no Apple developer account is needed. To sign with your own team, create `Config/Local.xcconfig` (it's git-ignored):

```
DEVELOPMENT_TEAM = ABCDE12345
CODE_SIGN_IDENTITY = Apple Development
```

## License

MIT. See [LICENSE](LICENSE).
