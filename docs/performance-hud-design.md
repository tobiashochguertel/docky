# Performance Inspector — design (draft)

Status: **first phase implemented** — sidebar + stacked, including decisions D1–D5 from the
[decision record](design/performance-inspector-decisions.md). Waterfall and tabs remain kit-only
comparisons.

**Implementation target: sidebar navigation and the stacked timeline.** The waterfall timeline and
tabs navigation are supported by the kit and rendered for comparison, but they are not part of the
first implementation. The stacked/sidebar render below is the reference for text, order and spacing.

The design is illustrated with the concept and wireframe images below:

![AI-generated concept of the proposed Performance Inspector](assets/performance-inspector-ai-concept.png)

*AI concept generated with `black-forest-labs/flux-3-1-image` through the OpenRouter MCP at 2K.
The labels and table values match this specification; the window chrome and timeline composition are
illustrative.*

![Precise rendered mockup of the proposed Performance Inspector window](assets/performance-inspector-mockup.png)

*Implementation reference: sidebar navigation and the stacked timeline. This is the normative render
for text, order and spacing.*

![Wireframe with the continuous waterfall timeline](assets/performance-inspector-mockup-waterfall.png)

*Alternative timeline: the waterfall, rendered from the same committed
[mockup.html](design/performance-inspector/mockup.html) and the shared
[kit](design/kit/README.md) (`?variant=waterfall`). Boundaries are exact:
0, 25.4 %, 85.5 % and 100 % of 138 ms; the cursor sits at 118 ms. Regenerate both images with
[render.sh](design/performance-inspector/render.sh).*

![The App Icons report assembled from the same kit](assets/performance-inspector-app-icons.png)

*The second consumer of the kit: same window shell, different report. Values come from the settings
probe; the background catalog refresh (4.7 s) stays on the separate lane while the report shows
`Running`. Source: [app-icons.html](design/performance-inspector/app-icons.html).*

![The App launch report with prewarm on the background lane](assets/performance-inspector-app-launch.png)

*App launch has no foreground steps; the Settings prewarm is a background step caused by the launch,
not by the Open Settings click. Source:
[app-launch.html](design/performance-inspector/app-launch.html).*

![Hybrid concept: mockup layout and text with the continuous timing graph](design/performance-inspector/turn-1.jpg)

*Turn 1 of the design session: both images above were sent back as references, so the mockup supplies
the text and layout and the concept supplies the waterfall. The graph survives; the segment widths do
not, which is why the graph is rebuilt in HTML/CSS before it is specified. Prompt, references,
parameters and cost are recorded in
[design/performance-inspector/session.yaml](design/performance-inspector/session.yaml).*

## Creative exploration workflow

The process is documented in [design/README.md](design/README.md): explore one open question per
session with the image model, record each turn's verdict in `session.yaml`, port the accepted idea to
HTML/CSS where the geometry is exact, and feed the rendered wireframe back as a reference. The Image
API is stateless; continuity comes from `--reference @N` plus the short recap, not server memory.

### Interaction states

The kit styles the report's interaction states: SLOW (red, ≥ 50 ms on the foreground lane), the bar
tooltip, the glossary popover and keyboard focus. Renders:
[slow](assets/performance-inspector-state-slow.png) ·
[hover](assets/performance-inspector-state-hover.png) ·
[glossary](assets/performance-inspector-state-glossary.png) ·
[focus](assets/performance-inspector-state-focus.png).

![Glossary popover over the steps table](assets/performance-inspector-state-glossary.png)

*The glossary opens from the footer and overlays the table. The definitions match the glossary
section below; the hover state shows the same terms for a single step. Source:
[states.html](design/performance-inspector/states.html).*

### Edge cases

[Empty](assets/performance-inspector-empty.png) ·
[failed](assets/performance-inspector-error.png).

*The empty state offers “Open Settings…”. The failed state keeps the report header, marks the row and
chip red, and offers “Try again” and “Copy details”. Source:
[edge-cases.html](design/performance-inspector/edge-cases.html).*

### Navigation alternative: tabs

![Tabs and waterfall combined](assets/performance-inspector-tabs-waterfall.png)

*The same report with tabs and the waterfall together (`?nav=tabs&variant=waterfall`). Navigation and
timeline are independent kit states, so all four combinations come from one source: sidebar or tabs,
stacked or waterfall. The [tabs + stacked render](assets/performance-inspector-tabs.png) is the fourth.
Source: [mockup.html](design/performance-inspector/mockup.html).*

### Implemented inspector

![The Performance Inspector running with real probe data](assets/performance-inspector-implementation-open-settings.png)

*First phase in the app: real settings-probe data, four contiguous steps, SLOW marks and the pinned
footer.*

![The App launch report with the prewarm background lane](assets/performance-inspector-implementation-app-launch.png)

*App launch has no foreground steps; prewarm sits on the background lane with its cause.*

