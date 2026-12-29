#!/usr/bin/env bats

# dot_claude/hooks/executable_agent-worktree.sh makes and deletes the worktrees
# Claude Code asks for, and guards the git worktrees it did not make. It deletes directories, so every test works on
# throwaway repositories under $ROOT, and the hook only ever runs through
# `hook`, which refuses a path outside it. The jj tests need a real jj, which
# CI does not have; the git-only ones run everywhere.

setup() {
  REPO_ROOT="$(cd "${BATS_TEST_DIRNAME}/../../.." && pwd -P)"
  HOOK="$REPO_ROOT/dot_claude/hooks/executable_agent-worktree.sh"
  command -v jq >/dev/null 2>&1 || skip "jq not installed"

  REAL_JJ="$(PATH="$PATH:$HOME/.cargo/bin:/opt/homebrew/bin:/usr/local/bin" command -v jj || true)"
  ROOT="$(mktemp -d "${BATS_TEST_TMPDIR:?}/agent-worktree.XXXXXX")"
  ROOT="$(cd "$ROOT" && pwd -P)"
  mkdir "$ROOT/home" "$ROOT/tmp" "$ROOT/bin" "$ROOT/work"
  REPO="$ROOT/work/repo"
  OUT="$ROOT/out"
  ERR="$ROOT/err"

  # Nothing of the operator's: no signing, no identity, no ignore rules.
  export HOME="$ROOT/home" TMPDIR="$ROOT/tmp"
  export XDG_CONFIG_HOME="$HOME/.config" XDG_STATE_HOME="$HOME/.state" XDG_CACHE_HOME="$HOME/.cache"
  export GIT_CONFIG_NOSYSTEM=1 GIT_CONFIG_GLOBAL="$HOME/gitconfig" JJ_CONFIG="$HOME/jj.toml"
  unset GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE
  printf '[user]\n\tname = t\n\temail = t@example.com\n[init]\n\tdefaultBranch = main\n' >"$GIT_CONFIG_GLOBAL"
  printf 'user.name = "t"\nuser.email = "t@example.com"\nsigning.behavior = "drop"\n' >"$JJ_CONFIG"
  if [ -n "$REAL_JJ" ]; then
    ln -s "$REAL_JJ" "$ROOT/bin/jj"
  fi
  PATH="$ROOT/bin:$PATH"
}

need_jj() {
  [ -n "$REAL_JJ" ] || skip "jj not installed"
}

