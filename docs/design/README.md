# Design process: image model for exploration, HTML/CSS for specification

How Docky UI is designed before Swift is written. The image model is the sketchbook; the HTML/CSS
wireframe is the contract. The order matters: do not implement an idea that has only existed as a
generated image, and do not ask the image model to settle exact geometry.

This process applies to any new screen, panel, inspector or visualization. It exists because the two
tools fail in opposite ways.

## 1. Roles

| Tool | Use it for | Do not use it for |
| --- | --- | --- |
| Image model (FLUX 3.1 via OpenRouter) | composition, mood, novel visualizations, "what if the timeline were a graph?" | exact timings, exact copy, pixel widths, repeated labels |
| HTML/CSS wireframe | exact text, spacing, widths, states, resize behavior, a diffable source | inventing a visual language from nothing |

Evidence from the Performance Inspector: three FLUX hybrids kept the text and produced a convincing
waterfall, but none held the 35/83/20 ms segment widths, and one duplicated the "Window ready" label.
Those values first became reliable in the wireframe.

## 2. Artifacts

| Path | Contents | Normative for |
| --- | --- | --- |
| `docs/design/<feature>/session.yaml` | every turn: prompt, references, parameters, result, cost, note | the design conversation |
| `docs/design/<feature>/turn-N.jpg` | raw model output | inspiration only |
| `docs/design/<feature>/mockup.html` + `.css` | wireframe source | layout, text, geometry |
| `docs/design/kit/` | shared window, controls, table and timeline CSS | reusable parts |
| `docs/assets/<feature>-mockup.png` | rendered wireframe | review and handoff |
| `docs/<feature>-design.md` | decisions, glossary, open questions | scope and rationale |

Commit the HTML/CSS source. A mockup whose source exists only in `/tmp` cannot be revised, diffed or
handed to the next agent. New wireframes link
[`docs/design/kit/kit.css`](kit/README.md) instead of re-deriving window chrome, chips, tables or the
timeline; the Performance Inspector is the reference consumer.

## 3. The loop

### 3.1 Frame one question

Write down the single thing this round must decide, for example: "Should the four timing steps be
stacked rows or one continuous waterfall?" Do not explore layout and palette in the same turn. One
session directory per feature; one question per turn group.

### 3.2 Explore with the image model

Start at the cheapest tier that can answer the question: 1K or 2K, quality `low` or `high`
(`$0.0075` to `$0.03` per image). Reserve 4K (`$0.14`) for a final presentation render, and run
`openrouter-image estimate` first.

```bash
# one session per feature, defaults set once
openrouter-image session init docs/design/<feature>/session.yaml \
  --model black-forest-labs/flux-3-1-image --resolution 2K --quality high --aspect-ratio 3:2

# first exploration turn
openrouter-image generate "<prompt contract>" \
  --session docs/design/<feature>/session.yaml \
  --reference docs/assets/<feature>-mockup.png \
  --note "tests the waterfall against stacked rows"

# continue the best line; @1 selects turn 1, @last the newest result
openrouter-image generate "<refinement>" \
  --session docs/design/<feature>/session.yaml --reference @1 --note "keeps the axis, removes gaps"

# branch when the direction splits
openrouter-image session fork docs/design/<feature>/session.yaml variant-b.yaml --at 2
```

### 3.3 Evaluate before generating again

Score each turn against the rubric. Do not iterate on a turn that already failed for a structural
reason; change the question or the references instead.

| Criterion | Pass condition |
| --- | --- |
| Question answered | the turn shows at least one candidate for the open question |
| Text fidelity | every required string appears once, correctly spelled, not reflowed into nonsense |
| Geometry plausibility | order and rough widths look right at a glance; exact values are not expected |
| Buildability | the idea can be expressed with SwiftUI and AppKit primitives, not only as a picture |
| Distinctiveness | it adds something the current wireframe lacks |

Record the verdict in the turn note: `keep`, `iterate: <what>`, or `discard: <why>`. This is the
review trail a later agent reads before continuing.

### 3.4 Stop rule

At most three turns per question. If no buildable idea has appeared, either the question is too large
or the wireframe should lead. Generated images are cheap; attention and design coherence are not.

## 4. Prompt contract

An image turn is a specification of the *open* part, not a wish. Include:

1. **Reference roles.** "REFERENCE IMAGE 1 is the layout and content authority; REFERENCE IMAGE 2 is
   the visualization authority." Without this, the model averages the two.
2. **Exact strings.** Quote every label, heading, value and unit. Say "every character must be
   identical and legibly rendered".
3. **Geometry as fractions.** Write "the boundary is at 25% / 85% / 100% of the bar width", not
   "proportional to the durations". Models reproduce fractions far better than arithmetic.
4. **One open question.** Everything else is fixed by the references.
5. **A negative list.** No annotations, no extra text, no logos, no people, no watermarks, no lorem
   ipsum, no font names rendered.
6. **A bounded canvas.** State the aspect ratio and which edges must align with which element.

## 5. Port to HTML/CSS

The wireframe is where the design becomes reviewable and implementable.

1. Rebuild only the accepted part, using the real data (times, labels, units), not the generated
   approximations.
2. Derive widths with a formula and leave the formula in a comment. For the inspector:
   `width = duration / total * 100%` over a 138 ms span.
3. Match the target window size and render at 2× for review.
4. Compare the render against the chosen turn side by side. Differences in text or spacing are bugs
   in the wireframe, not reasons to regenerate.
5. Feed the rendered wireframe back as a `--reference` when the next creative turn builds on it. The
   model then copies what already exists and invents only the open part.

## 6. Agree and freeze

- The design document records the accepted direction, the rejected alternatives and why.
- The rendered mockup becomes the reference for implementation; the session YAML stays as context,
  not as a specification.
- Map the wireframe to native controls with
  [swiftui-mapping.md](kit/swiftui-mapping.md) before implementation; it lists the native counterpart
  for each part and what must not be drawn in the app.
- No application code until the design is approved. Once approved, implementation follows the
  wireframe, never the generated image.

## 7. Agent checklist

- [ ] One question and one `docs/design/<feature>/` directory.
- [ ] `session.yaml` note on every turn with the verdict.
- [ ] `openrouter-image estimate` before 4K or multi-image runs.
- [ ] Wireframe HTML/CSS committed; PNG rendered from it.
- [ ] Design doc updated with the decision and the rejected options.
- [ ] App code untouched until approval.
- [ ] The generated images are labelled illustrative; the wireframe is labelled normative.

## 8. Why the session file exists

The Image API is stateless. It has no memory of earlier turns, and neither does the MCP tool. A design
conversation is synthesized by re-sending selected earlier outputs as `input_references` and adding a
short recap of the last three turns. The session YAML records that state so any agent — or human — can
resume the conversation in the project weeks later, inspect what was tried, what it cost, and which
turn was accepted.

See `docs/design/performance-inspector/session.yaml` for a worked example with three turns.
