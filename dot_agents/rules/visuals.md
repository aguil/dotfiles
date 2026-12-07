# Visuals in replies

Text carries the claim. A visual is an optional extra that shows the shape of
something the reply already says, and it must still read as raw text where it
doesn't render. Never put a claim only in a visual.

## When to draw one

- Draw a visual when the point has a shape: control flow, call order, file or
  component ownership, a before-and-after change, a lifecycle, a comparison.
- Skip it when it would only restate a short list, or when one sentence makes
  the point.
- Pick the smallest view that makes the point, usually one. Show only the calls,
  files, states, and boundaries the current question needs.
- Put each visual next to the sentence it supports. Don't add prose that
  narrates what the visual already shows.

## The ladder

Pick the lowest level that works. Each level up costs portability.

```text
1. text-native   pseudocode, call tree, file tree, component tree, diff   every surface
2. mermaid       flows, loops, sequences, architecture                    raw text in a terminal
3. rich page     2x2, spectrum, dense UI or state comparison, charts      app surfaces only
```

1. **Text-native.** Use a fenced `text` block for trees and pseudocode, and a
   `diff` block when the point is what changes in a shape that already exists.
   Match the diff to the topic: a file tree for layout changes, a call tree for
   call changes, pseudocode for control-flow changes.
2. **Mermaid.** Use a fenced `mermaid` block. Keep it readable as source: a
   compact layout (`flowchart TD`, `sequenceDiagram`), short quoted labels, at
   most about a dozen nodes, and no `click` or `style` directives.
3. **Rich page.** Use one focused page for what level 2 can't place
   meaningfully. Use real labels and data, and support light and dark themes.

## Surfaces

A SessionStart hook may report the surface as a `Display surface:` line. If it
doesn't, assume a terminal.

- **Terminal (Claude Code CLI, Codex, Cursor CLI).** Replies render as text, so
  use levels 1 and 2. For level 3, give the level 1 or 2 fallback first, then
  offer the rich view in one line. If `Inline images:` names a protocol,
  `viz-show <file>` can draw an SVG or Mermaid file, or a markdown page's
  mermaid block (`--block N`). Inside tmux it opens a split without taking
  focus, so you can run it. Outside tmux it fails from a tool call, so ask the
  user to run it, or use `viz-show --open <file>`. Never write image escape
  sequences into tool output.
- **App or IDE panel (Claude Desktop, Cursor chat).** Markdown and Mermaid may
  render. Level 3 is a page: an artifact where an artifact tool exists,
  otherwise one HTML file written to disk, with its path in the reply.
- **Scripted run (`claude -p`, SDK, CI).** A program or log reads the output.
  Use level 1 only, and don't open panes, viewers, or pages.

## Documents

Visuals in files that people keep (wikis, docs, ADRs) follow that repository's
own rules first. For example, the notebook's `AGENTS.md` puts bespoke SVGs in
`wiki/assets/`. Keep a visual in step with the prose it illustrates: a diagram
that lags the text is a stale claim.