# Fail unless $1 is a normalized path below $ROOT.
in_sandbox() {
  case "${ROOT:?}" in /*/agent-worktree.??????) ;; *) return 1 ;; esac
  case "$1" in *"/../"* | *"/.." | *"/./"*) return 1 ;; esac
  case "$1" in "$ROOT"/?*) ;; *) return 1 ;; esac
}

# hook create NAME CWD | hook remove PATH [CWD] | hook guard CWD: run the hook
# as Claude Code does. Sets STATUS; output goes to $OUT and $ERR.
hook() {
  local input where
  case "$1" in
    create)
      where="$3"
      input="$(jq -n --arg n "$2" --arg c "$3" '{hook_event_name: "WorktreeCreate", name: $n, cwd: $c}')"
      ;;
    remove)
      where="${3:-$2}"
      in_sandbox "$2" || {
        echo "test bug: remove outside the sandbox: '$2'" >&2
        exit 99
      }
      input="$(jq -n --arg p "$2" --arg c "$where" '{hook_event_name: "WorktreeRemove", worktree_path: $p, cwd: $c}')"
      ;;
    guard)
      where="$2"
      input="$(jq -n --arg c "$2" '{hook_event_name: "SessionStart", source: "startup", cwd: $c}')"
      ;;
  esac
  in_sandbox "$where" || {
    echo "test bug: hook outside the sandbox: '$where'" >&2
    exit 99
  }
  STATUS=0
  (cd "$where" && exec bash "$HOOK" "$1") <<<"$input" >"$OUT" 2>"$ERR" || STATUS=$?
  sed 's/^/  hook: /' "$OUT" "$ERR"
}

last_line() { tail -n 1 "$OUT"; }

# Succeed if the hook's messages contain $1.
said() { grep -Fq -- "$1" "$ERR"; }

commit_file() {
  mkdir -p "$(dirname "$1/$2")"
  echo "$2" >"$1/$2"
  git -C "$1" add -- "$2"
  git -C "$1" commit -qm "add $2"
}

make_git_repo() {
  git init -q "$1"
  commit_file "$1" a.txt
  commit_file "$1" docs/d.txt
}

make_jj_repo() {
  need_jj
  make_git_repo "$1"
  (cd "$1" && jj git init --colocate) >/dev/null 2>&1
}

# Give the repository at $1 a remote whose default branch is one commit behind.
add_remote() {
  git clone -q --bare "$1" "$1-remote.git"
  git -C "$1" remote add origin "$1-remote.git"
  git -C "$1" fetch -q origin
  git -C "$1" remote set-head origin main
  commit_file "$1" local-only.txt
}

peek() {
  local dir="$1"
  shift
  jj -R "$dir" --ignore-working-copy --no-pager --color=never "$@"
}

change_at() { peek "$1" log --no-graph -r "$2" -T 'change_id ++ "\n"'; }
commit_at() { peek "$1" log --no-graph -r "$2" -T 'commit_id ++ "\n"'; }
workspaces() { peek "$1" workspace list -T 'name ++ "\n"'; }

# Everything a refusal must leave alone: files with their contents, workspaces,
# git worktrees and branches.
state() {
  (cd "$ROOT/work" && find . \( -name .git -o -name .jj \) -prune -print -o -type f -exec cksum {} + -o -print | sort)
  if [ -d "$REPO/.jj" ]; then
    peek "$REPO" workspace list -T 'name ++ " " ++ target.change_id() ++ "\n"'
  fi
  git -C "$REPO" worktree list --porcelain
  git -C "$REPO" for-each-ref refs/heads refs/remotes
}

# The remove hook refuses $1, and everything is still there.
refuses_to_remove() {
  local before
  before="$(state)"
  hook remove "$1" "${2:-$REPO}"
  [ "$STATUS" -ne 0 ]
  [ -s "$ERR" ]
  [ -d "$1" ]
  diff <(printf '%s\n' "$before") <(state)
}

# The create hook refuses name $1 from $2, and changes nothing.
refuses_to_create() {
  local before
  before="$(state)"
  hook create "$1" "$2"
  [ "$STATUS" -ne 0 ]
  [ -s "$ERR" ]
  [ ! -s "$OUT" ]
  diff <(printf '%s\n' "$before") <(state)
}

# Put a jj on PATH that fails when its arguments contain $1. With $2 = after,
# it does the work first.
break_jj() {
  rm "$ROOT/bin/jj"
  cat >"$ROOT/bin/jj" <<SH
#!/usr/bin/env bash
case " \$* " in
  *" $1 "*)
    [ "${2:-}" != after ] || "$REAL_JJ" "\$@"
    echo "jj: broken by the test" >&2
    exit 1
    ;;
esac
exec "$REAL_JJ" "\$@"
SH
  chmod +x "$ROOT/bin/jj"
}

fix_jj() {
  rm "$ROOT/bin/jj"
  ln -s "$REAL_JJ" "$ROOT/bin/jj"
}

# --- create in a jj repository ------------------------------------------------

@test "create makes a jj workspace" {
  make_jj_repo "$REPO"
  add_remote "$REPO"
  jj -R "$REPO" st >/dev/null 2>&1
  at="$(change_at "$REPO" @)"

  hook create fix-1 "$REPO/docs"
  [ "$STATUS" -eq 0 ]
  place="$REPO.worktrees/fix-1"
  [ "$(last_line)" = "$place" ]
  [ "$(cat "$OUT")" = "$place" ]
  [ "$(cd "$place" && jj workspace root)" = "$place" ]
  [ "$(cat "$place/a.txt")" = a.txt ]

  # From the remote's default branch, not from the local commit after it.
  [ "$(commit_at "$place" @-)" = "$(git -C "$REPO" rev-parse origin/main)" ]
  [ ! -e "$place/local-only.txt" ]

  # Not a git worktree as well, which jj makes by default since 0.46.
  [ ! -e "$place/.git" ]
  [ "$(git -C "$REPO" worktree list | wc -l)" -eq 1 ]
  [ ! -e "$REPO/.claude" ]
  [ "$(change_at "$REPO" @)" = "$at" ]
  # The point of it all: jj in the new workspace leaves the original alone.
  (cd "$place" && jj new) >/dev/null 2>&1
  [ "$(change_at "$REPO" @)" = "$at" ]
}

@test "create starts from the parent when trunk is the root: no remote" {
  make_jj_repo "$REPO"
  echo unfinished >"$REPO/unfinished.txt"
  hook create a "$REPO"
  [ "$STATUS" -eq 0 ]
  [ "$(commit_at "$REPO.worktrees/a" @-)" = "$(git -C "$REPO" rev-parse main)" ]
  [ ! -e "$REPO.worktrees/a/unfinished.txt" ]
  [ -e "$REPO/unfinished.txt" ]
}

@test "create starts from the parent when trunk is the root: a remote jj does not know" {
  make_jj_repo "$REPO"
  git clone -q --bare "$REPO" "$REPO-remote.git"
  git -C "$REPO" remote add elsewhere "$REPO-remote.git"
  jj -R "$REPO" git fetch --remote elsewhere >/dev/null 2>&1
  [ "$(commit_at "$REPO" 'trunk()')" = 0000000000000000000000000000000000000000 ]
  hook create a "$REPO"
  [ "$STATUS" -eq 0 ]
  [ "$(commit_at "$REPO.worktrees/a" @-)" = "$(git -C "$REPO" rev-parse main)" ]
}

@test "create from a second workspace goes beside the original" {
  make_jj_repo "$REPO"
  second="$ROOT/work/elsewhere/second"
  mkdir "$ROOT/work/elsewhere"
  jj -R "$REPO" workspace add --name second "$second" >/dev/null 2>&1
  (cd "$second" && echo s >s.txt && jj commit -m second) >/dev/null 2>&1
  original_at="$(change_at "$REPO" @)"
  second_at="$(change_at "$second" @)"

  hook create third "$second/docs"
  [ "$STATUS" -eq 0 ]
  [ "$(last_line)" = "$REPO.worktrees/third" ]
  # trunk() is the root here, so it starts from this session's parent commit.
  [ "$(commit_at "$REPO.worktrees/third" @-)" = "$(commit_at "$second" @-)" ]
  [ -e "$REPO.worktrees/third/s.txt" ]
  [ "$(change_at "$REPO" @)" = "$original_at" ]
  [ "$(change_at "$second" @)" = "$second_at" ]
}

@test "create prints the real path through a symlink" {
  make_jj_repo "$REPO"
  ln -s "$ROOT/work" "$ROOT/link"
  hook create a "$ROOT/link/repo/docs"
  [ "$STATUS" -eq 0 ]
  [ "$(last_line)" = "$REPO.worktrees/a" ]
  [ "$(cd "$(last_line)" && pwd -P)" = "$(last_line)" ]
}

@test "create flattens a slash in the name" {
  make_jj_repo "$REPO"
  hook create team/fix "$REPO"
  [ "$STATUS" -eq 0 ]
  [ "$(last_line)" = "$REPO.worktrees/team+fix" ]
  [ -d "$REPO.worktrees/team+fix/.jj" ]
  [ ! -e "$REPO.worktrees/team" ]
}

@test "create after a plain git commit loses nothing" {
  make_jj_repo "$REPO"
  echo mine >"$REPO/unfinished.txt"
  jj -R "$REPO" st >/dev/null 2>&1
  old="$(commit_at "$REPO" @)"
  # jj has not seen this edit or this commit. Like any jj command, making the
  # workspace imports both, and gives @ a new change ID on the new HEAD.
  echo more >>"$REPO/unfinished.txt"
  git -C "$REPO" commit -q --allow-empty -m "plain git"
  hook create a "$REPO"
  [ "$STATUS" -eq 0 ]
  [ "$(commit_at "$REPO" @-)" = "$(git -C "$REPO" rev-parse HEAD)" ]
  [ "$(cat "$REPO/unfinished.txt")" = "mine
more" ]
  [ "$(peek "$REPO" file show -r @ 'root:"unfinished.txt"')" = "mine
more" ]
  peek "$REPO" log --no-graph -T 'commit_id ++ "\n"' | grep -qx "$old"
}

@test "create refuses a name that is not one folder" {
  make_git_repo "$REPO"
  for name in "" . .. -x $'a\nb'; do
    refuses_to_create "$name" "$REPO"
  done
}

@test "create serves the jj repository when the session is in a git worktree of it" {
  make_jj_repo "$REPO"
  git -C "$REPO" worktree add -q "$ROOT/work/old" -b old
  hook create a "$ROOT/work/old"
  [ "$STATUS" -eq 0 ]
  [ "$(last_line)" = "$REPO.worktrees/a" ]
  [ -d "$REPO.worktrees/a/.jj" ]
}

@test "create fails without jj" {
  make_jj_repo "$REPO"
  rm "$ROOT/bin/jj"
  PATH=/usr/bin:/bin
  if PATH="$PATH:/opt/homebrew/bin:/usr/local/bin" command -v jj >/dev/null; then
    skip "jj is installed in a place the hook always looks"
  fi
  before="$(cd "$ROOT/work" && find . -name .git -prune -o -print | sort)"
  hook create a "$REPO"
  [ "$STATUS" -ne 0 ]
  said "cannot find 'jj'"
  [ ! -s "$OUT" ]
  [ "$(cd "$ROOT/work" && find . -name .git -prune -o -print | sort)" = "$before" ]
  [ "$(git -C "$REPO" worktree list | wc -l)" -eq 1 ]
}

@test "create finds jj off PATH" {
  make_jj_repo "$REPO"
  rm "$ROOT/bin/jj"
  mkdir -p "$HOME/.cargo/bin"
  ln -s "$REAL_JJ" "$HOME/.cargo/bin/jj"
  (
    PATH=/usr/bin:/bin
    hook create a "$REPO"
    [ "$STATUS" -eq 0 ]
  )
  [ -d "$REPO.worktrees/a/.jj" ]
}

@test "create cleans up when jj fails" {
  make_jj_repo "$REPO"
  for when in before after; do
    break_jj "workspace add" "$when"
    refuses_to_create a "$REPO"
    said "jj: broken by the test"
    said "jj could not make a workspace"
    [ ! -e "$REPO.worktrees" ]
    fix_jj
  done
  break_jj log
  refuses_to_create a "$REPO"
  [ ! -e "$REPO.worktrees" ]
  # Nothing left over stops the next try.
  fix_jj
  hook create a "$REPO"
  [ "$STATUS" -eq 0 ]
}

@test "create keeps a directory it did not make" {
  make_jj_repo "$REPO"
  mkdir "$REPO.worktrees"
  break_jj "workspace add" after
  refuses_to_create a "$REPO"
  [ -d "$REPO.worktrees" ]
  [ ! -e "$REPO.worktrees/a" ]
  mkdir "$REPO.worktrees/a"
  refuses_to_create a "$REPO"
  [ -d "$REPO.worktrees/a" ]
}

@test "only one of several creates with the same name wins" {
  make_jj_repo "$REPO"
  input="$(jq -n --arg c "$REPO" '{name: "a", cwd: $c}')"
  for i in 1 2 3 4; do
    (bash "$HOOK" create <<<"$input" >"$ROOT/out.$i" 2>/dev/null || true) &
  done
  wait
  # A loser must not clean up what the winner made.
  [ "$(cat "$ROOT"/out.* | sort -u)" = "$REPO.worktrees/a" ]
  [ "$(cd "$REPO.worktrees/a" && jj workspace root)" = "$REPO.worktrees/a" ]
}

@test "hooks work in a jj repository with no .git" {
  need_jj
  jj git init --no-colocate "$REPO" >/dev/null 2>&1
  (cd "$REPO" && echo a >a.txt && jj commit -m first) >/dev/null 2>&1
  hook create a "$REPO"
  [ "$STATUS" -eq 0 ]
  place="$(last_line)"
  [ "$place" = "$REPO.worktrees/a" ]
  [ -e "$place/a.txt" ]
  echo new >"$place/new.txt"
  at="$(change_at "$place" @)"
  hook remove "$place"
  [ "$STATUS" -eq 0 ]
  [ ! -e "$place" ]
  [ "$(peek "$REPO" file show -r "$at" 'root:"new.txt"')" = new ]
}

# --- create: a name that is taken ---------------------------------------------

@test "create reopens an existing name: jj" {
  make_jj_repo "$REPO"
  hook create a "$REPO"
  place="$(last_line)"
  echo work >"$place/work.txt"
  before="$(state)"
  at="$(commit_at "$place" @)"
  hook create a "$REPO/docs"
  [ "$STATUS" -eq 0 ]
  [ "$(cat "$OUT")" = "$place" ]
  [ "$(state)" = "$before" ]
  [ "$(commit_at "$place" @)" = "$at" ]
}

@test "a second workspace on the same commit does not confuse the hooks" {
  make_jj_repo "$REPO"
  hook create a "$REPO"
  place="$(last_line)"
  # jj names both workspaces when asked which one is on this commit.
  jj -R "$REPO" workspace add --name twin "$ROOT/work/twin" >/dev/null 2>&1
  (cd "$ROOT/work/twin" && jj edit a@) >/dev/null 2>&1
  [ "$(commit_at "$place" @)" = "$(commit_at "$ROOT/work/twin" @)" ]
  hook create a "$REPO"
  [ "$STATUS" -eq 0 ]
  [ "$(cat "$OUT")" = "$place" ]
  hook remove "$place"
  [ "$STATUS" -eq 0 ]
  [ ! -e "$place" ]
  [ -d "$ROOT/work/twin/.jj" ]
  [ "$(workspaces "$REPO")" = "default
twin" ]
}

@test "create reopens an existing name: git-only" {
  make_git_repo "$REPO"
  hook create a "$REPO"
  place="$(last_line)"
  commit_file "$place" mine.txt
  echo work >"$place/work.txt"
  before="$(state)"
  hook create a "$place"
  [ "$STATUS" -eq 0 ]
  [ "$(cat "$OUT")" = "$place" ]
  [ "$(state)" = "$before" ]
}

@test "create refuses a directory that is not ours" {
  make_jj_repo "$REPO"
  make_jj_repo "$ROOT/work/other"
  mkdir -p "$REPO.worktrees/plain"
  echo keep >"$REPO.worktrees/plain/keep.txt"
  echo keep >"$REPO.worktrees/file"
  jj -R "$ROOT/work/other" workspace add --name theirs "$REPO.worktrees/theirs" >/dev/null 2>&1
  jj -R "$REPO" workspace add --name gone "$REPO.worktrees/gone" >/dev/null 2>&1
  jj -R "$REPO" workspace forget gone >/dev/null 2>&1
  jj -R "$REPO" workspace add --name real "$REPO.worktrees/real" >/dev/null 2>&1
  cp -R "$REPO.worktrees/real" "$REPO.worktrees/copy"
  git -C "$REPO" worktree add -q "$REPO.worktrees/gitwt" -b gitwt
  ln -s "$ROOT/work/other" "$REPO.worktrees/link"
  for name in plain file theirs gone copy gitwt link; do
    refuses_to_create "$name" "$REPO"
  done
}

@test "git-only create refuses a directory that is not ours" {
  make_git_repo "$REPO"
  make_git_repo "$ROOT/work/other"
  trees="$REPO/.claude/worktrees"
  mkdir -p "$trees/plain"
  git -C "$ROOT/work/other" worktree add -q "$trees/theirs" -b theirs
  git -C "$REPO" worktree add -q "$trees/real" -b real
  cp -R "$trees/real" "$trees/copy"
  ln -s "$ROOT/work/other" "$trees/link"
  for name in plain theirs copy link; do
    refuses_to_create "$name" "$REPO"
  done
}

@test "create refuses to go through a symlink" {
  make_git_repo "$REPO"
  mkdir "$ROOT/work/target"
  ln -s "$ROOT/work/target" "$REPO/.claude"
  refuses_to_create a "$REPO"
  said "is a symlink"
  need_jj
  make_jj_repo "$ROOT/work/two"
  ln -s "$ROOT/work/target" "$ROOT/work/two.worktrees"
  hook create a "$ROOT/work/two"
  [ "$STATUS" -ne 0 ]
  [ -z "$(ls -A "$ROOT/work/target")" ]
}

@test "create never reopens a workspace elsewhere" {
  make_jj_repo "$REPO"
  jj -R "$REPO" workspace add --name by-hand "$ROOT/work/by-hand" >/dev/null 2>&1
  for name in default by-hand; do
    refuses_to_create "$name" "$REPO"
    said "already has a workspace named '$name'"
    [ ! -e "$REPO.worktrees" ]
  done
}

@test "create ignores an old git worktree in a jj repository" {
  make_jj_repo "$REPO"
  git -C "$REPO" worktree add -q "$REPO/.claude/worktrees/a" -b worktree-a
  hook create a "$REPO"
  [ "$STATUS" -eq 0 ]
  [ "$(last_line)" = "$REPO.worktrees/a" ]
  [ -d "$REPO.worktrees/a/.jj" ]
  [ -d "$REPO/.claude/worktrees/a" ]
}

# --- create: which repository -------------------------------------------------

@test "create serves the nearest repository" {
  make_jj_repo "$REPO"
  make_git_repo "$REPO/vendor/inner"
  at="$(change_at "$REPO" @)"
  hook create a "$REPO/vendor/inner/docs"
  [ "$STATUS" -eq 0 ]
  [ "$(last_line)" = "$REPO/vendor/inner/.claude/worktrees/a" ]
  [ "$(git -C "$(last_line)" branch --show-current)" = worktree-a ]
  [ ! -e "$REPO.worktrees" ]
  [ "$(workspaces "$REPO")" = default ]
  [ "$(change_at "$REPO" @)" = "$at" ]
}

@test "create fails outside a repository" {
  mkdir "$ROOT/work/plain"
  hook create a "$ROOT/work/plain"
  [ "$STATUS" -ne 0 ]
  said "not in a jj or git repository"
  [ ! -s "$OUT" ]
  [ "$(find "$ROOT/work")" = "$ROOT/work
$ROOT/work/plain" ]
}

@test "create fails when the repository has no main checkout" {
  make_git_repo "$ROOT/work/seed"
  git clone -q --bare "$ROOT/work/seed" "$ROOT/work/bare.git"
  git -C "$ROOT/work/bare.git" worktree add -q "$ROOT/work/tree" main
  hook create a "$ROOT/work/tree"
  [ "$STATUS" -ne 0 ]
  said "no main checkout"
  [ ! -s "$OUT" ]
  [ ! -e "$ROOT/work/tree/.claude" ]
}

# --- create in a git-only repository ------------------------------------------

@test "git-only create matches the default" {
  make_git_repo "$REPO"
  add_remote "$REPO"
  hook create team/fix "$REPO/docs"
  [ "$STATUS" -eq 0 ]
  place="$REPO/.claude/worktrees/team+fix"
  [ "$(cat "$OUT")" = "$place" ]
  [ "$(git -C "$place" branch --show-current)" = worktree-team+fix ]
  [ "$(git -C "$place" rev-parse HEAD)" = "$(git -C "$REPO" rev-parse origin/main)" ]
  [ "$(git -C "$REPO" rev-parse main)" != "$(git -C "$REPO" rev-parse origin/main)" ]
  # It must not track the remote's default branch, or `git push` could target it.
  run git -C "$place" rev-parse --abbrev-ref '@{upstream}'
  [ "$status" -ne 0 ]
}

@test "git-only create starts from HEAD without a remote default branch" {
  make_git_repo "$REPO"
  git -C "$REPO" switch -qc topic
  commit_file "$REPO" topic.txt
  hook create a "$REPO"
  [ "$STATUS" -eq 0 ]
  [ "$(git -C "$(last_line)" rev-parse HEAD)" = "$(git -C "$REPO" rev-parse topic)" ]
  # From a second worktree: its own HEAD, in the main checkout's place.
  commit_file "$(last_line)" more.txt
  first="$(last_line)"
  hook create b "$first"
  [ "$STATUS" -eq 0 ]
  [ "$(last_line)" = "$REPO/.claude/worktrees/b" ]
  [ "$(git -C "$(last_line)" rev-parse HEAD)" = "$(git -C "$first" rev-parse HEAD)" ]
}

@test "git-only create keeps an existing branch's commits" {
  make_git_repo "$REPO"
  git -C "$REPO" switch -qc worktree-a
  commit_file "$REPO" unmerged.txt
  tip="$(git -C "$REPO" rev-parse HEAD)"
  git -C "$REPO" switch -q main
  hook create a "$REPO"
  [ "$STATUS" -eq 0 ]
  [ "$(git -C "$(last_line)" rev-parse HEAD)" = "$tip" ]
  [ "$(git -C "$REPO" rev-parse worktree-a)" = "$tip" ]
  [ "$(git -C "$(last_line)" branch --show-current)" = worktree-a ]
}

@test "git-only create cleans up when git fails" {
  make_git_repo "$REPO"
  # git makes the worktree and the branch, and then reports this failure.
  printf '#!/bin/sh\necho "post-checkout says no" >&2\nexit 1\n' >"$REPO/.git/hooks/post-checkout"
  chmod +x "$REPO/.git/hooks/post-checkout"
  refuses_to_create a "$REPO"
  said "post-checkout says no"
  [ ! -e "$REPO/.claude" ]

  # What was there before stays, a branch of that name included.
  mkdir -p "$REPO/.claude/worktrees"
  echo keep >"$REPO/.claude/settings.json"
  git -C "$REPO" branch worktree-b
  refuses_to_create a "$REPO"
  refuses_to_create b "$REPO"
  [ -d "$REPO/.claude/worktrees" ]
  [ ! -e "$REPO/.claude/worktrees/a" ]
  git -C "$REPO" show-ref --verify --quiet refs/heads/worktree-b

  # A repository with no commit has nothing to start from.
  git init -q "$ROOT/work/empty"
  hook create a "$ROOT/work/empty"
  [ "$STATUS" -ne 0 ]
  said "no commit to start from"
  [ ! -e "$ROOT/work/empty/.claude" ]
}

@test "git-only create refuses a branch in use elsewhere" {
  make_git_repo "$REPO"
  git -C "$REPO" worktree add -q "$ROOT/work/elsewhere" -b worktree-a
  refuses_to_create a "$REPO"
  said "worktree-a"
  said "$ROOT/work/elsewhere"
  [ ! -e "$REPO/.claude" ]
  [ "$(git -C "$ROOT/work/elsewhere" branch --show-current)" = worktree-a ]
}

# --- remove in a jj repository ------------------------------------------------

@test "remove keeps unrecorded work in jj" {
  make_jj_repo "$REPO"
  hook create a "$REPO"
  place="$(last_line)"
  # No jj command has seen any of these.
  echo changed >"$place/a.txt"
  echo new >"$place/new file.txt"
  printf 'odd\n' >"$place/"$'odd\nname'
  echo '*.log' >"$place/.gitignore"
  echo noise >"$place/debug.log"
  at="$(change_at "$place" @)"

  hook remove "$place"
  [ "$STATUS" -eq 0 ]
  [ ! -e "$place" ]
  [ "$(workspaces "$REPO")" = default ]
  # The default log, as the operator would look for it.
  peek "$REPO" log --no-graph -T 'change_id ++ "\n"' | grep -qx "$at"
  [ "$(peek "$REPO" file show -r "$at" 'root:"a.txt"')" = changed ]
  [ "$(peek "$REPO" file show -r "$at" 'root:"new file.txt"')" = new ]
  peek "$REPO" file list -r "$at" | grep -q 'odd'
  [ -d "$REPO/docs" ]
}

@test "remove keeps commits under an empty working copy" {
  make_jj_repo "$REPO"
  hook create a "$REPO"
  place="$(last_line)"
  echo done >"$place/done.txt"
  (cd "$place" && jj commit -m finished) >/dev/null 2>&1
  at="$(change_at "$place" @-)"
  hook remove "$place"
  [ "$STATUS" -eq 0 ]
  [ ! -e "$place" ]
  peek "$REPO" log --no-graph -T 'change_id ++ "\n"' | grep -qx "$at"
}

@test "remove works from a renamed workspace and leaves the others" {
  make_jj_repo "$REPO"
  hook create a "$REPO"
  hook create b "$REPO"
  (cd "$REPO.worktrees/a" && jj workspace rename renamed) >/dev/null 2>&1
  hook remove "$REPO.worktrees/a/" "$REPO.worktrees/a"
  [ "$STATUS" -eq 0 ]
  [ ! -e "$REPO.worktrees/a" ]
  [ -d "$REPO.worktrees/b" ]
  [ "$(workspaces "$REPO")" = "b
default" ]
}

@test "remove refuses when a file is too large" {
  make_jj_repo "$REPO"
  hook create a "$REPO"
  place="$(last_line)"
  dd if=/dev/zero of="$place/big.bin" bs=1024 count=2048 2>/dev/null
  refuses_to_remove "$place"
  said big.bin
}

@test "remove refuses a file jj is told not to track" {
  make_jj_repo "$REPO"
  printf 'snapshot.auto-track = "none()"\n' >>"$JJ_CONFIG"
  hook create a "$REPO"
  echo new >"$(last_line)/new.txt"
  refuses_to_remove "$(last_line)"
  said new.txt
}

@test "remove refuses a nested repository" {
  make_jj_repo "$REPO"
  hook create a "$REPO"
  place="$(last_line)"
  make_git_repo "$place/docs/inner"
  refuses_to_remove "$place"
  said docs/inner
  rm -rf "$place/docs/inner"
  # Empty, so that no file gives it away.
  git init -q "$place/empty"
  refuses_to_remove "$place"
  said "$place/empty"
  rm -rf "$place/empty"
  # At the top, beside .jj.
  git init -q "$place"
  refuses_to_remove "$place"
  rm -rf "$place/.git"
  # In an ignored directory it goes, as ignored files do.
  echo 'vendor/' >"$place/.gitignore"
  make_git_repo "$place/vendor/dep"
  hook remove "$place"
  [ "$STATUS" -eq 0 ]
  [ ! -e "$place" ]
}

@test "remove refuses a workspace that is also a git worktree" {
  make_jj_repo "$REPO"
  jj workspace add --help | grep -q -- --no-colocate || skip "this jj makes no git worktrees"
  place="$REPO.worktrees/a"
  mkdir "$REPO.worktrees"
  jj -R "$REPO" workspace add --colocate "$place" >/dev/null 2>&1
  [ -f "$place/.git" ]
  echo new >"$place/new.txt"
  at="$(change_at "$place" @)"
  refuses_to_remove "$place"
  said "jj git colocation disable"

  # The advice works, and the file jj had not seen is kept.
  (cd "$place" && jj git colocation disable) >/dev/null 2>&1
  hook remove "$place"
  [ "$STATUS" -eq 0 ]
  [ ! -e "$place" ]
  [ "$(git -C "$REPO" worktree list | wc -l)" -eq 1 ]
  [ "$(peek "$REPO" file show -r "$at" 'root:"new.txt"')" = new ]
}

@test "remove refuses a nested workspace" {
  make_jj_repo "$REPO"
  hook create a "$REPO"
  place="$(last_line)"
  jj -R "$REPO" workspace add --name inner "$place/inner" >/dev/null 2>&1
  refuses_to_remove "$place"
  said "$place/inner"
  jj -R "$REPO" workspace forget inner >/dev/null 2>&1
  rm -rf "$place/inner"
  # A repository made over files the outer commit already has.
  jj git init --no-colocate "$place/docs" >/dev/null 2>&1
  refuses_to_remove "$place"
  said "$place/docs"
}

@test "remove refuses a file outside the sparse patterns" {
  make_jj_repo "$REPO"
  hook create a "$REPO"
  place="$(last_line)"
  (cd "$place" && jj sparse set --clear --add a.txt) >/dev/null 2>&1
  [ ! -e "$place/docs" ]
  echo new >"$place/new.txt"
  refuses_to_remove "$place"
  said new.txt
  rm "$place/new.txt"
  # The commit has a file of this name, with other contents.
  mkdir "$place/docs"
  echo different >"$place/docs/d.txt"
  refuses_to_remove "$place"
  said docs/d.txt
  rm -r "$place/docs"
  hook remove "$place"
  [ "$STATUS" -eq 0 ]
  [ ! -e "$place" ]
}

@test "remove refuses when jj fails" {
  make_jj_repo "$REPO"
  hook create a "$REPO"
  place="$(last_line)"
  echo work >"$place/work.txt"
  for call in "workspace list" "workspace root" "git root" log "sparse list" "file list" "workspace forget"; do
    break_jj "$call"
    before="$(find "$place" -name .jj -prune -o -type f -exec cksum {} + | sort)"
    hook remove "$place"
    [ "$STATUS" -ne 0 ]
    said "jj: broken by the test"
    [ "$(find "$place" -name .jj -prune -o -type f -exec cksum {} + | sort)" = "$before" ]
    fix_jj
    [ "$(workspaces "$REPO")" = "a
default" ]
  done
  # Not a stub: jj refuses to save from a stale workspace.
  jj -R "$REPO" restore --from 'root()' --into 'a@' --ignore-working-copy >/dev/null 2>&1
  refuses_to_remove "$place"
  said stale
}

# --- remove: only what is ours ------------------------------------------------

@test "remove refuses the original checkout: jj" {
  make_jj_repo "$REPO"
  refuses_to_remove "$REPO"
  said "original checkout"
  # Even one that sits where a worktree would.
  make_jj_repo "$REPO.worktrees/x"
  refuses_to_remove "$REPO.worktrees/x"
}

@test "remove refuses the original checkout: git-only" {
  make_git_repo "$REPO"
  refuses_to_remove "$REPO"
  said "original checkout"
  make_git_repo "$REPO/.claude/worktrees/x"
  refuses_to_remove "$REPO/.claude/worktrees/x"
}

@test "remove refuses a workspace elsewhere" {
  make_jj_repo "$REPO"
  jj -R "$REPO" workspace add --name by-hand "$ROOT/work/by-hand" >/dev/null 2>&1
  refuses_to_remove "$ROOT/work/by-hand"
  # In the place, but one level too deep.
  mkdir -p "$REPO.worktrees/deep"
  jj -R "$REPO" workspace add --name er "$REPO.worktrees/deep/er" >/dev/null 2>&1
  refuses_to_remove "$REPO.worktrees/deep/er"
  # A git worktree of a jj repository, in either place.
  git -C "$REPO" worktree add -q "$REPO/.claude/worktrees/old" -b old
  refuses_to_remove "$REPO/.claude/worktrees/old"
  git -C "$REPO" worktree add -q "$REPO.worktrees/old2" -b old2
  refuses_to_remove "$REPO.worktrees/old2"
}

@test "git-only remove refuses a worktree elsewhere" {
  make_git_repo "$REPO"
  git -C "$REPO" worktree add -q "$ROOT/work/by-hand" -b by-hand
  refuses_to_remove "$ROOT/work/by-hand"
}

@test "remove refuses an unrelated directory" {
  make_jj_repo "$REPO"
  hook create a "$REPO"
  mkdir "$REPO.worktrees/plain" "$ROOT/work/plain"
  echo keep >"$REPO.worktrees/plain/keep.txt"
  refuses_to_remove "$REPO.worktrees/plain"
  refuses_to_remove "$ROOT/work/plain"
  refuses_to_remove "$REPO.worktrees"
  refuses_to_remove "$REPO.worktrees/a/docs"
  # A copy names the workspace it was copied from, and must not take it along.
  cp -R "$REPO.worktrees/a" "$REPO.worktrees/copy"
  echo work >"$REPO.worktrees/copy/work.txt"
  refuses_to_remove "$REPO.worktrees/copy"
  # A symlink to a real one.
  ln -s "$REPO.worktrees/a" "$REPO.worktrees/link"
  refuses_to_remove "$REPO.worktrees/link"
  [ -L "$REPO.worktrees/link" ]
  # A workspace jj has forgotten: nothing would save its files.
  jj -R "$REPO" workspace forget a >/dev/null 2>&1
  refuses_to_remove "$REPO.worktrees/a"
}

@test "the hook refuses input without a usable path" {
  for input in '' '{}' '{"worktree_path":""}' '{"worktree_path":"/"}' '{"worktree_path":"///"}' \
    '{"worktree_path":"relative"}' '{"worktree_path":null}'; do
    STATUS=0
    (cd "$ROOT/work" && bash "$HOOK" remove <<<"$input") >"$OUT" 2>"$ERR" || STATUS=$?
    [ "$STATUS" -ne 0 ]
    [ -s "$ERR" ]
  done
  for input in '{}' '{"name":"a"}' '{"name":"a","cwd":""}' '{"name":"a","cwd":"x"}' '{"cwd":"/"}'; do
    STATUS=0
    (cd "$ROOT/work" && bash "$HOOK" create <<<"$input") >"$OUT" 2>"$ERR" || STATUS=$?
    [ "$STATUS" -ne 0 ]
    [ ! -s "$OUT" ]
  done
}

# --- signing ------------------------------------------------------------------

@test "hooks work when signing fails" {
  make_jj_repo "$REPO"
  cat >>"$JJ_CONFIG" <<'TOML'
[signing]
behavior = "own"
backend = "ssh"
key = "ssh-ed25519 AAAA"
backends.ssh.program = "false"
TOML
  sed -i.bak '/^signing.behavior/d' "$JJ_CONFIG"
  git config --global commit.gpgSign true
  git config --global gpg.program false
  config="$(cat "$JJ_CONFIG" "$GIT_CONFIG_GLOBAL" "$REPO/.git/config")"
  # Signing does fail here.
  run jj -R "$REPO" new
  [ "$status" -ne 0 ]

  hook create a "$REPO"
  [ "$STATUS" -eq 0 ]
  place="$(last_line)"
  echo new >"$place/new.txt"
  at="$(change_at "$place" @)"
  hook remove "$place"
  [ "$STATUS" -eq 0 ]
  [ ! -e "$place" ]
  [ "$(peek "$REPO" file show -r "$at" 'root:"new.txt"')" = new ]

  plain="$ROOT/work/plain"
  git -c commit.gpgSign=false init -q "$plain"
  git -C "$plain" -c commit.gpgSign=false commit -q --allow-empty -m first
  hook create a "$plain"
  [ "$STATUS" -eq 0 ]
  hook remove "$(last_line)"
  [ "$STATUS" -eq 0 ]

  [ "$(cat "$JJ_CONFIG" "$GIT_CONFIG_GLOBAL" "$REPO/.git/config")" = "$config" ]
  [ "$(peek "$REPO" config get signing.behavior)" = own ]
}

# --- remove in a git-only repository ------------------------------------------

@test "git-only remove keeps unsaved work" {
  make_git_repo "$REPO"
  hook create a "$REPO"
  place="$(last_line)"
  echo new >"$place/new.txt"
  refuses_to_remove "$place"
  said new.txt
  said "git worktree remove --force $place"
  rm "$place/new.txt"

  echo changed >"$place/a.txt"
  refuses_to_remove "$place"
  said a.txt
  # Staged, with the file itself back as it was.
  git -C "$place" add a.txt
  echo a.txt >"$place/a.txt"
  refuses_to_remove "$place"
  git -C "$place" reset -q --hard

  # Ignored files go, as they do today.
  echo '*.log' >"$REPO/.git/info/exclude"
  echo noise >"$place/debug.log"
  hook remove "$place"
  [ "$STATUS" -eq 0 ]
  [ ! -e "$place" ]
  [ "$(git -C "$REPO" worktree list | wc -l)" -eq 1 ]
}

@test "git-only remove refuses hidden untracked files" {
  make_git_repo "$REPO"
  hook create a "$REPO"
  place="$(last_line)"
  git -C "$REPO" config status.showUntrackedFiles no
  echo new >"$place/new.txt"
  [ -z "$(git -C "$place" status --porcelain)" ]
  refuses_to_remove "$place"
  said new.txt
}

@test "git-only remove refuses changes git was told to overlook" {
  make_git_repo "$REPO"
  hook create a "$REPO"
  place="$(last_line)"
  for flag in assume-unchanged skip-worktree; do
    git -C "$place" update-index "--$flag" a.txt
    echo changed >"$place/a.txt"
    [ -z "$(git -C "$place" status --porcelain)" ]
    refuses_to_remove "$place"
    said a.txt
    git -C "$place" update-index "--no-$flag" a.txt
    git -C "$place" checkout -q -- a.txt
  done
}

@test "git-only remove refuses a detached commit" {
  make_git_repo "$REPO"
  hook create a "$REPO"
  place="$(last_line)"
  git -C "$place" checkout -q --detach
  commit_file "$place" lost.txt
  [ -z "$(git -C "$place" status --porcelain)" ]
  refuses_to_remove "$place"
  said "$(git -C "$place" rev-parse HEAD)"
}

@test "git-only remove refuses a nested repository" {
  make_git_repo "$REPO"
  hook create a "$REPO"
  place="$(last_line)"
  make_git_repo "$place/inner"
  refuses_to_remove "$place"
  said "$place/inner"
  rm -rf "$place/inner"
  git init -q "$place/docs/empty"
  refuses_to_remove "$place"
  said "$place/docs/empty"
  rm -rf "$place/docs/empty"
  echo 'vendor/' >"$REPO/.git/info/exclude"
  make_git_repo "$place/vendor/dep"
  hook remove "$place"
  [ "$STATUS" -eq 0 ]
  [ ! -e "$place" ]
}

@test "git-only remove refuses files in a submodule's directory" {
  make_git_repo "$ROOT/work/lib"
  make_git_repo "$REPO"
  git -C "$REPO" -c protocol.file.allow=always submodule --quiet add "$ROOT/work/lib" lib
  git -C "$REPO" commit -qm 'add lib'
  hook create a "$REPO"
  place="$(last_line)"
  # git status says nothing about a file here until the submodule is set up.
  echo stray >"$place/lib/stray.txt"
  [ -z "$(git -C "$place" status --porcelain)" ]
  refuses_to_remove "$place"
  said lib/stray.txt
  rm "$place/lib/stray.txt"
  git -C "$place" -c protocol.file.allow=always submodule --quiet update --init
  refuses_to_remove "$place"
  said "$place/lib"
}

@test "git-only remove keeps an unmerged branch" {
  make_git_repo "$REPO"
  hook create a "$REPO"
  place="$(last_line)"
  commit_file "$place" unmerged.txt
  tip="$(git -C "$place" rev-parse HEAD)"
  # A second name for the same branch does not keep its commits.
  git -C "$REPO" symbolic-ref refs/heads/alias refs/heads/worktree-a
  hook remove "$place"
  [ "$STATUS" -eq 0 ]
  [ ! -e "$place" ]
  [ "$(git -C "$REPO" rev-parse worktree-a)" = "$tip" ]
  said "kept branch worktree-a"
}

@test "git-only remove deletes a finished branch" {
  make_git_repo "$REPO"
  # Never committed to.
  hook create a "$REPO"
  hook remove "$(last_line)"
  [ "$STATUS" -eq 0 ]
  [ ! -e "$REPO/.claude/worktrees/a" ]
  run git -C "$REPO" show-ref --verify --quiet refs/heads/worktree-a
  [ "$status" -ne 0 ]

  # Merged into a local branch.
  hook create b "$REPO"
  commit_file "$(last_line)" b.txt
  git -C "$REPO" merge -q worktree-b
  hook remove "$(last_line)"
  [ "$STATUS" -eq 0 ]
  run git -C "$REPO" show-ref --verify --quiet refs/heads/worktree-b
  [ "$status" -ne 0 ]

  # Only on a remote-tracking branch.
  add_remote "$REPO"
  hook create c "$REPO"
  commit_file "$(last_line)" c.txt
  git -C "$REPO" push -q origin worktree-c:done 2>/dev/null
  git -C "$REPO" fetch -q origin
  hook remove "$(last_line)"
  [ "$STATUS" -eq 0 ]
  run git -C "$REPO" show-ref --verify --quiet refs/heads/worktree-c
  [ "$status" -ne 0 ]
  git -C "$REPO" show-ref --verify --quiet refs/heads/main
}

# --- mounted disks ------------------------------------------------------------

@test "remove refuses when a disk is mounted inside" {
  # Needs a private mount namespace, which macOS and some kernels do not give.
  unshare -rm true 2>/dev/null || skip "cannot mount without root here"
  make_git_repo "$REPO"
  hook create a "$REPO"
  places="$(last_line)"
  echo 'disk*' >"$REPO/.git/info/exclude"
  if [ -n "$REAL_JJ" ]; then
    make_jj_repo "$ROOT/work/two"
    echo 'disk*' >"$ROOT/work/two/.git/info/exclude"
    hook create a "$ROOT/work/two"
    places="$places $(last_line)"
  fi
  for place in $places; do
    # Ignored, so that nothing but the mount can stop the removal.
    mkdir "$place/disk one"
    in_sandbox "$place"
    STATUS=0
    unshare -rm bash -c '
      mount -t tmpfs none "$1/disk one" && echo x >"$1/disk one/file" || exit 98
      jq -n --arg p "$1" "{worktree_path: \$p}" | bash "$2" remove
      status=$?
      [ -e "$1/disk one/file" ] || exit 97
      exit $status
    ' _ "$place" "$HOOK" >"$OUT" 2>"$ERR" || STATUS=$?
    cat "$ERR"
    [ "$STATUS" -eq 1 ]
    said "mounted at $place/disk one"
    [ -e "$place/a.txt" ]
    # Without the mount, the same directory goes.
    hook remove "$place"
    [ "$STATUS" -eq 0 ]
    [ ! -e "$place" ]
  done
}

# --- the guard ----------------------------------------------------------------

GUARD_TEXT=this-is-a-git-worktree-so-use-git-here-not-jj

# Make the directory $1 a jj repository around whatever is in it. Without jj,
# an empty one will do: neither the guard nor a git-only repository runs jj.
make_jj_outside() {
  mkdir -p "$1"
  if [ -n "$REAL_JJ" ]; then
    (cd "$1" && jj git init --colocate) >/dev/null 2>&1
  else
    mkdir -p "$1/.jj/repo"
  fi
}

# Make the git-only repository $REPO inside a jj one.
make_git_repo_inside_jj() {
  make_jj_outside "$ROOT/work"
  make_git_repo "$REPO"
}

# Run the guard hook as a session that starts in $1. It must say nothing.
guard_from() {
  hook guard "$1"
  [ "$STATUS" -eq 0 ]
  [ ! -s "$OUT" ]
  [ ! -s "$ERR" ]
}

is_guard() {
  [ "$(cat "$1/.jj/repo")" = "$GUARD_TEXT" ]
}

# Every .jj below $ROOT/work, with the size and time of what is in it.
jj_dirs() {
  (cd "$ROOT/work" && find . -path '*/.jj*' -prune -exec ls -ldn {} + -exec ls -lnR {} +)
}

