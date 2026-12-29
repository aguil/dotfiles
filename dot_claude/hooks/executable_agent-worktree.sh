#!/usr/bin/env bash
# Claude Code WorktreeCreate, WorktreeRemove and SessionStart hooks.
#
#   agent-worktree.sh create   {"name", "cwd"} on stdin; prints the directory
#   agent-worktree.sh remove   {"worktree_path"} on stdin
#   agent-worktree.sh guard    {"cwd"} on stdin; prints only a warning
#
# By default Claude Code makes a git worktree inside the repository. When jj
# shares that repository, jj commands run in the worktree act on the original
# checkout. So in a jj repository `create` makes a jj workspace beside it:
#
#   jj        <original checkout>.worktrees/<name>
#   git only  <original checkout>/.claude/worktrees/<name>, as Claude Code does
#
# Unlike the other hooks here, these two fail loudly: a non-zero exit stops
# Claude Code from making or removing the worktree. Claude Code cannot see
# unsaved work in a jj workspace, so `remove` is the only thing that protects
# it. It deletes a directory only from the places above, and only when
# everything in it that is not ignored is in a commit that stays.
#
# A git worktree can still turn up inside a jj repository: the desktop app does
# not call `create` for a WSL session, and anyone can run `git worktree add`.
# `guard` runs when a session starts. In such a worktree it writes a .jj/repo
# that names nothing, so jj fails there instead of climbing to the repository
# above. It never stops a session: it always exits 0.
#
# Works with the bash 3.2 that macOS ships.

set -euo pipefail

unset CDPATH
# A git hook or `git rebase --exec` can leave these set, and they would point
# every git command below at another repository.
unset GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE GIT_COMMON_DIR GIT_PREFIX \
  GIT_OBJECT_DIRECTORY GIT_ALTERNATE_OBJECT_DIRECTORIES GIT_NAMESPACE

# Apps start hooks without the login shell's PATH. Added last, so they never
# replace a program the session already finds.
PATH="${PATH:-/usr/bin:/bin}:${HOME:-/nonexistent}/.cargo/bin:${HOME:-/nonexistent}/.local/bin:/opt/homebrew/bin:/usr/local/bin"
export PATH

die() {
  printf 'agent-worktree: %s\n' "$*" >&2
  exit 1
}

need() {
  command -v "$1" >/dev/null 2>&1 || die "cannot find '$1' on PATH ($PATH)"
}

# Print the physical path of directory $1.
real_dir() {
  (cd -P -- "$1" 2>/dev/null && pwd -P)
}

# jj without the operator's display settings. Signing is off for these commands
# only: it goes through 1Password, and a locked 1Password must not stop a
# worktree or keep work from being saved. fsmonitor is off so that a snapshot
# reads every file itself.
run_jj() {
  jj --no-pager --color=never --config 'signing.behavior="drop"' \
    --config 'fsmonitor.backend="none"' "$@"
}

# The same, without recording or updating any working copy.
peek_jj() {
  run_jj --ignore-working-copy "$@"
}

# git, with the settings that can hide a changed file turned off.
run_git() {
  git -c core.fsmonitor=false -c core.untrackedCache=false \
    -c core.ignoreStat=false -c status.showUntrackedFiles=all "$@"
}

# --- The guard ----------------------------------------------------------------

# What the guard's .jj/repo holds. jj takes it for a path and fails with
# "Cannot access <this>", so it is also the message. `create` and `remove` know
# a guard by it: after a change, they fail on the guards already written.
GUARD=this-is-a-git-worktree-so-use-git-here-not-jj

# Is $1 the top of a linked git worktree? Only there does .git name a directory
# that holds a "commondir" file; a submodule's does not. This reads the files
# rather than asking git, which refuses a repository that another user owns,
# while jj still climbs out of it.
is_linked_git_worktree() {
  local gitdir=""
  [ -f "$1/.git" ] || return 1
  { IFS= read -r gitdir <"$1/.git"; } 2>/dev/null || [ -n "$gitdir" ] || return 1
  case "$gitdir" in
    'gitdir: /'*) gitdir="${gitdir#gitdir: }" ;;
    'gitdir: '*) gitdir="$1/${gitdir#gitdir: }" ;;
    *) return 1 ;;
  esac
  [ -f "$gitdir/commondir" ]
}

