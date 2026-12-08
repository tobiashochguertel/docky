# Changelog

All notable changes to Docky are documented here. Version numbers are
assigned when a release is cut (see `scripts/release_sparkle_update.sh`
and git tags like `v0.9.4`); the Xcode project's `MARKETING_VERSION`
stays put between releases.

## [Unreleased]

## [0.13.9-fork.1] - 2026-12-08

Version base: upstream 0.9.8. Fork bump: patch (snapshot classification).

### Fixed

- The HUD showed the launch `snapshot standardRoots props=8 4911 ms` in red as if the user waited
  for it. Launch snapshots are prefetch work; they are now labelled **Catalog snapshot** and marked
  background. `app icons snapshot` remains the pane's foreground wait.

## [0.13.8-fork.1] - 2026-12-08

Version base: upstream 0.9.8. Fork bump: patch (duplicate prewarm row).

### Fixed

- The prewarm logged both `window prewarmed` and the controller's own
  `window controller created 309 ms`, showing the same background cost twice and the second one in
  red. `SettingsTrace` now suppresses the controller timing while prewarming, so the HUD shows a
  single grey `Settings prewarm` row.

## [0.13.7-fork.1] - 2026-12-08

Version base: upstream 0.9.8. Fork bump: patch (HUD content size, for real).

### Fixed

- 0.13.6 pinned the content size but the hosting **controller** still forced its zero fitting size,
  so the frame stayed `0×24`. The panel now hosts the SwiftUI view as a plain `contentView` with an
  explicit 460×560 frame. Verified: `docky.perfHUD.lastFrame = (3364, 1530, 460, 584)` inside
  `visibleFrame (0, 0, 3840, 2130)`.

## [0.13.6-fork.1] - 2026-12-08

Version base: upstream 0.9.8. Fork bump: patch (HUD was a 0x24 strip).

### Fixed

- Assigning `contentViewController` made the Performance HUD adopt the SwiftUI view's fitting size,
  which is zero before layout. The panel collapsed to a 0×24 strip at the screen edge (recorded as
  `docky.perfHUD.lastFrame = (3824, 2090, 0, 24)`) and could not be seen or captured. The content
  size (460×560) is now pinned after assigning the controller, and positioning refuses a zero-size
  frame.

## [0.13.5-fork.1] - 2026-12-08

Version base: upstream 0.9.8. Fork bump: patch (HUD placement diagnostics).

### Fixed

- The Performance HUD now opens on the screen that contains the pointer and clamps itself inside
  that screen's visible frame. A small or rearranged display can no longer leave it partly
  off-screen.
- `show` records `docky.perfHUD.lastFrame`, `visibleFrame`, `screenFrame` and `screenIndex` in
  defaults, so the panel's exact position can be checked and captured from outside the app.

## [0.13.4-fork.1] - 2026-12-08

Version base: upstream 0.9.8. Fork bump: patch (HUD step labels).

### Changed

- The Performance HUD labels the synchronous window sub-steps: *Switch to regular app*, *Create
  window controller*, *Order window front*, *Make window key*, *Activate app*.
- Documentation notes that Scry can capture the panel by window title (`Performance`) when the
  terminal lacks Screen Recording.

## [0.13.3-fork.1] - 2026-12-08

Version base: upstream 0.9.8. Fork bump: patch (HUD in the deployed app).

### Changed

- The Performance HUD is enabled in the installed build (toggle: Settings → Debug → Performance
  HUD). It is not DEBUG-only, so it works in Release with the log level `off`.
- The HUD also shows slow dock-side measurements from `icons`, `registry`, `ax`, `tiles` and
  `workspace`; fast per-window/per-icon entries are filtered out so the Settings numbers stay
  visible.

## [0.13.2-fork.1] - 2026-12-08

Version base: upstream 0.9.8. Fork bump: patch (restore catalog terminology).

### Changed

