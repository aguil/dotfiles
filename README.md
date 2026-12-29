# Jason's dotfiles

This repository stores personal shell/editor/tooling config and Windows setup
assets.

## New machine

`docs/new-mac.md` covers moving to a new Mac: chezmoi for the dotfiles, then
`mise bootstrap` for packages, apps and macOS settings.
`docs/new-linux-windows.md` covers Ubuntu, WSL and Windows.

## Windows JJ configuration

Jujutsu user identity (name, email, and scoped overrides) is configured in two
locations:

- **PowerShell / Command Prompt / native shells**:
  `AppData/Roaming/jj/config.toml` (managed by chezmoi)
- **POSIX shells (Git Bash, WSL, etc.)**: `~/.config/jj/config.toml` (managed by
  chezmoi)

Both targets are templated with the same profile-aware identity logic (`work` vs
`personal`). After `chezmoi apply`, verify JJ can find your config:

```powershell
jj config path --user
jj config list
```

Both commands should show your configured `user.name` and `user.email` without
warnings in PowerShell and Command Prompt.

## Windows backups

Use `windows/backup/export.ps1` to snapshot common Windows app and terminal
config into this repo.

```powershell
powershell -ExecutionPolicy Bypass -File .\windows\backup\export.ps1
```

The script is safe to re-run. It only copies files that exist and skips missing
targets.

## Linux apt packages

Use `linux/backup/export-apt-packages.sh` to snapshot manual apt packages into
this repo.

```bash
bash ./linux/backup/export-apt-packages.sh
```

Use `linux/backup/install-apt-packages.sh` to install from
`linux/apt-packages.txt`.

## Commit messages

Use `docs/commit-message-guide.md` for commit message conventions in this repo.
After `chezmoi apply`, the short policy mirrored under `~/.agents/rules/` is in
`commit-messages.md` (see also `global-instructions.md`).

## Repo maintenance

Use `docs/repo-maintenance.md` for branch/bookmark PR hygiene, **local
pre-commit hook setup** (`just repos::pre-commit-install`), and the recommended
`just repos::pre-commit-verify` check before pushes or PRs. Shell QA commands
are available via `just -f qa.just ...` after `mise install`.

GitHub Actions runs pre-commit on PRs automatically (see
`.github/workflows/pre-commit.yaml`); that does **not** install hooks on your
computer until you run `just repos::pre-commit-install` once in the chezmoi
source directory.

## Consolidation planning

- `docs/config-matrix.md` captures what is shared vs platform-specific vs
  persona-specific.
- `docs/drift-exceptions.md` tracks intentional differences between systems and
  why they exist.
- `docs/chezmoi-profiles.md` explains `work` vs `personal` profile usage.

## Shell prompt font (oh-my-posh)

Oh My Posh themes in `dot_config/oh-my-posh/` use **Nerd Font** glyphs. Install
a Nerd Font on the **host OS** that owns the terminal window (on Windows + WSL,
that means **Windows**, not only Linux), then point Windows Terminal / Cursor at
that font. The UI font list may omit installed faces; prefer **`settings.json`**
`profiles.defaults.font.face`. Full steps: **`docs/prompt-font-setup.md`**.

Neovim (`dot_config/nvim/init.lua`) sets **`vim.g.have_nerd_font`** so UI icons
match that terminal baseline.

**Claude desktop app:** its Terminal panel ignores Ghostty and uses the app's
own **Settings > "Code font"**. Set it to `MesloLGM Nerd Font` by hand on each
machine (chezmoi cannot manage it; the app keeps it in Chromium Local Storage).
`mise bootstrap` installs the font (`font-meslo-lg-nerd-font`).

## Prompt snippets

Reusable prompt snippets live in `docs/prompts/`.

Use `scripts/oprompt.ps1` to print or copy one:

```powershell
powershell -ExecutionPolicy Bypass -File .\scripts\oprompt.ps1 commit
powershell -ExecutionPolicy Bypass -File .\scripts\oprompt.ps1 pr-update -Copy
```

`scripts/aprompt.ps1` is kept as a backward-compatible wrapper to
`scripts/oprompt.ps1`.

```powershell
powershell -ExecutionPolicy Bypass -File .\scripts\aprompt.ps1 commit
```

For WSL/macOS/Linux, use `scripts/oprompt.sh`:

```bash
./scripts/oprompt.sh commit
./scripts/oprompt.sh pr-update --copy
```

After reloading your shell, you can also call `oprompt` from anywhere:

```bash
oprompt commit
oprompt pr-update --copy
```

`aprompt` remains as a backward-compatible alias.

## Neovim AI terminal integration

