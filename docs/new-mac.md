# Setting up a new Mac

chezmoi writes the dotfiles. `mise bootstrap` installs packages and apps, and
applies macOS settings and the login shell. Its config is
`dot_config/mise/conf.d/bootstrap-macos.toml`, and the work overlay adds
`bootstrap-work-macos.toml` beside it.

mise installs Homebrew packages itself, so Homebrew is not required. Install it
if you want the `brew` command.

## Before leaving the old Mac

- Push or copy unsaved work in `~/dev`: uncommitted changes, stashes, unpushed
  commits, and repos with no remote.
- Copy Documents, Desktop, Downloads and any keys in `~/.gnupg`.
- Export BetterTouchTool and Alfred settings from each app.
- Copy agent setup that no dotfiles repo holds: the MCP server list in
  `~/.claude.json` (check it for secrets first),
  `~/.claude/hooks/work-event.sh`, `~/.claude/rm-guard`, `~/.agents/harnesses`
  and `~/.local/bin/playwright-mcp-frugal*`.

## On the new Mac

1. Finish device enrollment. Install 1Password, sign in, and turn on its SSH
   agent and CLI integration.
2. Install the command line tools, and wait for the installer to finish:

   ```bash
   xcode-select --install
   ```

3. Install mise from <https://mise.jdx.dev/installing-mise.html>, to
   `~/.local/bin/mise`.
4. Apply these dotfiles. Choose the `work` profile on a work Mac:

   ```bash
   ~/.local/bin/mise exec chezmoi@latest -- chezmoi init --apply aguil/dotfiles
   ```

5. Open a new terminal, preview, then apply. The run asks for your password for
   package installers and the login shell:

   ```bash
   mise bootstrap --dry-run
   ```

   ```bash
   mise bootstrap
   ```

6. Run `chezmoi apply` again. The first run skipped the sign-in steps that need
   `gh` and `op`.
7. On a work Mac, sign in with `gh`, apply the work overlay (see its README),
   then run `mise bootstrap` again for the private Workiva tap.
8. Log out and back in, so the macOS settings and login shell take effect.

## By hand

- Install Cursor, then run `brew bundle` in the chezmoi source for its
  extensions. This step needs Homebrew.
- Import the BetterTouchTool and Alfred settings.
- Approve Accessibility, Input Monitoring and Screen Recording for the apps that
  ask.
- Set the Claude desktop app's code font (see the README).
- Sign in again to AWS, gcloud, Docker and Kubernetes.

## Keeping it current

Add a package or app to the config file, then apply it. Check for differences
with:

```bash
mise bootstrap status --missing
```