- Restored the precise terms in the Performance HUD: **Other Apps catalog**, **Catalog refresh
  (bg)**, **Normalize catalog** and **Spotlight candidates**. The header now states the definition
  in one line: “Catalog = all installed apps; Other Apps = the catalog minus your dock.”
- The glossary in `docs/settings-performance.md` is the single place that defines Catalog,
  Overrides, Other Apps, Snapshot, Normalize, Spotlight scan, Prewarm, Stale-while-revalidate,
  SLOW, click path, background work and HUD. The screenshot and timeline use the same terms.

## [0.13.1-fork.1] - 2026-12-08

Version base: upstream 0.9.8. Fork bump: patch (plain-language timing labels).

### Changed

- The Performance HUD and the reference doc now say **Other Apps list**, **Other Apps refresh** and
  **Build app list** instead of the internal word "catalog". The docs explain the App Icons sections
  and how the installed-app list splits into Overrides (apps in your dock) and Other Apps (apps that
  are not).

## [0.13.0-fork.1] - 2026-12-08

Version base: upstream 0.9.8. Fork bump: minor (performance HUD and reference docs).

### Added

- Performance HUD (Settings → Debug → Performance HUD): a floating, non-activating panel listing
  the latest Settings and discovery measurements. Click-path rows stay pinned at the top, each row
  explains what it timed, foreground slow entries are red, background work is gray and labelled
  `BG`. It is fed by `DockyLog.measurementSink`, so it works with the log level `off`.
- `docs/settings-performance.md`: a timeline of the open path, a metric glossary with typical
  values, the HUD screenshot, the probe workflow, and the before/after baseline.

### Changed

- `DockyLog.timing` and `DockyLog.time` publish every measurement to an optional live sink,
  independent of the file/unified-log level.

## [0.12.5-fork.1] - 2026-12-08

Version base: upstream 0.9.8. Fork bump: patch (Settings open and catalog latency).

### Changed

- The Settings window is prewarmed about 3 s after launch and kept after close. Measured click → key
  is now 83–218 ms (was 392–606 ms); the 317–370 ms controller build moved off the click path.
- The app catalog is persisted and uses stale-while-revalidate: "Other Apps" renders immediately
  (0.5 ms) from cache while a background refresh completes in 3–5 s. The persisted catalog is
  loaded at launch, so the first Settings open after a restart is instant too.

### Fixed

- Debug builds no longer fail `ValidateEmbeddedBinary` on consecutive builds: the embedded watchdog
  and its sibling product are removed before `xcodebuild`, because the previous deep Developer ID
  re-sign left a nested signature that the next ad-hoc build rejected.

## [0.12.4-fork.1] - 2026-12-08

Version base: upstream 0.9.8. Fork bump: patch (Settings timing probe).

### Added

- `mise run docky:settings-probe` launches the signed Debug build, opens every Settings pane in
  order (including a forced cold App Icons catalog), and writes
  `~/Library/Logs/Docky/settings-perf-report.md` with window, pane and App Icons timings. It
  restores logging and relaunches the installed app afterwards.

### Fixed

- Pane requests are recorded before the selection changes. SwiftUI updates the detail view first,
  so logging the request in `onChange` made the appearance look as if it preceded the click and
  the measured duration was lost.

## [0.12.3-fork.1] - 2026-12-07

Version base: upstream 0.9.8. Fork bump: patch (Settings instrumentation fix).

### Fixed

- Pane instrumentation reports every pane switch: the detail view now uses `task(id:)`, because
  `onAppear` fired only for the first pane and every later switch was invisible.
- `showSettingsWindow` times the synchronous window show and records whether the window was
  created or reused.

## [0.12.2-fork.1] - 2026-12-07

Version base: upstream 0.9.8. Fork bump: patch (Settings instrumentation).

### Added

- Permanent DockyLog instrumentation for Settings: window request → became key, window controller
  creation, root appear, pane request → pane appear for every pane, and the App Icons task phases
  (entry build, theme map, folder entries, Spotlight snapshot, row icons). Slow steps (≥ 50 ms)
  are promoted to info, so a Release build reports them even with the default level `off`.

