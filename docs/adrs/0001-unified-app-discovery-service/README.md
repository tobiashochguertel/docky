# ADR-0001: Unified App Discovery Service

| Field | Value |
| ----- | ----- |
| Status | **Proposed — review before implementation** |
| Date | 2026-12-06 |
| Decision owner | Tobias Hochgürtel |
| Scope | Settings → App Icons, Tile Store, Launchpad, app discovery configuration |
| Supersedes | none |
| Related | PR #134 integration, MAS sandbox infrastructure, `feat/mas-sandbox` |

## 1. Summary

Settings → App Icons is very slow when opened. The root cause is not one slow function but the
combination of two divergent app-discovery implementations, an unbounded list of app rows, and
synchronous icon loading on the main thread.

This ADR proposes one entry point — `AppDiscoveryService` — that combines the existing Spotlight
and directory scanners behind policies, normalization, caching and configuration. It also specifies
the Settings pane performance changes: asynchronous row icons, lazy or paginated rows, a precomputed
theme-icon map, cached app entries, and a user-facing app filter.

The ADR is a specification for the whole change, not only the service. It is intentionally written
before implementation so the API, policies, build behavior and acceptance criteria can be reviewed.

## 2. Context

### 2.1 The problem

Opening Settings → App Icons blocks for a noticeable time. The pane is slow both before and after
the MAS sandbox infrastructure was integrated. The MAS port made the input list larger, but it did
not introduce the original slowdown.

No upstream pull request or issue addresses this. The only open PR touching
`AppIconsSettingsView.swift` is #88 (localization); the open performance PRs (#123, #125, #126, #127,
#131) and #134 touch other areas. This is therefore a fork-specific design change.

### 2.2 Current implementations

Two implementations discover installed applications:

| | `ApplicationBundleScanner` (Spotlight) | Manual directory scan |
| --- | --- | --- |
| Mechanism | `NSMetadataQuery` for `com.apple.application-bundle`, local + home scopes | `FileManager.contentsOfDirectory` over `/Applications`, `/System/Applications`, `~/Applications`, one subfolder deep |
| Build | works in Developer ID and MAS | Developer ID only (cannot read arbitrary roots in the sandbox) |
| Result set on the development Mac | 863 bundles, including nested helpers, services, droplets and private-framework apps | approximately 601 bundles from the standard roots, deduplicated |
| Metadata | bundle id, display name, URL, containing directory | same plus modified/created dates and Cryptex symlink handling |
| Updates | live (`NSMetadataQueryDidUpdate`) | one-shot per refresh |
| Threading | `@MainActor`; parses `Bundle(url:)` for every result on the main actor | runs in a detached task |
| Used by | `AppIconsSettingsView` (both builds), `TileStore` (both builds), `LaunchpadOverlayService` only under `#if APP_STORE_SANDBOX` | `LaunchpadOverlayService` in the Developer ID build; was used by App Icons before the MAS port |

The two implementations are used inconsistently:

- **App Icons** and **Tile Store** use Spotlight in both builds after the MAS port.
- **Launchpad** branches on `#if APP_STORE_SANDBOX`: Spotlight in MAS, manual scan in Developer ID.
- Before the MAS port, **App Icons** used the manual scan in Developer ID.

That inconsistency is the source of the “two ways to do the same thing” problem. It also means the
same app can be discovered with different names, dates, grouping and filtering depending on which
pane asks.

### 2.3 Why the pane is slow

The following costs are independent of the discovery source:

- `AppIconsSettingsView` passes every entry in the “Other Apps” section to `ForEach`; the list is
  not bounded or paginated.
- Every `AppIconOverrideRow` evaluates `previewImage`, which synchronously calls
  `IconCacheService.icon(forBundleIdentifier:)` → `NSWorkspace.urlForApplication` → LaunchServices
  icon load. The first open pays that cost for every rendered row.
- Every row evaluates `themeIconURL`, which performs up to three `fileExists` checks in the active
  theme’s `assets/` directory.
