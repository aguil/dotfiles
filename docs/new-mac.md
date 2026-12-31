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
8. Open a new terminal and install the mise tools. `mise bootstrap` should have
   done this, but on one new Mac it finished without an error and installed none
   of them:

   ```bash
   mise install
   ```

   This should list nothing:

   ```bash
   mise ls --missing
   ```

9. Install the agent pieces that come from packages:

   ```bash
   agents harness install code-review
   ```

   ```bash
   agents skills install
   ```

   ```bash
   work hooks install claude
   ```

   ```bash
   work hooks install cursor
   ```

   Then the third-party skills:

   ```bash
   npx skills add vercel-labs/skills --global --skill find-skills
   ```

   ```bash
   npx skills add danverbraganza/jujutsu-skill --global --skill jujutsu
   ```

   ```bash
   npx skills add casey/just --global --skill just
   ```

   ```bash
   npx skills add humanlayer/skills --global --skill show-me
   ```

10. Run `chezmoi apply` once more, so its hooks are merged with the ones just
    installed. On a work Mac, apply the overlay again too: it adds the MCP
    servers once Claude Code and Cursor are installed. Set up their credentials
    with `wk-mcp setup`.
11. Log out and back in, so the macOS settings and login shell take effect.

## By hand

- Install Cursor, then run `brew bundle` in the chezmoi source for its
  extensions. This step needs Homebrew.
- Import the BetterTouchTool and Alfred settings.
- For the Playwright launcher from the work overlay, install the Frugal Message
  Formatter in Chrome, then run `playwright-mcp-frugal-build-typelib` and
  `playwright-mcp-frugal-seed`. It needs `developer-scripts` in
  `~/dev/github/Workiva`.
- Approve Accessibility, Input Monitoring and Screen Recording for the apps that
  ask.
- Set up the desktops, which macOS ties to each Mac and its displays:
  - In Mission Control, add desktops until the main display has seven. Control-1
    to Control-7 switch between them, and do nothing for a desktop that does not
    exist.
  - Set the wallpaper on each desktop, from the images in `~/Pictures`.
  - For the Vivaldi web app that shows on every desktop, open it, right-click
    its Dock icon, and choose Options > All Desktops.
- If you need conda, run the installer from
  <https://github.com/conda-forge/miniforge>. Keep its default folder,
  `~/miniforge3`, which the shell profile loads. mise cannot install the
  `miniforge` cask: it rejects the conditions on the cask's cleanup steps.
- Set the Claude desktop app's code font (see the README).
- Sign in again to AWS, gcloud, Docker and Kubernetes.

## Keeping it current

Add a package or app to the config file, then apply it. Check for differences
with:

```bash
mise bootstrap status --missing
```
