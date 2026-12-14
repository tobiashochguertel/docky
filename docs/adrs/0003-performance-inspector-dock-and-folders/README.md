# ADR-0003: Extend the Performance Inspector to the dock, tiles and folders

| Field | Value |
| ----- | ----- |
| Status | **Proposed** |
| Date | 2026-12-14 |
| Implementation | not started |
| Decision owner | Tobias Hochgürtel |
| Scope | `PerformanceReportStore`, `PerformanceMeasurementStore`, Performance Inspector, dock panels, tiles, app folders, performance export |
| Supersedes | none |
| Related | [ADR-0002](../0002-all-displays-dock/README.md), [Performance Inspector decisions](../../design/performance-inspector-decisions.md), [UI prototypes](../../prototypes/performance-inspector/index.html), [export](../../performance-reports.md), [settings metrics](../../settings-performance.md) |

## 1. Summary

The Performance Inspector answers "where did the seconds go" for Settings only: three producers
create reports (`Open Settings`, `App launch`, `App Icons pane`), and the dock contributes raw
timings that nothing groups into an action. The dock, its tiles, the app-folder popover and display
reconfiguration are the parts of Docky users actually touch all day and the parts with the most
per-frame work, yet none of them produces a report.

This ADR extends the existing tool — it does not add a second one — so that a dock gesture, a tile
paint, a folder open, a magnification cycle and a display change each become a first-class report
with the same sidebar, timeline, lanes, hover definitions and export. To make that affordable, the
report model gains **area + context**, **nesting**, **aggregated series** and **budgets**, the
recording becomes **opt-in per area** with always-on summaries, and the persistence stops writing on
every step.

The goal is measurable, not decorative: reveal latency, dock layout cost, tile paint cost, folder
open cost and per-frame magnification cost become numbers with a budget line, comparable across
builds and exports.

## 2. Context

### 2.1 What exists today

| Piece | File | Behaviour |
| --- | --- | --- |
| Report model | `Docky/Services/PerformanceReportStore.swift` | One report per action: title, free-text context, foreground `steps`, `background` steps with a cause, total, state. Newest first, 40 in memory, persisted on every mutation. |
| Live measurements | `Docky/Services/PerformanceMeasurementStore.swift` | Every `DockyLog.timing` call is ingested, including trace-level per-icon loads. 5,000-entry ring, one `Task { @MainActor }` per measurement, save debounced 800 ms. |
| Persistence | `Docky/Services/PerformanceReportPersistence.swift` | Whole JSON payload rewritten on every `beginReport`/`addStep`/`finish` (currently 157 KB with 818 measurements). |
| Inspector | `Docky/Views/PerformanceHUD/PerformanceInspectorView.swift` | Sidebar + stacked foreground rows + separate background lane + steps table + glossary. Row colour is derived by substring-matching the step name (`"shown"`, `"ready"`, `"installed"`). |
| Window | `Docky/Views/PerformanceHUD/PerformanceHUD.swift` | Non-activating `NSPanel`, Settings → Debug → Show Performance Inspector. |
| Export | `scripts/export-performance-reports.py` | YAML + Markdown: summary table, per-report tables, measurements appendix, rule-based `findings()` and `report_diagnosis()`; five rules, all Settings/App Icons specific. |
| Report producers | `SettingsRootView`, `AppDelegate`, `PerformanceHUD` sample | 3 real producers, 15 call sites in total. |

The dock already emits timings that never reach a report:

| Category | Existing span | Where |
| --- | --- | --- |
| `tiles` | `rebuildTiles` | `TileStore` |
| `icons` | `async icon <bundle>` (trace), preload/thumbnail | `IconCacheService` |
| `workspace` | `refresh` | `WorkspaceService` |
| `ax` | `install observer <bundle>` | `WindowRegistry` |
| `magnification` | `resolve` (trace) | `TileMagnificationState` |
| `folders` | `read <folder>`, `refresh sort items=N` | `FolderAccessService` |
| `displays` | text only (`sync …`, `unpin …`) | `AppDelegate`, `MainWindow` |
| `pointer` | text only (`syncPointerPresence …`) | `MainWindow` |

### 2.2 What has no report and no timing at all

