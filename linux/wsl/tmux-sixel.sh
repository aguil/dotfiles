#!/usr/bin/env bash
# Build tmux with sixel images enabled, for Windows Terminal under WSL.
#
# Ubuntu's tmux 3.4 has sixel compiled in but draws a "SIXEL IMAGE (WxH)" text
# placeholder: WSL reports a 0x0 cell size, and 3.4 cannot find it another way.
# tmux 3.6+ asks the terminal (CSI 14 t), which Windows Terminal answers. Sixel
# is opt-in at build time (--enable-sixel), and neither Ubuntu nor mise's
# aqua:tmux/tmux-builds binaries enable it, so build from the release tarball.
# See tmux-sixel.md next to this script.
#
# Usage:
#   tmux-sixel.sh [--apply]    build and install, then link ~/.local/bin/tmux
#                              (apt build dependencies use sudo)
#   tmux-sixel.sh --check      exit 0 if the linked tmux is the pinned version
#                              with sixel, 1 if not
#   tmux-sixel.sh --uninstall  remove the link and the install
#
# Run it as your user, not with sudo. TMUX_SIXEL_PREFIX_ROOT and
# TMUX_SIXEL_BIN_DIR override the install paths, and TMUX_SIXEL_EUID the user
# check, for tests.
set -euo pipefail

VERSION="3.8"
# GitHub's published asset digest for tmux-3.8.tar.gz (release 2026-09-09).
SHA256="e79c699c7e949dccd0a4a125e17b8d1261e311b16979dbc8eb34542f3966d82e"
URL="https://github.com/tmux/tmux/releases/download/${VERSION}/tmux-${VERSION}.tar.gz"

PREFIX_ROOT="${TMUX_SIXEL_PREFIX_ROOT:-$HOME/.local/opt}"
BIN_DIR="${TMUX_SIXEL_BIN_DIR:-$HOME/.local/bin}"
PREFIX="$PREFIX_ROOT/tmux-${VERSION}-sixel"
LINK="$BIN_DIR/tmux"
DEPS=(build-essential pkg-config bison libevent-dev libncurses-dev)

die() {
  printf 'tmux-sixel: %s\n' "$*" >&2
  exit 2
}

say() { printf 'tmux-sixel: %s\n' "$*"; }

is_wsl() {
  [ -n "${WSL_DISTRO_NAME:-}" ] || [ -e /proc/sys/fs/binfmt_misc/WSLInterop ]
}

# Ask a throwaway server on its own socket; never touches the default server.
sixel_support() {
  local bin="$1" sock="tmux-sixel-check-$$"
  "$bin" -L "$sock" -f /dev/null new-session -d \; \
    display-message -p '#{sixel_support}' \; kill-server 2>/dev/null || true
}

check() {
  [ -L "$LINK" ] || return 1
  [ "$(readlink "$LINK")" = "$PREFIX/bin/tmux" ] || return 1
  [ -x "$PREFIX/bin/tmux" ] || return 1
  [ "$("$PREFIX/bin/tmux" -V 2>/dev/null)" = "tmux $VERSION" ] || return 1
  [ "$(sixel_support "$PREFIX/bin/tmux")" = 1 ]
}

missing_deps() {
  local pkg
  for pkg in "${DEPS[@]}"; do
    dpkg-query -W -f='${Status}' "$pkg" 2>/dev/null | grep -q 'install ok installed' ||
      printf '%s\n' "$pkg"
  done
}

apply() {
  local missing work
  if check; then
    say "already in place: $LINK -> $PREFIX/bin/tmux"
    return 0
  fi
  if [ -e "$LINK" ] && [ ! -L "$LINK" ]; then
    die "$LINK exists and is not a link; move it aside first"
  fi

  mapfile -t missing < <(missing_deps)
  if [ "${#missing[@]}" -gt 0 ]; then
    say "installing build dependencies: ${missing[*]}"
    sudo apt-get install -y --no-install-recommends "${missing[@]}"
  fi

  work="$(mktemp -d)"
  # shellcheck disable=SC2064 # expand now: work is local
  trap "rm -rf '$work'" EXIT
  say "downloading $URL"
  curl -fsSL -o "$work/tmux.tar.gz" "$URL"
  printf '%s  %s\n' "$SHA256" "$work/tmux.tar.gz" | sha256sum -c --quiet - ||
    die "checksum mismatch for tmux-${VERSION}.tar.gz"
  tar -xzf "$work/tmux.tar.gz" -C "$work"

  say "building into $PREFIX"
  (
    cd "$work/tmux-${VERSION}"
    ./configure --prefix="$PREFIX" --enable-sixel >"$work/configure.log" 2>&1 ||
      {
        tail -n 20 "$work/configure.log" >&2
        exit 1
      }
    grep -q 'SIXEL: on' "$work/configure.log" || {
      echo "configure did not enable SIXEL" >&2
      exit 1
    }
    make -j"$(nproc)" >"$work/make.log" 2>&1 || {
      tail -n 20 "$work/make.log" >&2
      exit 1
    }
    rm -rf "$PREFIX"
    make install >/dev/null
  ) || die "build failed; nothing was linked"

  [ "$(sixel_support "$PREFIX/bin/tmux")" = 1 ] ||
    die "built tmux reports sixel_support=0; nothing was linked"

  mkdir -p "$BIN_DIR"
  ln -sfn "$PREFIX/bin/tmux" "$LINK"
  say "linked $LINK -> $PREFIX/bin/tmux"
  say "the running tmux server is still the old version; restart it when convenient"
}

uninstall() {
  if [ -L "$LINK" ] && [ "$(readlink "$LINK")" = "$PREFIX/bin/tmux" ]; then
    rm -f "$LINK"
    say "removed $LINK"
  fi
  if [ -d "$PREFIX" ]; then
    rm -rf "$PREFIX"
    say "removed $PREFIX"
  fi
}

main() {
  local mode="${1:---apply}"
  case "$mode" in
    --check) check ;;
    --apply)
      is_wsl || die "not running under WSL; nothing to do"
      # As root, HOME is /root and the build lands in root's ~/.local, out of
      # the user's PATH. The script calls sudo itself for apt.
      [ "${TMUX_SIXEL_EUID:-$EUID}" -ne 0 ] ||
        die "run as your user, not with sudo; it asks for sudo only to install apt packages"
      apply
      ;;
    --uninstall) uninstall ;;
    -h | --help) sed -n '2,20p' "$0" | sed 's/^# \{0,1\}//' ;;
    *) die "unknown option: $mode (try --help)" ;;
  esac
}

main "$@"