- `appEntries` is a computed property. It re-runs `NSWorkspace.urlForApplication` and
  `FileManager.displayName` for every dock app on every body evaluation.
- `otherApps` is built from the full scan result; on this Mac that is hundreds of rows, and the
  Spotlight source adds nested helpers and system service bundles that a user cannot meaningfully
  override.

The Spotlight scanner additionally parses `Bundle(url:)` for every result on the main actor when
the query gathers or updates. That can block the UI independently of the Settings pane.

### 2.4 Requirements

Functional:

- One entry point for installed-app discovery, used by Settings, Tile Store and Launchpad.
- Cover the useful data from both current paths: bundle identifier, display name, URL, containing
  directory, created/modified dates, Cryptex-safe discovery, and a user-facing classification.
- Work in both the Developer ID and MAS builds, with build-appropriate capabilities.
- Support live updates and one-shot snapshots.
- Support additional search locations through configuration.
- Preserve Launchpad grouping and date ordering.

Non-functional:

- Settings → App Icons first paint must be immediate; no main-thread filesystem or LaunchServices
  work for the full list.
- Repeated opens must use a cache and be faster than the first open.
- Discovery must be observable with `DockyLog` timing.
- No unbounded row construction in the Settings pane.
- The Developer ID build must keep working without TCC changes; the MAS build must not attempt
  reads it cannot perform.

### 2.5 Product decisions already made

- Use Spotlight’s indexed paths as the primary discovery source.
- Allow additional locations through configuration rather than hard-coding them.
- “Other Apps” means user-facing apps installed in the standard roots that are not already in the
  dock. The current pane already excludes dock apps from that section.
- Keep the same discovery rules in Developer ID and MAS wherever the capabilities allow it; do not
  silently switch implementations per build.

## 3. Decision

Adopt **one** discovery entry point, `AppDiscoveryService`, with:

1. Source adapters: `SpotlightAppSource` (primary, indexed paths) and `DirectoryAppSource`
   (standard roots, configured readable locations, and fallback).
2. A policy object (`AppDiscoveryPolicy`) that defines scope, maximum depth, user-facing filtering,
   exclusions and optional date requirements.
3. A normalizer that parses bundles, deduplicates, merges metadata and classifies user-facing apps.
4. A cache keyed by policy, with TTL and change-driven invalidation.
5. A configuration object with default roots and dynamic additional locations.
6. One snapshot/update API for all consumers.

Consumers switch to the service:

- `AppIconsSettingsView` uses `.standardRoots`, user-facing filtering, a cached snapshot, lazy or
  paginated rows, and asynchronous row icons.
- `TileStore.installedApplications()` uses `.standardRoots` and the same cache.
- `LaunchpadOverlayService` uses `.standardRoots` with dates; the `#if APP_STORE_SANDBOX` branch
  and the duplicate manual scan are removed once the service proves equivalent.

The MAS port’s `AppIconsInstalledAppScanner` wrapper is removed; `ApplicationBundleScanner` becomes
the internal `SpotlightAppSource` (or is folded into it).

The Settings pane performance changes in §5.8 are part of this decision, not a follow-up:

1. Load row icons asynchronously with a placeholder.
2. Make “Other Apps” lazy or paginated, with an optional search field.
3. Precompute the active theme’s per-app icon URL map once.
4. Cache `appEntries` and recompute only when the dock signature changes.
5. Filter to user-facing apps and drop `LSUIElement`/`LSBackgroundOnly` helpers by default.

## 4. Architecture

### 4.1 Container view

![Container diagram for Docky](assets/L2-docky-containers.svg)

The Settings, Tile Store and Launchpad containers all depend on `AppDiscoveryService`. The service
is the only component that talks to Spotlight, the application directories and LaunchServices.
Icon loading remains in `IconCacheService`, and theme lookup remains in `ThemeManager`; the
Settings pane composes them per visible row.

Source: [`assets/L2-docky-containers.puml`](assets/L2-docky-containers.puml).

