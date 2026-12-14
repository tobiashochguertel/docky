<!-- BEGIN: project-todos agent instructions -->
## Project Todos Management

This repository tracks tasks, follow-ups, and planned work in `project-todos.yaml` backed by JSON Schema Draft 2020-12.

### Guidelines for AI Agents

1. **Discovery & Alignment**: Always inspect `project-todos.yaml` at repository root when planning work, discovering
   debt, or finishing a task.
2. **Adding New Todos**:
   - Write **what** is needed and the expected outcome, not implementation internals or code analysis.
   - Follow the schema (required fields: `id`, `title`, `description`, `status`, `priority`, `tags`, `created`).
   - Use kebab-case for `id` (e.g., `fix-auth-token-refresh`).
   - Set `created` timestamps with current ISO date, time, and timezone offset.
3. **Updating Todos**:
   - Update `status` to `in-progress` when actively working on a todo.
   - Mark `status` as `done` when the task and its tests are verified.
   - You can also use the CLI: `project-todos-cli done <todo-id>` or `project-todos-cli set status <todo-id> <status>`.
4. **Validation**:
   - Always run validation before committing changes to `project-todos.yaml`:

     ```bash
     project-todos-cli validate
     ```

     *(Or via uv: `uv run --project /path/to/project-todos-cli project-todos-cli validate`)*
<!-- END: project-todos agent instructions -->

## Kanban Board

This repository uses `kanban.yaml` as a Kanban overlay on `project-todos.yaml`.
The board columns are `backlog`, `next`, `in-progress`, `review`, and `done`.

### Guidelines for AI Agents

1. Inspect the board with `project-todos-cli kanban board` before choosing work.
2. Pull work in board order and respect WIP limits (`next`: 4, `in-progress`: 1, `review`: 2).
3. Use CLI commands such as `project-todos-cli kanban move <todo-id> <column>` rather than hand-editing `kanban.yaml`.
4. Keep todo statuses synchronized with column placement; use `project-todos-cli kanban sync` if they drift.
5. Run `project-todos-cli kanban validate` before committing tracker or board changes.

## UI Design Process (image model → HTML/CSS)

New UI is explored with an image model and specified in HTML/CSS. The image model is fast at
composition and visual language but unreliable for exact text, timing and widths; the wireframe is
the normative artifact.

1. Explore one open question per session with `openrouter-image`, recording every turn in
   `docs/design/<feature>/session.yaml`.
2. Port the accepted idea to a committed HTML/CSS wireframe, using the shared parts in
   `docs/design/kit/`, and render the PNG from it.
3. Update the design doc with the decision and rejected alternatives.
4. Do not write app code before the design is approved; implement from the wireframe, never from the
   generated image. Use the [SwiftUI mapping](docs/design/kit/swiftui-mapping.md) as the checklist.

The Performance Inspector implementation target is sidebar + stacked; waterfall and tabs are
comparison variants, not part of the first implementation.

Full process, prompt contract and checklist: [docs/design/README.md](docs/design/README.md).

## Git Hooks