# Is the .jj in $1 a guard, and not a jj workspace, broken or not?
is_guarded() {
  local text=""
  [ -f "$1/.jj/repo" ] || return 1
  { IFS= read -r text <"$1/.jj/repo"; } 2>/dev/null || [ -n "$text" ] || return 1
  [ "$text" = "$GUARD" ] && is_linked_git_worktree "$1"
}

# Write the guard in the git worktree $1. jj would otherwise climb to $2.
write_guard() {
  if mkdir -- "$1/.jj" 2>/dev/null; then
    # The ignore file comes first, so that git never sees the guard.
    if { printf '/*\n' >"$1/.jj/.gitignore" && printf '%s' "$GUARD" >"$1/.jj/repo"; } 2>/dev/null; then
      return 0
    fi
    # Half a guard would stop jj without saying why, and never be finished.
    rm -f -- "$1/.jj/.gitignore" "$1/.jj/repo" 2>/dev/null
    rmdir -- "$1/.jj" 2>/dev/null
  fi
  # Another session in this worktree can have made it first.
  [ ! -d "$1/.jj" ] || return 0
  printf '%s\n' \
    "Warning: $1 is a git worktree inside a jj repository, and the guard that stops jj there could not be written." \
    "jj commands run in it act on the original checkout, $2, not on this worktree. Use git here, and do not run jj."
}

# Guard every git worktree that holds the session's directory and lets jj climb
# out of it. Go down from the root, so that what is above is already known.
guard() {
  local cwd rest dir="" above=""
  cwd="$(jq -er '.cwd | strings' <<<"$INPUT" 2>/dev/null)" || cwd="$PWD"
  cwd="$(real_dir "$cwd")" || return 0
  rest="${cwd#/}/"
  while :; do
    # jj stops at a directory; a .jj that is a file does not hold it.
    if [ -d "$dir/.jj" ]; then
      above="${dir:-/}"
    elif [ -n "$above" ] && is_linked_git_worktree "$dir"; then
      write_guard "$dir" "$above"
    fi
    [ -n "${rest%/}" ] || return 0
    dir="$dir/${rest%%/*}"
    rest="${rest#*/}"
  done
}

# --- Which repository, and which directory is ours ---------------------------

# Set by find_repository.
KIND=""     # jj or git
CHECKOUT="" # the checkout the session is in
ORIGINAL="" # the checkout the repository was first made in

# Print the original checkout of the jj workspace at $1. Only there is .jj/repo
# a directory; in every other workspace it is a file that points to that one.
jj_original() {
  local repo
  if [ -d "$1/.jj/repo" ]; then
    printf '%s\n' "$1"
    return
  fi
  [ -f "$1/.jj/repo" ] || return 1
  repo="$(cat -- "$1/.jj/repo")" || return 1
  [ -n "$repo" ] || return 1
  repo="$(cd -P -- "$1/.jj" && real_dir "$repo")" || return 1
  case "$repo" in
    /*/.jj/repo) printf '%s\n' "${repo%/.jj/repo}" ;;
    *) return 1 ;;
  esac
}

git_common_dir() {
  local common
  common="$(git -C "$1" rev-parse --git-common-dir)" || return 1
  (cd -P -- "$1" && real_dir "$common")
}

# Print the main worktree of the git checkout at $1. Fails when there is none,
# as with worktrees of a bare repository.
git_main_worktree() {
  local gitdir common main
  gitdir="$(git -C "$1" rev-parse --absolute-git-dir)" || return 1
  gitdir="$(real_dir "$gitdir")" || return 1
  common="$(git_common_dir "$1")" || return 1
  if [ "$gitdir" = "$common" ]; then
    main="$(git -C "$1" rev-parse --show-toplevel)" || return 1
  elif main="$(git --git-dir="$common" config --get core.worktree)"; then
    # A submodule's git directory names its checkout.
    main="$(cd -P -- "$common" && real_dir "$main")" || return 1
  elif [ "${common##*/}" = .git ] &&
    [ "$(git --git-dir="$common" config --type=bool --get core.bare || true)" != true ]; then
    main="${common%/.git}"
  else
    return 1
  fi
  real_dir "$main"
}

