# macOS wireframe kit

Reusable HTML/CSS parts for static macOS wireframes. No build step, no JavaScript dependencies and no
network assets: link `kit.css`, write markup, render with headless Chrome at 2×.

The kit supplies structure and style. It contains no data logic: positions are percentages that the
page computes from its own measurements.

## Files

| File | Contains |
| --- | --- |
| `tokens.css` | CSS variables, font stack, reset |
| `window.css` | page, desktop stage, window, titlebar, traffic lights, sidebar, content pane |
| `controls.css` | heading, context line, chips (complete/running), description, section labels, footer, legend |
| `table.css` | inset table with header band |
| `timeline.css` | stacked and waterfall timelines, background lane |
| `tabs.css` | horizontal report tabs (alternative to the sidebar) |
| `kit.css` | imports the six files above |

## Quick start

```html
<link rel="stylesheet" href="../kit/kit.css">
<body class="mac-page">
  <main class="mac-stage">
    <section class="mac-window">
      <header class="mac-titlebar">
        <div class="mac-lights"><i class="red"></i><i class="yellow"></i><i class="green"></i></div>
        <div class="mac-title">Inspector</div>
      </header>
      <div class="mac-content">
        <aside class="mac-sidebar">
          <h2 class="mac-sidebar-title">Reports</h2>
          <ul class="mac-reports">
            <li class="is-selected"><time>09:18:06</time><span>Open Settings</span></li>
          </ul>
        </aside>
        <section class="mac-pane">
          <h1 class="mac-h1">Open Settings</h1>
          <p class="mac-context"><span class="key">Context</span><span class="sep">·</span>Docky dock bar → Settings…</p>
          <div class="mac-chips">
            <span class="mac-chip">Total <b>138 ms</b></span>
            <span class="mac-chip is-complete"><i></i>Complete</span>
          </div>
          <h2 class="mac-section">Steps</h2>
          <table class="mac-table">…</table>
        </section>
      </div>
    </section>
  </main>
</body>
```

`.mac-page` already sizes the canvas and hides overflow. Override the geometry on `:root`:

```css
:root {
  --mac-canvas-w: 1600px;   /* stage and page */
  --mac-canvas-h: 1000px;
  --mac-window-w: 1280px;
  --mac-window-h: 760px;
  --mac-sidebar-w: 220px;
}
```

## Timelines

Both variants live inside one `.tl` wrapper; add `.is-waterfall` to switch.

```html
<div class="tl">
  <div class="tl-stacked">…rows…</div>
  <div class="tl-waterfall">…labels, plot, axis…</div>
</div>
```

Stacked rows use `left` and `width` percentages on `.tl-bar`:

```html
<div class="tl-row">
  <span class="tl-step">Window ready</span>
  <div class="tl-track"><span class="tl-bar ready" style="left:25.36%;width:60.15%"></span></div>
  <span class="tl-dur">83 ms</span>
</div>
```

The waterfall uses the same arithmetic on `.tl-seg`, plus grid lines, a cursor and axis ticks:

```text
left    = start / total * 100 %
width   = duration / total * 100 %
cursor  = cumulative end / total * 100 %
```

For the 138 ms report: `25.36 %`, `60.15 %`, `14.49 %`; cursor at `85.51 %` (118 ms).

The background lane (`.tl-bg`) is deliberately separate and labelled “separate scale”, because a
317 ms prewarm does not fit the 138 ms click axis.

## States

The kit styles the states; the consuming page decides when to apply them.

| State | Markup |
| --- | --- |
| SLOW (≥ 50 ms, foreground only) | `.tl-row.is-slow` (stacked) or `.tl-seg.is-slow` + `.tl-lbl.is-slow` (waterfall), plus `<span class="mac-tag is-slow">Slow</span>` |
| Hover detail | `.tl-tip` inside `.tl-plot`; add `.is-visible` to pin it for a screenshot |
| Glossary | `.mac-popover` inside `.mac-footer`; add `.is-visible` to open it |
| Keyboard focus | `.mac-focusable` plus `.is-focused` for a static ring; real controls use `:focus-visible` |
| Empty / failed | `.mac-empty` (`.is-error` for failure), `.mac-button`, `.mac-chip.is-failed` |

The 50 ms threshold is a consumer rule. The kit only draws the state.

## Navigation

Both navigations are kit parts and can coexist in one window:

- sidebar: `.mac-sidebar` + `.mac-reports` (default)
- tabs: `.mac-tabs` + `.mac-tab`, shown when `.mac-window` has `.is-tabs`

The timeline state is independent (`.tl.is-waterfall`), so one page supports four combinations:

```text
?nav=sidebar|tabs  ×  ?variant=stacked|waterfall
```

Stacked and sidebar are the defaults. `mockup.html` and `app-icons.html` implement both axes. The
Performance Inspector implementation target is **sidebar + stacked**; the other combinations stay for
comparison and are not wired into the first implementation.

## Consumers

- `docs/design/performance-inspector/mockup.html` — Open Settings report (complete).
- `docs/design/performance-inspector/app-launch.html` — App launch (prewarm background only).
- `docs/design/performance-inspector/app-icons.html` — App Icons pane (running, background refresh).
- `docs/design/performance-inspector/states.html` — SLOW, hover, glossary and focus states.
- `docs/design/performance-inspector/edge-cases.html` — empty and failed reports.
- `docs/design/performance-inspector/render.sh` — renders all thirteen PNGs at 3200×2000.
- [`swiftui-mapping.md`](swiftui-mapping.md) — native implementation checklist.

## Conventions

- Text is real: no lorem ipsum and no placeholder lorem rows.
- The kit is presentational; keep interaction and data in the consuming page.
- Every wireframe commits its HTML and CSS. A PNG alone is not a wireframe.
- Render at the canvas size with `--force-device-scale-factor=2` for a 2× review image.