Git hooks are managed with [hk](https://hk.jdx.dev). Run `hk install` once after cloning.
The pre-commit hook runs `project-todos-cli kanban stage-hook`: it places any unplaced todo in the
column matching its status and stages `kanban.yaml` alongside `project-todos.yaml`, so the board
lands in the same commit. There is no need for `--no-verify`.

## Upstream Sync Policy

Upstream (`josejuanqm/docky`) is integrated into `main` **only with a real git merge**:

```bash
git switch -c integrate/upstream-YYYY-MM-DD main
git merge --no-ff upstream/main
```

- **Never** use `git merge -s ours` to "record" upstream commits. That makes upstream
  an ancestor while discarding its content, so `git log main..upstream/main` looks clean
  but no real upstream change exists in the fork.
- **Never** replace a merge with cherry-picks onto a synthetic branch. The resulting commits
  have new hashes, so the project cannot be audited commit by commit against upstream.
- Record the integration in two commits: first commit the merge with upstream's version in
  conflicting files (a pure upstream baseline), then add one explicit
  `feat: integrate upstream changes into the fork APIs` commit that re-applies the fork
  behavior: `DockyLog` instrumentation, tile labels and label-aware sizing, layout snapshots
  and geometry capture, context-action `isEnabled`, profile copy semantics, the XCTest-host
  early return, and the matching tests. The final tree must equal the validated integration
  tree.
- Verify before merging into `main`:

  ```bash
  git merge-base --is-ancestor upstream/main HEAD && echo "upstream is an ancestor"
  git log --oneline HEAD..upstream/main   # must be empty
  mise run docky:test
  mise run docky:build
  ```

- Then fast-forward `main` to the verified branch tip and push.
- Upstream history is the merge itself; the fork adaptation is the commit after it. The
  2026-12-05 per-lane history was folded into that adaptation commit and its temporary tags
  and branches were deleted. The only branch kept is `feat/mas-sandbox`; see the MAS section
  below.

## MAS / App Store Track

`feat/mas-sandbox` is kept deliberately as a long-lived upstream reference branch, not as an
active integration branch. It is part of the project's history and the basis for a possible
future free Mac App Store release of Docky.

The branch predates the GPLv3 transition (`f4101f2`) and its tip still contains the removed
`ProductService`/trial/Gumroad licensing system. Do **not** merge it wholesale. Its MAS
infrastructure was partially integrated into `main` without that licensing system:

- `Docky (App Store)` and `Docky Helper` targets
- `HelperBridge` XPC client and the Developer ID helper
- `APP_STORE_SANDBOX` gating for private APIs, subprocesses, system-Dock writes and AX
- security-scoped bookmarks for folders and Trash
- Spotlight-based `ApplicationBundleScanner`
- ZIPFoundation for archives in the sandbox

Build and verify it with the `mise` tasks: `docky:build-mas`, `docky:build-mas-release`,
`docky:build-mas-signed`, `docky:build-helper`, `docky:check-mas`, and `docky:verify-mas`.
New MAS work should start from `main`; use `feat/mas-sandbox` only as a reference.

## Versioning

- Base: upstream `MARKETING_VERSION` (currently `0.9.8`).
- Fork bump: Conventional Commits since the last sync — breaking → major,
  `feat` → minor, `fix`/`perf` → patch. The 2026-12-06 sync adds 39 `feat`
  commits and no breaking changes, so the fork version was `0.10.0`. The
  app discovery service added another `feat` (`0.11.0`), the discovery
  observability work another `feat` (`0.12.0`), and the signature/TCC guards
  are `fix`, so the current version is `0.12.1`.
- Developer ID builds use `<version>-fork.<n>` (currently `0.12.1-fork.1`);
  the App Store target stays numeric (`0.12.1`).
- `MARKETING_VERSION` lives in the Xcode project. Set it on the `Docky`,
  `DockyDockWatchdog` and `Docky (App Store)` targets; `CFBundleVersion` is
  auto-bumped to a `YYYYMMDDhhmm` timestamp by the Release build phase.
- Local release: `mise run docky:redeploy-release`. Sparkle/appcast release:
  `scripts/release_sparkle_update.sh` with `MARKETING_VERSION` set.
- Guarded release: `mise run docky:release` builds, verifies, deploys and re-verifies in one
  step. `deploy` and `verify` refuse an unsigned/ad-hoc bundle, a watchdog version that differs
  from the app, and — for Release — a `DockyGitSHA` that is missing, `-dirty`, or not HEAD. A
  failed `xcodebuild` now removes its partial product so a later deploy cannot install it.
- Permissions: `mise run docky:permissions` prints each TCC grant, its decision, and
  whether the installed app still satisfies the stored code requirement (TCC matches by
  requirement, not by team). `deploy` refuses a build whose requirement differs from the
  installed app unless `--allow-requirement-change`, the in-app "Move to Applications" refuses
  to replace an app signed by another team, and Sparkle rejects update items whose download host
  is not in `AppUpdateFeedDelegate.trustedUpdateHosts` (the upstream `getdocky.com` feed is
  deliberately excluded; `updates --enable` requires `--force`). The last known grant state is
  snapshotted in
  `~/Library/Application Support/Docky/tcc-state.json`; a later run reports any grant that was
  once approved and is now denied, missing, or requirement-stale, and keeps reporting it until
  it is restored. Grants can still be reset by anything that changes the code requirement:
  launching an Xcode-signed build (Apple Development team `2KC3797KP9`), a MAS/App Store build,
  a different `DOCKY_SIGN_IDENTITY`, or `tccutil reset`. The `mise` tasks always sign with the
  Developer ID identity, which is what keeps approvals stable.

## Build & Test Notes (learned)

- **Always run tests via `mise run docky:test`** — it re-signs the test bundle first. Running
  `xcodebuild test-without-building` directly after `mise run docky:build` hangs the test runner
  because `docky:build` re-signs without `get-task-allow`.
- `docky:test` runs unit tests and the headless UI suites. It skips XCUITest and the one test
  that launches `DockyTestHelper`, so the daily run never starts a second app. `docky:test-e2e`
  (formerly `docky:test-ui`) runs the Settings XCUITest suite plus that helper lifecycle test;
  XCUITest drives the active GUI session and steals the pointer, keyboard and focus. Run it in a
  macOS VM (for example Tart) or on a dedicated Mac, or while away from the machine.
  `docky:test-all` runs everything.
- The helper test is opt-in through the app's defaults domain
  (`docky.runHelperIntegration`), not an environment variable: the test host does not inherit the
  runner's environment. `scripts/docky.py test --ui/--e2e` writes the flag before the run and
  clears it afterwards, even when the run fails. LaunchServices occasionally refuses to start the
  helper (`procNotFound`), which is why it stays out of the daily suite. Registration, ordering and
  the quit decision are covered in process by `DockyTests/WorkspaceSnapshotTests.swift`.
- If a display disappears during multi-display work, follow
  [docs/displays/5k-display-reconnect.md](docs/displays/5k-display-reconnect.md). Never simulate an unplug with
  `displayplacer "id:… enabled:false"`: it drops the display from enumeration and `enabled:true` cannot find it
  again. Unplug the cable or use the Displays pane instead.
- `screencapture` from the agent shell triggers the shell's Screen Capture consent (macOS 26 also shows the
  picker-bypass prompt for the responsible app). It is not a Docky grant. Prefer Quartz
  `CGWindowListCopyWindowInfo` and Docky logs for panel checks, or grant the shell app once.