### 4.2 Component view

![Component diagram for App Discovery Service](assets/L3-docky-app-discovery-components.svg)

`AppDiscoveryService` owns the policy, configuration, sources, normalizer and cache. Sources emit
raw candidates; the normalizer is the only place that parses bundles and applies user-facing rules;
the cache stores normalized snapshots per policy.

Source: [`assets/L3-docky-app-discovery-components.puml`](assets/L3-docky-app-discovery-components.puml).

### 4.3 Settings pane sequence

![Sequence diagram for opening Settings App Icons](assets/L3-docky-app-discovery-settings-sequence.svg)

The pane asks for a `.standardRoots` snapshot. A fresh cached snapshot returns immediately;
otherwise the service queries both sources, normalizes off the main actor, stores the snapshot and
returns it. The pane renders the first page, then asks `IconCacheService` for icons only for visible
rows.

Source: [`assets/L3-docky-app-discovery-settings-sequence.puml`](assets/L3-docky-app-discovery-settings-sequence.puml).

### 4.4 Build variants

![Deployment diagram for Docky App Discovery](assets/L4-docky-app-discovery-deployment.svg)

Both builds use the same service. The Developer ID build can combine Spotlight with direct
directory scans. The MAS build uses Spotlight plus security-scoped bookmarks for user-selected
locations; it must not attempt to read arbitrary roots.

Source: [`assets/L4-docky-app-discovery-deployment.puml`](assets/L4-docky-app-discovery-deployment.puml).

## 5. Specification

### 5.1 Data model and public API

The exact Swift shapes are part of the specification and should be reviewed before coding.

```swift
struct DiscoveredApp: Identifiable, Hashable, Sendable {
    let bundleIdentifier: String
    let displayName: String
    let url: URL
    let containingDirectory: URL?
    let createdAt: Date?
    let modifiedAt: Date?
    let lastUsedAt: Date?
    let isUserFacing: Bool
    let source: AppDiscoverySourceKind

    var id: String { bundleIdentifier }
}

struct AppCatalogSnapshot: Sendable {
    let apps: [DiscoveredApp]
    let generatedAt: Date
    let sources: Set<AppDiscoverySourceKind>
}

enum AppDiscoverySourceKind: String, Sendable {
    case spotlight
    case directory
}

enum AppDiscoveryScope: Hashable, Sendable {
    case standardRoots
    case allIndexed
    case custom([URL])
}

struct AppDiscoveryPolicy: Hashable, Sendable {
    var scope: AppDiscoveryScope = .standardRoots
    var maxDepth: Int = 2
    var userFacingOnly: Bool = true
    var includeBackgroundApps: Bool = false
    var includesDates: Bool = false
    var excludedBundleIdentifiers: Set<String> = []
}

struct AppDiscoveryConfiguration: Codable, Sendable {
    var standardRoots: [URL]
    var additionalLocations: [AppDiscoveryLocation]
    var includeBackgroundApps: Bool
}

actor AppDiscoveryService {
    static let shared: AppDiscoveryService

    func snapshot(for policy: AppDiscoveryPolicy) async -> AppCatalogSnapshot
    func updates(for policy: AppDiscoveryPolicy) -> AsyncStream<AppCatalogSnapshot>
    func invalidate(_ scope: AppDiscoveryScope? = nil)
    func addLocation(_ location: AppDiscoveryLocation) throws
    func removeLocation(id: UUID)
}
```

`AppDiscoveryLocation` stores a display name and either a plain path (Developer ID) or a bookmark
reference (MAS and Developer ID). It reuses `BookmarkedURLStore` with a new
`BookmarkScope.appDiscoveryLocation(UUID)` case.

Source adapters:

```swift
protocol AppDiscoverySource: Sendable {
    var kind: AppDiscoverySourceKind { get }
    func candidates(for policy: AppDiscoveryPolicy) async -> [AppCandidate]
}
```

### 5.2 Spotlight source

