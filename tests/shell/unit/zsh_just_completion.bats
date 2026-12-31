#!/usr/bin/env bats

# The zsh precmd hook that keeps the `just` completion wrapper registered, on a
# machine where `just` is missing at startup, as on a new Mac mid-bootstrap.

setup() {
  command -v zsh >/dev/null 2>&1 || skip "zsh not installed"
  REPO_ROOT="$(cd "${BATS_TEST_DIRNAME}/../../.." && pwd)"
  TEST_HOME="$(mktemp -d)"
  mkdir -p "$TEST_HOME/bin" "$TEST_HOME/just-bin"
  printf '#!/bin/sh\nprintf "%%s\\n" "%s"\n' "$REPO_ROOT" >"$TEST_HOME/bin/chezmoi"
  printf '#!/bin/sh\n' >"$TEST_HOME/just-bin/just"
  chmod +x "$TEST_HOME/bin/chezmoi" "$TEST_HOME/just-bin/just"
  sed -n '/^if .*_CHEZ_JUST_PROJ_ZSH_PRECMD_INIT/,/^fi$/p' \
    "$REPO_ROOT/dot_zshrc.tmpl" >"$TEST_HOME/hook.zsh"
  [ -s "$TEST_HOME/hook.zsh" ]
}

teardown() {
  [ -z "${TEST_HOME:-}" ] || rm -rf "$TEST_HOME"
}

run_zsh() {
  run env -i HOME="$TEST_HOME" TERM=dumb JUST_BIN="$TEST_HOME/just-bin" \
    PATH="$TEST_HOME/bin:/usr/bin:/bin" "$(command -v zsh)" -f -c "$1"
}

@test "prompt hook is silent while just is missing" {
  run_zsh 'command -v just && exit 9
    source "$HOME/hook.zsh"
    _chez_reassert_just_proj_completion_zsh'

  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "prompt hook registers completion when just appears after startup" {
  run_zsh 'source "$HOME/hook.zsh"
    PATH="$JUST_BIN:$PATH"
    _chez_reassert_just_proj_completion_zsh
    complete -p just'

  [ "$status" -eq 0 ]
  [[ "$output" != *"command not found"* ]]
  [[ "$output" == *"_just_with_proj_dynamic"* ]]
}
