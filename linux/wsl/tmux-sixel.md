# WSL tmux: sixel images

Windows Terminal draws sixel images, but inside tmux they show up as a
`SIXEL IMAGE (WxH)` line followed by rows of `+`. yazi and image.nvim previews
fail the same way.

## Cause

Ubuntu 24.04's tmux 3.4 is built with sixel, and with
`terminal-features ',xterm-256color:sixel'` it accepts the image. It then needs
the size of a cell in pixels to place it. WSL's pseudo-terminal reports a 0x0
pixel size, so `#{client_cell_width}` is 0 and tmux 3.4 falls back to the text
placeholder.

Measured on 2026-12-06:

- `img2sixel` draws in a plain Windows Terminal tab.
- In an isolated tmux 3.4 server with the sixel feature, the `-vv` log shows
  `tty_cmd_sixelimage: ... SIXEL IMAGE (15x4)`, and the client has `cell=0x0`.
- The same image wrapped in DCS passthrough (`ESC Ptmux; ... ESC \`) draws, but
  tmux does not track it, so any redraw erases it.
- Windows Terminal answers `CSI 14 t` with `ESC [4;900;1790t`.
- With the tmux 3.8 build from `tmux-sixel.sh`, the client reports `cell=10x20`
  and `sixel_support=1`, and a raw (unwrapped) sixel image draws natively.

tmux 3.6 added "Try to query window pixel size from the outside terminal if the
values returned by TIOCGWINSZ are zero", which uses that reply. Sixel is still
opt-in at build time in 3.8 (`--enable-sixel`). mise installs tmux from
`aqua:tmux/tmux-builds`, whose builds leave it off (`#{sixel_support}` is 0).

## Fix

`tmux-sixel.sh` builds the pinned release with `--enable-sixel` into
`~/.local/opt/tmux-3.8-sixel`, checks the tarball against GitHub's published
SHA-256, and links `~/.local/bin/tmux` to it. `~/.local/bin` comes before
`/usr/bin` on `PATH`.

```bash
bash linux/wsl/tmux-sixel.sh              # build and link; apt deps use sudo
bash linux/wsl/tmux-sixel.sh --check      # exit 0 if in place
bash linux/wsl/tmux-sixel.sh --uninstall  # remove the link and the build
```

It refuses to run outside WSL, and it links nothing unless the new binary
reports `#{sixel_support}` = 1. `chezmoi apply` only prints a hint
(`run_after_28-wsl-tmux-sixel-hint.sh.tmpl`) while `--check` fails; it never
builds.

On WSL, `dot_tmux.conf.tmpl` adds `terminal-features ',xterm-256color:sixel'`,
since tmux does not turn sixel on from Windows Terminal's device attributes.

A running tmux server keeps its old binary. The new build takes effect when the
server restarts, which ends every session in it.

`term-graphics` reports `sixel` once tmux has the feature and a cell size, and
`sixel-passthrough` until then, so `viz-show` needs no change either way.

macOS needs none of this: Homebrew's tmux is current, and Ghostty uses the kitty
graphics protocol.