- Predicate: `kMDItemContentType == 'com.apple.application-bundle'`.
- Default scopes: `NSMetadataQueryLocalComputerScope` and `NSMetadataQueryUserHomeScope`.
- Request only the attributes needed: path, display name, content type, creation/modification/last
  used dates where available.
- Reject candidates by path before constructing `Bundle`:
  - paths containing `/Contents/` (nested bundles);
  - paths under `/System/Library`, `/Library`, `~/Library` unless explicitly configured;
  - paths under `*/Services/*.app`, droplets and helper bundles;
  - duplicates by bundle identifier.
- Parse `Bundle(url:)` in a detached task, in bounded batches, and publish on the main actor only
  the normalized result.
- On query error or zero results, fall back to the directory source for readable roots.
- Observe `NSMetadataQueryDidFinishGathering` and `NSMetadataQueryDidUpdate`; coalesce updates and
  invalidate the relevant cache entries.

### 5.3 Directory source

- Default roots: `/Applications`, `/System/Applications`, `~/Applications`.
- `maxDepth = 2`: top-level apps plus one subfolder (for example `Utilities`).
- Do not pass `.skipsHiddenFiles`; macOS flags Cryptex app symlinks as hidden. Skip only entries
  whose name starts with a dot.
- Capture `creationDate`, `contentModificationDate` and `isDirectoryKey` from `URLResourceValues`.
- Developer ID: direct reads are allowed.
- MAS: attempt only roots the sandbox can read; the standard roots are normally read through
  Spotlight, and additional locations must be bookmarked by the user. A failed read is reported as
  a diagnostic, not as an empty app list.
- Configured locations: scan the path directly in the Developer ID build; resolve a bookmark with
  `BookmarkedURLStore.withResolvedURL` in MAS.

### 5.4 Normalization and filtering

- Deduplicate by `bundleIdentifier`. Prefer the candidate from a standard root; if both are
  standard, prefer the shallower path. Keep the first display name but merge missing dates.
- Exclude the running Docky bundle identifier.
- User-facing rules:
  - `LSUIElement == true` or `LSBackgroundOnly == true` is not user-facing.
  - If `includeBackgroundApps` is false, drop non-user-facing apps unless they are already pinned,
    overridden or in the dock. The caller can pass those bundle identifiers in
    `excludedBundleIdentifiers` or a separate `alwaysIncludeBundleIdentifiers` policy field.
  - Exclude bundles without a bundle identifier.
- Name resolution order: Spotlight display name → `CFBundleDisplayName` → `CFBundleName` →
  filename.
- Dates: use Spotlight attributes when present; otherwise use `URLResourceValues` from the
  directory candidate.
- Sort by localized display name, then bundle identifier.

### 5.5 Cache and invalidation

- One in-memory cache keyed by a stable signature of `AppDiscoveryPolicy`.
- Snapshot TTL: 60 seconds by default.
- Invalidate on Spotlight update, filesystem change in a configured location, app launch/termination
  events that affect dock apps, and explicit `invalidate`.
- Multiple consumers with the same policy share one snapshot.
- Do not persist the catalog across launches in the first iteration. Cold start populates the cache
  from the sources; the Settings pane can show the cached snapshot from the current session.
- Bound memory: store only normalized `DiscoveredApp` values, not `NSMetadataItem` or `Bundle`
  objects.

### 5.6 Configuration

- `standardRoots` is fixed to the three default roots.
- `additionalLocations` is a persisted list. Developer ID stores plain paths; MAS stores
  security-scoped bookmarks and a display name.
- Configuration changes invalidate all policy caches.
- `includeBackgroundApps` defaults to `false`.
- The first implementation may expose configuration through `UserDefaults` and an internal
  `AppDiscoveryConfiguration` API; a Settings UI section is proposed but is an open question.

### 5.7 Consumer integration

