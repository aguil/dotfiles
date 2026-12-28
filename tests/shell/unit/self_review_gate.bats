#!/usr/bin/env bats

setup() {
  # An agent shell can export the gh() wrapper, which would shadow the stub.
  unset -f gh 2>/dev/null || true
  REPO_ROOT="$(cd "${BATS_TEST_DIRNAME}/../../.." && pwd)"
  GATE="$REPO_ROOT/dot_local/bin/executable_self-review-gate"
  TEST_HOME="$(mktemp -d)"
  export HOME="$TEST_HOME"
  CHECKOUT="$TEST_HOME/checkout"
  HEAD_SHA="aaaaaaaa11112222333344445555666677778888"
  mkdir -p "$CHECKOUT/.agents-code-review/runs" "$TEST_HOME/bin"
  export PATH="$TEST_HOME/bin:$PATH"
  unset GH_HOST GH_REPO

  # gh prints the PR view it was asked for, or fails when GH_STUB_FAIL is set.
  cat >"$TEST_HOME/bin/gh" <<EOF
#!/usr/bin/env bash
[ -z "\${GH_STUB_FAIL:-}" ] || exit 1
printf '%s\n' "\$*" >>"$TEST_HOME/gh.log"
[ -z "\${GH_HOST:-}" ] || printf 'host=%s\n' "\$GH_HOST" >>"$TEST_HOME/gh.log"
printf '{"number": 7, "headRefOid": "$HEAD_SHA"}\n'
EOF
  chmod +x "$TEST_HOME/bin/gh"
}

teardown() {
  rm -rf "${TEST_HOME:-}"
}

# add_run <name> <pr> <sha> <findings> <status> [failed_roles] [reviewed_at]
add_run() {
  mkdir -p "$CHECKOUT/.agents-code-review/runs/$1"
  jq -n --arg pr "$2" --arg sha "$3" --argjson count "$4" --arg status "$5" \
    --arg failed "${6:-}" --arg at "${7:-2026-10-31T10:00:00.000Z}" '{
      status: $status,
      findings: [range($count) | {id: "f\(.)"}],
      metadata: {
        pr_number: $pr, pr_reviewed_head_sha: $sha, pr_reviewed_at: $at,
        failed_roles: $failed, timed_out_roles: ""
      }
    }' >"$CHECKOUT/.agents-code-review/runs/$1/result.json"
}

gate() {
  local input
  input="$(jq -n --arg command "$1" --arg cwd "$CHECKOUT" \
    '{tool_input: {command: $command}, cwd: $cwd}')"
  run bash -c 'printf "%s" "$1" | bash "$2" "$3"' bash "$input" "$GATE" "${2:-claude}"
}

decision() {
  jq -r '.hookSpecificOutput.permissionDecision' <<<"$output"
}

reason() {
  jq -r '.hookSpecificOutput.permissionDecisionReason' <<<"$output"
}

