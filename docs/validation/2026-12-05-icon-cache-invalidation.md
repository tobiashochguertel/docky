# Validation notes — fix-icon-cache-invalidation

Worktree: `/Users/tobiashochgurtel/worktrees/docky-icon-cache-invalidation`
Branch: `fix-icon-cache-invalidation` (from `upstream-integration` `efbc687`)

## What changed

Commits:

| Commit | Subject |
| ------ | ------- |
| `3010c20` | fix(icons): drop cached bundle icons when the bundle changes on disk |
| `7800373` | test(icons): cover fingerprint invalidation, throttling and cache eviction |
| `e5021ed` | refactor(logging): instrument the icon invalidation path |

Files:

- `Docky/Services/IconCacheService.swift`
  - `@Observable` with `private(set) var revision`, bumped on invalidation. Every icon accessor reads it, so a
    SwiftUI body that draws an icon re-evaluates when the cache drops an entry.
  - Per-bundle key registry (`keysByBundleIdentifier`, lock-guarded) because `NSCache` cannot enumerate keys.
    `invalidate(bundleIdentifier:)` removes the registered `bundle:`/`flat:` keys plus the canonical
    `path:<bundle>` entry; the registry keeps the bundle id so later scans still watch it.
  - `cachedBundleIdentifiers` feeds the fingerprint scan.
  - Initializer is internal so tests can build an isolated cache.
- `Docky/Services/AppIconFingerprint.swift` (new)
  - Stats `Icon\r` (Finder custom icon), the declared `CFBundleIconFile`/`CFBundleIconName` resources
    (`.icns` / `.icon` / bare name), `Assets.car`, `Info.plist`, and the bundle directory itself.
  - Sorted entries, structural equality, `changedPaths(since:)` for the log.
- `Docky/Services/AppIconInvalidationService.swift` (new)
  - Observes `NSWorkspace.didActivateApplication` / `didLaunchApplication` and
    `NSApplication.didChangeScreenParameters`.
  - Scans every bundle the icon cache knows about plus the activated one; global throttle 1 s.
  - First sighting of a bundle: records the fingerprint; if an icon is already cached it drops it once (nothing to
    compare against). On a fingerprint change: record, invalidate, log changed paths.
  - Dependencies are injectable (bundle URL, fingerprint, known ids, has-cached, invalidate, clock, throttle) for
    deterministic tests.
- `Docky/AppDelegate.swift` — starts the service after the test-host early return, next to `DockBadgeService`.
- `Docky/Views/MainWindow/LaunchpadOverlayWindowController.swift` — `AsyncAppIcon`'s task id includes
  `IconCacheService.shared.revision`, so its `@State`-cached NSImage reloads after an invalidation.

No `@_silgen_name` or other private symbols were added. No `traceChanges()` / `measured()` wrappers were touched.

Why no per-key registry for `displayed:` keys: those keys are keyed by override URL + padding and are rebuilt from
the override image, which does not change when the bundle icon changes. All bundle-derived keys are derivable from
the bundle id, so the registry only needs the keys the bundle APIs create.

## Manual reproduction (compile-and-run, no pointer automation)

The assessment's repro is Finder Get Info → the system Dock updates, Docky keeps the old icon. Without pointer control
the visual dock check cannot be driven, so the equivalent path was exercised at render level with the real views and
services:

1. A temporary copy of `DockyTestHelper.app` was placed in `~/Applications` (LaunchServices ignores apps under the
   temporary directory), given a unique bundle id, re-signed ad-hoc and registered with `lsregister`.
2. `IconCacheService.shared.icon(forBundleIdentifier:)` loaded the icon (cache populated).
3. The real `AppTileView` was hosted in an `NSHostingView` at 64×64 and snapshotted to PNG → hash
   `443aa4ec1b2d8882`.
4. `NSWorkspace.setIcon(<solid pink 512px image>, forFile: <copy>, options: [])` changed the bundle icon.
5. After the ~0.5 s LaunchServices update window, the real `AppIconInvalidationService` ran
   `handleWorkspaceChange(bundleIdentifier:)` exactly as the workspace observer does → invalidation, revision 1.
6. The same `AppTileView` was hosted and snapshotted again → hash `62b02082048fba8b`.

Result: icon digest changed (`4c1fe4fd…` → `352afc58…`) and the rendered tile changed without restarting any
process. The probe app and registration were removed afterwards; the probe test file was not committed.

Limitations recorded for the primary agent:

- This validates the model + cache + real tile view, not a live dock window repaint. The final check is the
  assessment's manual repro on a running Docky: add an app copy to the dock, change its icon via Finder Get Info,
  click back into any app (activation triggers the scan), and confirm the tile updates within ~1 s.
- The first activation of a bundle that was never fingerprinted drops an already-cached icon once. That is
  intentional (nothing to compare against) and costs one refetch per bundle per session.
- The scan is throttled globally to 1 s. A change made inside that window is picked up by the next activation or
  display change. If that is too coarse, an FSEvents/DispatchSource watcher per docked bundle is the event-driven
  upgrade; it costs one descriptor per app tile.

## Test coverage added (13 tests)

`DockyTests/AppIconInvalidationTests.swift`:

- `AppIconFingerprint`
  - declared icns / Assets.car / Info.plist / bundle / `Icon\r` are in the fingerprint
  - adding `Icon\r` changes the fingerprint
  - touching the declared `.icns` changes exactly that entry
  - a missing bundle yields a stable all-absent fingerprint
- `AppIconInvalidationService`
  - changed fingerprint invalidates once and unchanged does not invalidate again
  - first sighting drops an already-cached icon
  - the 1 s throttle coalesces notifications and the next scan after the window sees the change
  - every known bundle is scanned, not only the activated one
  - the change is logged at `.debug` category `icons` with its changed paths
- `IconCacheService invalidation`
  - bundle keys are evicted through the registry and the revision is bumped
  - `withObservationTracking` fires on invalidation (the publisher/propagation seam)
  - preloaded bundle icons are evicted
  - invalidating an unknown bundle only bumps the revision

## Validation results

- `mise run docky:test` — **Tests passed** (whole suite, including the 13 new tests; run at 2026-12-05 19:17).
- `mise run docky:build` — **signed Debug build ready** at
  `build/dd-dev/Build/Products/Debug/Docky.app`, git SHA `e5021ed`.
- `xcodebuild build` with `CODE_SIGNING_ALLOWED=NO` also passes; no new warnings in the changed files.

## Merge notes for the primary agent

- No `project.pbxproj` edit is needed: `Docky/` and `DockyTests/` are filesystem-synchronized groups, so the new
  files are picked up automatically.
- The service starts after the XCTest-host early return in `applicationDidFinishLaunching`, same place as
  `DockBadgeService.shared.start()`.
- Layout snapshot contract: widget/app tile geometry is untouched (icon changes do not resize tiles), so no
  `metrics`/signature change was needed.
- Tracker: `fix-icon-cache-stale-bundle-icons` updated in the main checkout (`project-todos.yaml` +
  kanban placement); tracker files intentionally not committed.
- Left for pointer-driven verification: a live Docky dock tile repaint after a Finder Get Info icon change, with
  magnification and tile labels on, on both a horizontal and a vertical dock.
