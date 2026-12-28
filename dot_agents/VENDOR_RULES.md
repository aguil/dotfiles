# Vendor Global Rules Scaffold

Canonical source:

- `~/.agents/rules/global-instructions.md`

Reusable policy modules:

- `~/.agents/rules/`

Publisher:

- `~/.agents/scripts/sync-global-rules.sh`

## Recommended strategy

Use **copy mode** by default:

```bash
~/.agents/scripts/sync-global-rules.sh copy
```

Why:

- More resilient when tools overwrite files directly.
- Avoids symlink edge cases in tools that resolve paths in unusual ways.
- Easier to inspect each vendor's currently loaded file independently.

Use **symlink mode** only if you explicitly want a single live file view:

```bash
~/.agents/scripts/sync-global-rules.sh symlink
```

Symlink caveats:

- Vendor tools may replace symlinks with regular files during updates.
- Some backup/sync tools follow links and can create unexpected writes.
- If `~/.agents/rules/global-instructions.md` is unavailable, linked targets
  break.

## Vendor targets

- Claude: `~/.claude/rules/global-instructions.md`
- OpenCode: `~/.config/opencode/AGENTS.md`
- Cursor: `~/.cursor/rules/global-instructions.mdc` (only when `~/.cursor`
  exists)

## Claude overlays for vendor-global extensions

Place Claude-specific overlays in `~/.agents/rules/claude-*.md`.

`sync-global-rules.sh` (copy mode) writes
`~/.claude/rules/global-instructions.md` by **inlining**
`global-instructions.md`, any `claude-*.md` files, and `work-overlay.md` when
that file exists, into one document (with `---` separators). A manifest of `@`
includes would pull the same text, but several Claude clients ask for **separate
read permissions** on each referenced path under `~/.agents`; a single published
file avoids that friction while keeping `~/.agents/rules/` the place to edit.

## Cursor

`sync-global-rules.sh` writes a Cursor user rule, which the Cursor CLI
(`cursor-agent`) applies in every project. The file is always generated, in both
modes, because a rule needs `alwaysApply: true` frontmatter. It holds
`global-instructions.md` and `work-overlay.md` when that file exists, and leaves
out the `claude-*.md` overlays.

Cursor also imports other vendors' files by default, including
`~/.claude/CLAUDE.md` and `~/.claude/skills`, but not `~/.claude/rules`. That is
why Claude's copy lives in `~/.claude/rules`: in `~/.claude/CLAUDE.md` Cursor
would load the rules a second time, along with any `claude-*.md` overlays.
`sync-global-rules.sh` removes a `~/.claude/CLAUDE.md` that an earlier version
generated. It leaves a hand-written one alone and says so.

Skills need no publishing for Cursor. It reads `~/.agents/skills` directly.

## PR descriptions

Agents run the `visual-pr` skill after opening a PR. A rule in
`global-instructions.md` asks for it, and `~/.local/bin/visual-pr-hook` reminds
the agent right after `gh pr create`, `gh pr new`, or `fj pr create` succeeds.
Text that only mentions one of them, in a heredoc, a quoted string, or a
comment, does not count.

- Claude: `PostToolUse` entry merged by `dot_claude/modify_settings.json`.
- Cursor: `postToolUse` entry merged into `~/.cursor/hooks.json` by
  `.chezmoiscripts/run_after_27-cursor-agent-hooks.sh`.

The skill in `dot_agents/skills/visual-pr/` is an unmodified copy of
`humanlayer/skills`; keep local behavior in the rule and hook so it can be
refreshed from upstream.

Both hooks read commands with `dot_local/bin/lib/shell-command-parser.sh`. The
reminder stays silent if that library doesn't load.

## PR readiness

Agents open PRs as drafts and mark them ready only after self-review covers the
current head. A rule asks for it, and `~/.local/bin/self-review-gate` checks it
before the command runs:

| Command                                                              | Result |
| -------------------------------------------------------------------- | ------ |
| `gh pr create` without `--draft`                                     | Denied |
| `gh pr ready`, no review of the head                                 | Denied |
| `gh pr ready`, findings left                                         | Asks   |
| `gh pr ready`, incomplete review                                     | Asks   |
| `gh pr ready`, `gh` or results unusable                              | Asks   |
| PR command in a `bash -c` or `eval` string                           | Asks   |
| PR command in a heredoc that a group or loop pipes to a shell        | Asks   |
| PR command in a heredoc whose opening line ends in a pipe to a shell | Asks   |
| `gh pr ready` after a push in the same command                       | Asks   |
| `gh pr ready` after any other mention of `GH_REPO` or `GH_HOST`      | Asks   |
| PR command over 64 KB, or with a `0x01` byte                         | Asks   |
| The gate fails while checking a PR command                           | Asks   |
| PR command, and the gate can't load its parser                       | Asks   |
| PR command, and a quote, heredoc or `$(` the gate can't follow       | Asks   |
| `gh pr ready`, clean review of the head                              | Passes |

A review counts when a `.agents-code-review/runs/*/result.json` in the PR's
checkout has a matching `pr_number` and `pr_reviewed_head_sha`. The newest match
decides, and it reads `findings` because triage `items` can hide a real finding.

- Claude: `PreToolUse` entry merged by `dot_claude/modify_settings.json`.
- Cursor: `beforeShellExecution` entry merged by
  `.chezmoiscripts/run_after_27-cursor-agent-hooks.sh`.

Hooks only see agent tool calls, so an operator can run either command directly.
The gate doesn't cover the GitHub UI or `gh api`, and without `jq` it lets
everything through.
