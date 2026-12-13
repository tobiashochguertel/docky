# Performance Inspector — open decisions

| Field | Value |
| --- | --- |
| Status | **Decided** — 2026-12-13 |
| Date | 2026-12-13 |
| Owner | Tobias Hochgürtel |
| Scope | Performance Inspector, first implementation (sidebar + stacked timeline) |
| Related | [design doc](../performance-hud-design.md), [SwiftUI mapping](kit/swiftui-mapping.md), commit `03f49f2` |

This document exists to settle the five points left open by the first implementation. It is not a
new design. Each section states the current behaviour, the realistic options, their cost and the
consequence of choosing one. Decisions can be recorded here without changing code first.

## Decision summary

| # | Decision | Recommendation | Chosen | Date |
| --- | --- | --- | --- | --- |
| D1 | What “Window ready” covers | Root-inclusive | **Root-inclusive** | 2026-12-13 |
| D2 | Which report owns Prewarm | App launch | **App launch** | 2026-12-13 |
| D3 | How deep App Icons reports go | Entries + snapshot + refresh | **Entries + snapshot + refresh** | 2026-12-13 |
| D4 | When a report becomes failed | 2 s watchdog | **2 s watchdog** | 2026-12-13 |
| D5 | Hover + keyboard behaviour | Floating card, native focus | **Floating card, native focus** | 2026-12-13 |

All five follow the recommendation. The implementation order is D1 (docs), D2 (wireframe), D4, D5,
D3 (medium). The app is not blocked; each is an incremental change.

---

## D1 — What does “Window ready” mean?

### Current behaviour

`Window ready` starts when the synchronous show ends and ends when the first pane request arrives.
It therefore includes the root view appearing, which is the interval a user actually waits for.

Real probe example:

```text
Menu action       0 ms
Window shown     58.68 ms
Window ready    123.63 ms   ← key callback alone was ~0.22 ms
Pane installed   27.88 ms
Total           210.19 ms
```

The design glossary currently says only “the window accepts keyboard input”. The 123.63 ms step is
therefore broader than its name. The wireframe sample (35 / 83 / 20 ms) used the same broader
interval: pane starts where ready ends.

### Options

| Option | What changes | Trade-off | Effort |
| --- | --- | --- | --- |
| **A. Root-inclusive (current)** | Keep four steps; define “Window ready” as input-ready plus root-ready | Simple, matches the wireframe and the perceived wait; the term is less literal | None |
| **B. Strict key + “Root ready”** | `Window ready` ends at the key callback (~0.2 ms); add a fifth step `Root ready` for the remaining ~123 ms | Precise terms and a truthful key number; five steps and a design/wireframe update | Small |
| **C. Strict key only** | End at the key callback and leave the root delay unmeasured | Total no longer equals the sum of steps; the gap looks like a bug | Small, but not recommended |

### Recommendation

**A** unless the literal meaning of “Window ready” matters. Then **B**: the extra step keeps both
truths without hiding the wait. Option C should be rejected because the table must account for the
whole report.

### Decided

**A — Root-inclusive (2026-12-13).** Four steps stay. The glossary now defines “Window ready” as the
window accepting input and its root view being ready for the first pane. No code change.

---

## D2 — Which report owns Prewarm?

### Current behaviour

Prewarm is a background step on the **App launch** report:

```text
App launch
  foreground: none
  background: Prewarm 349.29 ms   cause: App launch
```

The Open Settings report has no background lane. This follows the association rule in the design
doc: background work appears only in the report that caused it.

The reference wireframe still shows Prewarm inside Open Settings. That predates the implementation
and contradicts the rule.

### Options

| Option | What changes | Trade-off | Effort |
| --- | --- | --- | --- |
| **A. App launch owns Prewarm** | Remove Prewarm from the Open Settings wireframe; add an App launch wireframe if the background lane needs a reference | Consistent with the model and the running app; one wireframe edit | Small |
| **B. Move Prewarm to Open Settings** | Attach the launch prewarm to the click report | Makes the click report look slower than the click; duplicates the cause rule | Small |
| **C. Reference row in Open Settings** | Show “Prewarm 349 ms · see App launch” without a bar | Keeps context visible; adds a second presentation of the same measurement | Small |

### Recommendation

**A.** The implementation already behaves this way; only the wireframe needs aligning. Option C is
defensible if reviewers keep asking where prewarm went, but it is not a step in the click report.

### Decided

**A — App launch owns Prewarm (2026-12-13).** Follow-up: remove the Prewarm lane from the Open
Settings wireframe and add `app-launch.html` plus its render.

---

## D3 — How deep should App Icons reports go?

### Current behaviour

A pane switch creates one report with two foreground steps:

```text
App Icons pane
  Pane requested    0 ms
  Pane installed   37.13 ms
```

The App Icons wireframe shows more: entries built, snapshot, pane appear, and the background catalog
refresh (4,675.77 ms).

### Options

| Option | What changes | Trade-off | Effort |
| --- | --- | --- | --- |
| A. Pane only (current) | Pane requested + installed | Cheapest; answers “is the pane slow” but not “which phase” | None |
| **B. Entries + snapshot + refresh** | Attach `app icons build entries`, `app icons snapshot`, and the background refresh to the pane report | Matches the wireframe; explains slow panes; requires a current-pane report handle | Medium |
| C. Refresh only | Attach only the background refresh | Shows background cost without foreground phases | Small |

Instrumentation points for B:

- `AppIconsSettingsView.task`: entries, theme map, folder entries, snapshot, task total.
- `AppDiscoveryService` background refresh: attach to the latest App Icons report and set the cause
  (`catalog stale · 509 apps, 397 others`).
