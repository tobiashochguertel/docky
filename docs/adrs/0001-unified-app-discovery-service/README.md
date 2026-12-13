# ADR-0001: Unified App Discovery Service

| Field | Value |
| ----- | ----- |
| Status | **Accepted** |
| Date | 2026-12-06 |
| Implementation | `feat/app-discovery-service` |
| Decision owner | Tobias Hochgürtel |
| Scope | Settings → App Icons, Tile Store, Launchpad, app discovery configuration |
| Supersedes | none |
| Related | PR #134 integration, MAS sandbox infrastructure, `feat/mas-sandbox` |

## 1. Summary

Settings → App Icons is very slow when opened. The root cause is not one slow function but the
combination of two divergent app-discovery implementations, an unbounded list of app rows, and
synchronous icon loading on the main thread.

This ADR replaces both existing discovery implementations with **one new Spotlight-backed scanner**
inside a single `AppDiscoveryService`. It does not combine the old scanners behind a facade. The new
scanner queries the Spotlight index for application bundles in configured roots, normalizes the
metadata, applies policies and caches the result. Docky configuration decides which paths are
searched.

The scanner resolves each metadata property through an ordered strategy pipeline
(`SpotlightMetadataStrategy`, `BundleMetadataStrategy`, `PathDerivedStrategy`,
`SandboxMetadataStrategy`). The strategy registry selects the set per property and per build
variant, so the same scanner serves Developer ID and MAS without branching in the consumers.

> **Discovery invariant:** Spotlight is the only source of application candidates. Docky does not
> walk or enumerate the filesystem to discover apps. Docky configuration only narrows the
> `NSMetadataQuery` search scopes. Filesystem and Info.plist access is confined to property
> strategies and only for URLs returned by Spotlight.

The ADR also specifies the Settings pane performance changes: asynchronous row icons, lazy or
paginated rows, a precomputed theme-icon map, cached app entries, and a user-facing app filter.

The ADR is a specification for the whole change, not only the service. It is written before
implementation so the API, policies, build behavior and acceptance criteria can be reviewed.

## 2. Context

### 2.1 The problem

Opening Settings → App Icons blocks for a noticeable time. The pane is slow both before and after
the MAS sandbox infrastructure was integrated. The MAS port made the input list larger, but it did
not introduce the original slowdown.

No upstream pull request or issue addresses this. The only open PR touching
`AppIconsSettingsView.swift` is #88 (localization); the open performance PRs (#123, #125, #126, #127,
#131) and #134 touch other areas. This is therefore a fork-specific design change.

### 2.2 Current implementations

Two implementations discover installed applications today:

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

Neither implementation is the target. The decision below replaces both with one new Spotlight
scanner and one service.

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
- One new Spotlight-backed scanner; no manual directory scanner and no dual-source facade.
- The scanner returns bundle identifier, display name, URL, containing directory and dates from
  Spotlight metadata.
- Docky configuration controls which roots are queried and which paths are accepted.
- Work in both the Developer ID and MAS builds.
- Resolve each metadata property through an ordered strategy list, with build-specific strategy
  sets for Developer ID and MAS.
- Support live updates and one-shot snapshots.
- Preserve Launchpad grouping and date ordering.
- Classify user-facing apps even though Spotlight does not index `LSUIElement` or
  `LSBackgroundOnly`; this is a small Info.plist read for candidates, not a second scanner.
- A strategy failure for one property must not drop the app; fall back to the next strategy or
  `nil`.

Non-functional:

- Settings → App Icons first paint must be immediate; no main-thread filesystem or LaunchServices
  work for the full list.
- Repeated opens must use a cache and be faster than the first open.
- Discovery must be observable with `DockyLog` timing.
- No unbounded row construction in the Settings pane.
- The Developer ID build must keep working without TCC changes; the MAS build must not attempt
  reads it cannot perform.

### 2.5 Product decisions already made

- Use one new scanner based on Spotlight and the Spotlight index.
- Docky configuration defines the roots to search; no manual directory walk.
- Resolve metadata with the strategy pattern: one strategy per property, ordered fallbacks, and
  build-specific strategy sets (Developer ID vs MAS).
- “Other Apps” means user-facing apps installed in the standard roots that are not already in the
  dock. The current pane already excludes dock apps from that section.
- Keep the same discovery rules in Developer ID and MAS.
- Unindexed paths are not discovered. This is an accepted Spotlight-only limitation; the
  configuration is for indexed roots, not a fallback directory scan.

