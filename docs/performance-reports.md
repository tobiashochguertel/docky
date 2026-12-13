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

## After a build, probe or test run

- **Build**: run the app, exercise Settings, then `mise run docky:reports`.
- **Settings probe**: `mise run docky:settings-probe` opens every pane and writes the probe report;
  then `mise run docky:reports` exports the inspector's view of the same run.
- **Tests**: the test host writes the JSON when it opens Settings; export it with the same command.

The YAML is the machine-readable form of the same payload; the Markdown is for reading. Both are
derived from the app's JSON, so they always agree.