![The App Icons report with data phases and the background refresh](assets/performance-inspector-implementation-app-icons.png)

*App Icons: entries, snapshot and pane installed form one contiguous 37 ms report; the 5.3 s catalog
refresh stays on the background lane and does not inflate the click total.*

### Report export

Collected reports are written to JSON by the app and exported to YAML and Markdown with
`mise run docky:reports`. See [performance reports](performance-reports.md) for the paths, the
Markdown layout and the post-build workflow.

### Implementation mapping

Before writing app code, use the [SwiftUI mapping](design/kit/swiftui-mapping.md): it maps every kit
part to a native control, fixes the 760×640 panel size, and lists what must not be drawn in the app
(window chrome, focus rings, keycaps).

## 1. What is wrong with the current HUD

The panel is a flat, global list of measurements. It has no notion of *what the user did*.

| Defect | Effect |
| --- | --- |
| No context | “Click → usable” does not say which click, which window, or which menu. |
| Run-on description | Three ideas (“click”, “pane”, “catalog”) are packed into one paragraph. |
| Static rows | `Settings prewarm`, `Catalog snapshot`, `Catalog refresh` stay visible regardless of what was clicked. They come from different moments (launch, discovery) and are shown together. |
| No order or boundaries | Start time, end time, index and total are missing. |
| No foreground/background grouping | Launch work and click work are interleaved. |
| Clipped UI | The fixed 460×560 panel shows a scrollbar and cuts rows at the bottom. |
| Jargon without scope | “Pane” could mean any widget; here it means a Settings sidebar entry. “Catalog” is internal. |

## 2. What the HUD should be

A **performance inspector**: every user action that starts a measurable flow creates one **report**.
A report has a context, an ordered list of steps with start/end/duration, and a separate background
lane. Reports accumulate as tabs, in the order they were opened.

### Terms

| Term | Exact meaning | Scope in this design |
| --- | --- | --- |
| **Action** | A user action that starts a report: the “Settings…” menu item, or selecting a Settings sidebar pane. | Settings flows first; more contexts later. |
| **Report** | Everything measured for one action: context, steps, background work, total. | One tab per report. |
| **Step** | One measured span inside a report, with an index, start time, duration and end time. | Foreground unless marked background. |
| **Window ready** | The Settings window accepts keyboard input and its root view is ready for the first pane. Starts after “Window shown”; ends when the first pane request begins. Replaces the ambiguous “usable”. | Settings window only. |
| **Settings pane** | An entry in the Settings sidebar: Profiles, Appearance, App Icons, Behaviour, … Not an arbitrary widget. | Settings window only. |
| **Foreground** | Work the user waits for: menu action, window shown, window ready, pane installed, pane data that blocks. | Drawn as normal bars. |
| **Background** | Work that is not on the click path: launch prewarm, catalog refresh, Spotlight scan, normalize. | Drawn grey in a second lane; labelled `BG`. |
| **Catalog** | The full normalized list of installed apps discovered through Spotlight. Persisted at `~/Library/Application Support/Docky/app-catalog-standard.json`. | Defined in the glossary. |
| **Other Apps** | The App Icons section for installed apps that are **not** in your dock. Equals the catalog minus the apps in Overrides. | App Icons pane. |
| **SLOW** | A step at or above 50 ms. Only meaningful on the foreground lane. | Red on the click path; not red for background. |

### The phrase that currently confuses: “Click → usable”

It means: **from the moment the “Settings…” menu item is invoked until the Settings window accepts
keyboard input and its root view is ready for the first pane**. It is not “the app is visible” and not
“the first pane has loaded”.

The new label is **Window ready**, inside a report titled *Open Settings*, with the context line
naming the menu item.

## 3. Reports and steps

```text
Report
  id              e.g. 2026-12-08 09:18:06.120
  title           "Open Settings"
  context         "Docky dock bar → context menu → Settings…"
  startedAt       09:18:06.120
  total           138 ms (running: grows)
  steps           [Step] ordered by start
  background      [Step] ordered by start, each with a cause

Step
  index           0, 1, 2 … (per report)
  name            "Menu action", "Window shown", "Window ready", "Pane installed"
  definition      one sentence, shown on hover
  start           09:18:06.120 (absolute) and 0 ms (offset)
  duration        35 ms
  end             09:18:06.155
  lane            foreground | background
  cause           for background: which report/step triggered it
```

### Association rules

- The **Open Settings** report owns: menu action, window shown, window ready, first pane installed.
- A **Pane** report owns: pane requested, pane installed, pane's blocking data.
- An **App Icons** report owns: rows built, Other Apps catalog returned, and the refresh/scan it
  triggered (as background).
- The **App launch** report owns: prewarm, launch catalog snapshots, initial Spotlight scan.
- Background work never appears in a click report unless that report caused it.

This is what removes the “static boxes”: `Settings prewarm` belongs to *App launch*, not to every
Settings click.

