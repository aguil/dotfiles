#!/usr/bin/env bats

setup() {
  REPO_ROOT="$(cd "${BATS_TEST_DIRNAME}/../../.." && pwd)"
  SCRIPT="$REPO_ROOT/linux/wsl/tmux-sixel.sh"
  WORK="$(mktemp -d)"
  export TMUX_SIXEL_PREFIX_ROOT="$WORK/opt"
  export TMUX_SIXEL_BIN_DIR="$WORK/bin"
  PREFIX="$WORK/opt/tmux-3.8-sixel"
  mkdir -p "$TMUX_SIXEL_BIN_DIR"
}

teardown() {
  rm -rf "${WORK:-}"
}

# Fake installed tmux: VERSION for -V, SIXEL for the #{sixel_support} query.
install_fake_tmux() {
  local version="$1" sixel="$2"
  mkdir -p "$PREFIX/bin"
  cat >"$PREFIX/bin/tmux" <<EOF
#!/usr/bin/env bash
if [ "\$1" = -V ]; then echo "tmux $version"; exit 0; fi
echo "$sixel"
EOF
  chmod +x "$PREFIX/bin/tmux"
}

@test "check fails when nothing is installed" {
  run bash "$SCRIPT" --check
  [ "$status" -eq 1 ]
}

@test "check passes for the linked pinned build with sixel" {
  install_fake_tmux 3.8 1
  ln -s "$PREFIX/bin/tmux" "$TMUX_SIXEL_BIN_DIR/tmux"
  run bash "$SCRIPT" --check
  [ "$status" -eq 0 ]
}

@test "check fails when the build lacks sixel" {
  install_fake_tmux 3.8 0
  ln -s "$PREFIX/bin/tmux" "$TMUX_SIXEL_BIN_DIR/tmux"
  run bash "$SCRIPT" --check
  [ "$status" -eq 1 ]
}

@test "check fails for another version" {
  install_fake_tmux 3.7c 1
  ln -s "$PREFIX/bin/tmux" "$TMUX_SIXEL_BIN_DIR/tmux"
  run bash "$SCRIPT" --check
  [ "$status" -eq 1 ]
}

@test "check fails when the link points elsewhere" {
  install_fake_tmux 3.8 1
  ln -s /usr/bin/tmux "$TMUX_SIXEL_BIN_DIR/tmux"
  run bash "$SCRIPT" --check
  [ "$status" -eq 1 ]
}

@test "apply refuses to replace a tmux that is not a link" {
  printf '#!/bin/sh\n' >"$TMUX_SIXEL_BIN_DIR/tmux"
  run env WSL_DISTRO_NAME=test bash "$SCRIPT" --apply
  [ "$status" -eq 2 ]
  [[ "$output" == *"is not a link"* ]]
}

@test "apply refuses outside WSL" {
  if [ -n "${WSL_DISTRO_NAME:-}" ] || [ -e /proc/sys/fs/binfmt_misc/WSLInterop ]; then
    skip "running under WSL"
  fi
  run bash "$SCRIPT" --apply
  [ "$status" -eq 2 ]
}

@test "uninstall removes only its own link and install" {
  install_fake_tmux 3.8 1
  ln -s "$PREFIX/bin/tmux" "$TMUX_SIXEL_BIN_DIR/tmux"
  run bash "$SCRIPT" --uninstall
  [ "$status" -eq 0 ]
  [ ! -e "$TMUX_SIXEL_BIN_DIR/tmux" ]
  [ ! -d "$PREFIX" ]
}

@test "uninstall leaves a foreign link alone" {
  ln -s /usr/bin/tmux "$TMUX_SIXEL_BIN_DIR/tmux"
  run bash "$SCRIPT" --uninstall
  [ "$status" -eq 0 ]
  [ -L "$TMUX_SIXEL_BIN_DIR/tmux" ]
}

@test "apply refuses to run as root" {
  run env WSL_DISTRO_NAME=test TMUX_SIXEL_EUID=0 bash "$SCRIPT" --apply
  [ "$status" -eq 2 ]
  [[ "$output" == *"not with sudo"* ]]
  [ ! -e "$TMUX_SIXEL_BIN_DIR/tmux" ]
}

@test "apply links nothing when the tarball checksum does not match" {
  mkdir -p "$WORK/mock"
  # Every build dependency reports installed, so sudo is never reached.
  printf '#!/bin/sh\nprintf "install ok installed"\n' >"$WORK/mock/dpkg-query"
  printf '#!/bin/sh\necho "sudo must not run" >&2; exit 99\n' >"$WORK/mock/sudo"
  cat >"$WORK/mock/curl" <<'MOCK'
#!/usr/bin/env bash
while [ $# -gt 0 ]; do
  if [ "$1" = -o ]; then echo "not the real tarball" >"$2"; fi
  shift
done
MOCK
  chmod +x "$WORK/mock/dpkg-query" "$WORK/mock/sudo" "$WORK/mock/curl"
  run env PATH="$WORK/mock:$PATH" WSL_DISTRO_NAME=test TMUX_SIXEL_EUID=1000 bash "$SCRIPT" --apply
  [ "$status" -eq 2 ]
  [[ "$output" == *"checksum mismatch"* ]]
  [ ! -e "$TMUX_SIXEL_BIN_DIR/tmux" ]
  [ ! -d "$PREFIX" ]
}