Neovim uses a profile-aware terminal command for AI CLI workflows:

- `work` profile sets `AI_TERM_CMD=agent`
- `personal` profile sets `AI_TERM_CMD=opencode`

This is defined in `dot_bash_profile.tmpl` and `dot_zshrc.tmpl`.

### Files

- `dot_config/nvim/init.lua` imports `custom.plugins`.
- `dot_config/nvim/lua/custom/plugins/ai_cli.lua` configures `toggleterm.nvim`
  and the AI terminal commands/keymaps.
- `dot_config/nvim/lua/custom/plugins/ai_assistant.lua` configures
  `codecompanion.nvim` adapters and keymaps.

### Keymaps and commands

- `<leader>at`: toggle AI terminal
- `<leader>al`: send current line
- `<leader>as`: send visual selection
- `<leader>ah`: send context (file path, cursor, diagnostics, nearby code)
- `<leader>af`: send current file (line-numbered, capped)
- `<leader>ad`: send git diff for current file
- `<leader>aD`: send staged git diff for current file
- `<leader>ax`: send diagnostics only
- `<leader>ai`: show AI command/terminal status
- `<leader>ac`: toggle CodeCompanion chat
- `<leader>aa`: open CodeCompanion actions
- `<leader>ap`: run inline CodeCompanion prompt (normal/visual)
- `:AiSend {text}`: send ad-hoc text
- `:AiHere [request]`: send context with optional request text
- `:AiFile [request]`: send current file with optional request
- `:AiDiag [request]`: send diagnostics with optional request
- `:AiDiff [request]`: send working-tree diff for current file
- `:AiDiffStaged [request]`: send staged diff for current file
- `:AiStatus`: show configured command and availability

### Notes

- The default command is `agent` if `AI_TERM_CMD` is not set.
- `toggleterm.nvim` must be installed via Lazy (run `:Lazy sync` after config
  changes).
- CodeCompanion can be split by interaction with env vars:
  - `CODECOMPANION_CHAT_ADAPTER` (chat)
  - `CODECOMPANION_INLINE_ADAPTER` (inline)
  - `CODECOMPANION_ADAPTER` (fallback for both)
- Work profile defaults to Cursor ACP chat (`cursor_acp` -> `agent acp`) and
  Copilot inline.
- Personal profile defaults to OpenCode ACP chat (`opencode`) and `openai`
  inline.
- Optional Cursor ACP envs: `CURSOR_AGENT_BIN` (default `agent`),
  `CURSOR_API_KEY`, `CURSOR_AUTH_TOKEN`.
- Visual selection handling normalizes reversed selections to avoid `E5108`
  (`start_col must be <= end_col`).
- Optional tuning env vars:
  - `AI_CONTEXT_LINES` (default `7`)
  - `AI_FILE_LINES` (default `300`)
  - `AI_DIFF_LINES` (default `300`)

## Agent CLI context statusline

Cursor CLI and Claude Code share `~/.local/bin/ai-statusline` for a yellow/red
context meter (200K-class: 65%/85%; 1M-class: 20%/65%). Claude also gets a
`Stop` hook nudge. Thresholds, source paths, overrides, and smoke tests:
**`docs/ai-cli-context-statusline.md`**.

## Neovim version and install notes

This Neovim config tracks newer APIs and plugins, and may not work with distro
`apt` packages on some Ubuntu releases.

- Prefer Neovim `0.11+` (or current stable/nightly).
- If `apt install neovim` is too old for this config, build Neovim from source.
- Confirm your active binary/version with:

```bash
command -v nvim
nvim --version | head -n 1
```

### Building from source with Zig via mise

If your distro `apt` package for `mise` is outdated, install/update `mise` via
`cargo` first:

```bash
cargo install mise
```

Install Rust/Cargo first if needed: https://rust-lang.org/tools/install/

Then use `mise` to install Zig and follow Neovim's Zig build flow:

```bash
mise use -g zig@0.15.2
git clone https://github.com/neovim/neovim.git
cd neovim
zig build
./zig-out/bin/nvim --version | head -n 1
zig build install --prefix ~/.local
```

If you install Neovim to `~/.local/bin`, ensure it comes before `/usr/bin` in
`PATH`.

## Neovim navigation quick reference

Core code navigation (LSP):

- `grd`: go to definition
- `grD`: go to declaration
- `grr`: find references
- `gri`: go to implementation
- `grt`: go to type definition
- `grn`: rename symbol
- `gra`: code action
- `gO`: document symbols
- `gW`: workspace symbols
- `<leader>q`: diagnostics list
- `<leader>sd`: diagnostics picker