@test "a clean review of the current head passes silently" {
  add_run r1 7 "$HEAD_SHA" 0 passed
  gate 'gh pr ready 7'
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "no review at all is denied" {
  gate 'gh pr ready 7'
  [ "$status" -eq 0 ]
  [ "$(decision)" = "deny" ]
  [[ "$(reason)" == *"self-review-checks"* ]]
}

@test "a review of an older head is denied" {
  add_run r1 7 "bbbbbbbb11112222333344445555666677778888" 0 passed
  gate 'gh pr ready 7'
  [ "$(decision)" = "deny" ]
  [[ "$(reason)" == *"aaaaaaaa"* ]]
}

@test "the same head reviewed under another PR number is denied" {
  add_run r1 8 "$HEAD_SHA" 0 passed
  gate 'gh pr ready 7'
  [ "$(decision)" = "deny" ]
}

@test "findings left on a passed run ask the operator" {
  add_run r1 7 "$HEAD_SHA" 2 passed
  gate 'gh pr ready 7'
  [ "$(decision)" = "ask" ]
  [[ "$(reason)" == *"2 finding"* ]]
}

@test "the newest review of a head decides" {
  add_run r1 7 "$HEAD_SHA" 2 passed "" "2026-10-31T10:00:00.000Z"
  add_run r2 7 "$HEAD_SHA" 0 passed "" "2026-10-31T11:00:00.000Z"
  gate 'gh pr ready 7'
  [ -z "$output" ]
}

@test "a review with failed roles asks the operator" {
  add_run r1 7 "$HEAD_SHA" 0 passed security
  gate 'gh pr ready 7'
  [ "$(decision)" = "ask" ]
}

@test "a run that did not pass asks the operator" {
  add_run r1 7 "$HEAD_SHA" 0 failed
  gate 'gh pr ready 7'
  [ "$(decision)" = "ask" ]
}

@test "unreadable review output asks the operator" {
  mkdir -p "$CHECKOUT/.agents-code-review/runs/r1"
  printf '%s not json' "$HEAD_SHA" >"$CHECKOUT/.agents-code-review/runs/r1/result.json"
  gate 'gh pr ready 7'
  [ "$(decision)" = "ask" ]
}

@test "a gh failure asks the operator" {
  export GH_STUB_FAIL=1
  gate 'gh pr ready 7'
  [ "$(decision)" = "ask" ]
}

@test "redirections are not PR selectors" {
  add_run r1 7 "$HEAD_SHA" 0 passed
  local command
  for command in \
    'gh pr ready 7 2>&1' \
    'gh pr ready 7 2>&1 | tail -1' \
    'gh pr ready 7 >/dev/null' \
    'gh pr ready 7 > out.txt' \
    'gh pr ready 7 2> err.txt' \
    'gh pr ready 7 &> out.txt' \
    'gh pr ready 7 < /dev/null'; do
    gate "$command"
    [ -z "$output" ]
  done
  ! grep -qv '^pr view 7 --json' "$TEST_HOME/gh.log"
}

@test "GH_REPO and GH_HOST pick the PR the gate checks" {
  add_run r1 7 "$HEAD_SHA" 0 passed
  local command
  for command in \
    'GH_REPO=owner/other gh pr ready 7' \
    'env GH_REPO=owner/other gh pr ready 7'; do
    : >"$TEST_HOME/gh.log"
    gate "$command"
    [ -z "$output" ]
    grep -q 'pr view 7 -R owner/other --json' "$TEST_HOME/gh.log"
  done

  : >"$TEST_HOME/gh.log"
  gate 'GH_REPO=owner/other gh pr ready 7 -R owner/flag'
  grep -q 'pr view 7 -R owner/flag --json' "$TEST_HOME/gh.log"

  : >"$TEST_HOME/gh.log"
  gate 'GH_HOST=ghe.example.com gh pr ready 7'
  grep -q '^host=ghe.example.com$' "$TEST_HOME/gh.log"
}

@test "a GH_REPO or GH_HOST set before gh asks the operator" {
  add_run r1 7 "$HEAD_SHA" 0 passed
  local command
  for command in \
    'export GH_REPO=owner/other; gh pr ready 7' \
    'GH_REPO=owner/other; gh pr ready 7' \
    '(export GH_REPO=owner/other); gh pr ready 7' \
    'export GH_HOST=ghe.example.com && gh pr ready 7' \
    "$(printf "GH_REPO=owner/other bash <<'EOF'\ngh pr ready 7\nEOF")" \
    'for r in owner/other; do export GH_REPO=$r; gh pr ready 7; done' \
    '{ export GH_REPO=owner/other; gh pr ready 7; }' \
    'if true; then export GH_REPO=owner/other; fi; gh pr ready 7' \
    'declare -x GH_REPO=owner/other; gh pr ready 7' \
    'f() { local -x GH_REPO=owner/other; gh pr ready 7; }; f' \
    'builtin export GH_REPO=owner/other; gh pr ready 7' \
    'command export GH_REPO=owner/other; gh pr ready 7' \
    'eval export GH_REPO=owner/other; gh pr ready 7' \
    "$(printf "GH_HOST=ghe.example.com bash <<'EOF'\ngh pr ready 7\nEOF")"; do
    gate "$command"
    [ "$(decision)" = "ask" ]
    [[ "$(reason)" == *"GH_REPO or GH_HOST"* ]]
  done

  gate 'export OTHER=1; gh pr ready 7'
  [ -z "$output" ]
}

@test "an inline GH_REPO on a gh command only applies to that command" {
  add_run r1 7 "$HEAD_SHA" 0 passed
  gate 'GH_REPO=owner/other gh pr view 7; gh pr ready 7'
  [ -z "$output" ]
  grep -q '^pr view 7 --json' "$TEST_HOME/gh.log"
}

@test "GH_REPO or GH_HOST anywhere before gh asks the operator" {
  add_run r1 7 "$HEAD_SHA" 0 passed
  local command
  for command in \
    'GH_REPO=owner/other make lint; gh pr ready 7' \
    'echo GH_REPO=owner/other; gh pr ready 7' \
    'GH_HOST=ghe.example.com make lint; gh pr ready 7' \
    'eval "export GH_REPO=owner/other"; gh pr ready 7' \
    "eval 'export GH_HOST=ghe.example.com'; gh pr ready 7" \
    'export OTHER=1 GH_REPO=owner/other; gh pr ready 7' \
    'export GH_REPO=owner/other 2>/dev/null; gh pr ready 7' \
    'export GH_REPO; gh pr ready 7' \
    'unset GH_REPO; gh pr ready 7' \
    'env -u GH_REPO gh pr ready 7' \
    'read GH_REPO </dev/null; gh pr ready 7' \
    'printf -v GH_REPO %s owner/other; gh pr ready 7' \
    'export GH_REPO=owner/other GH_CONFIG_DIR=/home/me/.config/gh; gh pr ready 7' \
    'export GH_CONFIG_DIR=/home/me/.config/gh GH_REPO=owner/other; gh pr ready 7' \
    ': "${GH_REPO:=owner/other}"; gh pr ready 7'; do
    gate "$command"
    [ "$(decision)" = "ask" ]
    [[ "$(reason)" == *"GH_REPO or GH_HOST"* ]]
  done
}

@test "GH_REPO after gh pr ready, or as a gh argument, doesn't ask" {
  add_run r1 7 "$HEAD_SHA" 0 passed
  local command
  for command in \
    'gh pr ready 7; export GH_REPO=owner/other' \
    'gh pr view 7 --json GH_REPO; gh pr ready 7'; do
    gate "$command"
    [ -z "$output" ]
  done
}

@test "quotes and escapes inside a word don't skip the gate" {
  local command
  for command in \
    'g""h pr ready 7' \
    'g\h pr ready 7' \
    'gh pr rea""dy 7' \
    "gh p''r ready 7" \
    'gh p\r ready 7' \
    "$(printf 'g\\\nh pr ready 7')" \
    "$(printf 'gh pr rea\\\ndy 7')" \
    'gh pr cre""ate --title x'; do
    gate "$command"
    [ "$(decision)" = "deny" ]
  done
}

@test "a 0x01 byte in a PR command asks the operator" {
  add_run r1 7 "$HEAD_SHA" 0 passed
  local command
  for command in \
    "$(printf '\001end\ngh pr ready 7')" \
    "$(printf '\001start\ngh pr ready 7')" \
    "$(printf 'true \001# ; gh pr create --title x')" \
    "$(printf 'cat <\001<EOF\ngh pr ready 7\nEOF')" \
    "$(printf 'cat <<A\001B\nA_B\ncat <<Z\nA\001B\ngh pr ready 7')"; do
    gate "$command"
    [ "$status" -eq 0 ]
    [ "$(decision)" = "ask" ]
    [[ "$(reason)" == *"control"* ]]
  done

  gate "$(printf 'echo \001')"
  [ -z "$output" ]
}

@test "an unexpected parser failure asks the operator" {
  printf 'readonly outer_directories\n' >"$TEST_HOME/crash.sh"
  local input
  input="$(jq -n --arg cwd "$CHECKOUT" '{tool_input: {command: "gh pr ready 7"}, cwd: $cwd}')"
  run bash -c 'printf "%s" "$1" | BASH_ENV="$3" bash "$2" claude' bash "$input" "$GATE" "$TEST_HOME/crash.sh"
  [ "$status" -eq 0 ]
  [ "$(sed -n '/^{/,$p' <<<"$output" | jq -r '.hookSpecificOutput.permissionDecision')" = "ask" ]
  [[ "$output" == *"failed"* ]]
}

@test "a gate that stops early with status 0 asks the operator" {
  # Bash before 4.4 ends the script this way on an empty array under set -u.
  add_run r1 7 "$HEAD_SHA" 0 passed
  use_gate_copy
  printf 'split_commands() { exit 0; }\n' >>"$LIB"
  gate 'gh pr ready 7'
  [ "$status" -eq 0 ]
  [ "$(decision)" = "ask" ]
  [[ "$(reason)" == *"failed"* ]]
}

@test "a PR command after && on a heredoc's opening line is gated" {
  # Only bash before 4.4 let these through.
  gate "$(printf "cat > body.md <<'EOF' && gh pr ready 7\ntext\nEOF")"
  [ "$(decision)" = "deny" ]

  gate "$(printf "cat > body.md <<'EOF' && gh pr create --title x\ntext\nEOF")"
  [ "$(decision)" = "deny" ]
}

@test "a push before gh pr ready asks the operator" {
  add_run r1 7 "$HEAD_SHA" 0 passed
  local command
  for command in \
    'git push && gh pr ready 7' \
    'jj git push -b x; gh pr ready 7' \
    'git -C /tmp push origin x && gh pr ready 7' \
    "$(printf 'jj git push\ngh pr ready 7')"; do
    gate "$command"
    [ "$(decision)" = "ask" ]
    [[ "$(reason)" == *"push"* ]]
  done
}

@test "a push after gh pr ready, or an unrelated git command, doesn't ask" {
  add_run r1 7 "$HEAD_SHA" 0 passed
  local command
  for command in \
    'gh pr ready 7 && jj git push' \
    'git status && gh pr ready 7' \
    'jj git fetch && gh pr ready 7'; do
    gate "$command"
    [ -z "$output" ]
  done
}

@test "the repo flag reaches gh and a missing selector uses the current branch" {
  add_run r1 7 "$HEAD_SHA" 0 passed
  gate 'gh pr -R owner/repo ready 7'
  [ -z "$output" ]
  grep -q 'pr view 7 -R owner/repo --json' "$TEST_HOME/gh.log"
  : >"$TEST_HOME/gh.log"

  gate 'gh pr ready -Rowner/repo 7'
  [ -z "$output" ]
  grep -q 'pr view 7 -R owner/repo --json' "$TEST_HOME/gh.log"
  : >"$TEST_HOME/gh.log"

  gate 'gh pr ready 7 -R owner/repo'
  [ -z "$output" ]
  grep -q 'pr view 7 -R owner/repo --json' "$TEST_HOME/gh.log"

  gate 'gh pr ready'
  [ -z "$output" ]
  grep -q '^pr view --json' "$TEST_HOME/gh.log"
}

@test "review output is found from a subdirectory and after cd" {
  add_run r1 7 "$HEAD_SHA" 0 passed
  mkdir -p "$CHECKOUT/src"
  local input
  input="$(jq -n --arg cwd "$CHECKOUT/src" '{tool_input: {command: "gh pr ready 7"}, cwd: $cwd}')"
  run bash -c 'printf "%s" "$1" | bash "$2" claude' bash "$input" "$GATE"
  [ -z "$output" ]

  input="$(jq -n --arg command "cd $CHECKOUT && gh pr ready 7" '{tool_input: {command: $command}, cwd: "/"}')"
  run bash -c 'printf "%s" "$1" | bash "$2" claude' bash "$input" "$GATE"
  [ -z "$output" ]

  input='{"tool_input": {"command": "cd ~/checkout; gh pr ready 7"}, "cwd": "/"}'
  run bash -c 'printf "%s" "$1" | bash "$2" claude' bash "$input" "$GATE"
  [ -z "$output" ]
}

@test "every PR in a compound command is checked" {
  add_run r1 7 "$HEAD_SHA" 0 passed
  gate 'gh pr ready 7; gh pr ready 8'
  [ -z "$output" ]
  [ "$(grep -c 'pr view' "$TEST_HOME/gh.log")" -eq 2 ]
}

@test "prefixed and nested forms are gated" {
  local command
  for command in \
    'command gh pr ready 7' \
    'GH_HOST=github.com gh pr ready 7' \
    'gh -R owner/repo pr ready 7' \
    'gh --repo=owner/repo pr ready 7' \
    'gh pr -R owner/repo ready 7' \
    'gh pr --repo owner/repo ready 7' \
    'gh pr --repo=owner/repo ready 7' \
    'gh -Rowner/repo pr ready 7' \
    'gh pr -Rowner/repo ready 7' \
    'gh pr ready -Rowner/repo 7' \
    'jj git fetch && gh pr ready 7' \
    'for n in 7; do gh pr ready 7; done' \
    'if gh pr ready 7; then echo ok; fi' \
    'if ! gh pr ready 7; then echo failed; fi' \
    'true; while gh pr ready 7; do break; done' \
    'until gh pr ready 7; do sleep 1; done' \
    'env GH_TOKEN=x gh pr ready 7' \
    'timeout 30 gh pr ready 7' \
    'sudo gh pr ready 7' \
    'echo 7 | xargs gh pr ready' \
    '/usr/bin/gh pr ready 7' \
    'GH_CONFIG_DIR=/home/me/.config/gh gh pr ready 7' \
    'FOO=/x/gh /usr/bin/gh pr ready 7' \
    'timeout --foo=/x/gh 30 gh pr ready 7' \
    '/tmp/a=b/gh pr ready 7' \
    './v=2/gh pr ready 7' \
    '(gh pr ready 7)'; do
    gate "$command"
    [ "$(decision)" = "deny" ]
  done
}

@test "commands that do not mark a PR ready pass" {
  local command
  for command in \
    'gh pr view 7' \
    'gh pr ready --help' \
    'gh pr ready 7 --undo' \
    'echo "gh pr ready 7"' \
    "rg 'gh pr ready' docs" \
    'jj desc -m "docs: run gh pr ready; gh pr ready 7 later"' \
    '# gh pr ready 7' \
    'high pr ready 7'; do
    gate "$command"
    [ "$status" -eq 0 ]
    [ -z "$output" ]
  done
}

@test "heredoc bodies are ignored but commands after them are not" {
  gate "$(printf "cat > body.md <<'EOF'\ngh pr ready 7\ngh pr create\nEOF\necho done")"
  [ -z "$output" ]

  gate "$(printf "cat > body.md <<'EOF'\ntext\nEOF\ngh pr ready 7")"
  [ "$(decision)" = "deny" ]
}

@test "heredoc detection can't swallow later commands" {
  gate "$(printf "cat > body.md <<'PR-BODY'\ntext\nPR-BODY\ngh pr ready 7")"
  [ "$(decision)" = "deny" ]

  gate "$(printf 'cat <<<"hello"\ngh pr ready 7')"
  [ "$(decision)" = "deny" ]

  gate "$(printf 'cat <<-EOF\n\tgh pr create\n\tEOF\ngh pr ready 7')"
  [ "$(decision)" = "deny" ]
}

@test "a quoted heredoc delimiter can hold any character" {
  local open
  for open in '<<"END OF FILE"' "<<'END OF FILE'" '<<-"END OF FILE"' '<< END\ OF\ FILE' '<<END" OF "FILE'; do
    gate "$(printf 'cat > a.md %s\ntext\nEND OF FILE\ngh pr ready 7' "$open")"
    [ "$(decision)" = "deny" ]

    gate "$(printf 'cat > a.md %s\ngh pr ready 7\nEND OF FILE\necho done' "$open")"
    [ -z "$output" ]
  done

  gate "$(printf 'cat <<"A;B" | tail -1\ntext\nA;B\ngh pr ready 7')"
  [ "$(decision)" = "deny" ]
}

@test "each heredoc opened on a line is read by its own rules" {
  local command
  for command in \
    $'cat <<A - 3<<\'B\'\n$(gh pr ready 7)\nA\ntext\nB' \
    $'cat <<\'B\' 3<<A\ntext\nB\n$(gh pr ready 7)\nA' \
    $'cat <<A 3<<A\ntext\nA\nit\'s\nA\ngh pr ready 7' \
    $'x=$(cat <<A 3<<A\ntext\nA\n) it\'s\nA\n)\ngh pr ready 7'; do
    gate "$command"
    [ "$(decision)" = "deny" ]
  done

  gate $'cat <<\'A\' 3<<\'B\'\n$(gh pr ready 7)\nA\ngh pr ready 7\nB'
  [ -z "$output" ]
}

@test "a shift in arithmetic is not a heredoc" {
  local command
  for command in \
    '(( x = 1 << 2 ))' \
    '((x=1<<2))' \
    '(( x = (1 << 2) + 1 ))' \
    'for ((i = 1; i < 1 << 4; i++)); do echo "$i"; done' \
    'x=$((1 << 2))'; do
    gate "$(printf '%s\ngh pr ready 7' "$command")"
    [ "$(decision)" = "deny" ]
  done

  # Two subshells, so this << does open a heredoc.
  gate "$(printf '((cat <<EOF); true)\ngh pr ready 7\nEOF')"
  [ -z "$output" ]
}

@test "a backslash escapes a quote in an ANSI-C string" {
  local command
  for command in \
    "$(printf "echo \$'it\\\\'s'\ngh pr ready 7")" \
    "$(printf "x=\$(echo \$'it\\\\'s')\ngh pr ready 7")" \
    "\$'gh' pr ready 7"; do
    gate "$command"
    [ "$(decision)" = "deny" ]
  done

  gate "bash -c \$'cd /tmp\\ngh pr ready 7'"
  [ "$(decision)" = "ask" ]
  [[ "$(reason)" == *"shell string"* ]]

  # Nothing expands in one, and the parser must not end it early.
  gate "$(printf "echo \$'don\\\\'t run \$(gh pr ready 7)\ngh pr ready 7'")"
  [ -z "$output" ]
}