- `mise run docky:test-display-e2e` runs real display reconfiguration tests (menu-bar move, mirror/unmirror) through
  `Docky/Support/DisplayTestController.swift`, which snapshots and restores the CoreGraphics arrangement. It is
  opt-in (`docky.runDisplayE2E`) and visibly changes the displays while it runs. It covers menu-bar move,
  mirror/unmirror and vertical stacking. The app-side `docky:pointer-probe` also drives those transitions and the
  stacked reveal per panel, plus overlays, hover and magnification end to end.
- `mise run docky:pointer-probe` launches the local app with `DOCKY_POINTER_PROBE=1` and automates reveal,
  hide, hover tracking and magnification on every panel by posting stepped mouse moves (the app is
  Accessibility-trusted; no shell grant needed). Report: `~/Library/Logs/Docky/pointer-probe.md`. Keep displays
  awake (the runner runs `caffeinate`). Extra panels own a separate `DockWindowContext` and
  `DockMagnificationService`, so the probe reads `panel.dockContext`.
- `mise run docky:folder-probe` launches the local app with `DOCKY_FOLDER_PROBE=1` and drives the app-folder
  popover end to end: it opens the first folder through a Debug notification, switches on reorder mode the same
  way the header control does, drags a cell to the last position at 56 and at 128 pt through synthesized
  `NSWindow.sendEvent` drag events, restores the original order each time, resizes the popover live, checks that
  the open popover holds the dock visible under autohide and releases it on close, and finally drives the
  spring-load timer to open and close the folder as a drag would. Two technique constraints: posting HID clicks
  does not reach an inactive app's popover (the first click only activates), and a HID-posted `mouseDown` leaves
  `NSEvent.pressedMouseButtons` at 0, so a real drag *session* (drag-out of the folder) cannot be synthesized —
  that drop still needs a physical pointer. The probe mutates and restores the real dock, so it runs alone.
  Report: `~/Library/Logs/Docky/folder-probe.md`.
- `DOCKY_AX_DUMP=1` launches the Debug app, waits 4 s, writes Docky's own AX tree to
  `~/Library/Logs/Docky/ax-tree.txt` and quits (`Docky/Debug/AXTreeDump.swift`). NSPopover windows do not
  appear in the app's `AXWindows`, so a popover's contents cannot be reached that way; the folder probe
  therefore derives cell centers from the popover metrics.