# Find the nearest repository at or above $1, a physical path.
find_repository() {
  local dir="$1"
  while :; do
    if [ -d "$dir/.jj" ] && ! is_guarded "$dir"; then
      KIND=jj
      CHECKOUT="$dir"
    elif [ -f "$dir/.git" ] ||
      { [ -d "$dir/.git" ] && git rev-parse --resolve-git-dir "$dir/.git" >/dev/null 2>&1; }; then
      KIND=git
      CHECKOUT="$dir"
      ORIGINAL="$(git_main_worktree "$dir")" ||
        die "$dir belongs to a git repository with no main checkout, so there is no place for a worktree"
      # A git worktree belongs to the repository it is linked from.
      [ -d "$ORIGINAL/.jj" ] || return 0
      KIND=jj
      CHECKOUT="$ORIGINAL"
    fi
    if [ "$KIND" = jj ]; then
      ORIGINAL="$(jj_original "$CHECKOUT")" ||
        die "cannot find the repository that the jj workspace $CHECKOUT belongs to"
      return 0
    fi
    [ "$dir" != / ] || die "$1 is not in a jj or git repository"
    dir="${dir%/*}"
    [ -n "$dir" ] || dir=/
  done
}

# Print the directory that holds this repository's worktrees.
worktrees_dir() {
  case "$KIND" in
    jj) printf '%s.worktrees\n' "$ORIGINAL" ;;
    git) printf '%s/.claude/worktrees\n' "$ORIGINAL" ;;
  esac
}

# A symlink on the way could lead to a directory that is not ours. Claude Code
# refuses one too.
refuse_symlinks() {
  local path
  for path in "$@"; do
    [ ! -L "$path" ] || die "$path is a symlink; refusing to go through it"
  done
}

# Set WORKSPACE to the name of the jj workspace at $1, if it is a live one of
# the repository at $ORIGINAL. A copied directory still carries the name of the
# workspace it was copied from, so ask jj where that one is.
WORKSPACE=""
is_our_workspace() {
  local original names name root
  WORKSPACE=""
  [ -f "$1/.jj/repo" ] || return 1
  original="$(jj_original "$1")" || return 1
  [ "$original" = "$ORIGINAL" ] || return 1
  # This names every workspace on the same commit, so there can be several.
  names="$(peek_jj -R "$1" workspace list -T 'if(target.current_working_copy(), name ++ "\n")')" || return 1
  while IFS= read -r name; do
    [ -n "$name" ] || continue
    root="$(peek_jj -R "$1" workspace root --name "$name")" || continue
    if [ "$root" -ef "$1" ]; then
      WORKSPACE="$name"
      return 0
    fi
  done <<<"$names"
  return 1
}

# Is $1 a linked worktree of the git repository at $ORIGINAL? git keeps a
# pointer back to each one, which a copied directory does not have.
is_our_git_worktree() {
  local common gitdir pointer
  [ -f "$1/.git" ] || return 1
  common="$(git_common_dir "$1" 2>/dev/null)" || return 1
  [ "$common" = "$(git_common_dir "$ORIGINAL")" ] || return 1
  gitdir="$(git -C "$1" rev-parse --absolute-git-dir)" || return 1
  [ -f "$gitdir/gitdir" ] || return 1
  pointer="$(cat -- "$gitdir/gitdir")" || return 1
  (cd -P -- "$gitdir" && [ "$pointer" -ef "$1/.git" ])
}

# --- create -------------------------------------------------------------------

# What this run made, and so may delete if it fails.
MADE_DIRS=""
MADE_PLACE=""
MADE_WORKSPACE=""
MADE_BRANCH=""
MADE_BRANCH_AT=""

# mkdir without -p, so that only one run can claim a directory.
make_dir() {
  mkdir -- "$1" || return 1
  MADE_DIRS="$1
$MADE_DIRS"
}

undo_create() {
  local root dir
  if [ -n "$MADE_PLACE" ]; then
    if [ -n "$MADE_WORKSPACE" ] &&
      root="$(peek_jj -R "$ORIGINAL" workspace root --name "$MADE_WORKSPACE" 2>/dev/null)" &&
      [ "$root" -ef "$MADE_PLACE" ]; then
      peek_jj -R "$ORIGINAL" workspace forget "$MADE_WORKSPACE" >&2 || true
    fi
    if [ "$KIND" = git ] && [ -f "$MADE_PLACE/.git" ]; then
      git -C "$ORIGINAL" worktree remove --force --force -- "$MADE_PLACE" >&2 || true
    fi
    rm -rf -- "$MADE_PLACE" || true
  fi
  if [ -n "$MADE_BRANCH" ] && git -C "$ORIGINAL" show-ref --verify --quiet "refs/heads/$MADE_BRANCH"; then
    # The old value makes git refuse if the branch is not where we put it.
    git -C "$ORIGINAL" update-ref -d "refs/heads/$MADE_BRANCH" "$MADE_BRANCH_AT" >&2 || true
  fi
  # Newest first. rmdir leaves a directory that something else has used since.
  while IFS= read -r dir; do
    [ -z "$dir" ] || rmdir -- "$dir" 2>/dev/null || true
  done <<<"$MADE_DIRS"
}