| Consumer | Policy | Notes |
| -------- | ------ | ----- |
| `AppIconsSettingsView` | `.standardRoots`, `userFacingOnly: true`, `includesDates: false` | cached `@State` snapshot; rows are lazy/paginated; icons load asynchronously |
| `TileStore.installedApplications()` | `.standardRoots`, `userFacingOnly: true` | use the snapshot instead of `NSWorkspace` per item; cache |
| `LaunchpadOverlayService` | `.standardRoots`, `userFacingOnly: true`, `includesDates: true` | remove `#if APP_STORE_SANDBOX` and the duplicate manual scanner once verified |
| `AppDelegate` | n/a | start `AppDiscoveryService` once; remove `ApplicationBundleScanner.startIfNeeded()` |

`IconCacheService` keeps its synchronous API for dock tiles. The Settings pane adds an asynchronous
row path (for example an `async` icon lookup or a `Task` in the row) so the pane does not block on
LaunchServices.

### 5.8 Settings pane performance changes

These five changes are required, not optional follow-ups.

1. **Asynchronous row icons.** `AppIconOverrideRow` holds `@State private var icon: NSImage?` and a
   `.task` that asks the icon cache for the icon off the main thread. The row renders a 36×36
   placeholder until the icon arrives. The pane must not call `IconCacheService.icon` synchronously
   for every row.
2. **Lazy or paginated “Other Apps”.** Render the first 50 rows, then a “Show more” button, or use a
   `List`/`LazyVStack` with a search field. Do not pass all 600+ entries to an eager `ForEach`.
3. **Precomputed theme icon map.** `AppIconsSettingsView` builds
   `[bundleIdentifier: URL]` once from `ThemeManager.activeAppIconBundleIDs()` and the active theme
   assets, then passes the value to rows. Rows must not perform three `fileExists` calls each.
4. **Cached app entries.** Move `appEntries` into `@State` and recompute it only when
   `dockBundleIDsSignature` changes. The current computed property re-runs LaunchServices lookups
   on every body evaluation.
5. **User-facing filter.** Apply the normalizer’s `isUserFacing` rule before the list reaches the
   Settings pane. This removes helper apps, services and droplets from “Other Apps”.

Additional UI rules:

- Use the snapshot’s `url` instead of `NSWorkspace.urlForApplication` for rows that already have a
  discovered URL.
- Keep the existing “Overrides” section for dock apps and overrides; it is small.
- Keep the empty-state and “Scanning…” states, but “Scanning…” should resolve from the cached
  snapshot immediately when one exists.

### 5.9 Build and sandbox behavior

- The service has no consumer-level `#if APP_STORE_SANDBOX`. Build differences live inside the
  sources and configuration.
- Developer ID: Spotlight + direct directory reads for standard and configured roots.
- MAS: Spotlight + bookmarked locations. The directory source must not attempt unreadable roots and
  must not fail the whole snapshot because one location is unavailable.
- The MAS helper is not involved in app discovery; discovery uses public Spotlight and
  security-scoped bookmarks.
- Full Disk Access is not required for Spotlight. Direct directory scans in Developer ID may rely on
  the existing permissions; a failed read is reported, not fatal.

### 5.10 Observability

Add `DockyLog` categories and timings:

- `discovery`: source query duration, raw candidate count, normalized count, cache hit/miss,
  fallback reason.
- `settings`: pane snapshot request, first-page render, “Show more” count, search filter count.
- `icons`: per-row icon load duration, cache hit/miss, placeholder-to-icon transition.

Use `DockyLog.time` and guard expensive messages with `DockyLog.isEnabled`. Do not log every app
name at info level; use trace/debug.

## 6. Performance acceptance criteria

Measured on the development Mac with the current standard roots:

| Metric | Target |
| ------ | ------ |
| Settings → App Icons first paint, warm cache | ≤ 100 ms |
| Settings → App Icons first paint, cold discovery | pane visible immediately; results within 2 s |
| Main-thread work during discovery | no single block > 16 ms; no `Bundle` parsing on the main thread |
| Initial “Other Apps” rows | ≤ 50 before “Show more” or lazy scrolling |
| Second open of the pane | cache hit; ≤ 50 ms to first page |
| Icon load | asynchronous; visible rows only; no synchronous LaunchServices call in `body` |
| Candidate count for `.standardRoots` | user-facing apps only; no nested helpers/services |
| Memory | one normalized snapshot per active policy; no retained `NSMetadataItem`/`Bundle` graphs |

The implementation should record before/after numbers in this ADR or a linked validation note.

## 7. Testing plan

Unit tests:

- Policy filtering: standard roots, depth, user-facing, background apps, exclusions.
- Deduplication: same bundle ID from Spotlight and directory, standard vs non-standard path.
- Date merge: Spotlight dates, directory dates, neither.
- Cryptex symlink discovery (Developer ID).
- Cache: hit, miss, TTL, invalidation, policy-key separation.
- Configuration: add/remove location, bookmark resolution failure, duplicate locations.

Integration tests:

- Spotlight enabled and disabled; fallback to directory source.
- Unindexed configured location; Developer ID direct scan; MAS bookmark.
- Empty roots, unreadable roots, revoked bookmark.
- App installed/removed while the app is running.
- Launchpad grouping and date ordering preserved.
- MAS build: no ungated private API; `scripts/check-mas-clean.sh` passes.

UI tests:

- Open Settings → App Icons; verify the pane appears before the full list resolves.
- Search and “Show more” behavior.
- Choose image, clear override, theme icon.
- Repeated opens use the cache.

Performance tests:

- Cold and warm pane open with 601 and 863 candidates.
- Instrument with `DockyLog.time` and Instruments; record main-thread hangs.
- Verify no synchronous icon loads for off-screen rows.

## 8. Migration plan

| Phase | Work | Exit criteria |
| ----- | ---- | ------------- |
| 0 | Review and accept this ADR | Status changes to Accepted |
| 1 | Add `AppDiscoveryService`, sources, normalizer, cache, configuration and tests | Unit tests pass; no consumer switched |
| 2 | Switch `LaunchpadOverlayService` and `TileStore`; remove Launchpad `#if` and duplicate scan | Dev ID and MAS builds pass; Launchpad grouping/dates verified |
| 3 | Switch `AppIconsSettingsView`; implement §5.8 UI changes; remove `AppIconsInstalledAppScanner` | Pane acceptance criteria met; unit/UI tests pass |
| 4 | Fold `ApplicationBundleScanner` into `SpotlightAppSource` or remove it; update `AGENTS.md` and docs | One discovery path in the codebase |

Rollback: keep the old implementation available in the commit history; the service can be
introduced behind a temporary feature flag in `AppIconsSettingsView` if the first switch needs a
fast rollback. The target state is one path, not a permanent flag.

## 9. Consequences

Positive:

- One discovery contract for Settings, Tile Store and Launchpad.
- Consistent names, dates, filters and grouping across panes and builds.
- The Settings pane opens immediately and scales to hundreds of apps.
- Cached snapshots avoid repeated Spotlight and filesystem work.
- Additional locations become a supported configuration instead of a code change.

Negative:

- More design surface than the current two scanners: policies, source adapters, cache, configuration.
- Spotlight and directory results can differ; normalization and tests must cover the differences.
- MAS configured locations require security-scoped bookmarks and a user grant.
- Launchpad behavior may change when it switches from the manual scan to the service; it needs
  explicit verification (Cryptex apps, grouping, dates).

Risks and mitigations:

- **Spotlight returns too much** → normalize and filter before publishing; never send raw results
  to the UI.
- **Spotlight returns nothing** → directory fallback for readable roots; diagnostic log.
- **Main-thread stalls** → parse bundles off-main; publish only values; UI never touches `Bundle`.
- **Sandbox read failures** → use bookmarks; treat one failed location as partial, not fatal.
- **Behavior drift in Launchpad** → compare the manual and service outputs during phase 2.

## 10. Alternatives considered

