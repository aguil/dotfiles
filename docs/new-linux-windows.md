# Setting up a new Linux or Windows machine

As on a [new Mac](new-mac.md), chezmoi writes the dotfiles and `mise bootstrap`
installs packages and tools. chezmoi installs only the package file for the
system it runs on:

| System           | File in `dot_config/mise/conf.d/` | Manager  |
| ---------------- | --------------------------------- | -------- |
| macOS            | `bootstrap-macos.toml`            | Homebrew |
| Ubuntu, also WSL | `bootstrap-linux.toml`            | `apt`    |
| Windows          | `bootstrap-windows.toml`          | `winget` |

Tools that need one version everywhere, such as Neovim, are pinned in
`dot_config/mise/config.toml.tmpl` instead. `mise bootstrap` installs those too.

## Ubuntu and WSL

1. Install mise from <https://mise.jdx.dev/installing-mise.html>, to
   `~/.local/bin/mise`.
2. Apply these dotfiles:

   ```bash
   ~/.local/bin/mise exec chezmoi@latest -- chezmoi init --apply aguil/dotfiles
   ```

3. Open a new terminal, preview, then apply. It asks for your `sudo` password:

   ```bash
   mise bootstrap --dry-run
   ```

   ```bash
   mise bootstrap
   ```

The login shell is not set: Ubuntu already uses Bash.

## Windows

1. In PowerShell, install Git, mise and chezmoi, then open a new terminal:

   ```powershell
   winget install --id Git.Git
   winget install --id jdx.mise
   winget install --id twpayne.chezmoi
   ```

2. Apply these dotfiles, preview, then apply. Installers may ask for
   administrator approval:

   ```powershell
   chezmoi init --apply aguil/dotfiles
   mise bootstrap --dry-run
   mise bootstrap
   ```

3. Remap Caps Lock with `windows/keyboard/apply.ps1`.

## Package exports

`linux/apt-packages.txt` and `windows/backup/winget-packages.json` are full
exports of one machine. The bootstrap files are the trimmed lists to maintain.
Add new packages there.
