# Chezmoi profiles

This repo uses `CHEZMOI_PROFILE` to separate work and personal identity/tooling.

## Profiles

- `work`
- `personal` (default when unset)

## Usage

Preview:

```bash
CHEZMOI_PROFILE=work chezmoi diff
CHEZMOI_PROFILE=personal chezmoi diff
```

PowerShell preview:

```powershell
$env:CHEZMOI_PROFILE = "work"
chezmoi diff

$env:CHEZMOI_PROFILE = "personal"
chezmoi diff
```

Apply:

```bash
CHEZMOI_PROFILE=work chezmoi apply
CHEZMOI_PROFILE=personal chezmoi apply
```

PowerShell:

```powershell
$env:CHEZMOI_PROFILE = "personal"
chezmoi apply
```

Note: `CHEZMOI_PROFILE=personal chezmoi diff` is POSIX shell syntax and will not
work in PowerShell.

## Diff and merge

After `chezmoi apply --init` refreshes `~/.config/chezmoi/chezmoi.toml`:

- **`chezmoi diff`** pipes through **delta** (`[diff]` → `pager`), using the
  same styling as in `~/.gitconfig`.
- **`chezmoi merge`** launches **Neovim vimdiff** (`nvim -d` with destination,
  source, and target paths). That matches chezmoi’s documented three-file merge
  semantics.

**Git merge/rebase conflicts** use **diffview.nvim** from `git mergetool`
(`[merge] tool = diffview` in `~/.gitconfig`), which expects a Git repo in
conflict state—not the same as `chezmoi merge`.

## One-time profile bootstrap

Profile setup uses chezmoi's built-in prompt support in `.chezmoi.toml.tmpl`:

- `promptChoiceOnce . "profile" "Select profile" (list "work" "personal") "personal"`

On first initialization, chezmoi prompts once and persists the selected profile
in generated config data.

After that, normal `chezmoi diff` / `chezmoi apply` commands work without
prefixing env vars each time.

If you ever need a temporary override for a command, `CHEZMOI_PROFILE` still
takes precedence.

## What this currently controls

- Git identity through `dot_gitconfig.tmpl` + `dot_gitconfig-work.tmpl` /
  `dot_gitconfig-personal.tmpl`.
- Dotfiles repo override: commits in `~/projects/dotfiles/` use personal
  identity via Git `includeIf`.
- Chezmoi source repo override: commits in `chezmoi source-path` also use
  personal identity via Git `includeIf`.
- Git signing keys are injected directly as public key values from
  `.chezmoi.toml.tmpl` data.
- Tooling intent metadata in `.chezmoi.toml.tmpl` (`work`: IntelliJ IDEA +
  Cursor, `personal`: OpenCode + VSCode).
- GitHub CLI default config per profile via
  `dot_config/chezmoi/profile.d/01-gh-default-config.sh.tmpl` (`GH_CONFIG_DIR`
  for subprocess `gh`; shell `gh()` adds per-directory overrides).
- Code-review models (`~/.config/agents/code-review/config.json`) and `work`
  sidebar settings (`~/.config/work/config.json`), managed on `work` only via
  `.chezmoiignore.tmpl`.
- Windows-only `komorebi`/`whkd` assets via `.chezmoiignore.tmpl`.

## Optional gh auto-login via 1Password

Chezmoi includes these post-apply scripts to bootstrap `gh` authentication only
when needed:

- `.chezmoiscripts/run_after_20-gh-auth.sh.tmpl` for the default/global `gh`
  config.
- `.chezmoiscripts/run_after_21-gh-personal-auth.sh.tmpl` for the personal
  profile config directory (`GH_CONFIG_DIR`, default `~/.config/gh-personal`).

Both scripts first check `gh auth status -h <host>` and exit if already
authenticated. If auth is missing, they read a token from 1Password CLI (`op`)
and run `gh auth login --with-token`.

Set these environment variables before `chezmoi apply`:

```bash
export CHEZMOI_GH_HOST=github.com
export CHEZMOI_GH_TOKEN_OP_REF='op://Private/GitHub CLI/token'
export CHEZMOI_GH_CONFIG_DIR="$HOME/.config/gh-personal"
```

`CHEZMOI_GH_HOST` defaults to `github.com` when unset. Set
`CHEZMOI_GH_TOKEN_OP_REF` only for the `personal` profile.
`CHEZMOI_GH_CONFIG_DIR` defaults to `~/.config/gh-personal` for the personal
repo-scoped profile.

Codeberg uses separate data (`codeberg.host`, `codeberg.user`,
`codeberg.tokenOpRef`, `codeberg.sshKeyOpRef`) and shell exports
`CHEZMOI_CODEBERG_*`. Optional apply hooks:

- `.chezmoiscripts/run_after_23-codeberg-ssh-key.sh.tmpl` — SSH public key file
  only (from the item's `public key` field); the private key stays in 1Password
- `.chezmoiscripts/run_after_24-codeberg-fj-auth.sh.tmpl` — `fj auth add-token`
  from `codeberg.tokenOpRef` when not already logged in

`CHEZMOI_FJ_DATA_HOME` (default `~/.local/share/fj-personal`) isolates fj
credentials via `XDG_DATA_HOME` for the `fj()` wrapper and scripts.

```bash
export CHEZMOI_CODEBERG_HOST=codeberg.org
export CHEZMOI_CODEBERG_TOKEN_OP_REF='op://Private/Codeberg/token'
export CHEZMOI_CODEBERG_SSH_KEY_OP_REF='op://Private/Codeberg SSH/private key'
export CHEZMOI_SSH_PERSONAL_CODEBERG_IDENTITY_FILE="$HOME/.ssh/id_ed25519_codeberg"
export CHEZMOI_FJ_DATA_HOME="$HOME/.local/share/fj-personal"
```

These values are captured in `.chezmoi.toml.tmpl` with `promptStringOnce` during
`chezmoi init` and persisted in chezmoi state.

The `work` profile is never asked for the 1Password references. To use Codeberg
on a work machine, set `codeberg.sshKeyOpRef` with `chezmoi edit-config`. While
it is empty there, the SSH key hook says nothing.

The shell `gh` wrapper can also be extended by overlays. Install route files in
`~/.config/chezmoi/gh-routes.d/*.sh` and call:

```bash
gh_route "$HOME/.local/share/chezmoi-work" "$HOME/.config/gh-work"
```

Route files are loaded before the built-in personal routes, allowing overlay
sources to use a dedicated `GH_CONFIG_DIR` without running `gh auth switch`.

## Notes

- `chezmoi diff`/`status`/`verify` default to excluding entry type `scripts`.
  Use `-i scripts` or `-x none` for one-off overrides.
- Keep profile-specific secrets in your chezmoi secret backend, not plaintext
  templates.
- Public signing keys are safe to commit; private keys must stay in
  1Password/agent and out of repo.
- Any new intentional divergence should be added to `docs/drift-exceptions.md`.