@test "substitutions in a heredoc with an unquoted delimiter are gated" {
  local command
  for command in \
    $'cat <<EOF\n$(gh pr ready 7)\nEOF' \
    $'cat > a.md <<EOF\nit\'s `gh pr ready 7`\nEOF' \
    $'cat <<-EOF | tail -1\n\tsay "$(gh pr create --title x)\n\tEOF'; do
    gate "$command"
    [ "$(decision)" = "deny" ]
  done

  for command in \
    $'cat <<\'EOF\'\n$(gh pr ready 7)\nEOF' \
    $'cat <<EOF\n\\$(gh pr ready 7) \\`gh pr ready 7\\`\ngh pr ready 7\nEOF'; do
    gate "$command"
    [ -z "$output" ]
  done
}

@test "text in a heredoc doesn't count as setting GH_REPO" {
  add_run r1 7 "$HEAD_SHA" 0 passed
  gate $'cat > a.md <<EOF\nset GH_REPO first\nEOF\ngh pr ready 7'
  [ -z "$output" ]
}

@test "a PR command asks the operator when the parser loses track" {
  add_run r1 7 "$HEAD_SHA" 0 passed
  local command
  for command in \
    $'cat <<EOF\ntext\ngh pr ready 7' \
    $'echo "open\ngh pr ready 7' \
    $'a[1<<2]=x\ngh pr create --title x' \
    $'a[1<<2]=x\ngh pr -R owner/repo ready 7' \
    $'a[1<<2]=x\ngh pr -Rowner/repo ready 7' \
    $'a[1<<2]=x\ngh pr --repo owner/repo ready 7' \
    $'a[1<<2]=x\ngh -R owner/repo pr --repo="owner/repo" ready 7'; do
    gate "$command"
    [ "$(decision)" = "ask" ]
    [[ "$(reason)" == *"lost track"* ]]
  done

  # No PR command, though the words are there.
  gate $'cat <<EOF\ngh pr view 7; echo ready'
  [ -z "$output" ]
}