- `SettingsTrace` needs the active pane report ID (or a store API that finds the newest matching
  report) so late measurements land on the right report.

### Recommendation

**B.** It is the only option that answers “why is App Icons slow”, which is the report’s purpose.
Do it after D4 so the failed-state plumbing exists for slow or missing data.

### Decided

**B — Entries, snapshot and refresh (2026-12-13).** Follow-up: instrument the App Icons task and the
catalog refresh, attach both to the App Icons pane report, and keep the timeline contiguous.

---

## D4 — When should a report become failed?

### Current behaviour

The store supports `.failed`, and the view renders a red chip, a failed dot and a “Report failed”
block with “Try again” / “Copy details”. No code path produces a failed report yet. A report simply
stays `running` if the pane never appears.

### Options

| Option | What changes | Trade-off | Effort |
| --- | --- | --- | --- |
| **A. 2 s watchdog** | When Open Settings starts, schedule a check; if no pane is installed after 2 s, mark failed | Matches the wireframe error state and catches hangs; a cold or busy Mac can produce a false failure | Small |
| B. Explicit failures only | Fail when the window closes before ready, or an instrumented error occurs | No false positives; a hang remains “running” forever | Small |
| C. No failed state in v1 | Remove the unused failed UI | Less code; loses the error story from the design | Small |

If A: the threshold should be one constant (`PerformanceReportStore.failureThreshold = 2.0 s`), the
watchdog must cancel on success, and closing the window before ready should also fail.

### Recommendation

**A**, with the 2 s threshold named in the UI (“Failed after 2.0 s”). The inspector is a debug tool;
a false failure is less harmful than an endless “Running”. If it is used on very slow machines,
raise the threshold to 3 s rather than removing the state.

### Decided

**A — 2 s watchdog (2026-12-13).** Follow-up: cancel on success, fail on window close before ready,
and share the threshold between store and UI text.

---

## D5 — Hover card and keyboard behaviour

### Current behaviour

- Hovering a timeline row replaces the footer hint with a detail card (name, range, definition).
- The sidebar is a native `List`; focus is the system focus.
- The panel is a non-activating `NSPanel`, so clicking it does not make Docky active; keyboard
  navigation only works while the panel is key.

The wireframe shows a floating card anchored to the bar and a focus ring with keycaps.

### Options

| Option | What changes | Trade-off | Effort |
| --- | --- | --- | --- |
| A. Keep footer card | Current stable layout; no overlay | Never covers the timeline; less like the wireframe | None |
| **B. Floating card + native focus** | On hover, show a card near the bar; keep list focus native | Matches the wireframe; can cover neighbouring rows or the background lane | Medium |
| C. Activating panel + keycaps | Remove `.nonactivatingPanel`; add focus ring and shortcuts | Full keyboard support; steals focus from the dock while inspecting | Medium |

### Recommendation

**B** for visual fidelity; **A** is acceptable for a first debug release. **C** only if the inspector
must be keyboard-driven; it changes the interaction model and should be a separate decision.

### Decided

**B — Floating card, native focus (2026-12-13).** The panel stays non-activating; keyboard focus
remains the native list focus. Follow-up: anchor the hover card to the hovered bar using the existing
hover state.

---

## Already implemented — confirm or change

These were decided by the first implementation. Confirm them or record a change.

| Item | Current | Note |
| --- | --- | --- |
| Navigation | Sidebar | Tabs remain kit-only comparisons |
| Timeline | Stacked rows | Waterfall remains a kit-only comparison |
| Report order | Newest first | `beginReport` inserts at index 0 and selects |
| Retention | 20 in memory, cleared on quit | `PerformanceReportStore.maximumReports` |
| Window | 760×640, resizable, min 640×480, frame remembered | `NSPanel` autosave |
| Terms | Report, Step, Foreground, Background, Window ready, Catalog, Other Apps, SLOW | Glossary in the app and design doc |
| Background association | Attached to the causing report | Prewarm → App launch |

## Follow-up work

| Decision | Work | Files |
| --- | --- | --- |
| D1 | Update the glossary and the “Click → usable” paragraph | `docs/performance-hud-design.md` (done with this record) |
| D2 | Remove Prewarm from Open Settings; add an App launch wireframe and render | `docs/design/performance-inspector/mockup.html`, `mockup` assets, `app-launch.html`, `render.sh` |
| D3 | Attach entries, snapshot and background refresh to the App Icons report | `AppIconsSettingsView.swift`, `AppDiscoveryService.swift`, `SettingsTrace`, store tests |
| D4 | Add the 2 s watchdog and fail on close before ready | `PerformanceReportStore.swift` / `SettingsTrace`, tests |
| D5 | Anchor the hover card to the bar; keep native focus | `PerformanceInspectorView.swift` |

## Recording a decision

1. Set `Chosen` and `Date` in the summary table and the section’s `Decide` line.
2. Update the design doc, the wireframe and the SwiftUI mapping if the decision changes a term or a
   visible element.
3. Add or adjust the test that proves it (watchdog, step order, lane assignment).
4. Commit with the decision id, e.g. `docs(perf): decide D4 failed-report timeout`.

## Decision log

| Date | Decision | Choice | By |
| --- | --- | --- | --- |
| 2026-12-13 | D1 window-ready scope | Root-inclusive | Tobias |
| 2026-12-13 | D2 prewarm ownership | App launch | Tobias |
| 2026-12-13 | D3 App Icons depth | Entries + snapshot + refresh | Tobias |
| 2026-12-13 | D4 failed reports | 2 s watchdog | Tobias |
| 2026-12-13 | D5 hover + focus | Floating card, native focus | Tobias |