## 4. UI

### Main window

```text
┌ Performance Inspector ─────────────────────────────────────────────────────────────┐
│ Reports                     Open Settings                              [Clear]     │
│ ┌──────────────────┐  Context: Docky dock bar → context menu → Settings…           │
│ │▸ 09:18:06        │  Started: 09:18:06.120   Total: 138 ms   Status: complete     │
│ │  Open Settings   │  This report measures: invoking “Settings…” until the window   │
│ ├──────────────────┤  accepts input and the first pane is installed.                │
│ │  09:18:12        │ ─────────────────────────────────────────────────────────────  │
│ │  App Icons pane  │ Foreground                                    0          138ms │
│ ├──────────────────┤ 0 Menu action          ▏                                      │
│ │  09:18:20        │ 1 Window shown         █████ 35 ms                            │
│ │  Appearance pane │ 2 Window ready         ██████████ 83 ms                       │
│ │                  │ 3 Pane installed       ███ 20 ms                              │
│ │                  │                                                               │
│ │                  │ #  Step             Start          Duration  End        Lane   │
│ │                  │ 0  Menu action      09:18:06.120   0 ms      09:18:06.120 FG   │
│ │                  │ 1  Window shown     09:18:06.155   35 ms     09:18:06.190 FG   │
│ │                  │ 2  Window ready     09:18:06.155   83 ms     09:18:06.238 FG   │
│ │                  │ 3  Pane installed   09:18:06.238   20 ms     09:18:06.258 FG   │
│ │                  │                                                               │
│ │                  │ [Glossary ▾]   Hover a bar for its definition and exact times. │
│ └──────────────────┘                                                               │
└────────────────────────────────────────────────────────────────────────────────────┘
```

### Hover

```text
┌ Window ready ───────────────────────────────┐
│ 83 ms · 09:18:06.155 → 09:18:06.238         │
│ From the “Settings…” menu action until the  │
│ Settings window accepts keyboard input.     │
└─────────────────────────────────────────────┘
```

### Report tabs

- Left column, ordered by opening time (newest first is proposed).
- Label: `HH:mm:ss` + short title (`Open Settings`, `App Icons pane`).
- The selected report is highlighted; the right side shows its context, timeline and steps.
- Reports live in memory, cap at 40, cleared on quit (a full pane sweep fits).
- A report can be `running` (timeline grows) or `complete`.

### Glossary

A collapsible bottom section (or `?` button) with the Term table from section 2. It is part of the
HUD, so the definitions are available without opening the docs.

## 5. Formatting rules for the HUD text

1. Block 1 — **Context**: action, where it was invoked, start time, total, status.
2. Block 2 — **What this measures**: one sentence referencing the action.
3. Block 3 — **Foreground timeline**: bars plus total.
4. Block 4 — **Background timeline**: grey bars, each with a cause.
5. Block 5 — **Steps table**: index, name, start, duration, end, lane.
6. Block 6 — **Glossary**: definition list/table, never a paragraph.
7. Every numeric value carries a unit (`ms`) and a lane colour.
8. No sentence mixes definitions of different terms.

## 6. Window clipping

- New size: 760×640, resizable, minimum 640×480; remember the frame.
- Fixed header (context) and footer (glossary hint); only the steps area scrolls.
- Timeline lane heights adapt; no row can be cut by the footer.
- The tab column scrolls independently.

## 7. Contexts

| Context | Status | Steps |
| --- | --- | --- |
| App launch | instrumented | prewarm, launch snapshots, scan |
| Open Settings | instrumented | menu action, show, ready, first pane |
| Settings pane switch | instrumented | pane requested, pane installed, pane data |
| Dock tile click | not yet | needs a report trigger and steps |
| Launchpad open | not yet | needs steps |
| Context-menu action | not yet | needs steps |

The HUD reads a **report registry**; new contexts register by starting and finishing a report. The
context line is data, not a hardcoded string.

## 8. Implementation phases (after approval)

1. **Model**: `PerformanceReport`, `PerformanceStep`, lanes, causes; report registry; no UI change.
2. **Triggers**: App launch, Open Settings, Settings pane switch create reports; attach background
   work to its cause.
3. **UI**: tabs, context block, timeline, steps table, hover, glossary, resizable window.
4. **Retention**: cap, clear, selection rules.
5. **Additional contexts**: dock clicks, Launchpad, context menu.
6. **Tests + docs**: report ordering, lane rules, cause attachment, tab ordering.

## 9. Decisions needed

1. Tab order: newest first (recommended) or chronological?
2. Report retention: last 20 in memory, cleared on quit (recommended), or persisted?
3. Background association: attach to the causing report (recommended) or a separate Background tab?
4. Initial scope: App launch + Open Settings + panes (recommended), or every dock click too?
5. Window: 760×640 resizable, remembered (recommended)?
6. Keep **Catalog** and **Window ready** as defined here?