# The guard hook, started in $1, writes nothing anywhere.
writes_no_guard() {
  local before
  before="$(jj_dirs)"
  guard_from "$1"
  [ "$(jj_dirs)" = "$before" ]
}

# jj run in $1 fails with the guard's text, whatever the command.
jj_is_stopped() {
  local command
  for command in new st "workspace root" "log" "describe -m x" "git fetch" "op log"; do
    # shellcheck disable=SC2086 # split into arguments on purpose
    if (cd "$1" && jj $command) >"$ROOT/jj-out" 2>&1; then
      echo "jj $command worked in $1"
      return 1
    fi
    grep -Fq "$GUARD_TEXT" "$ROOT/jj-out"
  done
}

@test "guard stops jj in a git worktree" {
  make_jj_repo "$REPO"
  tree="$REPO/.claude/worktrees/a"
  git -C "$REPO" worktree add -q "$tree" -b a
  # Without the guard, jj there moves @ in the original checkout.
  at="$(change_at "$REPO" @)"
  (cd "$tree" && jj new) >/dev/null 2>&1
  [ "$(change_at "$REPO" @)" != "$at" ]

  at="$(change_at "$REPO" @)"
  ops="$(peek "$REPO" op log --no-graph -T 'id ++ "\n"')"
  guard_from "$tree"
  mkdir "$tree/new"
  for dir in "$tree" "$tree/docs" "$tree/new"; do
    jj_is_stopped "$dir"
  done
  [ "$(change_at "$REPO" @)" = "$at" ]
  [ "$(peek "$REPO" op log --no-graph -T 'id ++ "\n"')" = "$ops" ]

  # The next start finds it there. After git deletes it, it comes back.
  writes_no_guard "$tree"
  git -C "$tree" clean -qfdx
  [ ! -e "$tree/.jj" ]
  guard_from "$tree"
  jj_is_stopped "$tree"
}

