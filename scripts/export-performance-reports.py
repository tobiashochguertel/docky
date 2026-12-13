#!/usr/bin/env -S uv run --script
# /// script
# requires-python = ">=3.13"
# dependencies = [
#   "typer>=0.12",
#   "rich>=13.0",
#   "ruamel.yaml>=0.18",
# ]
# [tool.uv]
# exclude-newer = "2026-12-01T00:00:00Z"
# ///
"""Export Performance Inspector reports to YAML and Markdown.

Reads the JSON written by the running Docky app
(~/Library/Application Support/Docky/performance-reports.json) and writes:

  ~/Library/Logs/Docky/performance-reports.yaml
  ~/Library/Logs/Docky/performance-reports.md

Usage:
    mise run docky:reports
    uv run --script scripts/export-performance-reports.py --open
    uv run --script scripts/export-performance-reports.py --input /tmp/reports.json
"""

from __future__ import annotations

import json
import subprocess
from collections import defaultdict
from datetime import datetime, timedelta
from pathlib import Path
from typing import Annotated, Any

import typer
from rich.console import Console
from ruamel.yaml import YAML

DEFAULT_INPUT = (
    Path.home() / "Library" / "Application Support" / "Docky" / "performance-reports.json"
)
DEFAULT_OUT = Path.home() / "Library" / "Logs" / "Docky"

console = Console()
err_console = Console(stderr=True)


def parse_date(value: str | None) -> datetime | None:
    if not value:
        return None
    try:
        return datetime.fromisoformat(value.replace("Z", "+00:00"))
    except ValueError:
        return None


def clock(value: datetime | None) -> str:
    if value is None:
        return "—"
    local = value.astimezone()
    return local.strftime("%H:%M:%S.%f")[:-3]


def day(value: datetime | None) -> str:
    if value is None:
        return "—"
    return value.astimezone().strftime("%Y-%m-%d")


def duration(value: float | int | None) -> str:
    if value is None:
        return "—"
    milliseconds = float(value)
    if milliseconds >= 1_000:
        return f"{milliseconds / 1_000:.2f} s"
    return f"{milliseconds:.2f}".rstrip("0").rstrip(".") + " ms"


def cell(value: Any) -> str:
    return str(value).replace("|", "\\|").replace("\n", " ").strip()


def report_slow_names(report: dict[str, Any]) -> list[str]:
    return [
        step["name"]
        for step in report.get("steps", [])
        if step.get("isSlow") and step.get("lane") == "foreground"
    ]


def step_by_name(report: dict[str, Any], name: str) -> dict[str, Any] | None:
    for step in report.get("steps", []):
        if step.get("name") == name:
            return step
    return None


def report_icons(
    report: dict[str, Any],
    reports: list[dict[str, Any]],
    measurements: list[dict[str, Any]],
) -> list[dict[str, Any]]:
    start = parse_date(report.get("startedAt"))
    if start is None:
        return []

    ordered = sorted(
        reports,
        key=lambda item: parse_date(item.get("startedAt"))
        or datetime.fromtimestamp(0).astimezone(),
    )
    try:
        index = ordered.index(report)
        next_start = (
            parse_date(ordered[index + 1].get("startedAt"))
            if index + 1 < len(ordered)
            else None
        )
    except ValueError:
        next_start = None

    timestamps = [
        parse_date(item.get("timestamp"))
        for item in measurements
        if parse_date(item.get("timestamp")) is not None
    ]
    end = next_start or (max(timestamps) if timestamps else start)

    return [
        item
        for item in measurements
        if item.get("category") == "icons"
        and str(item.get("name", "")).startswith("settings row")
        and (timestamp := parse_date(item.get("timestamp"))) is not None
        and start <= timestamp < end
    ]


