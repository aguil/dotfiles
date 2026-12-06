#!/usr/bin/env bats

# dot_claude/modify_settings.json owns a few hooks in ~/.claude/settings.json.
# It must add them without dropping the operator's own hooks or settings.

setup() {
  REPO_ROOT="$(cd "${BATS_TEST_DIRNAME}/../../.." && pwd)"
  TEMPLATE="$REPO_ROOT/dot_claude/modify_settings.json"
  command -v chezmoi >/dev/null 2>&1 || skip "chezmoi not installed"
  command -v jq >/dev/null 2>&1 || skip "jq not installed"
}

# Render the modify template with $1 as the current settings.json.
merge() {
  printf '%s' "$1" |
    HOME=/home/test chezmoi execute-template --source "$REPO_ROOT" --with-stdin "$(cat "$TEMPLATE")"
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
