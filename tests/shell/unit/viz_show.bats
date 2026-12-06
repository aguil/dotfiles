#!/usr/bin/env bats

setup() {
  REPO_ROOT="$(cd "${BATS_TEST_DIRNAME}/../../.." && pwd -P)"
  SCRIPT="$REPO_ROOT/dot_local/bin/executable_viz-show"
  TMP_CASE_DIR="$(mktemp -d)"
  MOCK_BIN="$TMP_CASE_DIR/bin"
  mkdir -p "$MOCK_BIN"
  export XDG_CACHE_HOME="$TMP_CASE_DIR/cache"
  export MOCK_CALLS="$TMP_CASE_DIR/calls"
  # shellcheck source=tests/shell/helpers/assert.sh
  source "$REPO_ROOT/tests/shell/helpers/assert.sh"
  write_mmdc_mock
}

teardown() {
  rm -rf "$TMP_CASE_DIR"
}

# Records its arguments and copies the mermaid input to the -o path, so tests
# can check which block was extracted.
write_mmdc_mock() {
  cat >"$MOCK_BIN/mmdc" <<'EOF'
#!/usr/bin/env bash
in="" out=""
while [ $# -gt 0 ]; do
  case "$1" in
    -i) in="$2"; shift ;;
    -o) out="$2"; shift ;;
  esac
  shift
done
echo "mmdc $in" >>"$MOCK_CALLS"
# MOCK_MMDC_FAIL: exit 1 without output, like a Mermaid syntax error.
[ -z "${MOCK_MMDC_FAIL:-}" ] || exit 1
cp "$in" "$out"
EOF
  chmod +x "$MOCK_BIN/mmdc"
}

write_markdown() {
  cat >"$TMP_CASE_DIR/page.md" <<'EOF'
# Page

```mermaid
flowchart TD
  A["first"] --> B
```

text

```mermaid
flowchart TD
  C["second"] --> D
```
EOF
}

@test "tmux_wrap matches the passthrough format" {
  run bash -c "source <(sed -n '/^tmux_wrap()/,/^}/p' '$SCRIPT'); printf 'a\033Pq#0\033\\\\' | tmux_wrap | od -An -tx1 | tr -d ' \\n'"
  assert_status 0 "$status"
  # ESC P tmux; a ESC ESC P q # 0 ESC ESC \ ESC \
  [ "$output" = "1b50746d75783b611b1b507123301b1b5c1b5c" ]
}

@test "--png returns a raster file unchanged" {
  touch "$TMP_CASE_DIR/pic.PNG"
  run bash "$SCRIPT" --png "$TMP_CASE_DIR/pic.PNG"
  assert_status 0 "$status"
  [ "$output" = "$TMP_CASE_DIR/pic.PNG" ]
}

@test "--png renders the requested mermaid block of a markdown file" {
  write_markdown
  run env PATH="$MOCK_BIN:$PATH" bash "$SCRIPT" --png --block 2 "$TMP_CASE_DIR/page.md"
  assert_status 0 "$status"
  assert_contains "$(cat "$output")" 'C["second"]'
  assert_not_contains "$(cat "$output")" 'first'
}

@test "a cached mermaid render is reused" {
  write_markdown
  PATH="$MOCK_BIN:$PATH" bash "$SCRIPT" --png "$TMP_CASE_DIR/page.md" >/dev/null
  PATH="$MOCK_BIN:$PATH" bash "$SCRIPT" --png "$TMP_CASE_DIR/page.md" >/dev/null
  [ "$(wc -l <"$MOCK_CALLS")" -eq 1 ]
  [ -z "$(find "$XDG_CACHE_HOME/viz-show" -name 'block.*')" ]
}

@test "missing mermaid block fails" {
  write_markdown
  run env PATH="$MOCK_BIN:$PATH" bash "$SCRIPT" --png --block 3 "$TMP_CASE_DIR/page.md"
  assert_status 1 "$status"
  assert_contains "$output" "no mermaid block #3"
}

@test "unsupported extension fails" {
  touch "$TMP_CASE_DIR/notes.txt"
  run bash "$SCRIPT" --png "$TMP_CASE_DIR/notes.txt"
  assert_status 1 "$status"
  assert_contains "$output" "unsupported file type: .txt"
}

@test "--here refuses a non-terminal stdout before rendering" {
  write_markdown
  run env PATH="$MOCK_BIN:$PATH" bash "$SCRIPT" --here "$TMP_CASE_DIR/page.md"
  assert_status 1 "$status"
  assert_contains "$output" "drawing here needs a terminal"
  [ ! -e "$MOCK_CALLS" ]
}

@test "--block must be a positive number" {
  write_markdown
  run bash "$SCRIPT" --png --block 0 "$TMP_CASE_DIR/page.md"
  assert_status 1 "$status"
  assert_contains "$output" "positive number"
}

@test "inside tmux it draws in a split that does not take focus" {
  printf '#!/usr/bin/env bash\necho "$*" >>"$MOCK_CALLS"\necho %%9\n' >"$MOCK_BIN/tmux"
  printf '#!/bin/sh\n' >"$MOCK_BIN/img2sixel"
  chmod +x "$MOCK_BIN/tmux" "$MOCK_BIN/img2sixel"
  touch "$TMP_CASE_DIR/pic.png"
  run env PATH="$MOCK_BIN:$PATH" TMUX=/tmp/s,1,0 TERM_GRAPHICS=sixel bash "$SCRIPT" "$TMP_CASE_DIR/pic.png"
  assert_status 0 "$status"
  assert_contains "$output" "tmux pane %9"
  assert_contains "$(cat "$MOCK_CALLS")" "split-window -d "
  assert_contains "$(cat "$MOCK_CALLS")" "TERM_GRAPHICS=sixel"
}

@test "outside tmux it refuses a non-terminal stdout before rendering" {
  write_markdown
  run env -u TMUX PATH="$MOCK_BIN:$PATH" TERM_GRAPHICS=sixel bash "$SCRIPT" "$TMP_CASE_DIR/page.md"
  assert_status 1 "$status"
  assert_contains "$output" "drawing here needs a terminal"
  [ ! -e "$MOCK_CALLS" ]
}

@test "a failed Mermaid render exits non-zero and caches nothing" {
  printf 'flowchart TD\n  A -->\n' >"$TMP_CASE_DIR/bad.mmd"
  run env PATH="$MOCK_BIN:$PATH" MOCK_MMDC_FAIL=1 bash "$SCRIPT" --png "$TMP_CASE_DIR/bad.mmd"
  assert_status 1 "$status"
  assert_contains "$output" "could not render"
  [ -z "$(find "$XDG_CACHE_HOME/viz-show" -name '*.png')" ]
}

@test "a failed render of a markdown block exits non-zero" {
  write_markdown
  run env PATH="$MOCK_BIN:$PATH" MOCK_MMDC_FAIL=1 bash "$SCRIPT" --png "$TMP_CASE_DIR/page.md"
  assert_status 1 "$status"
  assert_contains "$output" "could not render"
  [ -z "$(find "$XDG_CACHE_HOME/viz-show" -type f)" ]
}