@test "guard stops jj when the session starts in a subfolder" {
  make_jj_repo "$REPO"
  tree="$REPO/.claude/worktrees/a"
  git -C "$REPO" worktree add -q "$tree" -b a
  at="$(change_at "$REPO" @)"
  guard_from "$tree/docs"
  is_guard "$tree"
  [ ! -e "$tree/docs/.jj" ]
  jj_is_stopped "$tree"
  jj_is_stopped "$tree/docs"
  [ "$(change_at "$REPO" @)" = "$at" ]
}

@test "guard stops jj when the session starts in a repository inside the worktree" {
  make_jj_repo "$REPO"
  tree="$REPO/.claude/worktrees/a"
  git -C "$REPO" worktree add -q "$tree" -b a
  make_git_repo "$tree/inner"
  git -C "$tree" worktree add -q "$tree/deeper" -b deeper
  guard_from "$tree/inner/docs"
  is_guard "$tree"
  [ ! -e "$tree/inner/.jj" ]
  jj_is_stopped "$tree"
  jj_is_stopped "$tree/inner"
  # A worktree inside a guarded one gets a guard of its own.
  guard_from "$tree/deeper"
  is_guard "$tree/deeper"
}

@test "guard stops jj in a worktree of a git-only repository inside a jj one" {
  need_jj
  make_git_repo_inside_jj
  tree="$REPO/.claude/worktrees/a"
  git -C "$REPO" worktree add -q "$tree" -b a
  at="$(change_at "$ROOT/work" @)"
  guard_from "$tree"
  jj_is_stopped "$tree"
  [ "$(change_at "$ROOT/work" @)" = "$at" ]
}

