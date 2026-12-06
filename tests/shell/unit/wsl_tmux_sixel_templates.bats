#!/usr/bin/env bats

# The tmux sixel build is WSL-only: on other hosts (macOS keeps Homebrew tmux)
# neither the tmux.conf feature line nor the apply hint may render.

setup() {
  REPO_ROOT="$(cd "${BATS_TEST_DIRNAME}/../../.." && pwd)"
  WORK="$(mktemp -d)"
}

teardown() {
  rm -rf "${WORK:-}"
}

# Render a template from the repo; $1 is "wsl" or "native".
render() {
  local host="$1" template="$2"
  if [ "$host" = wsl ]; then
    WSL_DISTRO_NAME=test chezmoi execute-template --source "$REPO_ROOT" <"$REPO_ROOT/$template"
  else
    env -u WSL_DISTRO_NAME chezmoi execute-template --source "$REPO_ROOT" <"$REPO_ROOT/$template"
  fi
}

needs_linux_chezmoi() {
  command -v chezmoi >/dev/null 2>&1 || skip "chezmoi not installed"
  [ "$(uname -s)" = Linux ] || skip "templates gate on .chezmoi.os == linux"
}

@test "tmux.conf adds the sixel feature under WSL" {
  needs_linux_chezmoi
  run render wsl dot_tmux.conf.tmpl
  [ "$status" -eq 0 ]
  [[ "$output" == *'terminal-features ",xterm-256color:sixel"'* ]]
}

@test "tmux.conf has no sixel feature outside WSL" {
  needs_linux_chezmoi
  run render native dot_tmux.conf.tmpl
  [ "$status" -eq 0 ]
  [[ "$output" != *sixel* ]]
}

@test "the tmux sixel hint renders empty outside WSL" {
  needs_linux_chezmoi
  run render native .chezmoiscripts/run_after_28-wsl-tmux-sixel-hint.sh.tmpl
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}