# Claim $1 inside the worktrees directory, making the directories above it.
claim_place() {
  local parent
  parent="$(worktrees_dir)"
  if [ "$KIND" = git ] && [ ! -d "$ORIGINAL/.claude" ]; then
    # Another run may have made it since; only a missing directory is a failure.
    make_dir "$ORIGINAL/.claude" || [ -d "$ORIGINAL/.claude" ] || die "cannot make $ORIGINAL/.claude"
  fi
  if [ ! -d "$parent" ]; then
    make_dir "$parent" || [ -d "$parent" ] || die "cannot make $parent"
  fi
  mkdir -- "$1" || die "cannot make $1"
  MADE_PLACE="$1"
}

create_jj() {
  local place="$1" name="$2" base existing
  existing="$(peek_jj -R "$ORIGINAL" workspace list -T 'name ++ "\n"')" ||
    die "jj could not list the workspaces of $ORIGINAL"
  if grep -Fxq -- "$name" <<<"$existing"; then
    die "jj already has a workspace named '$name' in another place ($(peek_jj -R "$ORIGINAL" workspace root --name "$name" 2>&1 || true)); use another name, or run 'jj workspace forget $name' if that directory is gone"
  fi

  # Start where a git worktree would: at the remote's default branch. trunk()
  # is jj's empty root commit when jj does not know that branch.
  base="$(peek_jj -R "$CHECKOUT" log --no-graph -r 'trunk()' -T 'if(root, "", commit_id ++ "\n")')" ||
    die "jj could not resolve trunk() in $CHECKOUT"
  [ -n "$base" ] || base='@-'

  claim_place "$place"
  MADE_WORKSPACE="$name"
  # jj refuses --ignore-working-copy here, so this also records the files of
  # the checkout the session is in, as any jj command there does. Since 0.46 jj
  # also makes a git worktree here when the checkout is colocated. This setting
  # stops that, and unlike --no-colocate an older jj accepts it.
  run_jj -R "$CHECKOUT" --config git.colocate=false workspace add --name "$name" -r "$base" "$place" >&2 ||
    die "jj could not make a workspace at $place"
  is_our_workspace "$place" || die "jj made no usable workspace at $place"
}

create_git() {
  local place="$1" name="$2" branch="worktree-$2" base remote
  if git -C "$ORIGINAL" show-ref --verify --quiet "refs/heads/$branch"; then
    # Check it out as it is. git refuses if another worktree has it.
    claim_place "$place"
    git -C "$CHECKOUT" worktree add -- "$place" "$branch" >&2 ||
      die "git could not make a worktree at $place from the existing branch $branch"
  else
    remote=origin
    if ! git -C "$CHECKOUT" config --get remote.origin.url >/dev/null; then
      remote="$(git -C "$CHECKOUT" remote)" || die "git could not list the remotes of $CHECKOUT"
    fi
    base="$(git -C "$CHECKOUT" rev-parse --verify --quiet "refs/remotes/$remote/HEAD^{commit}")" ||
      base="$(git -C "$CHECKOUT" rev-parse --verify "HEAD^{commit}")" ||
      die "git found no commit to start from in $CHECKOUT"
    # From the commit, not the branch, so that the new branch tracks nothing.
    claim_place "$place"
    MADE_BRANCH="$branch"
    MADE_BRANCH_AT="$base"
    git -C "$CHECKOUT" worktree add -b "$branch" -- "$place" "$base" >&2 ||
      die "git could not make a worktree at $place"
  fi
  is_our_git_worktree "$place" || die "git made no usable worktree at $place"
}