@test "guard finds a worktree that names its repository by a relative path" {
  make_git_repo_inside_jj
  tree="$REPO/.claude/worktrees/a"
  git -C "$REPO" worktree add -q "$tree" -b a
  echo 'gitdir: ../../../.git/worktrees/a' >"$tree/.git"
  git -C "$tree" status >/dev/null
  guard_from "$tree"
  is_guard "$tree"
}

@test "git does not see the guard" {
  make_git_repo_inside_jj
  tree="$REPO/.claude/worktrees/a"
  git -C "$REPO" worktree add -q "$tree" -b a
  guard_from "$tree"
  is_guard "$tree"
  [ -z "$(git -C "$tree" status --porcelain --untracked-files=all)" ]
  echo new >"$tree/new.txt"
  [ "$(git -C "$tree" status --porcelain --untracked-files=all)" = "?? new.txt" ]
  git -C "$tree" add -A
  git -C "$tree" commit -qm new
  [ "$(git -C "$tree" show --name-only --format= HEAD)" = new.txt ]
  # A plain stash of new files leaves it alone.
  echo more >"$tree/more.txt"
  git -C "$tree" stash -qu
  is_guard "$tree"
  git -C "$REPO" worktree remove "$tree"
  [ ! -e "$tree" ]
}

@test "guard leaves other directories alone: the original checkout" {
  make_jj_repo "$REPO"
  writes_no_guard "$REPO"
  writes_no_guard "$REPO/docs"
  # A git-only one inside a jj repository is no linked worktree either.
  make_git_repo "$REPO/vendor/inner"
  writes_no_guard "$REPO/vendor/inner"
}