@test "a heredoc fed to a shell is parsed as a script" {
  gate "$(printf "bash <<'EOF'\ngh pr ready 7\nEOF")"
  [ "$(decision)" = "deny" ]

  gate "$(printf "cat <<'EOF' | sh\ngh pr create --title x\nEOF")"
  [ "$(decision)" = "deny" ]

  gate "$(printf "timeout 9 /bin/bash <<EOF\ngh pr ready 7\nEOF\necho done")"
  [ "$(decision)" = "deny" ]

  gate "$(printf "bash <<'EOF' | tail -5\ngh pr ready 7\nEOF")"
  [ "$(decision)" = "deny" ]

  gate "$(printf "bash <<'EOF' && echo done\ngh pr create --title x\nEOF")"
  [ "$(decision)" = "deny" ]

  add_run r1 7 "$HEAD_SHA" 0 passed
  gate "$(printf "bash <<'EOF'\ngh pr ready 7\nEOF")"
  [ -z "$output" ]
}

@test "cd in a heredoc script doesn't change the outer command's directory" {
  add_run r1 7 "$HEAD_SHA" 0 passed
  gate "$(printf "bash <<'EOF'\ncd /tmp\nEOF\ngh pr ready 7")"
  [ -z "$output" ]
}

@test "a heredoc for a non-shell stays text when a command follows it" {
  gate "$(printf "cat <<'EOF' | tail -5\ngh pr ready 7\nEOF")"
  [ -z "$output" ]
}