## [0.12.1-fork.1] - 2026-12-07

Version base: upstream 0.9.8. Fork bump: patch (signature and permission guards).

### Fixed

- "Move to Applications" refuses to replace an installed Docky that is signed by a different
  team, and Sparkle rejects update payloads from hosts this fork does not control. Installing
  either would change the app's designated requirement and reset Accessibility, Screen
  Recording, Input Monitoring and Full Disk Access.
- `mise run docky:release` refuses a build whose code requirement differs from the installed
  app unless `--allow-requirement-change`.
- `release_sparkle_update.sh` signs with the fork's Developer ID team and verifies the exported
  bundle and its requirement before packaging.

### Changed

- `mise run docky:permissions` compares each grant with the last recorded state and keeps
  reporting any grant that was approved and later lost.

## [0.12.0-fork.1] - 2026-12-06

Version base: upstream 0.9.8. Fork bump: minor (discovery observability).

### Fixed

- Settings → App Icons scrolling is smoother: row icons load at most four at
  a time and the launch prefetch and the pane share one in-flight discovery
  snapshot, so the same catalog is not normalized twice.
- App discovery no longer blocks the dock: Spotlight attribute reads moved off
  the main actor (they blocked it for ~1.4 s per update) and an unchanged
  result set no longer invalidates the cache. Bundle and resource metadata are
  read once per app per run instead of once per property — normalization of
  ~625 candidates drops from ~14 s to ~0.6 s.
- The embedded Docky Dock Watchdog now always carries the app's release
  version, and `mise run docky:deploy-release` refuses an unsigned or ad-hoc
  build instead of replacing a working `/Applications/Docky.app`.

### Changed

- DockyLog timing for Spotlight candidate collection, normalization, service
  snapshots and Settings row-icon loads, plus view-churn tracing on the pane.
- Settings UI e2e tests cover open, search, scroll and a scrolling performance
  baseline. UI automation is opt-in: `docky:test` runs unit + integration only;
  `docky:test-ui` runs the GUI suite, which takes over pointer/focus.

## [0.11.0-fork.1] - 2026-12-06

Version base: upstream 0.9.8. Fork bump: another `feat` (unified app
discovery) → 0.11.0, plus the `-fork.1` release marker for the Developer ID
build. The App Store target stays numeric (`0.11.0`).

### Fixed

- Settings → App Icons no longer blocks when opened: row icons load
  asynchronously, the “Other Apps” list shows 50 rows with search and
  “Show more”, app entries are cached, and theme icon URLs are resolved once.

### Changed

- Installed-app discovery now uses one Spotlight-backed `AppDiscoveryService`
  with per-property metadata strategies (`Spotlight`, `Bundle`, `Resource`,
  `Path`, `Sandbox`). The manual directory scanners and the Launchpad
  `#if APP_STORE_SANDBOX` split are removed. Configuration narrows the
  Spotlight query roots; unindexed paths are not discovered.

## [0.10.0-fork.1] - 2026-12-06

Version base: upstream 0.9.8. Fork bump: minor (39 `feat` commits, no
breaking changes) → 0.10.0, plus the `-fork.1` release marker for the
Developer ID build. The App Store target stays numeric (`0.10.0`).

### Added

- Upstream `josejuanqm/docky` main merged at `7de52a8` (0.9.8) with real
  commit ancestry: magnification rewrite, asynchronous folder pipeline,
  media/App Nap performance work, LaunchServices badges, opened-folder
  icon sizing, widget text size, and the horizontal clipping fix.
- PR #134: panels on all connected displays, quit apps after their last
  window, per-app window cycling, tooltip anchoring, configurable divider
  spacing, padded icon backgrounds, launchpad navigation/fixes, and
  settings-window size preservation.