create() {
  local name cwd start parent place
  name="$(jq -er '.name | strings' <<<"$INPUT")" || die "the hook input has no name"
  cwd="$(jq -er '.cwd | strings' <<<"$INPUT")" || die "the hook input has no cwd"

  # Claude Code writes its own folder and branch names this way.
  name="${name//\//+}"
  case "$name" in
    '' | . | .. | -* | *[[:cntrl:]]*) die "'$name' cannot be used as a worktree name" ;;
  esac
  case "$cwd" in
    /*) start="$(real_dir "$cwd")" || die "cannot enter $cwd" ;;
    *) die "the hook input's cwd is not an absolute path: '$cwd'" ;;
  esac

  find_repository "$start"
  [ "$KIND" != jj ] || need jj
  parent="$(worktrees_dir)"
  place="$parent/$name"
  if [ "$KIND" = git ]; then
    refuse_symlinks "$ORIGINAL/.claude"
  fi
  refuse_symlinks "$parent" "$place"

  if [ -e "$place" ]; then
    case "$KIND" in
      jj) is_our_workspace "$place" || die "$place exists and is not a workspace of $ORIGINAL; leaving it alone" ;;
      git) is_our_git_worktree "$place" || die "$place exists and is not a worktree of $ORIGINAL; leaving it alone" ;;
    esac
    printf '%s\n' "$place"
    return
  fi

  trap undo_create EXIT
  trap 'exit 1' HUP INT TERM
  "create_$KIND" "$place" "$name"
  trap - EXIT HUP INT TERM
  printf '%s\n' "$place"
}

# --- remove -------------------------------------------------------------------

SCRATCH=""

# Turn NUL-separated paths into sorted lines. A newline inside a name becomes a
# control character, on both sides of every comparison.
as_lines() {
  LC_ALL=C tr '\n\000' '\001\n' | LC_ALL=C sort
}

# Print every path under $2 that is on disk and not ignored, using the git
# directory $1 only for its ignore rules. The index is empty, so nothing counts
# as already known. A nested git repository prints as one path ending in "/".
files_on_disk() {
  (cd -P -- "$2" && GIT_INDEX_FILE="$SCRATCH/no-index" \
    run_git --git-dir="$1" --work-tree="$2" \
    ls-files -z --others --exclude-standard --exclude=/.jj/) | as_lines
}

# Fail if a repository is nested in $2 outside ignored paths. jj and git both
# skip its files without saying so.
refuse_nested() {
  local gitdir="$1" dir="$2" found inner
  find "$dir" -mindepth 2 \( -name .git -o -name .jj \) -prune -print0 >"$SCRATCH/nested" ||
    die "could not read all of $dir. $BY_HAND"
  while IFS= read -r -d '' found; do
    inner="${found%/*}"
    if ! (cd -P -- "$dir" && GIT_INDEX_FILE="$SCRATCH/no-index" \
      git --git-dir="$gitdir" --work-tree="$dir" check-ignore -q -- "$inner"); then
      die "$inner is a repository or workspace of its own, and removing $dir would delete it. $BY_HAND"
    fi
  done <"$SCRATCH/nested"
}

# Print every mount point, one per line.
mount_points() {
  local line
  if [ -r /proc/self/mountinfo ]; then
    # The path is field 5, with spaces and backslashes as octal escapes.
    while IFS= read -r line; do
      printf '%b\n' "$line"
    done < <(cut -d ' ' -f 5 /proc/self/mountinfo)
  else
    mount | sed -n 's/^.* on \(\/.*\) (.*$/\1/p'
  fi
}

# Deleting the directory would delete the files on a disk mounted inside it.
refuse_mounts() {
  local dir="$1" mounts mounted
  mounts="$(mount_points)" || die "could not list the mounted disks. $BY_HAND"
  [ -n "$mounts" ] || die "could not list the mounted disks. $BY_HAND"
  while IFS= read -r mounted; do
    case "$mounted" in
      "$dir" | "$dir"/*) die "a disk is mounted at $mounted. Unmount it first; nothing was removed" ;;
    esac
  done <<<"$mounts"
}

# Print the first lines of file $1, indented, with a count of the rest.
show() {
  local total
  total="$(wc -l <"$1")"
  sed -n '1,10s/^/  /p' "$1" >&2
  [ "$total" -le 10 ] || printf '  and %s more\n' "$((total - 10))" >&2
}

# Fail unless every path in $SCRATCH/disk is also in $SCRATCH/saved.
refuse_unsaved() {
  LC_ALL=C comm -23 "$SCRATCH/disk" "$SCRATCH/saved" >"$SCRATCH/unsaved" ||
    die "could not compare the files in $1. $BY_HAND"
  if [ -s "$SCRATCH/unsaved" ]; then
    printf 'agent-worktree: these files are in no commit:\n' >&2
    show "$SCRATCH/unsaved"
    die "nothing was removed. $BY_HAND"
  fi
}

# Record the workspace's files in its working-copy commit, and print the commit.
jj_save() {
  run_jj -R "$1" log --no-graph -r @ -T 'commit_id ++ "\n"'
}

# Print the sparse patterns of the workspace at $1 as a jj fileset.
jj_sparse_fileset() {
  local patterns pattern fileset=""
  patterns="$(peek_jj -R "$1" sparse list)" || return 1
  while IFS= read -r pattern; do
    case "$pattern" in
      '') continue ;;
      .)
        printf 'all()\n'
        return
        ;;
    esac
    pattern="${pattern//\\/\\\\}"
    pattern="${pattern//\"/\\\"}"
    fileset="${fileset:+$fileset | }root:\"$pattern\""
  done <<<"$patterns"
  printf '%s\n' "${fileset:-none()}"
}

remove_jj() {
  local dir="$1" gitdir commit fileset
  is_our_workspace "$dir" || die "$dir is not a live jj workspace of $ORIGINAL; leaving it alone"
  BY_HAND="To discard what is there, run 'jj workspace forget $WORKSPACE' in $ORIGINAL and delete the directory by hand."
  refuse_mounts "$dir"
  # `create` makes no .git, but `jj workspace add` can make a git worktree too.
  # git may hold work there that jj does not record, such as staged changes.
  ! is_linked_git_worktree "$dir" ||
    die "$dir is also a git worktree. Check it for staged changes, run 'jj git colocation disable' in it, and remove it again. $BY_HAND"
  # Any other .git beside .jj is a repository made here.
  [ ! -e "$dir/.git" ] || die "$dir holds a git repository of its own. $BY_HAND"

  gitdir="$(peek_jj -R "$dir" git root)" || die "jj could not find the git directory of $dir. $BY_HAND"
  commit="$(jj_save "$dir")" || die "jj could not save the files in $dir. $BY_HAND"

  refuse_nested "$gitdir" "$dir"
  files_on_disk "$gitdir" "$dir" >"$SCRATCH/disk" || die "could not list the files in $dir. $BY_HAND"
  # jj neither reads nor reports a file outside the sparse patterns, even one
  # the commit has other contents for. Count only what is inside them as saved.
  fileset="$(jj_sparse_fileset "$dir")" || die "jj could not list the sparse patterns of $dir. $BY_HAND"
  peek_jj -R "$dir" file list -r "$commit" -T 'path ++ "\0"' "$fileset" | as_lines >"$SCRATCH/saved" ||
    die "jj could not list the files it saved from $dir. $BY_HAND"
  refuse_unsaved "$dir"
  [ "$(jj_save "$dir")" = "$commit" ] ||
    die "the files in $dir changed while they were being checked; nothing was removed"

  peek_jj -R "$ORIGINAL" workspace forget "$WORKSPACE" >&2 ||
    die "jj could not forget the workspace '$WORKSPACE'. $BY_HAND"
  rm -rf -- "$dir" ||
    die "forgot the workspace '$WORKSPACE', whose files are saved in commit $commit, but could not delete all of $dir"
}

remove_git() {
  local dir="$1" branch="worktree-${1##*/}" gitdir head holders
  is_our_git_worktree "$dir" || die "$dir is not a linked worktree of $ORIGINAL; leaving it alone"
  BY_HAND="To discard what is there, run 'git worktree remove --force $dir' in $ORIGINAL."
  refuse_mounts "$dir"
  gitdir="$(git -C "$dir" rev-parse --absolute-git-dir)" || die "git could not read $dir. $BY_HAND"

  refuse_nested "$gitdir" "$dir"
  run_git -C "$dir" status --porcelain --untracked-files=all --ignore-submodules=none >"$SCRATCH/status" ||
    die "git could not read the state of $dir. $BY_HAND"
  if [ -s "$SCRATCH/status" ]; then
    printf 'agent-worktree: these changes are not committed:\n' >&2
    show "$SCRATCH/status"
    die "nothing was removed. $BY_HAND"
  fi

  head="$(git -C "$dir" rev-parse --verify "HEAD^{commit}")" || die "git found no commit in $dir. $BY_HAND"
  holders="$(git -C "$dir" for-each-ref --contains "$head" --format='%(refname)' refs/heads refs/remotes)" ||
    die "git could not list the branches that hold $head. $BY_HAND"
  [ -n "$holders" ] || die "commit $head is on no branch, and removing $dir would lose it. $BY_HAND"

  # git status trusts the index, which can be told to overlook a file
  # (assume-unchanged, skip-worktree) and skips what is in a submodule's
  # directory. Compare with the commit itself, through an index of our own.
  files_on_disk "$gitdir" "$dir" >"$SCRATCH/disk" || die "could not list the files in $dir. $BY_HAND"
  git -C "$dir" ls-tree -r -z --name-only "$head" | as_lines >"$SCRATCH/saved" ||
    die "git could not list the files in $head. $BY_HAND"
  refuse_unsaved "$dir"
  GIT_INDEX_FILE="$SCRATCH/index" run_git -C "$dir" read-tree --no-sparse-checkout "$head" ||
    die "git could not read commit $head. $BY_HAND"
  GIT_INDEX_FILE="$SCRATCH/index" run_git -C "$dir" diff --no-ext-diff --name-only --diff-filter=d \
    --ignore-submodules=none >"$SCRATCH/unsaved" ||
    die "git could not compare $dir with commit $head. $BY_HAND"
  if [ -s "$SCRATCH/unsaved" ]; then
    printf 'agent-worktree: these files differ from the commit, and git was told to overlook them:\n' >&2
    show "$SCRATCH/unsaved"
    die "nothing was removed. $BY_HAND"
  fi

  # Without --force, git checks once more.
  run_git -C "$ORIGINAL" worktree remove -- "$dir" >&2 || die "git could not remove $dir. $BY_HAND"

  # A finished branch that stayed would start the next worktree of this name
  # from old code. Another branch that has its last commit has all of them.
  git -C "$ORIGINAL" show-ref --verify --quiet "refs/heads/$branch" || return 0
  holders="$(git -C "$ORIGINAL" for-each-ref --contains "refs/heads/$branch" \
    --format='%(if)%(symref)%(then)%(else)%(refname)%(end)' refs/heads refs/remotes)" || holders=""
  holders="$(grep -Fxv -- "refs/heads/$branch" <<<"$holders" || true)"
  if [ -n "$holders" ]; then
    git -C "$ORIGINAL" branch -D -- "$branch" >&2 || true
  else
    printf 'agent-worktree: kept branch %s, which has commits that are on no other branch\n' "$branch" >&2
  fi
}

