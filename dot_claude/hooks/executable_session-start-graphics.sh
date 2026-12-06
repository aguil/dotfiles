#!/usr/bin/env bash
# Claude Code SessionStart hook: tell the session where its output is shown and
# whether the terminal can display images, so it picks visuals that render.
#
# Claude Code adds a SessionStart hook's stdout to the session context. The
# surface comes from CLAUDE_CODE_ENTRYPOINT: "cli" for the interactive terminal
# UI, "sdk-*" for scripted runs such as `claude -p` (plain text output), and
# anything else for an app or IDE panel. The image protocol comes from
# ~/.local/bin/term-graphics, which needs no tty. A hook must never block a
# session, so anything unexpected prints nothing and exits 0.

set -uo pipefail

entrypoint="${CLAUDE_CODE_ENTRYPOINT:-}"

case "$entrypoint" in
  "" | cli) ;;
  sdk-*)
    printf 'Display surface: scripted run (%s); output is plain text read by a program or log. Keep visuals text-native and do not open panes or viewers.\n' "$entrypoint"
    exit 0
    ;;
  *)
    printf 'Display surface: %s (app or IDE panel, not the terminal UI); terminal image tools such as viz-show do not apply. Rendered Markdown and Mermaid may be available.\n' "$entrypoint"
    exit 0
    ;;
esac

term_graphics="${TERM_GRAPHICS_BIN:-$HOME/.local/bin/term-graphics}"
[ -x "$term_graphics" ] || exit 0
mode="$("$term_graphics" 2>/dev/null)" || exit 0

case "$mode" in
  sixel | sixel-passthrough | kitty | kitty-passthrough)
    note=""
    case "$mode" in
      *-passthrough) note=" Passthrough images vanish when tmux redraws; press r in the viz-show pane to redraw." ;;
    esac
    # viz-show opens a split only inside tmux. Outside it, viz-show draws in
    # place and refuses a non-terminal stdout, which a tool call always has.
    if [ -n "${TMUX:-}" ]; then
      offer="offer \`viz-show <file>\` (\`--block N\` for markdown): it opens a tmux split without taking focus."
    else
      offer="suggest the user run \`viz-show <file>\` (\`--block N\` for markdown) in their own shell; it draws in place and fails from a tool call, where \`viz-show --open <file>\` opens the desktop viewer instead."
    fi
    printf '%s\n' \
      "Display surface: terminal (Claude Code CLI). Inline images: $mode." \
      "Replies render as text: keep visuals text-native (trees, diffs, pseudocode, short Mermaid)." \
      "For an SVG, Mermaid file or a markdown page's mermaid block that reads better rendered, $offer Never write image escape sequences into tool output.$note"
    ;;
  none)
    printf '%s\n' \
      "Display surface: terminal (Claude Code CLI). Inline images: none." \
      "Keep visuals text-native (trees, diffs, pseudocode, short Mermaid). For a rendered view, \`viz-show --open <file>\` opens the desktop viewer."
    ;;
esac
exit 0