| Alternative | Why not |
| ----------- | ------- |
| Keep the two paths and only optimize the Settings UI | Fixes the pane but leaves two discovery rules, two result sets and build-dependent behavior. |
| Settings-only performance fix (lazy rows, async icons) | Necessary but insufficient; the duplicate discovery and main-actor bundle parsing remain. |
| Spotlight only | Cannot cover unindexed or configured locations reliably; no directory fallback. |
| Manual directory scan only | Cannot work in the MAS sandbox and repeats the I/O cost; no live updates. |
| `NSWorkspace` only | No public API for enumerating every installed app; still needs Spotlight or directory scans. |
| Keep the MAS scanner and restore the manual scanner per build | Returns to the current inconsistency; the service is the deliberately chosen single path. |

## 11. Open questions for review

1. **“Other Apps” scope:** all user-facing apps in the standard roots, or only apps not already in
   the dock? The pane already excludes dock apps; confirm that is the intended meaning.
2. **Background apps:** should a future “Advanced” toggle expose `LSUIElement`/`LSBackgroundOnly`
   apps, or should they never appear?
3. **Additional locations UI:** expose an “Additional locations” section in Settings → App Icons
   with `NSOpenPanel` add/remove, or keep it in configuration/`UserDefaults` for the first
   iteration?
4. **MAS external volumes:** should a MAS user be able to bookmark an external volume or `/opt`
   location, or is Spotlight-only discovery acceptable there?
5. **Pagination vs search:** do both (first 50 + search) or only one? Recommendation: both.
6. **Cache persistence:** keep the cache in memory only, or persist the last snapshot for an even
   faster cold start? Recommendation: memory only initially.
7. **Launchpad scope:** should Launchpad use `.standardRoots` like Settings, or `.allIndexed` to
   preserve the current MAS scanner’s broader discovery? This affects the service policy and the
   expected app list.
8. **Naming:** `AppDiscoveryService` is the chosen name; confirm `DiscoveredApp`,
   `AppCatalogSnapshot`, `AppDiscoveryPolicy` and `AppDiscoveryConfiguration` are acceptable.
9. **Dates:** only Launchpad needs dates. Confirm Settings and Tile Store can use a date-free
   policy (less metadata work).
10. **Removal of `ApplicationBundleScanner`:** fold it into `SpotlightAppSource` or keep it as a
    private implementation detail? Recommendation: fold it in and keep one public service.

## 12. References

Code paths:

- `Docky/Views/SettingsWindow/AppIconsSettingsView.swift`
- `Docky/Services/ApplicationBundleScanner.swift`
- `Docky/Services/LaunchpadOverlayService.swift`
- `Docky/Services/TileStore.swift`
- `Docky/Services/IconCacheService.swift`
- `Docky/Services/ThemeManager.swift`
- `Docky/Services/BookmarkedURLStore.swift`
- `Docky/Services/DockyLog.swift`

History:

- `104ee25` — MAS Spotlight-based app discovery (source of the scanner in the current pane).
- `47ada77` — MAS sandbox infrastructure merge.
- `a0ba9a7` — `main` before the MAS merge (pre-MAS App Icons implementation).
- `d416c94` — current release/deploy tooling at the time of writing.

Upstream search at the time of writing:

- No PR or issue specifically about App Icons settings performance.
- PR #88 touches `AppIconsSettingsView.swift` for localization only.
- Open performance PRs #123, #125, #126, #127, #131 and feature PR #134 cover other areas.

Diagram maintenance:

```bash
# Lint the C4 container/component diagrams
plantuml-lint lint assets/L2-docky-containers.puml assets/L3-docky-app-discovery-components.puml

# Render all diagrams
plantuml-render render assets/*.puml -t svg
```

The C4 linter’s parser does not support `Container` inside `Node`; the deployment diagram renders
correctly but is not linted by the C4 linter. The sequence diagram is plain PlantUML (not a C4
diagram) and is not linted by the C4 rules.
