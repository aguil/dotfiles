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

# Render the hint against a fake source dir whose tmux-sixel.sh records its
# arguments and fails --check, then run it.
run_hint_against_stub() {
  local check_status="$1"
  mkdir -p "$WORK/src/linux/wsl"
  cat >"$WORK/src/linux/wsl/tmux-sixel.sh" <<STUB
#!/usr/bin/env bash
echo "\$*" >>"$WORK/calls"
exit $check_status
STUB
  WSL_DISTRO_NAME=test chezmoi execute-template --source "$WORK/src" \
    <"$REPO_ROOT/.chezmoiscripts/run_after_28-wsl-tmux-sixel-hint.sh.tmpl" >"$WORK/hint.sh"
  run bash "$WORK/hint.sh"
}

@test "the apply hint only runs --check and prints the build command" {
  needs_linux_chezmoi
  run_hint_against_stub 1
  [ "$status" -eq 0 ]
  [ "$(cat "$WORK/calls")" = "--check" ]
  [[ "$output" == *"Run: bash $WORK/src/linux/wsl/tmux-sixel.sh"* ]]
  # No command line (comments aside) may build or escalate.
  ! grep -v '^[[:space:]]*#' "$WORK/hint.sh" | grep -Eq 'sudo|--apply'
}

@test "the apply hint is silent when the build is in place" {
  needs_linux_chezmoi
  run_hint_against_stub 0
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}
