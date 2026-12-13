# ADR-0002: All-Displays Dock Mode

| Field | Value |
| ----- | ----- |
| Status | **Proposed** |
| Date | 2026-12-13 |
| Implementation | not started |
| Decision owner | Tobias Hochgürtel |
| Scope | `windowDisplayTarget == .allDisplays`, main window lifecycle, overlays, pointer routing |
| Supersedes | none |
| Related | multi-display direction assessment, PR #131 (autohide state machine), PR #134 (separable features) |

## 1. Summary

`.allDisplays` today is a thin extension of the single-panel design: `AppDelegate` creates one extra
`MainWindowController` per non-primary screen, and overlays (Launchpad, window switcher, Start menu,
editor, profile switcher) exist only on the original panel. Tile state is shared; layout,
magnification and pointer state are per panel.

That is enough for the common two-display case, but four collision points make it fragile under real
topology changes and multi-panel interaction. This ADR defines the refactor: **one panel per display,
keyed by a stable display identifier, with a single overlay owner (the menu-bar display), shared
stores, per-panel interaction contexts, and one pointer router.**

The goal is not new user-facing behavior. It is making the existing `.allDisplays` option correct and
measurable: no duplicate panels when the menu-bar display changes, overlays always anchor to the
panel the user acted on, and pointer work scales with the display under the pointer, not with the
number of displays.

## 2. Context

### 2.1 Current implementation

| Piece | Where | Today |
| --- | --- | --- |
| Panel creation | `AppDelegate.synchronizeDisplayWindows()` | `.allDisplays` creates extras for `NSScreen.screens` except `screens.first` |
| Display identity | `MainWindow.displayID(for:)` | `CGDirectDisplayID` from `NSScreenNumber` |
| Panel pinning | `MainWindow.pin(to:)` | Sets `assignedDisplayID`, creates a fresh `DockWindowContext`, reconfigures the container |
| Overlay owner | `MainWindowController(includesOverlays:)` | `true` only for `mainWindowController`; extra panels have no overlays |
| Overlay anchor | `MainWindow.interactionWindow` | Panel under the pointer in `.allDisplays`, else the original panel |
| Layout state | `DockWindowContext` | Shared for the original panel, fresh per extra panel |
| Tile/preference state | `TileStore`, `DockyPreferences`, `DockService`s | Shared by every panel |
| Pointer monitors | `MainWindow.updatePointerScreenMonitoring()`, `updateRevealMonitoring()` | Per panel; screen-change monitors only for `.displayContainingPointer` |
| Magnification polling | `MainWindowContainerView` `CADisplayLink` | Per panel, runs only while the pointer is inside and moving |

### 2.2 The four collision points

1. **Menu-bar display identity.** `synchronizeDisplayWindows()` treats `NSScreen.screens.first` as
   primary and the original panel as the primary panel (`assignedDisplayID == nil`). When macOS moves
   the menu bar to another display, the original panel's `targetScreen()` starts returning the new
   first screen while it is still pinned to the old one, and the old display also receives an extra
   panel: two panels on the new primary, none on the old. There is no test for this today.
2. **Panel lifecycle and nib loading.** Every extra panel calls `Bundle.main.loadNibNamed("MainWindow")`.
   The code comments that loading briefly uses shared layout metrics before `pin()` restores them.
   More displays means more nib loads, more transient shared state, and no explicit reuse or teardown
   policy beyond closing controllers whose display ID disappeared.
3. **Overlay ownership.** Overlays are created only on the original panel and hold that `MainWindow`
   from init (`MainWindowController`). Anchoring mostly goes through `MainWindow.interactionWindow`,
   but `SearchWidgetTileView` falls back to `NSApp.keyWindow as? MainWindow`, and window-preview /
   widget-expansion controllers keep a `heldMainWindow`. A tile on display B must never open an
   overlay whose stored source is display A.
4. **Singleton interaction state.** `TileStore` is deliberately shared, but drag, edit mode, tooltips,
   context menus and folder popovers are singletons or per-panel presenters that assume one layout.
   `TileContainerView` already guards with
   `MainWindow.interactionWindow?.dockContext.layout === layout`; that guard is the pattern to
   generalize, not an exception to preserve.

## 3. Decision

1. **Stable display identity.** Introduce a `DisplayTopology` model keyed by `CGDirectDisplayID` plus
   the screen's `localizedName`/frame for diagnostics. It computes the menu-bar display explicitly
   (`NSScreen.screens.first`) and publishes `primary`, `secondaries`, and a removed-ID set. Panels
   are created, pinned and closed from this model only; no panel resolves its own target screen when
   it is pinned to an ID.
2. **Owner panel for overlays.** The panel on the menu-bar display owns global overlays (Launchpad,
   window switcher, Start menu, editor, profile switcher). Every overlay resolves its source panel at
   presentation time through one `DockInteractionRouter`, not from a stored `MainWindow`.
3. **Per-panel interaction context, shared data.** Keep `TileStore` and preferences shared. Make the
   layout, magnification, hover and drag-target state part of `DockWindowContext`, and require an
   explicit context when a singleton needs panel geometry. Remove `NSApp.keyWindow` fallbacks.
4. **One pointer router.** Replace per-panel global event monitors with a single router that tracks
   the display under the pointer, forwards movement only to the hovered panel, and keeps the reveal
   strip semantics (`DockPanelVisibilityPolicy.pointerIsInside`) per panel.
5. **No behavior change for `.primaryDisplay` and `.displayContainingPointer`.** The refactor is
   gated by the topology model; single-display and pointer-following behavior must stay identical.

## 4. Phases

| Phase | Deliverable | Acceptance |
| --- | --- | --- |
| P0 | `DisplayTopology` model + fake-screen tests | Moving the menu-bar display moves the owner panel, never duplicates a display |
| P1 | Panel lifecycle from topology; nib loaded once or panel built programmatically | N displays → exactly N panels after create/remove/reorder; no transient metric drift |
| P2 | `DockInteractionRouter`; overlays resolve source at presentation | A tile on any display opens its overlay anchored to that display |
| P3 | Single pointer router; per-panel reveal still correct | One global monitor for all displays; hover/magnification only on the hovered panel |
| P4 | Dual-display validation + measurements | No duplicate panels, overlays correct, per-frame cost independent of display count |

P0 is testable on one Mac with fake screens. P1-P3 can be covered by panel-count and router unit
tests. P4 needs a real second display or a VM with two virtual screens.

## 5. Risks and rollback

| Risk | Mitigation |
| --- | --- |
| Regression in `.displayContainingPointer` | Keep the existing path until P3; gate new routing behind `.allDisplays` |
| Overlay appears on the wrong display during a topology change | Resolve the source at presentation, not at init; add a router test |
| More panels increase idle cost | Measure per-frame work in P4; the router must not poll per panel |
| Nib/shared-metric coupling is deeper than expected | Fall back to constructing the panel programmatically in P1, keeping the nib for the owner only |

Rollback is the toggle: `.primaryDisplay` never enters the new path. The model and router can ship
behind `.allDisplays` and be removed without touching the single-panel code.

## 6. Out of scope

- Per-display spaces behavior beyond what `.allDisplays` already does.
- Per-display tile sets or profiles (shared `TileStore` stays).
- Changes to `.primaryDisplay` or `.displayContainingPointer` behavior.