# expect_heredoc_ask <command...> checks that each one asks about its heredoc,
# even with a clean review, because the gate can't tell what the shell will run.
expect_heredoc_ask() {
  local command
  add_run r1 7 "$HEAD_SHA" 0 passed
  for command in "$@"; do
    gate "$command"
    [ "$(decision)" = "ask" ]
    [[ "$(reason)" == *"pipes a heredoc"* ]]
  done
}

@test "a heredoc in a group, loop or condition piped to a shell asks the operator" {
  local text=$'cat <<\'EOF\'\ngh pr ready 7\nEOF\n'
  expect_heredoc_ask \
    "{ ${text}} | bash" \
    "{ ${text}}|/bin/sh" \
    "( ${text}) | bash" \
    "(${text})|bash" \
    "for i in 1; do ${text}done | bash" \
    "while read -r x; do ${text}done <f | bash" \
    "while read -r x; do ${text}done < <(ls) | bash" \
    "if true; then ${text}fi | bash" \
    "case x in x) ${text};; esac | bash" \
    "{ (${text}) } | bash" \
    "(${text}(ls)) | bash" \
    "(case x in x) ${text};; esac) | bash" \
    "(case x in x) ${text}(ls);; esac) | bash" \
    "(echo \"\$(${text})\") | bash" \
    "cat <(${text}) | bash" \
    "cat <(${text}) f | bash" \
    $'{ cat <<EOF\ngh pr create --title x\nEOF\n} | bash' \
    $'{ cat <<"EOF"\ngh pr -R owner/repo ready 7\nEOF\n} | bash'
}