- Two-screen tests live in `DockyTests/DualDisplayTests.swift`. With fewer than two screens they
  print the reason and return instead of failing, so a remote session on a single virtual display
  (Ferry) keeps the suite green. `mise run docky:test-dual-display` runs them;
  `mise run docky:test-dual-display-strict` sets `docky.requireDualDisplayTests` so a missing screen
  fails with "dual-display tests require at least 2 screens; found 1", then clears it.
  `docky.skipDualDisplayTests` skips them even with two screens attached.
- The system-Dock hide cycle is verified by
  `DockyTests/SystemDockVisibilityIntegrationTests.swift`: it writes the hidden values, restarts the
  Dock, proves a second `hide()` leaves the process alone, then restores the snapshot. It is opt-in
  via `docky.runSystemDockIntegration` (the Dock visibly restarts twice); enable it for one run with
  `defaults write gt.quintero.Docky docky.runSystemDockIntegration -bool YES` and disable it after.
- Headless UI coverage: `DockyTests/PerformanceInspectorViewTests.swift` renders the real
  Performance Inspector through an offscreen `NSHostingView` (complete, running, failed, empty,
  background/SLOW, exact timeline geometry). These run inside `docky:test` without a window,
  pointer or focus. Add state and layout coverage there; reserve XCUITest for activation, real
  keyboard/mouse and scroll gestures.
- Settings prewarm: the controller is built ~3 s after launch and kept after close;
  `showSettingsWindow` logs policy/controller/order/key/activate steps. App-list reads use
  stale-while-revalidate with a persisted standard app list at
  `~/Library/Application Support/Docky/app-catalog-standard.json`; the Settings probe ages the
  cache instead of invalidating it.
- Performance HUD: Settings → Debug → Performance HUD toggles a floating, non-activating panel fed
  by `DockyLog.measurementSink` (works at level `off`). Click-path rows are pinned; background work
  is grey and labelled `BG`. Slow dock-side entries (`icons`, `registry`, `ax`, `tiles`,
  `workspace`) are included; fast ones are filtered. `docs/settings-performance.md` defines every metric; the probe can
  render the panel to a PNG with `DOCKY_HUD_SNAPSHOT`.
- Settings instrumentation: `SettingsTrace` logs window request → became key, controller creation,
  root appear and pane request → appear for every pane (via `task(id: pane)`, since `onAppear`
  does not re-fire on a pane change); `AppIconsSettingsView` times entry build,
  theme map, folder entries and the Spotlight snapshot. Category is `settings`; slow steps are
  promoted to info like every other `DockyLog.timing` call.
- Settings timing probe: `mise run docky:settings-probe` launches the signed Debug build, opens
  every pane automatically and writes `~/Library/Logs/Docky/settings-perf-report.md` (the window
  appears for ~25 s). It forces a cold App Icons catalog so the report includes the slow path,
  then restores logging and relaunches the installed app.
- Performance work: `mise run docky:perf-on` enables the debug file and sets the log level to
  `debug`; `mise run docky:perf-off` restores the build default. Measurements over 50 ms are
  logged as `SLOW` at info even in a Release build with the level off, so
  `log show --info --predicate 'subsystem == "gt.quintero.Docky"'` reports stalls without any
  preference change.
- **MAS / App Store targets**: use `mise run docky:build-mas` (Debug),
  `docky:build-mas-release`, and `docky:build-helper`; `mise run docky:verify-mas` runs
  `docky:check-mas` plus both builds. Shared schemes `Docky (App Store)` and `Docky Helper`
  exist. The App Store target sets `APP_STORE_SANDBOX` via `Docky/Docky.AppStore.xcconfig`;
  the Developer ID target never sets it. Run `scripts/check-mas-clean.sh` before any
  submission. The `ProductService`/trial/licensing system is intentionally absent — upstream
  removed it in `f4101f2` (GPLv3).
- Debug launches write logs to `~/Library/Logs/Docky/docky-debug.log`. Use
  `mise run docky:run-debug` (or `docky:run-release`) to build the local app, set
  `docky.applicationInstallPromptDeferredPath` to that bundle, kill the running copy and launch it without
  installing. Pass `--log-level trace` to `scripts/docky.py run` to enable the debug file for the session.
  Launching `build/.../Docky.app` directly opens the modal "Move Docky to Applications?" alert.
- Agent validation notes land in `docs-validation-notes.md` at the worktree root; fold them into
  `docs/upstream-analysis/` when merging the branch.