remove() {
  local path dir parent
  path="$(jq -er '.worktree_path | strings' <<<"$INPUT")" || die "the hook input has no worktree_path"
  while [ "${path%/}" != "$path" ]; do path="${path%/}"; done
  case "$path" in
    /*) ;;
    *) die "the hook input's worktree_path is not an absolute path below /: '$path'" ;;
  esac
  refuse_symlinks "$path"
  dir="$(real_dir "$path")" || die "cannot enter $path"

  # The repository comes from the directory itself. The hook's cwd can be the
  # directory being removed, so it does not say which checkout is the original.
  [ -e "$dir/.jj" ] || [ -e "$dir/.git" ] || die "$dir is not a worktree or workspace; leaving it alone"
  find_repository "$dir"
  [ "$dir" != "$ORIGINAL" ] || die "$dir is the original checkout; leaving it alone"
  parent="$(worktrees_dir)"
  [ "${dir%/*}" = "$parent" ] || die "$dir is not in $parent, where this hook makes worktrees; leaving it alone"
  [ "$KIND" != jj ] || need jj

  # Leave the directory, or deleting it can fail.
  cd -- "$ORIGINAL" || die "cannot enter $ORIGINAL"
  SCRATCH="$(mktemp -d "${TMPDIR:-/tmp}/agent-worktree.XXXXXX")" || die "cannot make a temporary directory"
  trap 'rm -rf -- "$SCRATCH"' EXIT
  trap 'exit 1' HUP INT TERM
  "remove_$KIND" "$dir"
}

BY_HAND=""
case "${1:-}" in
  create | remove) ;;
  guard)
    INPUT="$(cat)" || INPUT=""
    guard || true
    exit 0
    ;;
  *) die "usage: agent-worktree.sh create|remove|guard < hook input" ;;
esac
need git
need jq
INPUT="$(cat)"
"$1"