| Action | Today | Why it matters |
| --- | --- | --- |
| Reveal / hide | `visibility=… alpha=…` trace line; animation duration is a preference | The most repeated interaction in the app. "The dock feels slow" is this number. |
| Tile paint | Per-icon load only; no request → applied span per tile | Explains icon pop-in and the 4-wide gate queue. |
| Dock layout pass | One `tiles/rebuildTiles` span, no children, no report | 46 call sites rebuild the list; icon and workspace events drive it. |
| Launch from dock | Nothing | Click → app frontmost is the dock's primary job. |
| Folder open | `folders/popover size …` debug line | Click → popover painted includes icon loads and a measured live resize path. |
| Folder reorder | Nothing | Store mutation + full grid repaint. |
| Magnification | Only the pure `resolve` at trace | Runs per pointer move per panel; invisible per-frame cost. |
| Display reconfiguration | `sync allDisplays=… extras=…` debug line | Creates/pins/closes panels and re-anchors overlays (ADR-0002 P4). |

### 2.3 Model gaps, concretely

1. **No area or subject.** A report knows a title and a context string. Nothing says "dock",
   "folder", which display, which tile or which bundle, so the sidebar cannot group and the exporter
   can only match titles (`"App Icons" in title`).
2. **No nesting.** `PerformanceStep` is flat with an index. Dock work is nested (gesture → frame →
   layout pass → icon resolve), and containment is invisible in the stacked view.
3. **No aggregation.** A 120 Hz pointer move produces 120 spans per second. As individual steps,
   `PerformanceMeasurementStore`'s 5,000-entry ring is evicted in **42 s** of a single span per
   frame (8 s with five spans per frame) — a hover session would erase the Settings history it is
   supposed to compare against.
4. **No budget.** `PerformanceStep.slowThresholdMilliseconds` is a single 50 ms constant. It is
   meaningful for a Settings pane and meaningless for frame work: 50 ms is three dropped frames at
   60 Hz.
5. **Lane is binary.** Foreground/background cannot express pointer, layout, icons, animation,
   workspace and AX work, which is what a dock report needs to colour.
6. **Persistence cost.** `addStep` calls `persist()` synchronously: JSON-encode + atomic write of the
   full payload on the main actor, per step. Fine for four Settings steps; not for a gesture.
7. **Retention.** 40 reports sized for "26 panes + launch + Open Settings". A dock recording session
   would evict every Settings report within a minute.

### 2.4 Why not build a separate dock profiler

Instruments and `os_signpost` already exist and stay the right tool for CPU-level questions. What
the Inspector adds is the user-facing framing: which user action, which phase, how long, against a
budget, in a report that can be exported and diffed. A second tool would duplicate the store, the
inspector, the export and the glossary, and it would split the one place people look.

## 3. Decision

1. **One model, area-scoped.** Add `PerformanceArea` (`settings`, `dock`, `folder`, `display`,
   `launch`) and a `PerformanceContext` value (subject kind + id + label, display ID, window mode)
   to `PerformanceReport`. Keep `context` as display text. New fields are optional in the JSON so old
   exports still parse.
2. **Nested spans, not flat rows.** Add `parentID` and `depth` to `PerformanceStep`; the stacked
   view indents children and keeps depth 0 as today's layout. Containment is data, not a rendering
   trick.
3. **Aggregated series for high-frequency work.** Add `PerformanceSeries`
   (`count`, `min`, `p50`, `p95`, `max`, `sum`) as an alternative step payload. A gesture report
   carries one series for "frame interval" and one for "resolve", not 600 steps.
4. **Budgets per area.** `PerformanceReport` gains a `budget` (label + milliseconds + source). Frame
   budgets derive from `NSScreen.maximumFramesPerSecond` (16.7 ms at 60 Hz, 8.3 ms at 120 Hz); the
   Settings budget stays 50 ms; folder open gets 100 ms to first painted cell as a starting proposal
   to validate against the first baseline; reveal uses the configured autohide duration plus one
   frame.
5. **Recording is opt-in per area; summaries are always on.** Dock/folder/display report recording is
   off by default and switched on from Settings → Debug (and `DOCKY_PERF_AREA=dock,folder` for a
   probe). The always-on path stays cheap: counters and series only, no report objects, no
   persistence. Settings keep recording unconditionally, as today.
6. **The sink must not allocate a task per measurement.** Replace the per-measurement
   `Task { @MainActor }` with a bounded, main-actor-safe accumulator: series update in place,
   report steps appended only while an area is recording, one coalesced persist per area per
   ~800 ms (reuse the existing debounce).
