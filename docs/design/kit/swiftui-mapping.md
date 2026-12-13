# SwiftUI mapping

How to implement the wireframe natively. The kit is the visual contract for text, order, states and
proportions. Native window chrome, materials, focus rings and motion come from the platform, not from
the CSS.

**Target:** sidebar navigation (`NavigationSplitView` + `List`) and the stacked timeline. The waterfall
and tabs remain kit variants for comparison; do not wire them into the first implementation.

## Rules first

1. **Do not draw the window.** Use a real `NSWindow` or `NSPanel`. The stage, titlebar and traffic
   lights exist only so review screenshots look like a Mac.
2. **Do not copy the canvas.** The kit's 1600×1000 stage and 1280×760 window are 2× review geometry.
   The proposed panel is 760×640 (see the design doc). Derive sizes from proportions.
3. **Do not hardcode hex colors.** Map the tokens to asset-catalog colors with light/dark variants.
4. **Widths are computed, never eyeballed.** `width = duration / report.total * availableWidth`.
5. **Text, order and states are normative.** Material, shadows, animation and focus rings are not.

## Part mapping

| Kit part | SwiftUI / AppKit | Notes |
| --- | --- | --- |
| `.mac-page`, `.mac-stage` | `NSWindow` content, `.background(.ultraThinMaterial)` or `NSVisualEffectView` | HUD panel: `NSPanel`, non-activating, `isMovableByWindowBackground` |
| `.mac-window`, `.mac-titlebar`, `.mac-lights` | native window chrome | Never draw traffic lights; use `.titlebarAppearsTransparent` / `titleVisibility = .hidden` where needed |
| `.mac-sidebar`, `.mac-reports` | `List(selection:)` in a fixed-width column | the panel uses a custom split; `NavigationSplitView` is optional for a full window. Row = state dot + time + title |
| `.mac-pane` | `ScrollView` + `VStack(alignment: .leading)` | pane padding from the design doc, not the CSS |
| `.mac-h1` | `Text(...).font(.title2.weight(.bold))` | one heading per report |
| `.mac-context` | `Text` concatenation or `LabeledContent` | “Context” bold, rest `.foregroundStyle(.secondary)` |
| `.mac-chips`, `.mac-chip` | `HStack(spacing: 8)` of a `Chip` view | capsule stroke, 26 pt height; semantic tint |
| `.mac-chip.is-complete` | green dot + “Complete” | `.green` |
| `.mac-chip.is-running` | amber dot + “Running” | `.orange`; optional pulse via `TimelineView` |
| `.mac-chip.is-failed` | red dot + “Failed after …” | `.red` |
| `.mac-section` | `Text(...).font(.caption2.weight(.semibold)).textCase(.uppercase).tracking(1.4)` | `.foregroundStyle(.secondary)` |
| `.mac-description` | `Text(...).font(.callout)` | `.foregroundStyle(.secondary)` |
| `.mac-table` | fixed-column `HStack` rows (or `Table`) | the inspector uses fixed columns for exact widths; `Table` is the choice when selection/sorting matter |
| `.mac-table td.lane` | column with `Text("FG"/"BG")` | tint FG accent, BG secondary |
| `.tl-stacked` | `Canvas` or `ZStack` + `GeometryReader` | one row per step; track + bar + duration |
| `.tl-waterfall` | `Canvas` | comparison variant only; one filled span, segment widths from durations, axis ticks and cursor as overlay `Text` |
| `.tl-tip` | `.onHover` + a resident detail card | the inspector shows the card in the footer; a floating overlay or `.popover` is optional |
| `.mac-popover` glossary | `.popover(isPresented:arrowEdge:)` | attach to the Glossary button; `VStack`/`Grid` of term + definition |
| `.mac-button` | `Button` + `.buttonStyle(.borderedProminent)` / `.bordered` | `.controlSize(.small)` |
| `.mac-empty` | `ContentUnavailableView` (macOS 14+) | label, description, actions; custom `VStack` on older targets |
| `.mac-tabs` | `Picker(selection:)` + `.pickerStyle(.segmented)` | comparison variant only; the target uses the sidebar. Custom `HStack` only if the add button and overflow are required |
| `.mac-kbd` | `Button` + `.keyboardShortcut` | do not draw keycaps as controls; show shortcuts in menus |
| `.mac-focusable`, `.is-focused` | `@FocusState` and native focus ring | never draw the blue outline manually |
| `.mac-tag.is-slow` | small `Text` with capsule background | or `Label` with `exclamationmark.triangle`; keep the text |
| `.mac-sidebar-empty` | `ContentUnavailableView` or a `Text` placeholder in the list | |

