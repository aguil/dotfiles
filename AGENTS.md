# agent instructions (dotfiles)

this repository is the **chezmoi source** for this dotfiles setup. it is listed
in `.chezmoiignore` so this file is **not** copied into `$home` on
`chezmoi apply`; it exists here for tools that read repo-root `agents.md`.
`CLAUDE.md` only imports this file, for Claude Code, which does not read
`agents.md` on its own. edit the rules here, and keep them free of instructions
that only one agent can follow.

## github

for work targeting this dotfiles repository on github, use the **`gh`** CLI for
prs, issues, releases, and similar tasks so authentication and host aliases
match your local shell environment.

see also: **`.agents/skills/`** after apply (source: `dot_agents/skills/`),
especially the **`dotfiles-github-cli`** skill.

## version control

if a **`.jj/`** directory exists in this tree, it is a **Jujutsu (jj)**
co-located repo: use **`jj`** for commits, bookmarks, and history; avoid raw
**`git`** commands that rewrite state unless you know the repo is Git-only.

### isolated work

do not make a git worktree in a jj repo, whether with `git worktree add` or with
a tool that makes one for you, such as `EnterWorktree` in Claude Code wherever
this repo's worktree hook is not active. jj does not know about a git worktree
that it did not make, so jj commands run in one act on the original checkout and
move the operator's working copy.

- in any worktree, run `jj workspace root` before any other jj command. if it
  names a different checkout, stop.
- if jj fails with `this-is-a-git-worktree-so-use-git-here-not-jj`, you are in a
  git worktree and its `.jj/` is only a guard, put there to keep jj off the
  original checkout. in that worktree, work with **git** on its branch, and
  leave `.jj/` alone. everywhere else in a jj repo, still use jj.
  - `git clean -x`, `git clean -X` and `git stash -a` delete the guard. after
    one of them, run `jj workspace root` again before any other jj command.
  - give `agents code-review` a pr with `--pr <n>`. without it, the reviewers
    are told to use jj, which fails there.
- to isolate work, run `jj workspace add ../<name>` from the repo root. use a
  **sibling** directory. whether the workspace has a `.git` depends on how it was
  made:
  - since jj 0.46, `jj workspace add` in a colocated repo also makes a git
    worktree there, so `git` and `gh` work in it. still use **jj** for changes.
    `jj workspace forget` removes the git worktree again.
  - with `--no-colocate`, with an older jj, or when this repo's worktree hook
    made it, there is no `.git`. `git` run in one nested inside the repo acts on
    the original checkout, `git` does not work in a sibling one, and `gh` needs
    `-R <owner/repo>`.
- when finished, clean up in this order:
  1. save the work. run `jj st` in the workspace, which records its files in a
     commit. then look for files jj does not record: `jj st` lists some under
     "Untracked paths", but says nothing about ignored files, files outside the
     sparse patterns, or anything inside a nested repo or workspace.
  2. `jj workspace forget <name>`.
  3. remove the directory.

## live systems (tmux, shell, terminal)

do not disrupt operator sessions while editing dotfiles. full policy:
**`dot_agents/rules/live-interaction-safety.md`** (after apply:
`~/.agents/rules/`). repo-specific commands and examples:
**`docs/agent-live-systems.md`**.

minimum bar when touching `dot_tmux.conf*`, shell rc, or
`windows/terminal/settings.json`:

- never run `tmux kill-server` or `kill-session` on the **default** socket to
  "validate" config.
- for tmux runtime experiments, use `-L agent-debug-…` and `kill-server` on that
  socket when done; if you must use the default socket, kill **only** your own
  debug session before ending the task (see `docs/agent-live-systems.md`).
- render templates with `chezmoi execute-template` before apply.
- do not `chezmoi apply --force` interactive files unless the operator asked to
  apply; prefer dry-run first.
- reload (`prefix + r`, new WT tab) is operator-driven unless delegated.
