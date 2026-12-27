#!/usr/bin/env bats

bats_require_minimum_version 1.5.0

setup() {
  REPO_ROOT="$(cd "${BATS_TEST_DIRNAME}/../../.." && pwd)"
  TEST_HOME="$(mktemp -d)"
  STUB_BIN="$TEST_HOME/bin"
  SOURCE_DIR="$TEST_HOME/source"
  PERSONAL_REPO="$TEST_HOME/dev/repos/github.com/owner/project"
  WRAPPER="$TEST_HOME/02-gh-wrapper.sh"

  mkdir -p "$STUB_BIN" "$SOURCE_DIR" "$PERSONAL_REPO"
  # GH_WRAPPER_TEMPLATE runs these tests against another version of the wrapper.
  sed -e 's/{{ .git.personal.githubUser }}/owner/' \
    -e "s|{{ .chezmoi.sourceDir }}|$SOURCE_DIR|" \
    "${GH_WRAPPER_TEMPLATE:-$REPO_ROOT/dot_config/chezmoi/profile.d/02-gh-wrapper.sh.tmpl}" \
    >"$WRAPPER"
  if grep -F '{{' "$WRAPPER"; then
    echo "setup does not fill in this template value" >&2
    return 1
  fi

  # gh reports the config dir and host it was called with.
  cat >"$STUB_BIN/gh" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$GH_CONFIG_DIR" "$GH_HOST"
EOF
  cat >"$STUB_BIN/chezmoi" <<EOF
#!/usr/bin/env bash
echo called >>"$TEST_HOME/chezmoi-calls"
printf '%s\n' "$SOURCE_DIR"
EOF
  # ssh -G resolves the github-alias host to ssh.github.com.
  cat >"$STUB_BIN/ssh" <<'EOF'
#!/usr/bin/env bash
[ "$1" = "-G" ] || exit 1
case "$2" in
  github-alias) printf 'hostname ssh.github.com\n' ;;
  *) printf 'hostname %s\n' "$2" ;;
esac
EOF
  chmod +x "$STUB_BIN/gh" "$STUB_BIN/chezmoi" "$STUB_BIN/ssh"

  git -C "$SOURCE_DIR" init -q
}

teardown() {
  rm -rf "$TEST_HOME"
}

# Runs a command as a work-profile shell would: the default config dir is the
# work account. GH_HOST is preset, to show which routes change it.
run_in_work_env() {
  run --separate-stderr env -i HOME="$TEST_HOME" PATH="$STUB_BIN:/usr/bin:/bin" \
    GH_CONFIG_DIR="$TEST_HOME/.config/gh" \
    CHEZMOI_GH_CONFIG_DIR="$TEST_HOME/.config/gh" \
    GH_HOST=preset.example \
    "$@"
}

# Sources the whole wrapper file, then runs gh.
run_gh_in() {
  local dir="$1"
  shift
  run_in_work_env "$@" bash -c "cd \"$dir\" && source \"$WRAPPER\" && gh api user"
}

# Same, in the zsh on PATH.
run_gh_in_zsh() {
  local dir="$1"
  shift
  run_in_work_env "$@" "$(command -v zsh)" -f -c \
    "cd \"$dir\" && source \"$WRAPPER\" && gh api user"
}

# Runs one function from the wrapper in a second bash that inherits it and no
# other function, as an agent shell can. Exits 90 if the shell has another
# function before the call, and 91 if the call leaves one behind.
run_alone_in() {
  local dir="$1"
  shift
  # shellcheck disable=SC2016
  run_in_work_env WRAPPER="$WRAPPER" ALONE="$1" bash -c '
    source "$WRAPPER" && export -f "$ALONE" && cd "$1" && shift && exec bash -c "$0" bash "$@"
  ' '
    [ "$(compgen -A function)" = "$ALONE" ] || exit 90
    "$@" || exit
    [ "$(compgen -A function)" = "$ALONE" ] || exit 91
  ' "$dir" "$@"
}

