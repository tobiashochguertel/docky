# Settings performance — what the measurements mean

This page explains the numbers Docky records around opening Settings, switching panes, and
loading the App Icons catalog. It is the reference for the log lines, the probe report, and the
Performance HUD.

![Timeline of the Settings open path](assets/settings-open-timeline.svg)

## The two user-visible parts

Opening Settings produces two different waits, measured separately:

1. **The window.** From the menu action until the window accepts input. This is what people mean
   by "Settings takes a while".
2. **The pane.** From a sidebar selection until the selected pane's view is installed. The pane's
   data can still be loading after this number.

App Icons adds a data phase: the "Other Apps" list. It is measured separately because it can
block the list even when the pane itself appears instantly.

## What “Other Apps” and “catalog” mean

The App Icons pane is split into sections:

| Section | Shows |
| --- | --- |
| Trash | Icons for the Trash tile's empty and full states |
| Folders | Folder tiles currently in the dock |
| Launchpad / Start Menu | Those two tile icons |
| Overrides | Apps that are in your dock (plus saved app identifiers) |
| Other Apps | Installed apps that are **not** in your dock |

Internally, `AppDiscoveryService` builds one normalized list of installed apps from Spotlight. The
code calls that list the **catalog**. The pane splits it:

```text
installed apps (internal "catalog")
├── in your dock       → Overrides
└── not in your dock   → Other Apps
```

One list exists because the same discovery pass feeds the dock tiles, Launchpad and this pane; it
is cached and persisted so the pane does not rescan.

So:

- **Other Apps** is what you see in the pane: installed apps not in your dock.
- **Catalog** is the precise name for the full installed-app list. It stays in code, logs and
  the HUD labels; this glossary defines it.

## Glossary

| Term | Meaning |
| --- | --- |
| **Catalog** | The full, normalized, deduplicated list of installed apps discovered through Spotlight (`AppDiscoveryService`, `AppCatalogSnapshot`). Persisted at `~/Library/Application Support/Docky/app-catalog-standard.json`. The pane does not display it directly; it splits it into Overrides and Other Apps. |
| **Other Apps** | The App Icons section showing installed apps that are **not** in your dock. Equals the catalog minus the apps shown under Overrides. |
| **Overrides** | The App Icons section for apps that are in your dock (plus saved app identifiers), where a custom icon can be assigned. |
| **Snapshot** | A catalog value computed for one policy (which roots and which properties were requested). `app icons snapshot` is the time to return the Other Apps catalog from cache or normalization. |
| **Normalize** | Filtering, enriching and deduplicating Spotlight candidates into a catalog. The log shows `normalize 666 -> 509 apps`. |
| **Spotlight scan** | Reading metadata for installed app bundles. Feeds the catalog at launch and on refresh. |
| **Prewarm** | Building the Settings window controller about 3 s after launch so the first click does not pay for it. |
| **Stale-while-revalidate** | Return a cached catalog immediately, even past its freshness window, and refresh it in the background. The user reads the list while new data is computed. |
| **SLOW / slow threshold** | Any measurement at or above 50 ms (`DockyLog.slowThreshold`). On the click path it means the user waited; on background work it means only that the background step was slow. |
| **Click path** | The measurements the user waits for: click → usable, pane appears, and foreground data. |
| **Background work** | Prewarm, catalog refresh, Spotlight scan and normalize. Not part of the click; the HUD draws it grey and labels it `BG`. |
| **HUD** | The floating Performance panel (Settings → Debug) that lists measurements with these explanations. |

**Catalog in one sentence:** it is the complete list of installed apps Docky discovered;
Overrides is the part in your dock, Other Apps is the part that is not.

## Measurement glossary

All durations are milliseconds. `SLOW` means at or above the 50 ms threshold in `DockyLog`.

| Log name | Measures | Typical | Notes |
| --- | --- | --- | --- |
| `window requested` | Menu action received | — | Starts the click clock. |
| `window prewarmed` | Building the Settings controller ~3 s after launch | 313–370 | Background; the click does not wait for it. |
| `window policy regular` | Switching Docky from accessory to a regular app | 1–3 | Part of the synchronous show. |
| `window order front` | Ordering the window front | 0–25 | Part of the synchronous show. |
| `window make key` / `window activate` | Making it key and activating the app | <10 | Part of the synchronous show. |
| `window shown created=false` | The whole synchronous show | 4–45 | The window is prewarmed and reused. |
| `window became key` | **Click → usable** | 83–218 | Until the window accepts input. |
| `pane requested` | Sidebar selection recorded | — | Starts the pane clock. |
| `pane <name> appeared` | Selection → pane view installed | 15–120 | The pane's data may still load after this. |
| `app icons build entries` | Overrides rows from dock apps + overrides | 15–25 | ~140 rows. |
| `app icons theme map` | Active theme's per-app icon URLs | ~0 | Resolved once, not per row. |
| `app icons folder entries` | Folder rows in the pane | ~0 | Repeated lines mean the body re-evaluated. |
| `snapshot <scope> props=N` | Building a catalog snapshot for a policy | 1–5 s | Launch prefetch / background. Not the Settings click. |
| `app icons snapshot` | Time to return the Other Apps catalog (installed apps not in your dock) | 0.5 (cache) | With stale-while-revalidate this is a cache hit; `SLOW` means the pane waited. |
| `app icons task total` | The whole App Icons data task | ~20 warm | Dock rows + theme map + folders + Other Apps catalog. |
| `background refresh` | Catalog refresh after a stale read | 3–5 s | Background; the list is already visible. |
| `spotlight N candidates` | Reading Spotlight metadata | 2–4 s | Background; feeds the catalog. |
| `normalize N -> M apps` | Filtering/deduping candidates into the catalog | 0.7–1.8 s | Background; shows candidates → apps. |

