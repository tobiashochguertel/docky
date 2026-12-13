# Performance reports — export

The Performance Inspector keeps its reports in memory and writes them to JSON as they change. A
small CLI converts that file to YAML and a readable Markdown document, so a build, probe or test run
can be reviewed afterwards.

## Where the data lives

```text
~/Library/Application Support/Docky/performance-reports.json
```

The app replaces the file on every report change; the last save survives a quit. It includes the app
version, build, git SHA, OS, session start, and every report with its steps and background work.
The store keeps the newest 40 reports, enough for a full Settings pane sweep plus App launch and
Open Settings.

YAML timestamps are ISO 8601 UTC; the Markdown converts them to local time.
The path can be overridden with `DOCKY_REPORTS_PATH` (set it for the app and the exporter).

Sandboxed (Mac App Store) builds write into their container:

```text
~/Library/Containers/gt.quintero.Docky/Data/Library/Application Support/Docky/performance-reports.json
```

## Export

```bash
mise run docky:reports
```

Writes:

```text
~/Library/Logs/Docky/performance-reports.yaml
~/Library/Logs/Docky/performance-reports.md
```

Options:

```bash
# open the Markdown when done
mise run docky:reports-open

# explicit paths
uv run --script scripts/export-performance-reports.py \
  --input /path/to/performance-reports.json \
  --out-dir /tmp/docky-reports
```

## What the Markdown contains

1. **Header** — generated time, session, app version/build, git SHA, OS, source path, report count.
2. **Summary** — one row per report: time, title, state, total, SLOW step count, background count.
3. **Per report** — context, summary, state and total; a foreground table with start, duration, end
   and SLOW; a background table with cause; and a definition list for the step names.
4. **Empty sessions** state that no reports were collected.

Example row:

```text
| Time | Report | State | Total | SLOW | Background |
| --- | --- | --- | ---: | --- | ---: |
| 09:18:06.120 | Open Settings | Complete | 210 ms | 2 | 0 |
```

## Measurements appendix

Every `DockyLog.timing` is captured, including trace-level per-icon loads. The Markdown appendix has:

- **By category** — count, total, max and SLOW count for `discovery`, `icons`, `settings`, `registry`,
  `ax`, and the rest.
- **Icon loads** — count, total, max and SLOW count for `settings row …` timings.
- **Slowest 25** — the individual timings most likely to explain a stall.

The full list is in the YAML under `measurements`.

## Reading an App Icons report

| Step | What it means |
| --- | --- |
| Pane requested | The sidebar selection; the clock starts. |
| Entries built | Dock/override rows. Usually tens of milliseconds. |
| Snapshot | The Other Apps catalog. Warm cache: <1 ms. Cold or in-flight catalog: seconds; this is the wait the old report hid. |
| Pane installed | The remainder after the data task. |
| Catalog refresh (background) | Stale-while-revalidate scan. Not part of the click total. |

The pane pages both lists: 50 Override rows and 25 Other Apps rows initially; **Show more** adds
another page. Before paging, a probe started 191 unique row icon loads. After paging it starts 75.

Read the row metric as a queue, not a stall. Each `settings row <bundle>` span starts when the row
asks for its icon and ends when SwiftUI applies it, so it includes waiting behind the four-wide load
gate. Row spans therefore overlap:

| Metric | Meaning | Measured |
| --- | --- | --- |
| `settings row <bundle>` | Request until the image is applied, gate wait included | 75 rows, wall 848 ms, median 0.01 ms (cached) |
| `settings row await <bundle>` | The awaited load hop | 75 rows, gate-limited |
| `async icon <bundle>` | The LaunchServices work itself, after the gate | 54 loads, wall 322 ms, median 9 ms, 4 SLOW |

The exporter prints `wall` separately from the summed spans. Summing row spans double-counts
concurrent waits: 75 rows summed to 24.39 s while the whole page finished in 848 ms. Row spans also
use a 2 s `slowAfter`, so waiting on the shared gate is not reported as SLOW; only real icon work
crosses the 50 ms threshold. The pane itself stays sub-millisecond (`Pane installed`), so this
category explains slow icon population, not a slow dialog.

Two things to check when the pane feels slow:

1. **Snapshot > 1 s** — the catalog was cold or a launch scan was in flight. The new report waits for the
   data task, so this is visible instead of stopping at pane appearance.
2. **`async icon` wall time** — the real LaunchServices cost. A high wall time with a low median means
   many rows, not a slow icon; high medians mean LaunchServices itself is slow.

A cold run can be reproduced without waiting for the seven-day cache expiry:

```bash
CAT="$HOME/Library/Application Support/Docky/app-catalog-standard.json"
cp "$CAT" /tmp/app-catalog-standard.backup.json
rm "$CAT"
mise run docky:settings-probe
mise run docky:reports
# restore the previous cache if desired
cp /tmp/app-catalog-standard.backup.json "$CAT"
```

## After a build, probe or test run

- **Build**: run the app, exercise Settings, then `mise run docky:reports`.
- **Settings probe**: `mise run docky:settings-probe` opens every pane and writes the probe report;
  then `mise run docky:reports` exports the inspector's view of the same run.
- **Tests**: the test host writes the JSON when it opens Settings; export it with the same command.

The YAML is the machine-readable form of the same payload; the Markdown is for reading. Both are
derived from the app's JSON, so they always agree.
