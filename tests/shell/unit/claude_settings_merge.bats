#!/usr/bin/env bats

# Merge shared Claude settings without dropping local hooks or preferences.

setup() {
  REPO_ROOT="$(cd "${BATS_TEST_DIRNAME}/../../.." && pwd)"
  TEMPLATE="$REPO_ROOT/dot_claude/modify_settings.json"
  command -v chezmoi >/dev/null 2>&1 || skip "chezmoi not installed"
  command -v jq >/dev/null 2>&1 || skip "jq not installed"
}

# Render the modify template with $1 as the current settings.json. Extra
# arguments (such as --override-data) go to chezmoi.
merge() {
  local settings="$1"
  shift
  printf '%s' "$settings" |
    HOME=/home/test chezmoi execute-template --source "$REPO_ROOT" "$@" --with-stdin "$(cat "$TEMPLATE")"
}

@test "Claude keeps at least six months of transcripts on every platform" {
  for os in darwin windows linux; do
    run merge '' --override-data "{\"chezmoi\":{\"os\":\"$os\"}}"
    [ "$status" -eq 0 ]
    jq -e '.cleanupPeriodDays == 185' <<<"$output"
  done
}

@test "raise short retention periods without shortening longer ones" {
  run merge '{"cleanupPeriodDays":30}'
  [ "$status" -eq 0 ]
  jq -e '.cleanupPeriodDays == 185' <<<"$output"

  run merge '{"cleanupPeriodDays":365}'
  [ "$status" -eq 0 ]
  jq -e '.cleanupPeriodDays == 365' <<<"$output"
}

@test "SessionStart gains the graphics hook and keeps existing hooks" {
  run merge '{"theme":"dark","hooks":{"SessionStart":[{"hooks":[{"type":"command","command":"/opt/work-event.sh"}]}]}}'
  [ "$status" -eq 0 ]
  [ "$(jq -r '.theme' <<<"$output")" = dark ]
  [ "$(jq -r '[.hooks.SessionStart[].hooks[].command] | join(" ")' <<<"$output")" = \
    "/opt/work-event.sh /home/test/.claude/hooks/session-start-graphics.sh /home/test/.claude/hooks/agent-worktree.sh guard" ]
}

@test "re-applying does not stack a second graphics hook" {
  first="$(merge '{}')"
  run merge "$first"
  [ "$status" -eq 0 ]
  [ "$(jq '[.hooks.SessionStart[].hooks[] | select(.command | endswith("session-start-graphics.sh"))] | length' <<<"$output")" -eq 1 ]
}

@test "worktree hooks are registered once" {
  mine='{"hooks":{"WorktreeCreate":[{"hooks":[{"type":"command","command":"/opt/mine.sh"}]}],"Notification":[{"hooks":[{"type":"command","command":"/opt/bell.sh"}]}]}}'
  for os in linux darwin; do
    once="$(merge "$mine" --override-data "{\"chezmoi\":{\"os\":\"$os\"}}")"
    run merge "$once" --override-data "{\"chezmoi\":{\"os\":\"$os\"}}"
    [ "$status" -eq 0 ]
    [ "$output" = "$once" ]
    [ "$(jq -r '[.hooks.WorktreeCreate[].hooks[].command] | join(",")' <<<"$output")" = \
      "/opt/mine.sh,/home/test/.claude/hooks/agent-worktree.sh create" ]
    [ "$(jq -r '[.hooks.WorktreeRemove[].hooks[].command] | join(",")' <<<"$output")" = \
      "/home/test/.claude/hooks/agent-worktree.sh remove" ]
    [ "$(jq -r '.hooks.Notification[0].hooks[0].command' <<<"$output")" = /opt/bell.sh ]
  done
  # The commands name a script this repository installs.
  [ -f "$REPO_ROOT/dot_claude/hooks/executable_agent-worktree.sh" ]
}

@test "worktree hooks are not registered on Windows" {
  run merge '{}' --override-data '{"chezmoi":{"os":"windows"}}'
  [ "$status" -eq 0 ]
  [ "$(jq '.hooks | has("WorktreeCreate") or has("WorktreeRemove")' <<<"$output")" = false ]
  # The other hooks still are, so the template did run.
  [ "$(jq '.hooks | has("SessionStart")' <<<"$output")" = true ]
}

@test "guard hook is registered once, waits, and has no matcher" {
  mine='{"hooks":{"SessionStart":[{"matcher":"startup","hooks":[{"type":"command","command":"/opt/work-event.sh","async":true}]}]}}'
  guard=/home/test/.claude/hooks/agent-worktree.sh\ guard
  for os in linux darwin; do
    once="$(merge "$mine" --override-data "{\"chezmoi\":{\"os\":\"$os\"}}")"
    run merge "$once" --override-data "{\"chezmoi\":{\"os\":\"$os\"}}"
    [ "$status" -eq 0 ]
    [ "$output" = "$once" ]
    # The whole entry: no matcher, so every way a session starts, and no async,
    # so the session's first command waits for it.
    [ "$(jq -c --arg c "$guard" '[.hooks.SessionStart[] | select(any(.hooks[]; .command == $c))]' <<<"$output")" = \
      "[{\"hooks\":[{\"command\":\"$guard\",\"type\":\"command\"}]}]" ]
    [ "$(jq -c '.hooks.SessionStart[0]' <<<"$output")" = "$(jq -cS '.hooks.SessionStart[0]' <<<"$mine")" ]
  done
}

@test "guard hook is not registered on Windows" {
  run merge '{}' --override-data '{"chezmoi":{"os":"windows"}}'
  [ "$status" -eq 0 ]
  [ "$(jq -r '[.hooks[][].hooks[].command | select(contains("agent-worktree"))] | length' <<<"$output")" -eq 0 ]
  # The other SessionStart hook still is, so the template did run.
  [ "$(jq '.hooks.SessionStart | length' <<<"$output")" -eq 1 ]
}
