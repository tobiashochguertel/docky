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
from datetime import datetime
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


def render_markdown(payload: dict[str, Any], source: Path) -> str:
    reports = payload.get("reports", [])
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