# Checks that gh ran once with this config dir and host, and printed no error.
assert_route() {
  local expected
  expected="$(printf '%s\n' "$1" "$2")"
  if [ "$status" -ne 0 ] || [ -n "$stderr" ] || [ "$output" != "$expected" ]; then
    printf 'status: %s\nexpected:\n%s\noutput:\n%s\nstderr:\n%s\n' \
      "$status" "$expected" "$output" "$stderr" >&2
    return 1
  fi
}

add_work_route() {
  mkdir -p "$TEST_HOME/.config/chezmoi/gh-routes.d"
  printf 'gh_route "%s" "%s"\n' "$1" "$TEST_HOME/.config/gh-work" \
    >"$TEST_HOME/.config/chezmoi/gh-routes.d/work.sh"
}

@test "chezmoi source with an SSH alias origin uses the personal config" {
  git -C "$SOURCE_DIR" remote add origin git@github-alias:owner/dotfiles.git

  run_gh_in "$SOURCE_DIR"
  assert_route "$TEST_HOME/.config/gh-personal" github.com
}

@test "chezmoi source with an HTTPS GitHub origin uses the personal config" {
  git -C "$SOURCE_DIR" remote add origin https://github.com/owner/dotfiles.git

  run_gh_in "$SOURCE_DIR"
  assert_route "$TEST_HOME/.config/gh-personal" github.com
}

@test "chezmoi source on another forge keeps the default config" {
  git -C "$SOURCE_DIR" remote add origin git@codeberg.org:owner/dotfiles.git

  run_gh_in "$SOURCE_DIR"
  assert_route "$TEST_HOME/.config/gh" preset.example
}

@test "personal repo tree uses the personal config" {
  run_gh_in "$PERSONAL_REPO"
  assert_route "$TEST_HOME/.config/gh-personal" github.com
}

@test "CHEZMOI_GH_PERSONAL_CONFIG_DIR overrides the personal config" {
  git -C "$SOURCE_DIR" remote add origin git@github-alias:owner/dotfiles.git

  run_gh_in "$SOURCE_DIR" CHEZMOI_GH_PERSONAL_CONFIG_DIR="$TEST_HOME/custom"
  assert_route "$TEST_HOME/custom" github.com
}

@test "gh-routes.d routes win over the personal routes" {
  git -C "$SOURCE_DIR" remote add origin git@github-alias:owner/dotfiles.git
  add_work_route "$SOURCE_DIR"

  run_gh_in "$SOURCE_DIR"
  assert_route "$TEST_HOME/.config/gh-work" preset.example
}

@test "gh without helpers prints no error" {
  local dir
  git -C "$SOURCE_DIR" remote add origin git@github-alias:owner/dotfiles.git

  for dir in "$PERSONAL_REPO" "$SOURCE_DIR" "$TEST_HOME"; do
    run_alone_in "$dir" gh api user
    [ "$stderr" = "" ]
    [ "$status" -eq 0 ]
    [ "${#lines[@]}" -eq 2 ]
  done
}

@test "gh without helpers uses the personal config in the personal repo tree" {
  run_alone_in "$PERSONAL_REPO" gh api user
  assert_route "$TEST_HOME/.config/gh-personal" github.com
}

@test "gh without helpers uses the personal config in a GitHub chezmoi source" {
  git -C "$SOURCE_DIR" remote add origin git@github-alias:owner/dotfiles.git

  run_alone_in "$SOURCE_DIR" gh api user
  assert_route "$TEST_HOME/.config/gh-personal" github.com
}

@test "gh without helpers uses a gh-routes.d route" {
  mkdir -p "$TEST_HOME/overlay/sub"
  add_work_route "$TEST_HOME/overlay"

  run_alone_in "$TEST_HOME/overlay/sub" gh api user
  assert_route "$TEST_HOME/.config/gh-work" preset.example
}

@test "gh without helpers keeps the default config elsewhere" {
  run_alone_in "$TEST_HOME" gh api user
  assert_route "$TEST_HOME/.config/gh" preset.example
}

