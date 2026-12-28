# Agent CLI context statusline

Shared context-usage meter for **Cursor CLI** (`cursor-agent` / `agent`) and
**Claude Code**. Warns at yellow/red thresholds so you can compact deliberately
instead of waiting for auto-summarize / auto-compact.

## Behavior

Both CLIs run `~/.local/bin/ai-statusline` as a `statusLine` command. On each UI
update it reads session JSON from stdin and prints a colored bar:

| `context_window_size`  | Yellow | Red | Hint command          |
| ---------------------- | ------ | --- | --------------------- |
| &lt; 500k (200K-class) | 65%    | 85% | `/summarize` (Cursor) |
| ≥ 500k (1M-class)      | 20%    | 65% | `/compact` (Claude)   |

Agent detection: Claude payloads include `cost`, `rate_limits`, and/or
`exceeds_200k_tokens`; otherwise Cursor is assumed.

On an **upward** level change (green→yellow, yellow→red) the statusline rings
BEL once per level per session. Usage dropping back below yellow clears the
latch.

Session breadcrumbs live under
`${XDG_CACHE_HOME:-~/.cache}/ai-context-alerts/<session_id>.json`, and exist
**only while a session is yellow or red**. Green writes nothing and deletes any
existing file, so a missing breadcrumb is the normal green state rather than a
broken cache — the Stop hook short-circuits on it. While yellow or red, a
refresh that changes neither the level nor the whole-percent usage skips the
rewrite, so the file's mtime can lag the statusline by design.

### Claude Code Stop hook

`~/.claude/hooks/context-threshold-stop.sh` runs on `Stop`. When the breadcrumb
shows yellow/red and that level has not yet been stop-notified, it returns:

- `systemMessage` — user-visible nudge in the Claude UI
- `terminalSequence` — OSC 777 desktop notify + BEL

Cursor CLI cannot mirror this today: interactive `cursor-agent` only fires shell
hooks, and IDE `stop` only supports `followup_message` (auto-submits a prompt),
not a passive user alert. Cursor relies on the statusline + BEL.

### Claude Code SessionStart hook

`~/.claude/hooks/session-start-graphics.sh` runs on `SessionStart` and prints a
few lines that Claude Code adds to the session context: the display surface
(from `CLAUDE_CODE_ENTRYPOINT`) and the image protocol `term-graphics` reports.
In a terminal with image support it points the agent at `viz-show <file>` for
SVG and Mermaid that read better rendered, and tells it never to write image
escapes into tool output. Inside tmux, `viz-show` opens a split, so the agent
can run it. Outside tmux, `viz-show` draws in place and fails from a tool call,
so the agent asks the user to run it or uses `viz-show --open`. Without image
support it suggests `viz-show --open`. It prints nothing if `term-graphics` is
missing or fails, so it never blocks a session.

## Source → applied

| Source                                                  | Target                                                                                     |
| ------------------------------------------------------- | ------------------------------------------------------------------------------------------ |
| `dot_local/bin/executable_ai-statusline`                | `~/.local/bin/ai-statusline`                                                               |
| `dot_local/bin/lib/ai-context-thresholds.sh`            | `~/.local/bin/lib/ai-context-thresholds.sh`                                                |
| `dot_claude/modify_settings.json`                       | merges `outputStyle`, `statusLine`, `SessionStart` + `Stop` into `~/.claude/settings.json` |
| `dot_claude/output-styles/neon-terse.md`                | `~/.claude/output-styles/neon-terse.md`                                                    |
| `dot_claude/output-styles/neon-terse-visual.md`         | `~/.claude/output-styles/neon-terse-visual.md`                                             |
| `dot_claude/hooks/executable_context-threshold-stop.sh` | `~/.claude/hooks/context-threshold-stop.sh`                                                |
| `dot_claude/hooks/executable_session-start-graphics.sh` | `~/.claude/hooks/session-start-graphics.sh`                                                |
| `.chezmoiscripts/run_after_25-cursor-statusline.sh`     | merges `statusLine` into `~/.cursor/cli-config.json`                                       |

Neither config is fully managed. `cli-config.json` keeps model/auth/state local
and the run-after only sets the `statusLine` object. `settings.json` is a
chezmoi `modify_` script: it receives the current file on stdin and rewrites
only `outputStyle`, `statusLine`, and this repo's `SessionStart` and `Stop`
hooks, so `theme`, `permissions`, MCP servers, and any other hooks you add
locally are preserved. `outputStyle` is set on every apply, replacing any style
picked locally with `/output-style`. It comes from `[data.claude] outputStyle`
in `chezmoi.toml` and defaults to `neon-terse-visual`, which is `neon-terse`
plus a Visuals section that follows `~/.agents/rules/visuals.md`. To switch
back, set `outputStyle = "neon-terse"` there (or export
`CHEZMOI_CLAUDE_OUTPUT_STYLE=neon-terse` before `chezmoi init`) and apply
`~/.claude/settings.json`. `chezmoi init` keeps the value. Because it is a
managed target, `chezmoi diff ~/.claude/settings.json` still previews changes.

The `Stop` entry is matched by command, so repeated applies rewrite it in place
instead of stacking duplicates. If `jq` is missing, or the file is not valid
JSON, the script passes the content through untouched rather than replacing it.

## Overrides

```bash
export AI_CTX_YELLOW=50
export AI_CTX_RED=80
```

Both must be set, and both must be plain integers, to override the window-size
defaults. A missing or non-integer value falls back to the window defaults.

## Apply and reload

```bash
chezmoi apply ~/.local/bin/ai-statusline \
  ~/.local/bin/lib/ai-context-thresholds.sh \
  ~/.claude/settings.json \
  ~/.claude/output-styles/neon-terse.md \
  ~/.claude/output-styles/neon-terse-visual.md \
  ~/.claude/hooks/context-threshold-stop.sh \
  ~/.claude/hooks/session-start-graphics.sh
# run_after_25 merges Cursor statusLine on full apply; or run it once:
bash ~/.local/share/chezmoi/.chezmoiscripts/run_after_25-cursor-statusline.sh
```

Restart the Cursor CLI / Claude Code session (or start a new one) so
`statusLine` / hooks reload. See `docs/agent-live-systems.md` for general
apply/reload hygiene.

## Smoke test

```bash
echo '{"session_id":"probe","model":{"display_name":"Test"},"context_window":{"used_percentage":70,"context_window_size":200000}}' \
  | ~/.local/bin/ai-statusline

echo '{"session_id":"probe","model":{"display_name":"Opus"},"context_window":{"used_percentage":25,"context_window_size":1000000},"cost":{}}' \
  | ~/.local/bin/ai-statusline
```

Expect yellow hints at those percentages, with `/summarize` vs `/compact`
respectively. Clean up with `rm -f ~/.cache/ai-context-alerts/probe.json`.
