#!/usr/bin/env bats

# dot_claude/modify_settings.json owns a few hooks in ~/.claude/settings.json.
# It must add them without dropping the operator's own hooks or settings.

setup() {
  REPO_ROOT="$(cd "${BATS_TEST_DIRNAME}/../../.." && pwd)"
  TEMPLATE="$REPO_ROOT/dot_claude/modify_settings.json"
  command -v chezmoi >/dev/null 2>&1 || skip "chezmoi not installed"
  command -v jq >/dev/null 2>&1 || skip "jq not installed"
}

# Render the modify template with $1 as the current settings.json. An empty
# config keeps the operator's own [data] out of the result; extra arguments
# (such as --override-data) go to chezmoi.
merge() {
  local settings="$1"
  shift
  : >"$BATS_TEST_TMPDIR/chezmoi.toml"
  printf '%s' "$settings" |
    HOME=/home/test chezmoi execute-template --config "$BATS_TEST_TMPDIR/chezmoi.toml" \
      --source "$REPO_ROOT" "$@" --with-stdin "$(cat "$TEMPLATE")"
}

@test "SessionStart gains the graphics hook and keeps existing hooks" {
  run merge '{"theme":"dark","hooks":{"SessionStart":[{"hooks":[{"type":"command","command":"/opt/work-event.sh"}]}]}}'
  [ "$status" -eq 0 ]
  [ "$(jq -r '.theme' <<<"$output")" = dark ]
  [ "$(jq -r '[.hooks.SessionStart[].hooks[].command] | join(" ")' <<<"$output")" = \
    "/opt/work-event.sh /home/test/.claude/hooks/session-start-graphics.sh" ]
}

@test "re-applying does not stack a second graphics hook" {
  first="$(merge '{}')"
  run merge "$first"
  [ "$status" -eq 0 ]
  [ "$(jq '[.hooks.SessionStart[].hooks[] | select(.command | endswith("session-start-graphics.sh"))] | length' <<<"$output")" -eq 1 ]
}

@test "outputStyle defaults to neon-terse-visual" {
  run merge '{"outputStyle":"neon-terse"}'
  [ "$status" -eq 0 ]
  [ "$(jq -r '.outputStyle' <<<"$output")" = neon-terse-visual ]
}

@test "claude.outputStyle data switches back to neon-terse" {
  run merge '{"outputStyle":"neon-terse-visual"}' --override-data '{"claude":{"outputStyle":"neon-terse"}}'
  [ "$status" -eq 0 ]
  [ "$(jq -r '.outputStyle' <<<"$output")" = neon-terse ]
}

@test "both output styles ship and differ only by name, description, and Visuals" {
  styles="$REPO_ROOT/dot_claude/output-styles"
  grep -qx 'name: neon-terse' "$styles/neon-terse.md"
  grep -qx 'name: neon-terse-visual' "$styles/neon-terse-visual.md"
  run grep -c '^## Visuals' "$styles/neon-terse.md"
  [ "$output" = 0 ]
  # Past the front matter and before the Visuals section, the bodies match.
  body() { awk 'f >= 2 && /^## Visuals/ { exit } f >= 2 { print } /^---$/ { f++ }' "$1"; }
  diff <(body "$styles/neon-terse.md") <(body "$styles/neon-terse-visual.md" | sed '$d')
}
