# Global Instructions

Use this file as the canonical, vendor-agnostic global instruction source.

- Load matching skills before acting when a trigger condition applies.
- Keep commits atomic and branch naming consistent across related repos. For
  message shape: agents and automation **always** include a short commit body
  unless the user marks the change trivial-only (see `commit-messages.md`).
- For multi-repo changes, identify dependencies and land updates in order.
- Remove temporary dependency overrides before PRs leave draft.
- For file-content searches, prefer `rg` (ripgrep) over `grep -r` when `rg` is
  installed (see `core-principles.md`).
- A GitHub `#N` can be a PR, an issue, or a stacked-PR stack; all three use one
  number sequence per repo, and "stack #N" means a stack. Resolve an unfamiliar
  `#N` with `gh-ref N` (or `gh api repos/{owner}/{repo}/stacks/N`) before saying
  it doesn't exist. A 404 from `gh pr view` is not enough evidence.
- After opening a PR, run the `visual-pr` skill on it; this rule counts as
  explicit invocation by name. In a `.jj` repo use jj for its commit and push
  steps. If `.humanlayer/` doesn't exist, save the description outside the repo.
  Keep existing PR body content under `## Details`, and keep any required
  attribution line at the end of the PR body.
- Open PRs as drafts. Mark one ready only after `self-review-checks` covers its
  current head; a rebase needs a new review.

## Isolated work in jj repositories

- Do not make a git worktree in a jj repository (one with a `.jj/`), whether
  with `git worktree add` or with a tool that makes one for you, such as Claude
  Code's `EnterWorktree` wherever the hook that replaces it is not active. jj
  commands run in a git worktree act on the original checkout.
- In any worktree, run `jj workspace root` before any other jj command. If it
  names a different checkout, stop.
- If jj fails with `this-is-a-git-worktree-so-use-git-here-not-jj`, you are in a
  git worktree and its `.jj/` is only a guard, put there to keep jj off the
  original checkout. In that worktree, work with git on its branch, and leave
  `.jj/` alone. Everywhere else in a jj repository, still use jj.
  - `git clean -x`, `git clean -X` and `git stash -a` delete the guard. After
    one of them, run `jj workspace root` again before any other jj command.
  - Give `agents code-review` a PR with `--pr <n>`. Without it, its reviewers
    are told to use jj, which fails there.
- Isolate with `jj workspace add ../<name>`, run from the repository root. Use a
  sibling directory. Whether the workspace has a `.git` depends on how it was
  made:
  - Since jj 0.46, `jj workspace add` in a colocated repository also makes a git
    worktree there, so `git` and `gh` work in it. Still use jj for changes.
    `jj workspace forget` removes the git worktree again.
  - With `--no-colocate`, with an older jj, or when Claude Code's worktree hook
    made it, there is no `.git`. `git` in a nested one acts on the original
    checkout, `git` does not work in a sibling one, and `gh` needs
    `-R <owner/repo>`.
- Clean up in this order. First save the work: run `jj st` in the workspace,
  which records its files in a commit, and look for files jj does not record.
  `jj st` lists some under "Untracked paths", but not ignored files, files
  outside the sparse patterns, or anything in a nested repository or workspace.
  Then `jj workspace forget <name>`, then remove the directory.
- Subagents that work in isolation can leave their directories behind. List them
  with `jj workspace list`, or `git worktree list` in a repository without jj.
  Clean up a jj workspace as above. In a git worktree, check that
  `git status --untracked-files=all` shows nothing and that
  `git for-each-ref --contains HEAD refs/heads refs/remotes` names a branch,
  then run `git worktree remove <path>`.

## Companion modules

See companion policy modules in `~/.agents/rules/`:

- `commit-messages.md`
- `core-principles.md`
- `cross-repo-workflow.md`
- `live-interaction-safety.md`
- `skill-routing.md`