@test "guard leaves other directories alone: a jj workspace" {
  make_jj_repo "$REPO"
  jj -R "$REPO" workspace add "$REPO/inside" >/dev/null 2>&1
  jj -R "$REPO" workspace add "$ROOT/work/beside" >/dev/null 2>&1
  writes_no_guard "$REPO/inside"
  writes_no_guard "$ROOT/work/beside/docs"
  [ "$(cd "$REPO/inside" && jj workspace root)" = "$REPO/inside" ]
}

@test "guard leaves other directories alone: a submodule" {
  make_git_repo "$ROOT/lib"
  make_git_repo_inside_jj
  git -C "$REPO" -c protocol.file.allow=always submodule --quiet add "$ROOT/lib" lib
  git -C "$REPO" commit -qm 'add lib'
  [ -f "$REPO/lib/.git" ]
  writes_no_guard "$REPO/lib"
  # In a worktree, the guard goes to the worktree and not the submodule.
  tree="$REPO/.claude/worktrees/a"
  git -C "$REPO" worktree add -q "$tree" -b a
  git -C "$tree" -c protocol.file.allow=always submodule --quiet update --init
  [ -f "$tree/lib/.git" ]
  guard_from "$tree/lib"
  is_guard "$tree"
  [ ! -e "$tree/lib/.jj" ]
}

