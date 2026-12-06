#!/usr/bin/env bats

setup() {
  REPO_ROOT="$(cd "${BATS_TEST_DIRNAME}/../../.." && pwd)"
  SCRIPT="$REPO_ROOT/dot_claude/hooks/executable_session-start-graphics.sh"
  WORK="$(mktemp -d)"
  export TERM_GRAPHICS_BIN="$WORK/term-graphics"
}

teardown() {
  rm -rf "${WORK:-}"
}

# Fake term-graphics that prints $1, or fails when $1 is "fail".
fake_term_graphics() {
  if [ "$1" = fail ]; then
    printf '#!/bin/sh\nexit 1\n' >"$TERM_GRAPHICS_BIN"
  else
    printf '#!/bin/sh\necho %s\n' "$1" >"$TERM_GRAPHICS_BIN"
  fi
  chmod +x "$TERM_GRAPHICS_BIN"
}

@test "sixel terminal in tmux gets the viz-show split guidance" {
  fake_term_graphics sixel
  run env CLAUDE_CODE_ENTRYPOINT=cli TMUX=/tmp/s,1,0 bash "$SCRIPT" </dev/null
  [ "$status" -eq 0 ]
  [[ "$output" == *"Inline images: sixel."* ]]
  [[ "$output" == *"viz-show <file>"* ]]
  [[ "$output" == *"opens a tmux split"* ]]
  [[ "$output" == *"Never write image escape sequences"* ]]
  [[ "$output" != *"vanish"* ]]
}

@test "passthrough mode warns that images vanish on redraw" {
  fake_term_graphics sixel-passthrough
  run env CLAUDE_CODE_ENTRYPOINT=cli TMUX=/tmp/s,1,0 bash "$SCRIPT" </dev/null
  [ "$status" -eq 0 ]
  [[ "$output" == *"Inline images: sixel-passthrough."* ]]
  [[ "$output" == *"vanish"* ]]
}

@test "outside tmux it does not promise a split and steers tool calls to --open" {
  fake_term_graphics kitty
  run env -u TMUX CLAUDE_CODE_ENTRYPOINT=cli bash "$SCRIPT" </dev/null
  [ "$status" -eq 0 ]
  [[ "$output" == *"Inline images: kitty."* ]]
  [[ "$output" != *"tmux split"* ]]
  [[ "$output" == *"in their own shell"* ]]
  [[ "$output" == *"viz-show --open <file>"* ]]
}

@test "no image support points at viz-show --open" {
  fake_term_graphics none
  run env CLAUDE_CODE_ENTRYPOINT=cli bash "$SCRIPT" </dev/null
  [ "$status" -eq 0 ]
  [[ "$output" == *"Inline images: none."* ]]
  [[ "$output" == *"viz-show --open"* ]]
}

@test "an app or IDE surface skips terminal graphics" {
  fake_term_graphics sixel
  run env CLAUDE_CODE_ENTRYPOINT=claude-vscode bash "$SCRIPT" </dev/null
  [ "$status" -eq 0 ]
  [[ "$output" == *"Display surface: claude-vscode (app or IDE panel"* ]]
  [[ "$output" != *"viz-show <file>"* ]]
}

@test "a scripted run (claude -p) is plain text with no panes" {
  fake_term_graphics sixel
  run env CLAUDE_CODE_ENTRYPOINT=sdk-cli bash "$SCRIPT" </dev/null
  [ "$status" -eq 0 ]
  [[ "$output" == *"Display surface: scripted run (sdk-cli)"* ]]
  [[ "$output" == *"do not open panes or viewers"* ]]
  [[ "$output" != *"viz-show"* ]]
}

@test "a missing term-graphics prints nothing and succeeds" {
  run env CLAUDE_CODE_ENTRYPOINT=cli bash "$SCRIPT" </dev/null
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "a failing term-graphics prints nothing and succeeds" {
  fake_term_graphics fail
  run env CLAUDE_CODE_ENTRYPOINT=cli bash "$SCRIPT" </dev/null
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "an unknown mode prints nothing" {
  fake_term_graphics bogus
  run env CLAUDE_CODE_ENTRYPOINT=cli bash "$SCRIPT" </dev/null
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}