@test "gh does not call chezmoi" {
  local dir
  git -C "$SOURCE_DIR" remote add origin git@github-alias:owner/dotfiles.git

  for dir in "$PERSONAL_REPO" "$SOURCE_DIR" "$TEST_HOME"; do
    run_gh_in "$dir"
    [ "$status" -eq 0 ]
    [ ! -e "$TEST_HOME/chezmoi-calls" ]
  done
}

@test "gh passes on its arguments and exit status" {
  local dir
  cat >"$STUB_BIN/gh" <<'EOF'
#!/usr/bin/env bash
printf '<%s>\n' "$@"
exit 4
EOF
  mkdir -p "$TEST_HOME/overlay"
  add_work_route "$TEST_HOME/overlay"

  for dir in "$PERSONAL_REPO" "$TEST_HOME/overlay" "$TEST_HOME"; do
    run_alone_in "$dir" gh "a  b" "" '*'
    [ "$status" -eq 4 ]
    [ "$output" = "$(printf '<%s>\n' "a  b" "" '*')" ]
  done
}

@test "ghpersonalauth without helpers uses the personal config" {
  cat >"$STUB_BIN/gh" <<'EOF'
#!/usr/bin/env bash
printf '%s|%s\n' "$GH_CONFIG_DIR" "$*"
EOF

  run_alone_in "$TEST_HOME" ghpersonalauth --web
  [ "$status" -eq 0 ]
  [ -z "$stderr" ]
  [ "${lines[0]}" = "$TEST_HOME/.config/gh-personal|auth login -h github.com -p ssh --web" ]
  [ "${lines[1]}" = "$TEST_HOME/.config/gh-personal|auth status -h github.com" ]
  [ -d "$TEST_HOME/.config/gh-personal" ]
}

@test "gh in zsh without route files" {
  command -v zsh >/dev/null 2>&1 || skip "zsh not installed"

  run_gh_in_zsh "$PERSONAL_REPO"
  assert_route "$TEST_HOME/.config/gh-personal" github.com
  run_gh_in_zsh "$TEST_HOME"
  assert_route "$TEST_HOME/.config/gh" preset.example

  git -C "$SOURCE_DIR" remote add origin git@github-alias:owner/dotfiles.git
  run_gh_in_zsh "$SOURCE_DIR"
  assert_route "$TEST_HOME/.config/gh-personal" github.com
  run_gh_in_zsh "$SOURCE_DIR" CHEZMOI_GH_PERSONAL_CONFIG_DIR="$TEST_HOME/custom"
  assert_route "$TEST_HOME/custom" github.com

  git -C "$SOURCE_DIR" remote set-url origin https://github.com/owner/dotfiles.git
  run_gh_in_zsh "$SOURCE_DIR"
  assert_route "$TEST_HOME/.config/gh-personal" github.com

  git -C "$SOURCE_DIR" remote set-url origin git@codeberg.org:owner/dotfiles.git
  run_gh_in_zsh "$SOURCE_DIR"
  assert_route "$TEST_HOME/.config/gh" preset.example
}

@test "gh in zsh uses a gh-routes.d route" {
  command -v zsh >/dev/null 2>&1 || skip "zsh not installed"
  git -C "$SOURCE_DIR" remote add origin git@github-alias:owner/dotfiles.git
  add_work_route "$SOURCE_DIR"

  run_gh_in_zsh "$SOURCE_DIR"
  assert_route "$TEST_HOME/.config/gh-work" preset.example
}

@test "chezmoi writes its source directory into the wrapper" {
  command -v chezmoi >/dev/null 2>&1 || skip "chezmoi not installed"
  chezmoi --source "$SOURCE_DIR" execute-template \
    <"$REPO_ROOT/dot_config/chezmoi/profile.d/02-gh-wrapper.sh.tmpl" >"$WRAPPER"
  git -C "$SOURCE_DIR" remote add origin git@github-alias:owner/dotfiles.git

  run_gh_in "$SOURCE_DIR"
  assert_route "$TEST_HOME/.config/gh-personal" github.com
}