7. **The Inspector grows three things, not a redesign.** Sidebar area filter (All / Settings / Dock /
   Folders / Display) with an area badge; nested indentation plus lane colours (data-driven, no name
   substring matching); a budget line and a percentile row for series steps. Stacked stays the
   default; the rejected waterfall variant is not being revived — nesting is what it was missing.
8. **Export becomes area-aware.** `docky:reports` gains Dock, Folders and Display sections, findings
   rules for the new areas (reveal over budget, `rebuildTiles` churn, icon gate saturation, folder
   open over budget, frame p95 over budget) and one self-contained SVG Gantt per report, emitted by
   the Python script with no new dependency.
9. **The probes assert the reports.** `docky:pointer-probe` and `docky:folder-probe` assert that the
   action they drive produced a report with the expected steps, lanes and budget verdict, in addition
   to the existing behavioural assertions.

### 3.1 Instrumentation matrix

| Area | Report title | Foreground steps | Background | Hook |
| --- | --- | --- | --- | --- |
| Dock | `Dock reveal` | pointer detected · presence confirmed · frame/alpha applied · hit-testable | — | `MainWindow.pointerDidEnterWindow`, `applyCurrentFrame`, `setVisibility` |
| Dock | `Dock hide` | pointer left · presence lost · frame/alpha applied · ignores mouse | — | same, inverse |
| Dock | `Dock layout pass` | pinned registry read · `rebuildTiles` · container layout · frames applied | icon resolve per tile | `TileStore.rebuildTiles`, `TileContainerView` preference, `TileGeometryService` |
| Dock | `Tile paint <bundle>` | request · cache lookup · resolve · applied | gate wait | `IconCacheService`, `TileView.onGeometryChange` |
| Dock | `Dock launch <bundle>` | tap · activation requested · app frontmost | launch vs activate | `TileView.handleTap`, `WorkspaceService.activateOrOpen`, `didActivateApplicationNotification` |
| Folder | `Folder open <name>` | click · popover ordered front · first cell painted · all cells painted | icon loads, folder read/sort | `AppFolderPopoverPresenter.show`, popover `onGeometryChange`, `IconCacheService`, `FolderAccessService` |
| Folder | `Folder reorder <name>` | drag begin · drag end · store write · grid repaint | — | `handleReorderChange/End`, `TileStore.reorderAppsInFolder` |
| Dock | `Magnification gesture` | series: frame interval, resolve, apply | per-display series | `MainWindow.pollPointer`, `TileMagnificationState.resolve`, `DockMagnificationService` |
| Display | `Display reconfigure` | event · topology plan · panels created/pinned/closed · overlays re-anchored | — | `DisplayTopology`, `MainWindowFactory`, `DockInteractionRouter` |

### 3.2 Data model sketch

```swift
enum PerformanceArea: String, Codable { case settings, dock, folder, display, launch }

struct PerformanceContext: Codable, Equatable {
    enum SubjectKind: String, Codable { case pane, tile, folder, display, application }
    let subject: SubjectKind?
    let subjectID: String?        // tile id, folder id, if one applies
    let subjectLabel: String?     // bundle id or folder name
    let displayID: UInt32?
    let windowMode: String?       // primaryDisplay / allDisplays / displayContainingPointer
}

struct PerformanceBudget: Codable, Equatable {
    let label: String             // "frame 120 Hz", "folder open", "settings click"
    let milliseconds: Double
    let source: String            // "NSScreen.maximumFramesPerSecond", "preference", "policy"
}

struct PerformanceSeries: Codable, Equatable {
    let count: Int
    let min: Double, p50: Double, p95: Double, max: Double, sum: Double
}

struct PerformanceStep {          // additions only
    let parentID: UUID?
    let depth: Int
    let lane: String              // pointer, layout, icons, animation, workspace, ax, …
    let series: PerformanceSeries?
}
```

Existing persisted keys keep their meaning; the exporter treats the new keys as optional.

### 3.3 Recording control

| Surface | Behaviour |
| --- | --- |
| Settings → Debug | New section "Dock performance": area toggles (Dock, Folders, Display), "Record next gesture", "Clear dock reports" |
| Environment | `DOCKY_PERF_AREA=dock,folder,display` for probes; empty means off |
| Default | off for dock/folder/display, on for settings (unchanged) |
| Retention | one ring of 120 reports with per-area filters; dock/folder reports are dropped first when the ring is full |
| Persistence | coalesced write per area, at most every 800 ms; a recording area writes on `finish` too |