@test "guard leaves other directories alone: a git worktree outside a jj repository" {
  make_git_repo "$REPO"
  git -C "$REPO" worktree add -q "$REPO/.claude/worktrees/a" -b a
  writes_no_guard "$REPO/.claude/worktrees/a"
  # Linked from a jj repository, but beside it, where jj finds nothing.
  make_jj_outside "$REPO"
  git -C "$REPO" worktree add -q "$ROOT/work/beside" -b beside
  writes_no_guard "$ROOT/work/beside"
}

@test "guard leaves other directories alone: a directory with its own .jj" {
  make_git_repo_inside_jj
  tree="$REPO/.claude/worktrees/a"
  git -C "$REPO" worktree add -q "$tree" -b a
  mkdir "$tree/.jj"
  echo mine >"$tree/.jj/repo"
  writes_no_guard "$tree"
  [ "$(cat "$tree/.jj/repo")" = mine ]
  rm "$tree/.jj/repo"
  writes_no_guard "$tree"
}

@test "guard leaves other directories alone: outside any repository" {
  mkdir -p "$ROOT/work/plain/sub"
  writes_no_guard "$ROOT/work/plain/sub"
  [ "$(find "$ROOT/work")" = "$ROOT/work
$ROOT/work/plain
$ROOT/work/plain/sub" ]
}

@test "guard hook succeeds outside a repository" {
  mkdir "$ROOT/work/plain"
  guard_from "$ROOT/work/plain"
  # Nor does input it cannot use stop a session.
  for input in '' 'not json' '[]' '{}' '{"cwd":7}' '{"cwd":"/nonexistent/dir"}' '{"cwd":"/"}'; do
    (cd "$ROOT/work/plain" && bash "$HOOK" guard) <<<"$input" >"$OUT" 2>"$ERR"
    [ ! -s "$OUT" ]
    [ ! -s "$ERR" ]
  done
}

@test "guard works from its own directory when jq is missing" {
  make_git_repo_inside_jj
  tree="$REPO/.claude/worktrees/a"
  git -C "$REPO" worktree add -q "$tree" -b a
  # Not even git: only what the hook cannot do without.
  mkdir "$ROOT/few"
  for tool in bash cat mkdir rm rmdir; do
    ln -s "$(command -v "$tool")" "$ROOT/few/$tool"
  done
  if PATH=/opt/homebrew/bin:/usr/local/bin command -v jq >/dev/null; then
    skip "jq is installed in a place the hook always looks"
  fi
  (cd "$tree/docs" && PATH="$ROOT/few" "$ROOT/few/bash" "$HOOK" guard) <<<'{}' >"$OUT" 2>"$ERR"
  [ ! -s "$OUT" ]
  is_guard "$tree"
}

@test "guard hook warns when it cannot write" {
  make_git_repo_inside_jj
  tree="$REPO/.claude/worktrees/a"
  git -C "$REPO" worktree add -q "$tree" -b a

  # jj climbs past a .jj that is a file, and mkdir cannot replace it.
  echo mine >"$tree/.jj"
  hook guard "$tree/docs"
  [ "$STATUS" -eq 0 ]
  grep -Fq "$tree is a git worktree" "$OUT"
  grep -Fq "act on the original checkout, $ROOT/work" "$OUT"
  [ "$(cat "$tree/.jj")" = mine ]
  rm "$tree/.jj"

  # The directory can be made, but not the file that stops jj.
  cat >"$ROOT/bin/mkdir" <<SH
#!/usr/bin/env bash
$(command -v mkdir) "\$@" && ln -s /nonexistent/file "\${@: -1}/repo"
SH
  chmod +x "$ROOT/bin/mkdir"
  hook guard "$tree"
  [ "$STATUS" -eq 0 ]
  grep -Fq "act on the original checkout, $ROOT/work" "$OUT"
  # No half guard stays, so the next start tries again.
  [ ! -e "$tree/.jj" ]
  rm "$ROOT/bin/mkdir"
  guard_from "$tree"
  is_guard "$tree"
}

@test "create from a guarded git worktree goes beside the original" {
  make_jj_repo "$REPO"
  add_remote "$REPO"
  jj -R "$REPO" st >/dev/null 2>&1
  tree="$REPO/.claude/worktrees/old"
  git -C "$REPO" worktree add -q "$tree" -b old
  guard_from "$tree"
  is_guard "$tree"
  at="$(change_at "$REPO" @)"
  hook create a "$tree/docs"
  [ "$STATUS" -eq 0 ]
  [ "$(cat "$OUT")" = "$REPO.worktrees/a" ]
  [ "$(cd "$REPO.worktrees/a" && jj workspace root)" = "$REPO.worktrees/a" ]
  [ "$(commit_at "$REPO.worktrees/a" @-)" = "$(git -C "$REPO" rev-parse origin/main)" ]
  [ "$(change_at "$REPO" @)" = "$at" ]
  is_guard "$tree"
}

@test "git-only create works from a guarded worktree" {
  make_git_repo_inside_jj
  hook create a "$REPO"
  [ "$STATUS" -eq 0 ]
  first="$(last_line)"
  guard_from "$first"
  is_guard "$first"
  commit_file "$first" more.txt
  hook create b "$first/docs"
  [ "$STATUS" -eq 0 ]
  [ "$(cat "$OUT")" = "$REPO/.claude/worktrees/b" ]
  [ "$(git -C "$(last_line)" branch --show-current)" = worktree-b ]
  [ "$(git -C "$(last_line)" rev-parse HEAD)" = "$(git -C "$first" rev-parse HEAD)" ]
  # A guarded one is still opened again by its name.
  hook create a "$REPO"
  [ "$STATUS" -eq 0 ]
  [ "$(last_line)" = "$first" ]
}

@test "git-only remove deletes a clean guarded worktree" {
  make_git_repo_inside_jj
  hook create a "$REPO"
  place="$(last_line)"
  guard_from "$place"
  is_guard "$place"
  hook remove "$place"
  [ "$STATUS" -eq 0 ]
  [ ! -e "$place" ]
  [ "$(git -C "$REPO" worktree list | wc -l)" -eq 1 ]
  run git -C "$REPO" show-ref --verify --quiet refs/heads/worktree-a
  [ "$status" -ne 0 ]
}

@test "git-only remove keeps unsaved work in a guarded worktree" {
  make_git_repo_inside_jj
  hook create a "$REPO"
  place="$(last_line)"
  guard_from "$place"
  is_guard "$place"
  echo new >"$place/new.txt"
  refuses_to_remove "$place"
  said new.txt
  rm "$place/new.txt"
  git -C "$place" checkout -q --detach
  commit_file "$place" lost.txt
  refuses_to_remove "$place"
  said "$(git -C "$place" rev-parse HEAD)"
  is_guard "$place"
}

@test "a broken jj workspace is not taken for a guard" {
  make_jj_repo "$REPO"
  hook create a "$REPO"
  place="$(last_line)"
  for text in ../../gone/.jj/repo "$GUARD_TEXT"; do
    printf '%s' "$text" >"$place/.jj/repo"
    refuses_to_remove "$place"
    said "cannot find the repository"
    refuses_to_create b "$place"
    said "cannot find the repository"
  done

  # In a linked git worktree, only the guard's own text makes a guard.
  git -C "$REPO" worktree add -q "$ROOT/work/tree" -b tree
  mkdir "$ROOT/work/tree/.jj"
  printf '%s' ../../gone/.jj/repo >"$ROOT/work/tree/.jj/repo"
  refuses_to_create b "$ROOT/work/tree"
  said "cannot find the repository"

  # Nor is it a guard in a checkout that is not a linked git worktree.
  make_git_repo "$ROOT/work/plain"
  mkdir "$ROOT/work/plain/.jj"
  printf '%s' "$GUARD_TEXT" >"$ROOT/work/plain/.jj/repo"
  refuses_to_create b "$ROOT/work/plain"
  said "cannot find the repository"
}
