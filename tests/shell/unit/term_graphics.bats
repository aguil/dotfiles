#!/usr/bin/env bats

bats_require_minimum_version 1.5.0

setup() {
  REPO_ROOT="$(cd "${BATS_TEST_DIRNAME}/../../.." && pwd -P)"
  SCRIPT="$REPO_ROOT/dot_local/bin/executable_term-graphics"
  TMP_CASE_DIR="$(mktemp -d)"
  MOCK_BIN="$TMP_CASE_DIR/bin"
  mkdir -p "$MOCK_BIN"
  # shellcheck source=tests/shell/helpers/assert.sh
  source "$REPO_ROOT/tests/shell/helpers/assert.sh"
  write_tmux_mock
  write_uname_mock
}

teardown() {
  rm -rf "$TMP_CASE_DIR"
}

# MOCK_DISPLAY: what `tmux display-message -p` prints (termname|features|cell).
# MOCK_PASSTHROUGH: value of allow-passthrough.
write_tmux_mock() {
  cat >"$MOCK_BIN/tmux" <<'EOF'
#!/usr/bin/env bash
case "$1" in
  display-message) printf '%s\n' "${MOCK_DISPLAY:-xterm-256color|RGB|0}" ;;
  show-options) printf '%s\n' "${MOCK_PASSTHROUGH:-off}" ;;
esac
EOF
  chmod +x "$MOCK_BIN/tmux"
}

# MOCK_KERNEL: kernel release string; contains "microsoft" under WSL.
write_uname_mock() {
  cat >"$MOCK_BIN/uname" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "${MOCK_KERNEL:-6.1.0-generic}"
EOF
  chmod +x "$MOCK_BIN/uname"
}

# Run with a clean terminal environment plus the given VAR=value pairs.
run_tg() {
  run env -i PATH="$MOCK_BIN:/usr/bin:/bin" HOME="$TMP_CASE_DIR" "$@" bash "$SCRIPT"
}

@test "override wins over detection" {
  run_tg TERM_GRAPHICS=kitty TERM=dumb
  assert_status 0 "$status"
  [ "$output" = "kitty" ]
}

@test "unknown override is ignored" {
  run_tg TERM_GRAPHICS=bogus TERM=dumb
  [ "$output" = "none" ]
}

@test "Windows Terminal under WSL without tmux is sixel" {
  run_tg TERM=xterm-256color WT_SESSION=abc MOCK_KERNEL=6.18.58.1-microsoft-standard-WSL2
  [ "$output" = "sixel" ]
}

@test "WT_SESSION outside WSL is not trusted" {
  run_tg TERM=xterm-256color WT_SESSION=abc
  [ "$output" = "none" ]
}

@test "kitty-family TERM without tmux is kitty" {
  run_tg TERM=xterm-ghostty
  [ "$output" = "kitty" ]
}

@test "WSL tmux with passthrough and no cell size is sixel-passthrough" {
  run_tg TMUX=/tmp/s,1,0 WT_SESSION=abc MOCK_KERNEL=microsoft-WSL2 \
    MOCK_DISPLAY='xterm-256color|bpaste,RGB,title|0' MOCK_PASSTHROUGH=all
  [ "$output" = "sixel-passthrough" ]
}

@test "tmux sixel feature without a cell size still uses passthrough" {
  run_tg TMUX=/tmp/s,1,0 WT_SESSION=abc MOCK_KERNEL=microsoft-WSL2 \
    MOCK_DISPLAY='xterm-256color|RGB,sixel,title|0' MOCK_PASSTHROUGH=on
  [ "$output" = "sixel-passthrough" ]
}

@test "tmux sixel feature with a cell size is native sixel" {
  run_tg TMUX=/tmp/s,1,0 MOCK_DISPLAY='xterm-256color|RGB,sixel,title|10' MOCK_PASSTHROUGH=off
  [ "$output" = "sixel" ]
}

@test "tmux without passthrough is none" {
  run_tg TMUX=/tmp/s,1,0 WT_SESSION=abc MOCK_KERNEL=microsoft-WSL2 \
    MOCK_DISPLAY='xterm-256color|RGB|0' MOCK_PASSTHROUGH=off
  [ "$output" = "none" ]
}

@test "tmux client on a kitty-family terminal is kitty-passthrough" {
  run_tg TMUX=/tmp/s,1,0 MOCK_DISPLAY='xterm-ghostty|RGB|0' MOCK_PASSTHROUGH=on
  [ "$output" = "kitty-passthrough" ]
}

@test "--explain writes reasons to stderr only" {
  run --separate-stderr env -i PATH="$MOCK_BIN:/usr/bin:/bin" TERM=dumb bash "$SCRIPT" --explain
  [ "$output" = "none" ]
  assert_contains "$stderr" "result: none"
}

@test "unknown argument exits 2" {
  run env -i PATH="$MOCK_BIN:/usr/bin:/bin" bash "$SCRIPT" --nope
  assert_status 2 "$status"
}