## Geometry

| Kit value | Review meaning | App meaning |
| --- | --- | --- |
| `--mac-canvas-w/h` 1600×1000 | screenshot canvas | not used |
| `--mac-window-w/h` 1280×760 | review window | 760×640 panel per design doc |
| `--mac-sidebar-w` 220 | 17 % of window | ~130 pt at 760 wide |
| timeline track height 12–16 | review scale | 8–10 pt; keep the ratio to text |
| chip height 26 | review scale | 22–24 pt |

Timeline arithmetic is independent of size:

```text
x      = step.start / report.total * plotWidth
width  = step.duration / report.total * plotWidth
cursor = completedDuration / report.total * plotWidth
```

## Data model

```swift
struct Report: Identifiable {
    let id: UUID
    var title: String
    var context: String
    var startedAt: Date
    var total: Duration
    var state: State
    var steps: [Step]

    enum State { case running, complete, failed }
}

struct Step: Identifiable {
    let id: Int
    var name: String
    var start: Duration
    var duration: Duration
    var lane: Lane

    enum Lane { case foreground, background }

    var end: Duration { start + duration }
    var isSlow: Bool { lane == .foreground && duration >= .milliseconds(50) }
}
```

## View sketch

```text
PerformanceInspectorView
├── NavigationSplitView
│   ├── ReportListView            (List(selection:))
│   └── ReportDetailView
│       ├── ReportHeaderView      (title, context, chips)
│       ├── TimelineView          (Canvas: stacked rows; waterfall is a comparison variant)
│       ├── BackgroundLaneView
│       ├── StepsTable            (Table)
│       └── ReportFooterView      (legend, Glossary button + popover)
├── EmptyStateView                (ContentUnavailableView)
├── ErrorStateView                (failed chip + message + actions)
└── GlossaryPopover               (.popover)
```

Suggested files: `PerformanceHUD.swift` (panel), `ReportListView.swift`, `ReportDetailView.swift`,
`TimelineView.swift`, `StepsTable.swift`, `GlossaryView.swift`, `EmptyStateView.swift`.

## States

| State | Native implementation |
| --- | --- |
| Running | `ProgressView` or pulsing dot; timeline may grow; chips show “Running” |
| Complete | green dot; cursor at the end |
| Failed | red chip; error block with “Try again” and “Copy details”; failed dot in the report list |
| Empty | `ContentUnavailableView` with “Open Settings…” action |
| SLOW | red segment + red duration + `SLOW` tag; threshold 50 ms, foreground only |
| Focus | native focus ring; keyboard navigation through reports and the Glossary button |
| Hover | custom overlay tied to `.onHover`, or `.popover`; not `.help()` |
| Glossary | `.popover` from the footer button |

## Accessibility

- Each bar and table row needs `accessibilityLabel("\(step.name), \(duration)")` and a value in
  milliseconds; the table provides most of this natively.
- Color is never the only signal: SLOW has a text tag, failed has text, running has text.
- The timeline is decorative only if the table exposes the same data; otherwise label the canvas.
- The glossary must be reachable by keyboard, not hover alone.

## What not to port

- The stage gradient, traffic lights and window shadow.
- The 2× canvas and 1280×760 size.
- The custom blue focus outline.
- Keycap glyphs as interactive controls.
- CSS `backdrop-filter` / WebGL glass; use `NSVisualEffectView` or `.ultraThinMaterial`.
- Fixed pixel font sizes; use semantic text styles.

## Checklist

- [ ] Text and order match `mockup.html` / `app-icons.html`.
- [ ] Implementation uses sidebar + stacked; waterfall and tabs are not wired.
- [ ] Timeline widths are computed from durations.
- [ ] SLOW, running, failed, empty and focus states exist.
- [ ] Native window chrome, materials and focus ring; nothing drawn twice.
- [ ] Asset-catalog colors with light and dark variants.
- [ ] Timeline and glossary are keyboard-accessible.
- [ ] The 760×640 panel size is used, not the wireframe canvas.

Reference: [kit README](README.md) · [design doc](../../performance-hud-design.md).