## 3.4 How the panel direction is chosen

The interface change is prototyped before it is implemented; no app code is written from an
unapproved direction. Round 1 of `docs/prototypes/performance-inspector/` explores four mental
models against a live-shaped `Dock reveal` report (121 ms, budget 140 ms) and a magnification
series (62 frames, p95 11.4 ms, budget 8.3 ms):

| Concept | Shape | Strength | Cost |
| --- | --- | --- | --- |
| A · Nested ladder | Current stacked rows + indented children + budget marker | Smallest delta; reuses the row renderer and hover card | Concurrency stays implicit |
| B · Lane board | Swimlanes (pointer, animation, icons, layout) on one ruler | Makes overlap and concurrency readable | Needs the lane taxonomy and a new renderer |
| C · Three-pane analyst | Phase tree + statistics column + display legend | Best home for percentiles and per-display comparison | Narrowest timeline; most chrome |
| D · Area cards | Sidebar grouped into DOCK / FOLDERS / SETTINGS / DISPLAY cards with mini timelines | Cross-area comparison; detail pane unchanged | Cards consume vertical space as reports grow |

`mise`-free reproduction: `openrouter-image gallery serve` in the repository root, then open
`/performance-inspector/`. The chosen direction becomes a design decision in
[performance-inspector-decisions.md](../../design/performance-inspector-decisions.md) and then an
HTML/CSS wireframe in `docs/design/kit/` before implementation.

## 4. Phases

| Phase | Deliverable | Acceptance |
| --- | --- | --- |
| P0 | Model: area, context, nesting, series, budget; persistence backward compatible; sink without per-measurement task; coalesced persistence | Existing Settings reports render unchanged; JSON round-trips; a 120 Hz synthetic stream keeps 10 s of series with <0.5 ms per report overhead; unit tests for new fields |
| P1 | Inspector: area filter, indentation, lane colours, budget line, series percentile row; layout direction chosen from the prototype round | Offscreen tests render a dock report with children, a lane-coloured step and a series row; Settings snapshot unchanged; the chosen direction is recorded in the prototype gallery and the design decisions doc |
| P2 | Dock reveal/hide + layout + launch reports; `pointer-probe` asserts them | `mise run docky:pointer-probe` fails if a reveal report is missing or over budget; export shows the three reports |
| P3 | Folder open + reorder reports; `folder-probe` asserts them | `mise run docky:folder-probe` fails if the open/paint/reorder steps are missing; background icon loads attach to the open report |
| P4 | Magnification series + per-display lanes; display reconfiguration report | A `.allDisplays` run produces one lane per display, frame p95 against the display's budget, and a reconfigure report per topology change |
| P5 | Export: Dock/Folders/Display sections, findings rules, SVG Gantt | `mise run docky:reports` renders a dock run end to end; fixture JSON tests pin the Markdown and SVG |

P0 and P1 are pure model/UI work, verifiable headlessly. P2-P4 need a live app; the probes already
exist and run headless. P5 is a Python change with fixture tests.

## 5. Risks and rollback

| Risk | Mitigation |
| --- | --- |
| Instrumentation changes the number it measures | P0 overhead guard: compare reveal time with recording on and off in the pointer probe; fail when the delta exceeds 5% or 1 frame |
| A hover floods the store | Series, per-area opt-in, bounded ring, per-area clearing |
| JSON grows and the export slows | Series instead of steps; coalesced writes; the measurement appendix already paginates |
| The Inspector becomes unreadable with dock reports | Area filter, nesting, one budget row; Settings remains the default selection when its reports exist |
| Existing Settings reports or exports break | New keys optional, exporter defaults, snapshot tests on the Settings report |
| Probe assertions become flaky on slow machines | Budgets are per area and asserted with a tolerance; the probe reports the measured value, not just pass/fail |

Rollback is the area toggle: with dock, folder and display recording off, the app behaves as today
and the model additions are inert. The model and inspector changes can ship before any dock
instrumentation exists.

## 6. Out of scope

- A sampling profiler, Instruments integration or `os_signpost` replacement.
- Historical trend storage across sessions (the JSON remains a single session snapshot).
- CPU, memory, energy or GPU metrics.
- Per-display tile sets or profile-specific budgets (shared `TileStore` stays).
- Re-opening the rejected waterfall/tabs layouts as navigation; nesting is the only timeline change.