### Why "SLOW" can be harmless

`background refresh`, `spotlight` and `normalize` are background work. They show as `SLOW` in the
log because the threshold is global, but nobody waits for them. The HUD labels them `BG` and draws
them gray instead of red for this reason.

## The Performance HUD

Enable **Settings → Debug → Performance HUD → Show Timing HUD**. It opens a floating, non-activating
window:

![Performance HUD showing the click path and background work](assets/settings-performance-hud.png)

- **Pinned at the top:** prewarm, synchronous show, and click → usable. These answer the original
  question and stay visible even after cycling through every pane.
- **Red / SLOW** = on the click path and at or above 50 ms.
- **Gray / BG** = background work; its duration is not part of the click.
- Each row expands the metric with what was actually timed, plus the raw log name and how many
  times it was measured.
- It also surfaces **slow** dock-side measurements (`icons`, `registry`, `ax`, `tiles`,
  `workspace`), so a click that stalls the dock appears in the panel. Fast per-window noise is
  filtered out.
- For a real screen capture, Scry can capture the panel by window title (`Performance`). The
  terminal's `screencapture` needs Screen Recording; Scry already has it.

The HUD is fed by `DockyLog.measurementSink`, so it works even when the log level is `off` (the
Release default). No file or unified log is required.

## Per-path log levels and compositor measurements

`DockyLog` supports permanent per-component logging paths in addition to the
global `docky.logLevel`. See [logging-architecture.md](logging-architecture.md) for how this
fits Docky's cross-cutting concerns and the decision on logging macros. Configure them from
Settings → Debug (`Path levels`),
from the CLI, or through defaults:

```bash
# Only GPU/compositor measurements in the debug log, global level off:
mise run docky:perf-compositor

# Equivalently through the CLI:
uv run --script scripts/docky.py debug --enable --log-level off \
  --path-level compositor=debug

# Re-enable compositor summaries while keeping noisy components quiet:
uv run --script scripts/docky.py debug --enable --path-level compositor=debug \
  --path-level workspace=off

# Or directly through defaults:
defaults write gt.quintero.Docky docky.logPathLevels -string "compositor=debug,workspace=off"

# Clear path overrides:
uv run --script scripts/docky.py debug --clear-path-levels
```

A path matches itself and its descendants (`.` and `/` separators are
equivalent), and the most specific rule wins. The compositor paths are:

| Path | Logs |
| --- | --- |
| `compositor` | All compositor paths below |
| `compositor.gpu` | Two-second GPU utilization, SwiftUI body churn, WindowServer query summary |
| `compositor.blur` | Backdrop-blur radius updates (dock chrome and glass fallback) |
| `compositor.layer` | Explicit layer/compositing changes |
| `compositor.hud` | Performance Inspector show/order-front timings |

The compositor summary is permanent (available in Release builds too); the
`windowserver` and `workspace` categories carry the related per-operation
timings. SwiftUI body counts are only collected in Debug builds because
`traceChanges()` call sites are DEBUG-only.

## Reproducing the numbers

```bash
mise run docky:settings-probe
```

The probe launches the signed Debug app through LaunchServices (like a real launch), opens
Settings, switches through every pane, ages the catalog cache to simulate an idle read, and writes
a report to `~/Library/Logs/Docky/settings-perf-report.md`. It restores logging and relaunches the
installed app.

Environment hooks used by the probe (DEBUG only):

- `DOCKY_SETTINGS_PROBE=1` — run the pane loop.
- `DOCKY_HUD_SNAPSHOT=/path.png` — render the HUD to a PNG 14 s after it is shown (used for the
  screenshot above; no Screen Recording permission needed).

## Baseline (2026-12-08, macOS 27.2)

| Measurement | Before prewarm + catalog cache | After |
| --- | --- | --- |
| Settings synchronous show | 392–606 ms | **4–45 ms** |
| Click → usable | ~0.4–0.7 s | **83–218 ms** |
| Other Apps catalog (idle) | 2.6–3.0 s blocking | **0.5 ms cache hit** |
| Catalog refresh | blocking | **3–5 s background** |
| Pane switch | 15–129 ms | 15–120 ms (unchanged) |

## Reading a value in context

- **`window became key` is the headline.** It includes macOS activation; the probe measures it
  after a LaunchServices launch, which is why the probe replaced the earlier direct-binary launch.
- **`pane appears` excludes data loading.** A 20 ms pane with a 2 s spinner is a fast pane with a
  slow catalog.
- **A cache hit is not a refresh.** `app icons snapshot` in 0.5 ms means the catalog was served from
  memory; `background refresh` milliseconds later is the new data arriving.
- **First-ever launch has no persisted catalog.** The first run waits for the initial build; after
  that the catalog is loaded from `~/Library/Application Support/Docky/app-catalog-standard.json`.
