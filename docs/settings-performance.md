# Settings performance — what the measurements mean

This page explains the numbers Docky records around opening Settings, switching panes, and
loading the App Icons app list. It is the reference for the log lines, the probe report, and the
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

## What “Other Apps” means (and what “catalog” meant)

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
- **Catalog** was internal jargon for the full installed-app list. The docs use “app list” below;
  the raw log name (`app icons snapshot`) is kept so it can be found in the log.

## Metric glossary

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
| `app icons snapshot` | Time to return the Other Apps list (installed apps not in your dock) | 0.5 (cache) | With stale-while-revalidate this is a cache hit; `SLOW` means the pane waited. |
| `app icons task total` | The whole App Icons data task | ~20 warm | Dock rows + theme map + folders + Other Apps list. |
| `background refresh` | Catalog refresh after a stale read | 3–5 s | Background; the list is already visible. |
| `spotlight N candidates` | Reading Spotlight metadata | 2–4 s | Background; feeds the installed-app list. |
| `normalize N -> M apps` | Filtering/deduping candidates into the installed-app list | 0.7–1.8 s | Background; shows candidates → apps. |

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

The HUD is fed by `DockyLog.measurementSink`, so it works even when the log level is `off` (the
Release default). No file or unified log is required.

## Reproducing the numbers

```bash
mise run docky:settings-probe
```

The probe launches the signed Debug app through LaunchServices (like a real launch), opens
Settings, switches through every pane, ages the app-list cache to simulate an idle read, and writes
a report to `~/Library/Logs/Docky/settings-perf-report.md`. It restores logging and relaunches the
installed app.

Environment hooks used by the probe (DEBUG only):

- `DOCKY_SETTINGS_PROBE=1` — run the pane loop.
- `DOCKY_HUD_SNAPSHOT=/path.png` — render the HUD to a PNG 14 s after it is shown (used for the
  screenshot above; no Screen Recording permission needed).

## Baseline (2026-12-08, macOS 27.2)

| Measurement | Before prewarm + app-list cache | After |
| --- | --- | --- |
| Settings synchronous show | 392–606 ms | **4–45 ms** |
| Click → usable | ~0.4–0.7 s | **83–218 ms** |
| Other Apps list (idle) | 2.6–3.0 s blocking | **0.5 ms cache hit** |
| Catalog refresh | blocking | **3–5 s background** |
| Pane switch | 15–129 ms | 15–120 ms (unchanged) |

## Reading a value in context

- **`window became key` is the headline.** It includes macOS activation; the probe measures it
  after a LaunchServices launch, which is why the probe replaced the earlier direct-binary launch.
- **`pane appears` excludes data loading.** A 20 ms pane with a 2 s spinner is a fast pane with a
  slow app list.
- **A cache hit is not a refresh.** `app icons snapshot` in 0.5 ms means the Other Apps list was served from
  memory; `background refresh` milliseconds later is the new data arriving.
- **First-ever launch has no persisted app list.** The first run waits for the initial build; after
  that the list is loaded from `~/Library/Application Support/Docky/app-catalog-standard.json`.