- MAS / App Store infrastructure: `Docky (App Store)` and `Docky Helper`
  targets, `APP_STORE_SANDBOX` gating for private APIs and subprocesses,
  the XPC `HelperBridge`, security-scoped bookmarks for folders and Trash,
  Spotlight-based `ApplicationBundleScanner`, and ZIPFoundation. No paid
  `ProductService`/trial/licensing code (GPLv3).
- Shared `Docky (App Store)` / `Docky Helper` schemes and `mise` tasks:
  `docky:build-mas`, `docky:build-mas-release`, `docky:build-mas-signed`,
  `docky:build-helper`, `docky:check-mas`, `docky:verify-mas`,
  `docky:deploy-release`, and `docky:redeploy-release`.

- Layout snapshot now exports a `metrics` block with the sizing
  constants the inspector documents (icon↔label gap, label side inset,
  label row height, sideways label cap, folder chrome margin, chrome
  inset, mosaic / card / badge scales, indicator thickness, length and
  inset). The values are read from `TileLabelMetrics`,
  `TileLayoutMetrics` and the tile views themselves, so the inspector's
  "fixed vs configurable" table cannot drift from the code.
- Layout snapshot now exports **resolved, measured frames** per tile
  (`iconF`, `labelF`, `paintF` as `[x, y, w, h]` in tile-local points)
  plus the empty `bands` between them (`padTop`, `padGap`, `padBottom`,
  `insetL`, `insetR`, `labelGap`, `paintTop`, `paintL`). The inspector
  draws these directly instead of re-deriving the layout, so a doc
  figure cannot disagree with the running dock. `iconM`/`labelM`/`paintM`
  (sizes only) are still emitted for existing consumers.
- New `TileLayoutMetrics.chromeInset` names the widget-chrome inset
  (`floor(tileSize * 3/32)`) that `TileView` used to inline, and exports
  it in the snapshot. App tiles keep a zero inset; widget-chrome tiles
  (widget, smart stack, app tile showing a widget) reserve it.

- Optional iOS-style name labels for dock tiles and app folders. Two
  independent toggles (both default off) plus a shared label position
  (Below / Above / Leading / Trailing), text size slider, and optional
  custom text color under Settings → Appearance → Tile Layout. The dock
  toggle covers everything in the dock — app tiles, app-folder tiles,
  Launchpad, Start Menu, folders, Trash, and minimized windows; the
  folder toggle covers only the app names inside opened folders. Tiles
  grow to fit the label row — icons keep their full size — and every
  tile reserves the same row, so icon, indicator, and label rows stay
  aligned across apps, folders, and widgets. Both surfaces share the
  centralized `TileLabelView` / `TileLabeledContent` implementation.
- New profiles start as a copy of the active profile (tiles, widgets,
  and hidden apps) instead of empty.

### Fixed

- Dock preferences are no longer reseeded from the system Dock after
  the initial import, and apps grouped inside an app folder are no
  longer merged back as duplicate individual tiles. An intentionally
  emptied trailing section is preserved as-is.

### Internal

- `scripts/docky.py` (PEP 723) plus `mise.toml` tasks (`docky:build`,
  `docky:build-release`, `docky:deploy`, `docky:redeploy`, `docky:restart`,
  `docky:updates-on`) for local builds with a stable Developer ID
  identity, so macOS permissions survive rebuilds.
- Debug tooling: `DockyDebugService` writes diagnostics to
  `~/Library/Logs/Docky/docky-debug.log` (toggle live from
  Settings → Support → Debug or `docky.py debug`), per-tile geometry
  is logged on layout changes, and a technical X-ray overlay paints
  blue tile frames, green icon bounds, and yellow label bounds with a
  baseline guide over every tile, toggleable live or via a global
  shortcut (default ⌘⌥D, `docky.py overlay`). The layout is also
  snapshotted as machine-readable JSON (`docky-layout.json` next to
  the log, `docky.py layout`) for scripted inspection, consumed live
  by the standalone docky-inspector project (Bun + TypeScript browser
  UI with guides, history, and diffs).