def median(values: list[float]) -> float:
    ordered = sorted(values)
    return ordered[len(ordered) // 2]


def wall_span(items: list[dict[str, Any]]) -> float:
    """Wall time covered by overlapping measurements.

    Measurements are recorded at completion, so each start is estimated as
    `timestamp - milliseconds`. Summing durations double-counts work that ran
    concurrently (for example behind the four-wide icon load gate); the wall
    span is what a user actually waits through.
    """
    spans: list[tuple[datetime, datetime]] = []
    for item in items:
        end = parse_date(item.get("timestamp"))
        if end is None:
            continue
        start = end - timedelta(milliseconds=float(item.get("milliseconds", 0)))
        spans.append((start, end))
    if not spans:
        return 0.0
    return (max(end for _, end in spans) - min(start for start, _ in spans)).total_seconds() * 1_000


def icon_summary(items: list[dict[str, Any]], *, label: str = "loads") -> str:
    values = [float(item.get("milliseconds", 0)) for item in items]
    return (
        f"{len(items)} {label}, wall {duration(wall_span(items))}, "
        f"median {duration(median(values))}, max {duration(max(values))}, "
        f"{sum(1 for item in items if item.get('isSlow'))} SLOW "
        f"(summed spans {duration(sum(values))})"
    )


def duplicate_standard_scans(
    measurements: list[dict[str, Any]],
) -> list[tuple[str, float]]:
    scans: dict[str, float] = {}
    for item in measurements:
        if item.get("category") != "discovery":
            continue
        name = str(item.get("name", ""))
        if not name.startswith("snapshot standardRoots props="):
            continue
        props = name.split("props=", 1)[1].split(" ", 1)[0]
        milliseconds = float(item.get("milliseconds", 0))
        if milliseconds >= 1_000:
            scans[props] = max(scans.get(props, 0), milliseconds)
    return sorted(scans.items(), key=lambda pair: pair[0])


def findings(
    reports: list[dict[str, Any]],
    measurements: list[dict[str, Any]],
) -> list[str]:
    result: list[str] = []
    icon_rows = [
        item
        for item in measurements
        if item.get("category") == "icons"
        and str(item.get("name", "")).startswith("settings row ")
        and not str(item.get("name", "")).startswith(
            ("settings row resolve ", "settings row await ")
        )
    ]
    icon_work = [
        item
        for item in measurements
        if item.get("category") == "icons"
        and str(item.get("name", "")).startswith("async icon ")
    ]
    if icon_rows:
        result.append(
            f"**App Icons row icons:** {icon_summary(icon_rows, label='rows')}. "
            "Row spans include waiting for the four-wide load gate, so they "
            "overlap; the wall column is the real wait."
        )
    if icon_work:
        result.append(
            f"**App Icons icon work:** {icon_summary(icon_work, label='loads')}."
        )

    app_icons = next(
        (report for report in reports if "App Icons" in str(report.get("title", ""))),
        None,
    )
    if app_icons is not None:
        snapshot = step_by_name(app_icons, "Snapshot")
        if snapshot and float(snapshot.get("durationMilliseconds", 0)) >= 1_000:
            result.append(
                "**Cold catalog wait:** the App Icons Snapshot took "
                f"{duration(snapshot.get('durationMilliseconds'))}; the catalog was cold or a "
                "launch scan was in flight."
            )

    scans = duplicate_standard_scans(measurements)
    if len(scans) > 1:
        detail = ", ".join(f"props={props} {duration(ms)}" for props, ms in scans)
        result.append(
            f"**Duplicate standard-root scans:** {detail}. Both scanned the same ~523 apps."
        )

    settings = next(
        (report for report in reports if "Open Settings" in str(report.get("title", ""))),
        None,
    )
    if settings is not None:
        ready = step_by_name(settings, "Window ready")
        if ready and float(ready.get("durationMilliseconds", 0)) >= 1_000:
            result.append(
                "**Settings window ready:** "
                f"{duration(ready.get('durationMilliseconds'))}; check launch registry/AX/icon "
                "contention and the discovery scans above."
            )

    slowest = max(
        reports,
        key=lambda report: float(report.get("totalMilliseconds", 0)),
        default=None,
    )
    if slowest is not None:
        slowest_step = max(
            slowest.get("steps", []),
            key=lambda step: float(step.get("durationMilliseconds", 0)),
            default=None,
        )
        detail = ""
        if slowest_step is not None:
            detail = (
                f" — {slowest_step.get('name')} "
                f"{duration(slowest_step.get('durationMilliseconds'))}"
            )
        result.append(
            f"**Slowest report:** {slowest.get('title')} "
            f"{duration(slowest.get('totalMilliseconds'))}{detail}."
        )

    return result[:6]


def report_diagnosis(
    report: dict[str, Any],
    reports: list[dict[str, Any]],
    measurements: list[dict[str, Any]],
) -> list[str]:
    result: list[str] = []
    snapshot = step_by_name(report, "Snapshot")
    if snapshot and float(snapshot.get("durationMilliseconds", 0)) >= 1_000:
        result.append(
            f"Cold catalog wait: Snapshot {duration(snapshot.get('durationMilliseconds'))}."
        )

    if "App Icons" in str(report.get("title", "")):
        icons = report_icons(report, reports, measurements)
        if icons:
            result.append(f"Row icons: {icon_summary(icons)}.")

    ready = step_by_name(report, "Window ready")
    if ready and float(ready.get("durationMilliseconds", 0)) >= 1_000:
        result.append(
            f"Window ready: {duration(ready.get('durationMilliseconds'))}."
        )

    return result


def render_markdown(payload: dict[str, Any], source: Path) -> str:
    reports = payload.get("reports", [])
    measurements = [
        item for item in payload.get("measurements", []) if isinstance(item, dict)
    ]
    generated = parse_date(payload.get("generatedAt"))
    session = parse_date(payload.get("sessionStartedAt"))
    git = payload.get("gitSHA") or "—"

    lines: list[str] = [
        "# Docky performance reports",
        "",
        "| Field | Value |",
        "| --- | --- |",
        f"| Generated | {day(generated)} {clock(generated)} |",
        f"| Session | {day(session)} {clock(session)} |",
        f"| App | {payload.get('appVersion', '—')} ({payload.get('build', '—')}) |",
        f"| Git | {git} |",
        f"| OS | {payload.get('osVersion', '—')} |",
        f"| Source | `{source}` |",
        f"| Reports | {len(reports)} |",
        "",
    ]

    if not reports:
        lines += ["No reports were collected in this session.", ""]
        return "\n".join(lines)

    lines += [
        "## Summary",
        "",
        "| Time | Report | State | Total | SLOW | Background |",
        "| --- | --- | --- | ---: | --- | ---: |",
    ]
    for report in reports:
        slow = report_slow_names(report)
        lines.append(
            "| {time} | {title} | {state} | {total} | {slow} | {background} |".format(
                time=clock(parse_date(report.get("startedAt"))),
                title=cell(report.get("title", "—")),
                state=cell(report.get("state", "—").capitalize()),
                total=duration(report.get("totalMilliseconds")),
                slow=len(slow),
                background=len(report.get("background", [])),
            )
        )
    lines.append("")

    report_findings = findings(reports, measurements)
    if report_findings:
        lines += ["## Findings", ""]
        lines += [f"- {item}" for item in report_findings]
        lines.append("")

    for report in reports:
        started = parse_date(report.get("startedAt"))
        completed = parse_date(report.get("completedAt"))
        lines += [
            f"## {clock(started)} · {report.get('title', '—')}",
            "",
            f"**State:** {cell(report.get('state', '—').capitalize())} · "
            f"**Total:** {duration(report.get('totalMilliseconds'))}"
            + (f" · **Completed:** {clock(completed)}" if completed else ""),
            "",
            f"**Context:** {cell(report.get('context', '—'))}",
            "",
            f"**Summary:** {cell(report.get('summary', '—'))}",
            "",
        ]

        steps = report.get("steps", [])
        if steps:
            lines += [
                "### Foreground",
                "",
                "| # | Step | Start | Duration | End | Lane | SLOW |",
                "| ---: | --- | --- | ---: | --- | --- | --- |",
            ]
            for step in steps:
                lines.append(
                    "| {index} | {name} | {start} | {duration} | {end} | {lane} | {slow} |".format(
                        index=step.get("index", "—"),
                        name=cell(step.get("name", "—")),
                        start=clock(parse_date(step.get("start"))),
                        duration=duration(step.get("durationMilliseconds")),
                        end=clock(parse_date(step.get("end"))),
                        lane=cell(step.get("lane", "—").upper()),
                        slow="**SLOW**" if step.get("isSlow") else "",
                    )
                )
            lines.append("")

        background = report.get("background", [])
        if background:
            lines += [
                "### Background",
                "",
                "| Step | Duration | Cause |",
                "| --- | ---: | --- |",
            ]
            for step in background:
                lines.append(
                    "| {name} | {duration} | {cause} |".format(
                        name=cell(step.get("name", "—")),
                        duration=duration(step.get("durationMilliseconds")),
                        cause=cell(step.get("cause") or "—"),
                    )
                )
            lines.append("")

        definitions = [
            (step.get("name"), step.get("definition"))
            for step in steps + background
            if step.get("definition")
        ]
        if definitions:
            lines += ["### Definitions", ""]
            for name, definition in definitions:
                lines.append(f"- **{cell(name)}** — {cell(definition)}")
            lines.append("")

        diagnosis = report_diagnosis(report, reports, measurements)
        if diagnosis:
            lines += ["### Diagnosis", ""]
            lines += [f"- {item}" for item in diagnosis]
            lines.append("")

    if measurements:
        lines += [
            "## Measurements",
            "",
            f"{len(measurements)} raw timings collected in this session. "
            "The full list is in the YAML; the slowest are below.",
            "",
        ]

        grouped: dict[str, list[dict[str, Any]]] = defaultdict(list)
        for item in measurements:
            grouped[str(item.get("category", "—"))].append(item)

        lines += [
            "### By category",
            "",
            "| Category | Count | Total | Max | SLOW |",
            "| --- | ---: | ---: | ---: | ---: |",
        ]
        for category, items in sorted(
            grouped.items(),
            key=lambda pair: sum(float(item.get("milliseconds", 0)) for item in pair[1]),
            reverse=True,
        ):
            values = [float(item.get("milliseconds", 0)) for item in items]
            lines.append(
                "| {category} | {count} | {total} | {max} | {slow} |".format(
                    category=cell(category),
                    count=len(items),
                    total=duration(sum(values)),
                    max=duration(max(values)),
                    slow=sum(1 for item in items if item.get("isSlow")),
                )
            )
        lines.append("")

        icon_measurements = grouped.get("icons", [])
        if icon_measurements:
            values = [float(item.get("milliseconds", 0)) for item in icon_measurements]
            lines += [
                f"**Icon loads:** {len(icon_measurements)} timings, "
                f"total {duration(sum(values))}, max {duration(max(values))}, "
                f"{sum(1 for item in icon_measurements if item.get('isSlow'))} SLOW.",
                "",
            ]

        slowest = sorted(
            measurements,
            key=lambda item: float(item.get("milliseconds", 0)),
            reverse=True,
        )[:25]
        lines += [
            "### Slowest 25",
            "",
            "| Time | Category | Name | Duration | SLOW |",
            "| --- | --- | --- | ---: | --- |",
        ]
        for item in slowest:
            lines.append(
                "| {time} | {category} | {name} | {duration} | {slow} |".format(
                    time=clock(parse_date(item.get("timestamp"))),
                    category=cell(item.get("category", "—")),
                    name=cell(item.get("name", "—")),
                    duration=duration(item.get("milliseconds")),
                    slow="**SLOW**" if item.get("isSlow") else "",
                )
            )
        lines.append("")

    return "\n".join(lines)


def main(
    input_path: Annotated[
        Path,
        typer.Option("--input", "-i", help="JSON written by the app."),
    ] = DEFAULT_INPUT,
    out_dir: Annotated[
        Path,
        typer.Option("--out-dir", "-o", help="Directory for the YAML and Markdown."),
    ] = DEFAULT_OUT,
    yaml_path: Annotated[
        Path | None,
        typer.Option("--yaml", help="Override the YAML output path."),
    ] = None,
    markdown_path: Annotated[
        Path | None,
        typer.Option("--markdown", help="Override the Markdown output path."),
    ] = None,
    open_markdown: Annotated[
        bool,
        typer.Option("--open", is_flag=True, help="Open the Markdown in the default app."),
    ] = False,
    quiet: Annotated[
        bool,
        typer.Option("--quiet", "-q", is_flag=True, help="Only write files."),
    ] = False,
) -> None:
    """Convert the app's report JSON to YAML and a readable Markdown document."""
    source = input_path.expanduser()
    if not source.is_file():
        err_console.print(f"[red]No report file at[/red] {source}")
        err_console.print("Run the app (or the settings probe), then try again.")
        raise typer.Exit(1)

    try:
        payload = json.loads(source.read_text(encoding="utf-8"))
    except (OSError, json.JSONDecodeError) as error:
        err_console.print(f"[red]Cannot read[/red] {source}: {error}")
        raise typer.Exit(1) from error

    if not isinstance(payload, dict) or not isinstance(payload.get("reports"), list):
        err_console.print(f"[red]Unexpected report shape in[/red] {source}")
        raise typer.Exit(1)

    out_dir = out_dir.expanduser()
    out_dir.mkdir(parents=True, exist_ok=True)
    yaml_target = (yaml_path or out_dir / "performance-reports.yaml").expanduser()
    markdown_target = (markdown_path or out_dir / "performance-reports.md").expanduser()
    yaml_target.parent.mkdir(parents=True, exist_ok=True)
    markdown_target.parent.mkdir(parents=True, exist_ok=True)

    yaml = YAML()
    yaml.default_flow_style = False
    yaml.width = 4096
    with yaml_target.open("w", encoding="utf-8") as handle:
        yaml.dump(payload, handle)

    markdown_target.write_text(
        render_markdown(payload, source),
        encoding="utf-8",
    )

    if not quiet:
        console.print(f"[green]yaml[/green]     {yaml_target}")
        console.print(f"[green]markdown[/green] {markdown_target}")
        reports = payload["reports"]
        console.print(f"[dim]{len(reports)} report(s)[/dim]")

    if open_markdown:
        subprocess.run(["open", str(markdown_target)], check=False)


if __name__ == "__main__":
    typer.run(main)