@test "any pipe from a group to a shell asks about its heredoc" {
  local text=$'cat <<\'EOF\'\ngh pr ready 7\nEOF\n'
  expect_heredoc_ask \
    "{ ${text}} |& bash" \
    "{ ${text}} "$'\\\n| bash' \
    "{ ${text}} |"$'\nbash' \
    "{ ${text}} | # run it"$'\n\nbash' \
    "{ ${text}} | (bash)" \
    "{ ${text}} | { bash; }" \
    "{ ${text}} | {"$'\nbash\n}' \
    "{ ${text}} | { (bash); }" \
    "{ ${text}} | ( { # run it"$'\n\nbash\n} )' \
    "{ ${text}} | bash -s -- x" \
    "{ ${text}} | sudo bash -o pipefail" \
    "{ ${text}} | tee f | bash" \
    "{ ${text}} |& tee f |& bash" \
    "{ ${text}} | (cat) | bash" \
    "{ ${text}} | (true; cat) | bash" \
    "{ ${text}} | tee >(cat) | bash" \
    "{ ${text}} | tee >(cat) >(cat) f | bash" \
    "{ ${text}} 2> >(cat) >&2 | bash" \
    "{ ${text}} 2>/dev/null | bash" \
    "(${text}) 2>&1 | bash" \
    "(${text}) 2> >(cat) | bash" \
    "x=\$({ ${text}} | bash)" \
    "bash <<'OUTER'"$'\n'"{ ${text}} | bash"$'\nOUTER'
}

@test "a heredoc whose opening line ends in a pipe to a shell asks the operator" {
  expect_heredoc_ask \
    $'cat <<\'EOF\' |\ngh pr ready 7\nEOF\nbash' \
    $'cat <<EOF |\ngh pr ready 7\nEOF\nbash' \
    $'cat <<\'EOF\' |&\ngh pr ready 7\nEOF\nbash' \
    $'cat <<\'EOF\' | # run it\ngh pr ready 7\nEOF\n\n  bash -s' \
    $'cat <<\'EOF\' | tee f |\ngh pr ready 7\nEOF\nbash' \
    $'cat <<\'EOF\' |\ngh pr ready 7\nEOF\ntee f | bash' \
    $'cat <<\'EOF\' |\ngh pr ready 7\nEOF\n(bash)' \
    $'cat <<\'EOF\' | {\ngh pr ready 7\nEOF\nbash\n}' \
    $'cat <<\'EOF\' | (\ngh pr ready 7\nEOF\nbash\n)' \
    $'cat <<\'A\' 3<<\'B\' |\ngh pr ready 7\nA\ntext\nB\nbash'
}