Window/project movement:

- `Ctrl-h/j/k/l`: move between windows
- `<leader>sf`: find files
- `<leader>sg`: live grep
- `<leader><leader>`: find buffers

Kotlin/Gradle helpers:

- `<leader>kb`: gradle build
- `<leader>kt`: gradle test
- `<leader>kr`: gradle bootRun
- `<leader>kk`: prompt for custom gradle task
- `<leader>k?` or `:KotlinKeys`: open in-editor key reference

Dart/Web helpers:

- `<leader>dr`: dart run
- `<leader>dt`: dart test
- `<leader>ds`: dart run webdev serve --auto=refresh
- `<leader>db`: dart run build_runner build --delete-conflicting-outputs
- `<leader>dw`: dart run build_runner watch --delete-conflicting-outputs
- `<leader>dd`: prompt for custom dart args
- `<leader>d?` or `:DartKeys`: open in-editor key reference

## Tmux daily workflow

`dot_tmux.conf` is configured for a modern Neovim-centric workflow:

- Vim-aware pane navigation with `Ctrl-h/j/k/l`
- Pane splits inherit current working directory
- Vi copy mode bindings with macOS clipboard integration
- Mouse support, larger scrollback, and readable status line
- Pane resize with prefix + `Shift+H/J/K/L`, or alternate chords on macOS:
  prefix + `Ctrl+h/j/k/l` or prefix + `Option+h/j/k/l` (requires terminal Meta;
  see comments in `dot_tmux.conf`)
- Auto-tiling: panes retile after split/close/resize; prefix + `t` to force
  tiled layout
- Session/window pickers: prefix + `s` (sessions), prefix + `w` (windows)

On **macOS**, bare `Ctrl+h/j/k/l` can collide with tty backspace/readline
(**Ctrl+l** clears the shell line in Emacs-style editing), Secure Keyboard Entry
(password prompts steal all keys), or **Mission Control** (`Ctrl` + arrows) if
you bind arrows to tmux elsewhere. Resize with **Shift** can conflict with IME
or accessibility shortcuts—use the **`Ctrl`** or **`Option`** resize aliases
described above and in `dot_tmux.conf`.

Plugins are configured in `dot_tmux.conf`. TPM is cloned automatically on first
`chezmoi apply`. Run prefix + `I` inside tmux to install plugins. Includes
`tmux-sensible`, `tmux-resurrect`, `tmux-continuum`, `tmux-fzf`.

### Bootstrap a dev session

Use `tmuxdev` (shell function in `dot_bash_profile.tmpl` / `dot_zshrc.tmpl`),
implemented by `scripts/tmux-dev-session.sh`:

```bash
tmuxdev                    # web layout, session = dir name, path = PWD
tmuxdev my-session         # web layout, session my-session, path = PWD
tmuxdev my-session ~/proj  # web layout, session my-session, path ~/proj
tmuxdev dev                # dev layout (editor + AI CLI, tests, shell), session = dir name
tmuxdev dev work ~/proj    # dev layout, session work, path ~/proj
```

- **web** (default): editor (nvim, git st, ls), runtime, test, ops windows.
  Built with plain **`tmux`** commands (no **tmuxp**): tmuxp/libtmux routinely
  fails while creating multi-pane windows on current tmux (e.g.
  `can't find pane: %1`).
- **dev**: editor (Neovim + AI CLI pane), tests, shell.

**Path resolution** (when you omit an explicit path, or after resolving the path
you pass):

- **Git**: working directory is normalized to `git rev-parse --show-toplevel`
  (correct **worktree** root).
- **Jujutsu**: if Git does not apply, the directory is normalized with
  `jj workspace root`.