## 3. Decision

Adopt **one** discovery entry point, `AppDiscoveryService`, backed by **one new**
`SpotlightAppScanner`:

1. `SpotlightAppScanner` owns the `NSMetadataQuery`, predicate and search scopes. The scopes come
   from `AppDiscoveryConfiguration`; the resolver and normalizer apply path and depth filters.
2. `AppMetadataResolver` resolves each requested property through an ordered list of
   `AppMetadataStrategy` values. `MetadataStrategyRegistry` selects the list per property and per
   build variant (Developer ID, MAS).
3. `AppDiscoveryPolicy` defines scope, path filters, user-facing rules, exclusions, requested
   properties and optional date requirements.
4. `AppCandidateNormalizer` canonicalizes Spotlight paths, deduplicates, merges resolved metadata
   and publishes `DiscoveredApp` values.
5. `AppCatalogCache` stores normalized snapshots keyed by policy, with TTL and change-driven
   invalidation.
6. `AppDiscoveryConfiguration` holds the standard roots plus additional Spotlight query roots.
7. One snapshot/update API serves all consumers.

Consumers switch to the service:

- `AppIconsSettingsView` uses `.standardRoots`, user-facing filtering, a cached snapshot, lazy or
  paginated rows, and asynchronous row icons.
- `TileStore.installedApplications()` uses `.standardRoots` and the same cache.
- `LaunchpadOverlayService` uses `.standardRoots` with dates; the `#if APP_STORE_SANDBOX` branch
  and the duplicate manual scan are removed.

`ApplicationBundleScanner` is replaced by `SpotlightAppScanner` (or folded into it); the
`AppIconsInstalledAppScanner` wrapper is removed.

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
is the only component that talks to Spotlight; the configured roots become the query scopes. Icon
loading remains in `IconCacheService`, and theme lookup remains in `ThemeManager`.

Source: [`assets/L2-docky-containers.puml`](assets/L2-docky-containers.puml).

### 4.2 Component view

![Component diagram for App Discovery Service](assets/L3-docky-app-discovery-components.svg)

`AppDiscoveryService` owns the policy, configuration, Spotlight scanner, resolver, normalizer and
cache. The scanner emits Spotlight metadata candidates; `AppMetadataResolver` applies the
per-property strategy lists; the normalizer canonicalizes paths, deduplicates, merges resolved
metadata and publishes the snapshot. The cache stores normalized snapshots per policy.

Source: [`assets/L3-docky-app-discovery-components.puml`](assets/L3-docky-app-discovery-components.puml).

### 4.3 Metadata strategy view

![Component diagram for App Metadata Strategies](assets/L3-docky-app-metadata-components.svg)

The scanner hands each candidate to `AppMetadataResolver`. The resolver asks
`MetadataStrategyRegistry` for the ordered strategies for each requested property and build
variant, then runs them until one returns a value. Spotlight provides bundle identifier, name, path
and dates; Info.plist provides user-facing flags and fallbacks; path-derived strategies provide
containing directories; the sandbox strategy provides MAS-safe fallbacks (helper or conservative
defaults).

Source: [`assets/L3-docky-app-metadata-components.puml`](assets/L3-docky-app-metadata-components.puml).

### 4.4 Settings pane sequence

![Sequence diagram for opening Settings App Icons](assets/L3-docky-app-discovery-settings-sequence.svg)

The pane asks for a `.standardRoots` snapshot. A fresh cached snapshot returns immediately;
otherwise the service runs the Spotlight query, normalizes off the main actor, stores the snapshot
and returns it. The pane renders the first page, then asks `IconCacheService` for icons only for
visible rows.

Source: [`assets/L3-docky-app-discovery-settings-sequence.puml`](assets/L3-docky-app-discovery-settings-sequence.puml).

### 4.5 Build variants

![Deployment diagram for Docky App Discovery](assets/L4-docky-app-discovery-deployment.svg)

Both builds use the same Spotlight scanner and the same configuration. The Developer ID and MAS
builds query the same indexed roots; the sandbox does not change discovery because Spotlight is
available in both. Unindexed paths are not discovered in either build.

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

    var id: String { bundleIdentifier }
}