@test "heredoc text that no pipe carries to a shell passes" {
  local text=$'cat > a.md <<\'EOF\'\ngh pr ready 7\nEOF\n' command
  for command in \
    "${text}curl x | bash" \
    "${text}curl x |& bash" \
    "${text}curl x |"$'\nbash' \
    "${text}curl x | tee f | bash" \
    "${text}cat <(curl x) | bash" \
    "${text}sort < <(ls) | bash" \
    "${text}ls | tee >(cat) | bash" \
    "${text}ls | tee >(cat) f | bash" \
    "${text}case x in x) curl x | bash;; esac" \
    "${text}(ls) | bash" \
    "${text}(ls) 2>&1 | bash" \
    "${text}cd x && command -v bash" \
    "${text}(ls) || which bash" \
    "${text}(ls) || (which bash)" \
    "${text}{ ls; } && bash x.sh" \
    "${text}{ ls; } || bash x.sh" \
    "${text}(ls) | tee f; bash x.sh" \
    "${text}(ls) | tee f"$'\nbash x.sh' \
    "(ls) | bash"$'\n'"${text}" \
    "{ ls; } | bash"$'\n'"${text}" \
    "{ ${text}} | tail -5" \
    "{ ${text}}"$'\nbash x.sh' \
    $'cat <<\'EOF\' |\ngh pr ready 7\nEOF\ntail -5' \
    $'{ cat <<\'EOF\'\necho create a pr\nEOF\n} | bash; gh pr view 7'; do
    gate "$command"
    [ "$status" -eq 0 ]
    [ -z "$output" ]
  done
}

@test "a non-draft create is denied" {
  local command
  for command in \
    'gh pr create --title x' \
    'gh pr new' \
    'gh pr create -t "a --draft b"' \
    'if gh pr create --title x; then echo ok; fi' \
    'GH_CONFIG_DIR=/home/me/.config/gh gh pr create --title x' \
    '/opt/a=b/gh pr create --title x' \
    'gh pr --repo owner/repo create --title x' \
    'gh pr -Rowner/repo create --title x'; do
    gate "$command"
    [ "$(decision)" = "deny" ]
    [[ "$(reason)" == *"--draft"* ]]
  done
}

@test "a draft create passes" {
  local command
  for command in \
    'gh pr create --draft --title x' \
    'gh pr create -d' \
    'gh pr create --title "a; b" --draft' \
    'gh pr create --help' \
    'gh pr create --dry-run'; do
    gate "$command"
    [ "$status" -eq 0 ]
    [ -z "$output" ]
  done
}

@test "backslash continuation lines stay in one command" {
  gate "$(printf 'gh pr create --title x \\\n  --draft')"
  [ -z "$output" ]

  gate "$(printf 'gh \\\n  pr ready 7')"
  [ "$(decision)" = "deny" ]

  add_run r1 7 "$HEAD_SHA" 0 passed
  gate "$(printf 'gh pr ready \\\n  7 -R owner/repo')"
  [ -z "$output" ]
  grep -q 'pr view 7 -R owner/repo --json' "$TEST_HOME/gh.log"
}

@test "a continuation or quoting between pr and the subcommand is gated" {
  gate "$(printf 'gh pr \\\n  ready 7')"
  [ "$(decision)" = "deny" ]

  gate "$(printf 'gh pr \\\n  create --title x')"
  [ "$(decision)" = "deny" ]

  gate 'gh "pr" ready 7'
  [ "$(decision)" = "deny" ]
}

@test "command substitution bodies don't break quote tracking" {
  local body
  body="$(
    cat <<'CMD'
gh pr create --title x --body "$(cat <<'EOF'
said "a; b" here
said "don't" here
a 5" screen (unbalanced
gh pr ready 7
EOF
)" --draft
CMD
  )"
  gate "$body"
  [ -z "$output" ]

  gate "${body% --draft}"
  [ "$(decision)" = "deny" ]
  [[ "$(reason)" == *"--draft"* ]]

  gate 'gh pr create --body $(cat body.md) --draft'
  [ -z "$output" ]
}

@test "commands inside a substitution are gated" {
  local command
  for command in \
    'echo "$(gh pr ready 7)"' \
    'result=$(gh pr ready 7)' \
    'echo "done: $(echo "$(gh pr ready 7)")"'; do
    gate "$command"
    [ "$(decision)" = "deny" ]
  done
}

@test "backtick substitutions are parsed like the dollar form" {
  local command
  for command in \
    'echo `gh pr ready 7`' \
    'echo "`gh pr ready 7`"' \
    'result=`gh pr ready 7`'; do
    gate "$command"
    [ "$(decision)" = "deny" ]
  done

  gate 'gh pr create --body "`cat body.md`" --draft'
  [ -z "$output" ]

  gate 'gh pr create --body `cat body.md`'
  [ "$(decision)" = "deny" ]

  gate "echo '\`gh pr ready 7\`'"
  [ -z "$output" ]
}

@test "PR commands inside shell strings ask the operator" {
  local command
  for command in \
    "bash -c 'gh pr ready 7'" \
    'sh -c "gh pr ready 7"' \
    "bash -lc 'gh pr create --title x'" \
    "bash -l -c 'gh pr ready 7'" \
    "bash -e -c 'gh pr ready 7'" \
    "bash -o pipefail -c 'gh pr ready 7'" \
    "/bin/bash -c 'cd /tmp && gh pr ready 7'" \
    "timeout 30 sh -c 'gh pr new'" \
    "eval 'gh pr ready 7'" \
    'eval "gh pr create"'; do
    gate "$command"
    [ "$(decision)" = "ask" ]
    [[ "$(reason)" == *"shell string"* ]]
  done
}

