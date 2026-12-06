# Validation notes

## 2026-12-06 — real upstream merge (`integrate/upstream-main-2026-12-06`)

Replaced the 2026-12-05 cherry-pick integration with a true merge of `upstream/main`
(`7de52a8`) into the fork. Upstream is now a real ancestor.

| Check | Result |
| ----- | ------ |
| `git merge-base --is-ancestor upstream/main HEAD` | true |
| `git log --oneline HEAD..upstream/main` | empty |
| `mise run docky:build` | passed, SHA `2c55591` |
| Unit suite (`DockyTests`, integration + UI skipped) | 57 tests in 10 suites passed |
| Full `mise run docky:test` | blocked by environment: a pending `SecurityAgent` authentication prevents the helper launch and the UI-test runner. The two failures are the real-system integration tests, not compilation or unit-test regressions. |

Conflict resolution reused the validated `upstream-integration` tree, so the merged
`Docky/` and `DockyTests/` trees are byte-identical to that branch. `MARKETING_VERSION`
stays `0.8.0` by decision.

## 2026-12-05 — stacked-display hidden-dock park fix

Branch `fix-stacked-display-park` in `~/worktrees/docky-stacked-display-park`, based on
`upstream-integration` `e16fd56`.

| Commit | Contents |
| ------ | -------- |
| `c4b0855` | Mechanism: in-place hidden panel, alpha + hit-testing, presence guards |
| `5a27461` | `DockyLog` trace on hide/show transitions |
| `f506c66` | Unit tests for the presentation policy and resting origin |

## The defect

`MainWindow` computed the hidden origin just outside the target screen's edge: bottom docks at
`screen.minY - height`, top at `screen.maxY`, and analogously for left/right. On stacked displays
that region is the neighbouring screen's visible area, so a "hidden" bottom dock rendered at the top
of the lower screen (upstream issues #47 and #117) and re-anchoring made it churn.

## Alternatives considered

| Option | Verdict |
| ------ | ------- |
| `alphaValue = 0`, ordered in (**chosen**) | Keeps the window server object alive, so reveal has no order-in round trip and geometry never moves. Matches the merged `TileTooltipWindow` mechanism. |
| `orderOut` / `orderFront` instead of parking | Removes the leak too, but every reveal pays a window-server order-in round trip and the frame still has to be correct; also drops the panel from window enumeration. More moving parts for no gain here. |
| Keep the park but clamp it to the screen | A "hidden" panel visible at the edge defeats autohide and still overlaps the neighbour on stacked displays. |
| Invisible panel with hit testing left on | The invisible rect would swallow clicks and drive the tracking area, revealing the dock from anywhere over its body and stealing hover events. Rejected. |

Trade-off: reveal and hide now fade (`alpha` over `autohideAnimationDuration`) instead of sliding
from off-screen, because the panel no longer moves. The assessment's recommended first iteration
calls for exactly this trade-off.

## What changed

- `MainWindow.restingOrigin(in:size:position:)` (formerly `frameOrigin`) has no visibility input:
  the origin is identical in both states.
- `DockPanelVisibilityPolicy` (new, pure) maps state → `(alpha, ignoresMouseEvents)` and decides
  pointer presence: while hidden only the 2 pt edge strip counts, not the panel body.
- Hide: clear `isPointerInsideWindow` and `pointerPresenceConfirmedByTrackingArea`, resign key if
  needed, disable hit testing, animate alpha to 0. The presence reset is required because the
  tracking area cannot send an exit while the panel ignores mouse events; without it the
  `.mouseMoved` reveal monitor would stay off.
- Show: enable hit testing, animate alpha to 1.
- `DockyLog` trace on every transition: `[window] visibility=… placement=inPlace alpha=… ignoresMouseEvents=…`.

## Consumers audited

- **`syncPointerPresence`** — now uses `DockPanelVisibilityPolicy.pointerIsInside`. This is the key
  guard: with the panel in place, `frame.contains` would otherwise reveal the dock from ~70 pt away
  from the edge.
- **Reveal monitor / PR #131 state machine** — hide clears the tracking-confirmed flag so
  `.mouseMoved` is monitored again while hidden; the existing comment was updated.
- **`currentReservationFrame`** — already returns nil unless visible, so window reservation stops
  acting while hidden. It is only driven by registry window changes; hiding no longer moves the
  window, but the previous behavior also only stopped new pushes (it never restores).
- **`chromeScreenFrame()`** — now returns the real chrome rect while hidden instead of an
  off-screen one. Its consumers are interaction-gated (`StartMenuOverlayWindowController`) or
  visibility-gated (`currentReservationFrame`).
- **`TileTooltipWindow`** — child window of the dock; it hides on hover exit, which precedes the
  autohide delay, so it cannot outlive the hidden dock on the normal path.
- **Overlay controllers** (editor overlay/hint, profile switcher, Start Menu, Launchpad, window
  previews, widget expansion) — presented only during interaction and observe dock frame changes
  for repositioning; no changes needed. `DockEditorHintWindowController`'s `mainWindow.isVisible`
  guard was already ordered-in-based (the old parked panel was also `isVisible`), so semantics are
  unchanged.
- **Magnification** — the CADisplayLink poll stops when the pointer leaves the frame and never
  starts while the panel ignores mouse events; no forwarding from a hidden dock.

## Runtime verification (this host, macOS 27.2.1)

Two displays are attached (3840×2160 main, 2560×1440 at x = −2560) but they are side by side, not
stacked, so the reported symptom cannot be reproduced here.

- Forced `docky.autohidesWindow = true` for the probe (the key was unset before and is unset again).
- Launched the signed debug build as a second instance with `-docky.logLevel trace`.
- `CGWindowListCopyWindowInfo` for that process:
  - hidden: main panel `3840×74` at CG `y = 2086…2160` (flush with the bottom screen edge), `alpha = 0`
  - visible: identical bounds, `alpha = 1`
- The hidden frame is on-screen. The old code put it at `y = 2160…2234`, outside the display.
- `mise run docky:test` passes (10 new tests); signed `mise run docky:build` passes.
- Reveal was **not** exercised: it needs pointer movement at the screen edge, and this session must
  not inject pointer events (owned by the primary agent).

## Manual checklist for the dual-display setup

1. Stack the laptop below the main display; Docky on `primaryDisplay`, bottom position, autohide on.
2. Hide the dock — the laptop screen's top edge must show nothing (the old bug showed the dock there).
3. Move the pointer to the bottom edge of the main display — the dock fades in at the bottom of the
   main display only.
4. Move away — it fades out in place; no window jumps to the other display.
5. Repeat with autohide off; with top/left/right positions; and with `displayContainingPointer`
   while crossing displays (the hidden panel should follow to the pointer's screen and stay invisible).
6. Fullscreen app with `hidesDuringFullscreen`: pointer to the bottom edge reveals inline; nothing
   appears on the laptop.
7. Click through the hidden dock area — apps and the system Dock must receive the click (no
   invisible barrier); check the same after a reveal/hide cycle.
8. With the Search widget focused, let the dock autohide — typing must not keep going into Docky.

Not verifiable here: stacked-display geometry (no stacked monitors) and any pointer-driven reveal
path (no synthetic input).