struct AppCatalogSnapshot: Sendable {
    let apps: [DiscoveredApp]
    let generatedAt: Date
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
    var requestedProperties: Set<AppMetadataProperty> = [
        .bundleIdentifier, .displayName, .path, .containingDirectory, .isUserFacing
    ]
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

`AppDiscoveryLocation` stores a display name and a path. Discovery itself uses the path as a
Spotlight query scope; no directory scan and no security-scoped bookmark is required for discovery.
A location that Spotlight does not index simply returns no candidates.

The internal scanner API:

```swift
actor SpotlightAppScanner {
    func candidates(for roots: [URL], policy: AppDiscoveryPolicy) async -> [SpotlightAppCandidate]
    func updates(for roots: [URL], policy: AppDiscoveryPolicy) -> AsyncStream<[SpotlightAppCandidate]>
}
```

Metadata strategies:

```swift
enum AppMetadataProperty: String, CaseIterable, Sendable {
    case bundleIdentifier
    case displayName
    case path
    case containingDirectory
    case createdAt
    case modifiedAt
    case lastUsedAt
    case isUserFacing
}

enum AppBuildVariant: Sendable {
    case developerID
    case appStore
}

protocol AppMetadataStrategy<Value>: Sendable {
    associatedtype Value: Sendable
    var property: AppMetadataProperty { get }
    var supportedVariants: Set<AppBuildVariant> { get }

    func resolve(
        for candidate: SpotlightAppCandidate,
        context: AppMetadataContext
    ) async -> Value?
}

struct MetadataStrategyRegistry: Sendable {
    func strategies(
        for property: AppMetadataProperty,
        variant: AppBuildVariant,
        policy: AppDiscoveryPolicy
    ) -> [AnyMetadataStrategy]
}
```

Strategies are stateless values. `AnyMetadataStrategy` is the type-erased wrapper used by the
resolver. The resolver runs the ordered list for a property and records which strategy produced the
value at trace level.

### 5.2 Spotlight scanner

Spotlight is the only candidate source. The scanner never enumerates a directory and never asks
`NSWorkspace` for a list of applications. Strategies read properties from the candidate URL only;
they do not discover new candidates.

- Predicate: `kMDItemContentType == 'com.apple.application-bundle'`.
- Search scopes: the configured roots. `NSMetadataQuery.searchScopes` accepts an array of URLs, so
  the standard roots and additional locations are passed directly.
- Request only the attributes needed:
  - `NSMetadataItemPathKey`
  - `NSMetadataItemDisplayNameKey`
  - `kMDItemCFBundleIdentifier`
  - `kMDItemContentType`
  - `kMDItemFSCreationDate`
  - `kMDItemContentModificationDate`
  - `kMDItemLastUsedDate`
- Do not call `Bundle(url:)` for bundle identifiers, names or dates; use the metadata values.
- Canonicalize paths before filtering:
  - `mdfind` returns logical paths such as `/Applications/Safari.app` and `/Applications/Docky.app`.
  - `mdls` can return firmlink/Cryptex paths such as
    `/System/Volumes/Data/Applications/Docky.app` and
    `/System/Volumes/Preboot/Cryptexes/App/System/Applications/Safari.app`.
  - Normalize `/System/Volumes/Data/Applications` to `/Applications`,
    `/System/Volumes/Data/Users/<user>/Applications` to `~/Applications`, and the Cryptex
    `/System/Volumes/Preboot/Cryptexes/App/System/Applications` to `/System/Applications`.
  - Keep the canonical path for display and filtering; keep the Spotlight path for diagnostics.
- Reject candidates by canonical path before normalization:
  - paths containing `/Contents/` (nested bundles);
  - paths deeper than `maxDepth` relative to the configured root;
  - paths under `/System/Library`, `/Library`, `~/Library` unless explicitly configured;
  - paths under `*/Services/*.app`, droplets and helper bundles.
- `BundleMetadataStrategy` reads `LSUIElement`/`LSBackgroundOnly` (and fallback names or
  identifiers) in a detached task, only for candidates that survived the path filters.
- The scanner itself does not extract properties. It emits `SpotlightAppCandidate` values; the
  resolver applies the strategy list for each requested property.
- Observe `NSMetadataQueryDidFinishGathering` and `NSMetadataQueryDidUpdate`; coalesce updates and
  invalidate the relevant cache entries.
- If the query returns zero results, publish an empty snapshot with a diagnostic. There is no
  directory fallback in this design.

#### 5.2.1 Strategy composition

`AppMetadataResolver` receives a candidate and the policy’s requested properties. For each
property it asks `MetadataStrategyRegistry` for the ordered strategies for the active build variant
and runs them until one returns a non-`nil` value. A strategy that throws or returns `nil` is
recorded as a miss and the next strategy is tried. If all strategies miss, the property stays
`nil`; the candidate is still normalized with the remaining fields.

The resolver never asks the scanner for a specific property. The scanner only supplies the raw
Spotlight candidate (metadata item plus path). This keeps source, extraction and presentation
independent and makes the strategies unit-testable with fixture candidates.

#### 5.2.2 Property strategies

| Property | Developer ID strategy order | MAS strategy order |
| -------- | -------------------------- | ------------------ |
| `bundleIdentifier` | `SpotlightMetadataStrategy` (`kMDItemCFBundleIdentifier`) → `BundleMetadataStrategy` | `SpotlightMetadataStrategy` → `BundleMetadataStrategy` when the bundle is readable |
| `displayName` | `SpotlightMetadataStrategy` (`kMDItemDisplayName`) → `BundleMetadataStrategy` (`CFBundleDisplayName`, `CFBundleName`) → filename | same |
| `path` | `SpotlightMetadataStrategy` (`kMDItemPath`) → `PathDerivedStrategy` canonicalization | same |
| `containingDirectory` | `PathDerivedStrategy` (parent of the canonical path) | same |
| `createdAt` | `SpotlightMetadataStrategy` (`kMDItemFSCreationDate`) → resource values fallback | `SpotlightMetadataStrategy` only |
| `modifiedAt` | `SpotlightMetadataStrategy` (`kMDItemContentModificationDate`) → resource values fallback | `SpotlightMetadataStrategy` only |
| `lastUsedAt` | `SpotlightMetadataStrategy` (`kMDItemLastUsedDate`) → `nil` | same |
| `isUserFacing` | `BundleMetadataStrategy` (`LSUIElement`, `LSBackgroundOnly`) → `PathDerivedStrategy` heuristics | `SandboxMetadataStrategy`: helper when available → Info.plist when readable → conservative path heuristic or default |

All strategies operate on the `SpotlightAppCandidate` URL. A strategy may read `Info.plist` or
resource values for that URL, but no strategy enumerates a directory to discover applications.

Strategy roles:

- `SpotlightMetadataStrategy` reads one or more Spotlight attributes and maps them to the requested
  property. It is the primary strategy for identifiers, names, paths and dates.
- `BundleMetadataStrategy` reads `Contents/Info.plist` for fallbacks and for the two user-facing
  keys that Spotlight does not index. It runs off-main and only for filtered candidates.
- `PathDerivedStrategy` canonicalizes firmlink/Cryptex paths, derives `containingDirectory` and
  applies path-based user-facing heuristics (nested bundles, services, droplets).
- `SandboxMetadataStrategy` is the MAS variant. It uses `HelperBridge` when the helper is available,
  falls back to an Info.plist read when the bundle is readable inside the sandbox, and otherwise
  returns a conservative result. It never attempts an arbitrary directory scan.

#### 5.2.3 Build-specific strategy sets

`MetadataStrategyRegistry` selects the strategy list by `AppBuildVariant`:

- `.developerID`: Spotlight, Bundle and PathDerived strategies.
- `.appStore`: Spotlight and Sandbox strategies, plus Bundle only when the candidate is readable.

The build variant is derived once at the composition root from the `APP_STORE_SANDBOX`
compilation condition. Consumers never branch on the build. This is the only place where the
sandbox changes discovery behavior, and it changes extraction strategies rather than adding a
second scanner.

### 5.3 Query scopes and configuration

- Default roots: `/Applications`, `/System/Applications`, `~/Applications`.
- `additionalLocations` are passed to `NSMetadataQuery.searchScopes` together with the defaults.
- `maxDepth` is enforced on the canonical path relative to its root; the default is 2 (top level
  plus one subfolder such as `Utilities`).
- Path filters are part of `AppDiscoveryPolicy`: include/exclude prefixes, user-facing rules and
  excluded bundle identifiers.
- Configuration changes rebuild the query and invalidate all policy caches.
- An unindexed location is not discovered. The configuration UI should say that the location must
  be indexed by Spotlight.

### 5.4 Normalization and filtering

- Canonicalize paths as described in §5.2.
- Deduplicate by `bundleIdentifier`. Prefer the shallower canonical path; if two roots contain the
  same bundle, prefer the standard root.
- Exclude the running Docky bundle identifier.
- User-facing rules:
  - `isUserFacing` is resolved by the strategy set in §5.2.2: `BundleMetadataStrategy` in the
    Developer ID build, `SandboxMetadataStrategy` in MAS. Spotlight does not index
    `LSUIElement`/`LSBackgroundOnly` (verified with `mdls` on Docky and other apps).
  - `LSUIElement == true` or `LSBackgroundOnly == true` is not user-facing.
  - If `includeBackgroundApps` is false, drop non-user-facing apps unless they are already pinned,
    overridden or in the dock. The caller can pass those bundle identifiers in
    `excludedBundleIdentifiers` or a separate `alwaysIncludeBundleIdentifiers` policy field.
  - Exclude bundles without a bundle identifier.
- Name resolution follows the `displayName` strategy order: Spotlight display name →
  `CFBundleDisplayName` → `CFBundleName` → filename.
- Dates are resolved by the `createdAt`, `modifiedAt` and `lastUsedAt` strategies; missing values
  stay `nil`.
- Sort by localized display name, then bundle identifier.

### 5.5 Cache and invalidation

- One in-memory cache keyed by a stable signature of `AppDiscoveryPolicy` plus the configured
  roots.
- Snapshot TTL: 60 seconds by default.
- Invalidate on Spotlight update, configuration change, app launch/termination events that affect
  dock apps, and explicit `invalidate`.
- Multiple consumers with the same policy share one snapshot.
- Do not persist the catalog across launches in the first iteration. Cold start populates the cache
  from the Spotlight query; the Settings pane can show the cached snapshot from the current
  session.
- Bound memory: store only normalized `DiscoveredApp` values, not `NSMetadataItem` or `Bundle`
  objects.

### 5.6 Configuration

- `standardRoots` is fixed to the three default roots.
- `additionalLocations` is a persisted list of paths with display names.
- The first implementation may expose configuration through `UserDefaults` and an internal
  `AppDiscoveryConfiguration` API; a Settings UI section is proposed but is an open question.
- `includeBackgroundApps` defaults to `false`.
- A configured location that is not indexed by Spotlight produces no results; this is documented in
  the UI and the ADR.

### 5.7 Consumer integration

| Consumer | Policy | Notes |
| -------- | ------ | ----- |
| `AppIconsSettingsView` | `.standardRoots`, `userFacingOnly: true`, standard property set (no dates) | cached `@State` snapshot; rows are lazy/paginated; icons load asynchronously |
| `TileStore.installedApplications()` | `.standardRoots`, `userFacingOnly: true`, standard property set (no dates) | use the snapshot instead of `NSWorkspace` per item; cache |
| `LaunchpadOverlayService` | `.standardRoots`, `userFacingOnly: true`, standard property set + `createdAt`, `modifiedAt`, `lastUsedAt` | remove `#if APP_STORE_SANDBOX` and the duplicate manual scanner once verified |
| `AppDelegate` | n/a | start `AppDiscoveryService` once; remove `ApplicationBundleScanner.startIfNeeded()` |

The standard property set is `bundleIdentifier`, `displayName`, `path`, `containingDirectory` and
`isUserFacing`.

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

- The service has no consumer-level `#if APP_STORE_SANDBOX`. Both builds use the same Spotlight
  scanner and configuration.
- The build variant selects the strategy set in `MetadataStrategyRegistry` (§5.2.3); it does not
  select a different scanner.
- Developer ID: Spotlight query over the configured roots; Bundle and PathDerived strategies for
  fallbacks and user-facing flags.
- MAS: the same Spotlight query. Spotlight is available in the sandbox; no directory reads and no
  security-scoped bookmarks are required for discovery.
- The MAS helper may be used by `SandboxMetadataStrategy` to read user-facing flags when the app
  bundle is not readable in the sandbox. The helper is not a discovery source.
- Full Disk Access is not required for Spotlight.
- Unindexed locations are not discovered in either build; the UI should explain that requirement
  when a user adds a location.

### 5.10 Observability

Add `DockyLog` categories and timings:

- `discovery`: query duration, raw candidate count, normalized count, path-filter drops, cache
  hit/miss.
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
| Main-thread work during discovery | no single block > 16 ms; no Info.plist or metadata parsing on the main thread |
| Strategy failures | one property miss never drops the app; the resolver records the miss and tries the next strategy |
| Strategy selection | the build variant selects the strategy set; no consumer-level `#if APP_STORE_SANDBOX` |
| Initial “Other Apps” rows | ≤ 50 before “Show more” or lazy scrolling |
| Second open of the pane | cache hit; ≤ 50 ms to first page |
| Icon load | asynchronous; visible rows only; no synchronous LaunchServices call in `body` |
| Candidate count for `.standardRoots` | user-facing apps only; no nested helpers/services |
| Memory | one normalized snapshot per active policy; no retained `NSMetadataItem`/`Bundle` graphs |

The implementation should record before/after numbers in this ADR or a linked validation note.

## 7. Testing plan

Unit tests:

- Policy filtering: standard roots, depth, user-facing, background apps, exclusions.
- Path canonicalization: `/System/Volumes/Data/Applications`, Cryptex `/System/Volumes/Preboot/...`,
  `~/Applications`.
- Deduplication: same bundle ID from two roots, standard vs non-standard path.
- Date mapping from Spotlight attributes; missing dates.
- User-facing classification from `LSUIElement`/`LSBackgroundOnly`.
- Strategy registry: per-property order, build-variant selection, missing strategy, duplicate
  strategy.
- Resolver: first non-nil wins, fallback after a miss or throw, failure isolation, winning strategy
  recorded for diagnostics.
- MAS strategy: helper available, helper unavailable, unreadable bundle, conservative fallback.
- Cache: hit, miss, TTL, invalidation, policy-key separation.
- Configuration: add/remove location, duplicate locations, unindexed location.

Integration tests:

- Spotlight query with standard roots and an additional indexed location.
- Unindexed location returns no candidates with a diagnostic.
- App installed/removed while the app is running (live update).
- Cryptex app (Safari) and firmlink app (Docky) path canonicalization.
- Launchpad grouping and date ordering preserved.
- MAS build: no ungated private API; `scripts/check-mas-clean.sh` passes.

UI tests:

- Open Settings → App Icons; verify the pane appears before the full list resolves.
- Search and “Show more” behavior.
- Choose image, clear override, theme icon.
- Repeated opens use the cache.
- Scroll the Other Apps list up and down; record the `XCTClockMetric` performance baseline.

UI automation requires an active GUI session and drives the real pointer, keyboard and focus.
Do not run it on a workstation in active use; use a macOS VM (Tart/UTM) or a dedicated runner.
`mise run docky:test` excludes the UI suite; `docky:test-ui` runs it explicitly and
`docky:test-all` runs both.

Performance tests:

- Cold and warm pane open with 601 and 863 candidates.
- Instrument with `DockyLog.time` and Instruments; record main-thread hangs.
- Verify no synchronous icon loads for off-screen rows.

## 8. Migration plan

| Phase | Work | Exit criteria |
| ----- | ---- | ------------- |
| 0 | Review and accept this ADR | Status changes to Accepted |
| 1 | Add `SpotlightAppScanner`, metadata strategies, `AppMetadataResolver`, `MetadataStrategyRegistry`, `AppDiscoveryService`, normalizer, cache, configuration and tests | Unit tests pass; no consumer switched |
| 2 | Switch `LaunchpadOverlayService` and `TileStore`; remove Launchpad `#if` and duplicate scan | Dev ID and MAS builds pass; Launchpad grouping/dates verified |
| 3 | Switch `AppIconsSettingsView`; implement §5.8 UI changes; remove `AppIconsInstalledAppScanner` | Pane acceptance criteria met; unit/UI tests pass |
| 4 | Remove `ApplicationBundleScanner` and the manual scanner; update `AGENTS.md` and docs | One discovery path in the codebase |

Rollback: keep the old implementation available in the commit history; the service can be
introduced behind a temporary feature flag in `AppIconsSettingsView` if the first switch needs a
fast rollback. The target state is one path, not a permanent flag.

## 9. Consequences

Positive:

- One discovery contract for Settings, Tile Store and Launchpad.
- Consistent names, dates, filters and grouping across panes and builds.
- The Settings pane opens immediately and scales to hundreds of apps.
- Cached snapshots avoid repeated Spotlight work.
- Additional locations become a supported configuration instead of a code change.
- No manual directory scan, no sandbox-specific discovery branch.
- Per-property strategies make extraction testable and let MAS use sandbox-safe variants without a
  second scanner.

Negative:

- Discovery depends on the Spotlight index. Unindexed volumes or paths are not discovered.
- Spotlight does not index `LSUIElement`/`LSBackgroundOnly`; `BundleMetadataStrategy` or
  `SandboxMetadataStrategy` reads the two Info.plist keys for candidate apps.
- Spotlight metadata can lag behind filesystem changes; live updates are best-effort.
- Launchpad behavior may change when it switches from the manual scan to the scanner; it needs
  explicit verification (Cryptex apps, grouping, dates).
- The strategy registry and resolver add abstraction and configuration surface. The team must keep
  the strategy order and build variants documented and tested.

Risks and mitigations:

- **Spotlight returns too much** → normalize and filter before publishing; never send raw results
  to the UI.
- **Spotlight returns nothing** → publish an empty snapshot with a diagnostic; the UI explains the
  indexed-root requirement. No directory fallback in this design.
- **Main-thread stalls** → parse Info.plist off-main; publish only values; UI never touches
  `Bundle`.
- **Behavior drift in Launchpad** → compare the manual and scanner outputs during phase 2.

## 10. Alternatives considered

| Alternative | Why not |
| ----------- | ------- |
| Keep the two paths and only optimize the Settings UI | Fixes the pane but leaves two discovery rules, two result sets and build-dependent behavior. |
| Combine both scanners behind one service | The user explicitly rejected this; it preserves two implementations and their inconsistencies. |
| Settings-only performance fix (lazy rows, async icons) | Necessary but insufficient; the duplicate discovery and main-actor bundle parsing remain. |
| Spotlight only (chosen) | One scanner, one result set, one configuration; accepted limitation: unindexed paths are not discovered. |
| Hard-coded metadata extraction inside `SpotlightAppScanner` | Puts per-property fallbacks and build variants into one method; hard to test and extend. |
| Separate Developer ID and MAS scanners | Reintroduces two discovery paths, which is the problem this ADR solves. |
| Strategy pattern per property (chosen) | One scanner with ordered per-property strategies and build-specific sets; testable and extensible. |
| Manual directory scan only | Cannot work in the MAS sandbox and repeats the I/O cost; no live updates. |
| `NSWorkspace` only | No public API for enumerating every installed app; still needs Spotlight or directory scans. |

## 11. Open questions for review

1. **“Other Apps” scope:** all user-facing apps in the standard roots, or only apps not already in
   the dock? The pane already excludes dock apps; confirm that is the intended meaning.
2. **Background apps:** should a future “Advanced” toggle expose `LSUIElement`/`LSBackgroundOnly`
   apps, or should they never appear?
3. **Additional locations UI:** expose an “Additional locations” section in Settings → App Icons
   with `NSOpenPanel` add/remove, or keep it in configuration/`UserDefaults` for the first
   iteration?
4. **Unindexed locations:** should the UI warn that a configured path must be indexed by Spotlight,
   or should we reject it when no results arrive?
5. **Pagination vs search:** do both (first 50 + search) or only one? Recommendation: both.
6. **Cache persistence:** keep the cache in memory only, or persist the last snapshot for an even
   faster cold start? Recommendation: memory only initially.
7. **Launchpad scope:** should Launchpad use `.standardRoots` like Settings, or `.allIndexed` to
   preserve the current MAS scanner’s broader discovery? This affects the service policy and the
   expected app list.
8. **Naming:** `AppDiscoveryService` is the chosen name; confirm `DiscoveredApp`,
   `AppCatalogSnapshot`, `AppDiscoveryPolicy`, `AppDiscoveryConfiguration`,
   `SpotlightAppScanner`, `AppMetadataStrategy`, `AppMetadataResolver` and
   `MetadataStrategyRegistry` are acceptable.
9. **Dates:** only Launchpad needs dates. Confirm Settings and Tile Store can use a date-free
   policy (less metadata work).
10. **Removal of `ApplicationBundleScanner`:** replace it with `SpotlightAppScanner` and remove the
    old type, or keep it as a private implementation detail? Recommendation: replace it and keep
    one public service.
11. **Requested properties:** confirm the standard set (`bundleIdentifier`, `displayName`, `path`,
    `containingDirectory`, `isUserFacing`) and that only Launchpad requests the three dates.
12. **Strategy configuration:** should the per-property strategy order be code-defined or
    configuration-driven? Recommendation: code-defined for safety, with
    `MetadataStrategyRegistry` as the single extension point.
13. **MAS user-facing fallback:** when the helper is unavailable and the bundle Info.plist is not
    readable, should the sandbox strategy include the app conservatively or exclude it?
    Recommendation: include conservatively and log the strategy miss.
14. **Strategy diagnostics:** should the resolver expose the winning strategy per property only in
    `DockyLog` trace output, or also in the debug layout UI? Recommendation: trace output only.

## 12. References

Code paths:

- `Docky/Views/SettingsWindow/AppIconsSettingsView.swift`
- `Docky/Services/ApplicationBundleScanner.swift`
- `Docky/Services/LaunchpadOverlayService.swift`
- `Docky/Services/TileStore.swift`
- `Docky/Services/IconCacheService.swift`
- `Docky/Services/ThemeManager.swift`
- `Docky/Services/DockyLog.swift`

Proposed implementation files:

- `Docky/Services/AppDiscoveryService.swift`
- `Docky/Services/SpotlightAppScanner.swift`
- `Docky/Services/AppMetadataStrategy.swift`
- `Docky/Services/AppDiscoveryConfiguration.swift`

History:

- `104ee25` — MAS Spotlight-based app discovery (source of the scanner in the current pane).
- `47ada77` — MAS sandbox infrastructure merge.
- `a0ba9a7` — `main` before the MAS merge (pre-MAS App Icons implementation).
- `d416c94` — current release/deploy tooling at the time of writing.

Upstream search at the time of writing:

- No PR or issue specifically about App Icons settings performance.
- PR #88 touches `AppIconsSettingsView.swift` for localization only.
- Open performance PRs #123, #125, #126, #127, #131 and feature PR #134 cover other areas.

Spotlight metadata checks used for this ADR:

- `mdfind "kMDItemCFBundleIdentifier == 'gt.quintero.Docky'"` returns `/Applications/Docky.app`.
- `mdfind "kMDItemCFBundleIdentifier == 'com.apple.Safari'"` returns `/Applications/Safari.app`.
- `mdls` exposes `kMDItemCFBundleIdentifier`, `kMDItemDisplayName`, `kMDItemPath`,
  `kMDItemContentType`, `kMDItemFSCreationDate`, `kMDItemContentModificationDate` and
  `kMDItemLastUsedDate`. `kMDItemKind` exists but has no consumer, so the scanner does not read it.
- `kMDItemLSUIElement` and `kMDItemLSBackgroundOnly` are null for Docky and other apps;
  `BundleMetadataStrategy` (Developer ID) and `SandboxMetadataStrategy` (MAS) read those keys from
  `Info.plist`.

Diagram maintenance:

```bash
# Lint the C4 container/component diagrams
plantuml-lint lint assets/L2-docky-containers.puml assets/L3-docky-app-discovery-components.puml assets/L3-docky-app-metadata-components.puml

# Render all diagrams
plantuml-render render assets/*.puml -t svg
```

The C4 linter’s parser does not support `Container` inside `Node`; the deployment diagram renders
correctly but is not linted by the C4 linter. The sequence diagram is plain PlantUML (not a C4
diagram) and is not linted by the C4 rules.

## 13. Implementation notes

Implemented on `feat/app-discovery-service`:

- `SpotlightAppScanner` — the only candidate source; `NSMetadataQuery` over configured roots.
- `AppDiscoveryService` — policy cache, configuration, update stream and prefetch.
- `AppMetadataResolver` + `MetadataStrategyRegistry` + `SpotlightMetadataStrategy`,
  `BundleMetadataStrategy`, `ResourceMetadataStrategy`, `PathDerivedStrategy`,
  `SandboxMetadataStrategy`.
- `AppCandidateNormalizer` — canonical paths, depth/root filters, dedupe, user-facing filter.
- Settings → App Icons — asynchronous row icons, 50-row pagination with search, cached
  `appEntries`, precomputed theme-icon map.
- Tile Store, Launchpad and `AppDelegate` switched to the service; `ApplicationBundleScanner`
  removed.
- DockyLog timing for Spotlight candidate collection, normalization, service snapshots and
  Settings row-icon loads; `View.traceChanges()` on the App Icons pane and rows. Measurements
  over `slowThreshold` (50 ms) are emitted at info even when the level is `off` — the Release
  build default — so stalls show up in the unified log (`log show --info --predicate 'subsystem
  == "gt.quintero.Docky"'`) without writing a log file; the file is only written when debug
  logging is enabled.
- Bounded concurrent icon loads (four at a time) and in-flight snapshot coalescing, so the launch
  prefetch and the Settings pane cannot normalize the same catalog twice.
- Settings UI e2e tests: `testAppIconsPaneOpensFiltersAndScrolls` and
  `testAppIconsScrollingPerformance` (the latter records an `XCTClockMetric` baseline).
- `mise run docky:test` excludes UI automation; `docky:test-ui` runs it explicitly and
  `docky:test-all` runs both.

Validation at the time of writing: 75 tests passed (including the two Settings UI tests and a live
Spotlight discovery test), Developer ID and MAS builds passed, and
`scripts/check-mas-clean.sh` passed.