@test "a repo flag after pr doesn't hide a PR command in a shell string" {
  local command
  for command in \
    "bash -c 'gh pr -R owner/my_repo ready 7'" \
    "sh -c 'gh pr -Rowner/repo ready 7'" \
    $'bash -c $\'true\\ngh pr -R owner/my_repo ready 7\'' \
    "eval 'gh pr --repo=owner/repo create --title x'"; do
    gate "$command"
    [ "$(decision)" = "ask" ]
    [[ "$(reason)" == *"shell string"* ]]
  done

  for command in \
    "bash -c 'gh pr -R owner/repo view 7'" \
    "bash -c 'gh pr -R owner/repo list --label ready'" \
    "bash -c 'gh pr --repo owner/repo view 7; echo ready'"; do
    gate "$command"
    [ -z "$output" ]
  done
}

@test "shell strings without a PR command pass" {
  local command
  for command in \
    "bash -c 'gh pr view 7'" \
    "sh -c 'echo ready to create a pr'" \
    "eval 'ls'"; do
    gate "$command"
    [ "$status" -eq 0 ]
    [ -z "$output" ]
  done
}

@test "a multi-line quoted body stays in one command" {
  gate "$(printf 'gh pr create --body "first\n\ngh pr ready 7\n" --draft')"
  [ -z "$output" ]
}

@test "cursor format uses permission and messages" {
  gate 'gh pr ready 7' cursor
  [ "$status" -eq 0 ]
  [ "$(jq -r '.permission' <<<"$output")" = "deny" ]
  [[ "$(jq -r '.agent_message' <<<"$output")" == *"self-review-checks"* ]]
  [[ "$(jq -r '.user_message' <<<"$output")" == *"self-review-checks"* ]]
}

@test "cursor reads a top-level command" {
  run bash -c 'printf "%s" "$1" | bash "$2" cursor' bash \
    "$(jq -n --arg cwd "$CHECKOUT" '{command: "gh pr create", cwd: $cwd}')" "$GATE"
  [ "$(jq -r '.permission' <<<"$output")" = "deny" ]
}

@test "a command too long to parse asks the operator" {
  jq -n '{tool_input: {command: ("gh pr create --draft; echo " + ("a" * 70000))}, cwd: "/tmp"}' \
    >"$TEST_HOME/big.json"
  run bash -c 'bash "$1" claude <"$2"' bash "$GATE" "$TEST_HOME/big.json"
  [ "$(decision)" = "ask" ]
  [[ "$(reason)" == *"too long"* ]]

  jq -n '{tool_input: {command: ("echo gh pr create; echo " + ("a" * 70000) | gsub("gh pr create"; "plain"))}, cwd: "/tmp"}' \
    >"$TEST_HOME/plain.json"
  run bash -c 'bash "$1" claude <"$2"' bash "$GATE" "$TEST_HOME/plain.json"
  [ -z "$output" ]
}

@test "stays silent on malformed input and unknown formats" {
  run bash -c 'printf "not json" | bash "$1" claude' bash "$GATE"
  [ "$status" -eq 0 ]
  [ -z "$output" ]

  run bash -c 'printf "{}" | bash "$1" other' bash "$GATE"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

# use_gate_copy puts the gate and its library where a test can break the library.
use_gate_copy() {
  mkdir -p "$TEST_HOME/copy/lib"
  cp "$GATE" "$TEST_HOME/copy/self-review-gate"
  cp "$REPO_ROOT/dot_local/bin/lib/shell-command-parser.sh" "$TEST_HOME/copy/lib/"
  GATE="$TEST_HOME/copy/self-review-gate"
  LIB="$TEST_HOME/copy/lib/shell-command-parser.sh"
}

@test "a parser library that doesn't load asks the operator" {
  add_run r1 7 "$HEAD_SHA" 0 passed
  use_gate_copy
  gate 'gh pr ready 7'
  [ -z "$output" ]

  local intact broken command
  intact="$(cat "$LIB")"
  for broken in missing empty syntax-error truncated fails; do
    case "$broken" in
      missing) rm "$LIB" ;;
      empty) : >"$LIB" ;;
      syntax-error) printf '%s\nif then\n' "$intact" >"$LIB" ;;
      truncated) printf '%s\n' "${intact%SHELL_COMMAND_PARSER_LOADED=1*}" >"$LIB" ;;
      fails) printf '%s\nreturn 1\n' "$intact" >"$LIB" ;;
    esac
    for command in 'gh pr ready 7' 'gh pr create --draft' "bash -c 'gh pr ready 7'"; do
      # An inherited marker must not stand in for the library's own.
      SHELL_COMMAND_PARSER_LOADED=1 gate "$command"
      [ "$status" -eq 0 ]
      [ "$(decision)" = "ask" ]
      [[ "$(reason)" == *"command parser"* ]]
    done
  done

  gate 'ls'
  [ -z "$output" ]
}