- **Project-task tasks** (`$DEV_ROOT/projects/<project>/<type>/<task-id>/`,
  default `DEV_ROOT=$HOME/dev`): if `task.json` lists **one** linked checkout,
  the session uses that repo; if it lists **several**, the default session name
  is the **task-id**, the **primary** repo is chosen from your current directory
  (best prefix match), **web** adds a **repos** window for the other checkouts,
  and **dev** keeps editor/AI on the primary repo but uses the **task
  directory** for the tests/shell windows. See
  [Project/task workspaces](docs/project-task-workspaces.md#tmuxdev).

**Environment** (optional):

| Variable                 | Effect                                                                             |
| ------------------------ | ---------------------------------------------------------------------------------- |
| `DEV_ROOT`               | Root containing `projects/…` (default: `$HOME/dev`).                               |
| `TMUXDEV_NO_RESOLVE=1`   | Disable Git, Jujutsu, and `task.json` handling; use paths as given.                |
| `TMUXDEV_RESOLVE_TASK=0` | Skip `task.json` only; Git/Jujutsu normalization still runs (unless `NO_RESOLVE`). |

## Repo-scoped GitHub and Codeberg CLIs

### GitHub (`gh`)

`~/.config/chezmoi/profile.d/01-gh-default-config.sh` exports a profile default
`GH_CONFIG_DIR` so subprocess tools (`command gh`, `agents code-review`,
scripts) use the same authenticated config as your shell:

- **personal** profile: `~/.config/gh-personal`
- **work** profile: `~/.config/gh`

The shell `gh` wrapper (`02-gh-wrapper.sh`) applies `gh-routes.d`, then routes
automatically when your current directory is either:

- under `~/dev/repos/github.com/<user>/`, or
- inside your chezmoi source directory, whose `origin` is on GitHub (SSH host
  aliases such as `github-aguil` are resolved with `ssh -G`). `chezmoi apply`
  writes this path into the wrapper, so run it again if you move the source.

Both routes use the personal account's config, `CHEZMOI_GH_PERSONAL_CONFIG_DIR`
(default `~/.config/gh-personal`), on every profile, so they still reach the
personal account on a work machine.

The wrapper needs no other shell function, so it routes the same way in agent
shells that inherit `gh` alone.

### Codeberg (`fj`)

Install [forgejo-cli](https://codeberg.org/forgejo-contrib/forgejo-cli)
(`cargo install forgejo-cli` → `fj`).

`03-fj-default-config.sh` exports **`CHEZMOI_FJ_DATA_HOME`** (personal default
`~/.local/share/fj-personal`). The `fj()` wrapper (`04-fj-wrapper.sh`) sets
**`XDG_DATA_HOME`** there under `~/dev/repos/<codeberg-host>/<user>/`. The
chezmoi source is **not** routed to `fj` — its `origin` is on GitHub, so `gh`
owns it. Agents should use the same prefix:

```bash
XDG_DATA_HOME="${CHEZMOI_FJ_DATA_HOME:-$HOME/.local/share/fj-personal}" fj pr list
```

**`fjpersonalauth`** loads a Forgejo application token via
**`codeberg.tokenOpRef`** (1Password) or paste.
**`run_after_24-codeberg-fj-auth.sh.tmpl`** does the same on `chezmoi apply`.
See **`.agents/skills/dotfiles-forgejo-cli`**.

### Codeberg SSH key (1Password)

Chezmoi data separates GitHub (`data.gh`) from Codeberg (`data.codeberg`):

| Field                               | Purpose                                                                                         |
| ----------------------------------- | ----------------------------------------------------------------------------------------------- |
| `codeberg.sshKeyOpRef`              | `op` ref to the key's `private key` field; only its `public key` field is read (`run_after_23`) |
| `codeberg.tokenOpRef`               | Forgejo API token for **`fj`** (`op read` → `fj auth add-token`; `run_after_24`)                |
| `ssh.personal.codebergIdentityFile` | Key path (default `~/.ssh/id_ed25519_codeberg`); only `<path>.pub` is written                   |
| `ssh.personal.githubIdentityFile`   | Optional override for GitHub SSH (`CHEZMOI_SSH_PERSONAL_GITHUB_IDENTITY_FILE`)                  |

On existing machines, merge these keys into chezmoi config (for example
`chezmoi edit-config`) or set the `CHEZMOI_*` env vars before `chezmoi apply`.

This lets you keep a separate work `gh` profile while personal dotfiles work
uses `gh-personal` by default, including non-interactive subprocess callers.

Overlay profiles can extend the wrapper without replacing it by installing route
files in:

```text
~/.config/chezmoi/gh-routes.d/*.sh
```

Each route file can call:

```bash
gh_route "$HOME/.local/share/chezmoi-work" "$HOME/.config/gh-work"
```

Routes are checked before the built-in personal routes, so overlay repositories
can use their own `GH_CONFIG_DIR` without changing the global active `gh`
account.

### Automatic on `chezmoi apply`

`.chezmoiscripts/run_after_21-gh-personal-auth.sh.tmpl` bootstraps auth for the
personal `gh` profile when needed.

It uses:

- `GH_CONFIG_DIR` from `CHEZMOI_GH_CONFIG_DIR` (default:
  `$HOME/.config/gh-personal`)
- `CHEZMOI_GH_TOKEN_OP_REF` / `.gh.tokenOpRef` to read the token via 1Password
  CLI (`op`)

### Manual bootstrap (optional)

Run:

```bash
ghpersonalauth
```

This logs in `gh` using the dedicated config dir and validates auth status.
