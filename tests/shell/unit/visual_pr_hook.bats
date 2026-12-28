#!/usr/bin/env bats

setup() {
  REPO_ROOT="$(cd "${BATS_TEST_DIRNAME}/../../.." && pwd)"
  HOOK="$REPO_ROOT/dot_local/bin/executable_visual-pr-hook"
  MERGE="$REPO_ROOT/.chezmoiscripts/run_after_27-cursor-agent-hooks.sh"
  TEST_HOME="$(mktemp -d)"
  export HOME="$TEST_HOME"
  mkdir -p "$HOME/.agents/skills/visual-pr"
  touch "$HOME/.agents/skills/visual-pr/SKILL.md"
}

teardown() {
  rm -rf "${TEST_HOME:-}"
}

event() {
  jq -n --arg command "$1" '{tool_name: "Bash", tool_input: {command: $command}}'
}

run_hook() {
  run bash -c 'event_json="$1"; printf "%s" "$event_json" | bash "$2" "$3"' \
    bash "$(event "$1")" "$HOOK" "${2:-claude}"
}

install_hook_binary() {
  mkdir -p "$HOME/.local/bin" "$HOME/.cursor"
  touch "$HOME/.local/bin/visual-pr-hook" "$HOME/.local/bin/self-review-gate"
  chmod +x "$HOME/.local/bin/visual-pr-hook" "$HOME/.local/bin/self-review-gate"
}

@test "claude format returns PostToolUse additional context" {
  run_hook 'gh pr create --draft --title x'
  [ "$status" -eq 0 ]
  [ "$(jq -r '.hookSpecificOutput.hookEventName' <<<"$output")" = "PostToolUse" ]
  [[ "$(jq -r '.hookSpecificOutput.additionalContext' <<<"$output")" == *"visual-pr skill"* ]]
}

@test "cursor format returns additional_context" {
  run_hook 'gh pr create --title x' cursor
  [ "$status" -eq 0 ]
  [[ "$(jq -r '.additional_context' <<<"$output")" == *"visual-pr skill"* ]]
}

@test "message tells the agent to keep existing PR content" {
  run_hook 'gh pr create --title x'
  [ "$status" -eq 0 ]
  [[ "$(jq -r '.hookSpecificOutput.additionalContext' <<<"$output")" == *"existing PR body content"* ]]
}

@test "cursor tool_input may be a JSON-encoded string" {
  input='{"tool_name":"Shell","tool_input":"{\"command\":\"gh pr create\"}"}'
  run bash -c 'printf "%s" "$1" | bash "$2" cursor' bash "$input" "$HOOK"
  [ "$status" -eq 0 ]
  [[ "$output" == *additional_context* ]]
}

@test "matches PR commands in compound and prefixed forms" {
  local command
  for command in \
    'gh pr new' \
    'fj pr create title' \
    'command gh pr create' \
    'GH_HOST=github.com gh pr create' \
    'gh -R owner/repo pr create' \
    'jj git push -b x && gh pr create --fill' \
    'cd /tmp; gh pr create'; do
    run_hook "$command"
    [ "$status" -eq 0 ]
    [ -n "$output" ]
  done
}

@test "matches a PR command on a later line" {
  run_hook "$(printf 'jj git push\ngh pr create --fill')"
  [ "$status" -eq 0 ]
  [ -n "$output" ]
}

@test "ignores commands that do not open a PR" {
  local command
  for command in \
    'gh pr view 12' \
    'gh pr edit 12 --body-file x' \
    'gh pr create --help' \
    'gh pr create --web' \
    'gh pr create --dry-run' \
    'echo "gh pr create"' \
    "rg 'gh pr create' docs" \
    'git commit -m "docs: gh pr create notes"' \
    'high pr create'; do
    run_hook "$command"
    [ "$status" -eq 0 ]
    [ -z "$output" ]
  done
}

@test "stays silent when the skill is not installed" {
  rm "$HOME/.agents/skills/visual-pr/SKILL.md"
  run_hook 'gh pr create'
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "stays silent on malformed input and unknown formats" {
  run bash -c 'printf "not json" | bash "$1" claude' bash "$HOOK"
  [ "$status" -eq 0 ]
  [ -z "$output" ]

  run bash -c 'printf "{}" | bash "$1" other' bash "$HOOK"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "cursor merge keeps existing hooks and does not duplicate" {
  install_hook_binary
  cat >"$HOME/.cursor/hooks.json" <<'JSON'
{"version": 1, "hooks": {
  "postToolUse": [{"command": "./hooks/work-event.sh"}],
  "stop": [{"command": "./hooks/work-event.sh"}]
}}
JSON

  run bash "$MERGE"
  [ "$status" -eq 0 ]
  run bash "$MERGE"
  [ "$status" -eq 0 ]

  cfg="$HOME/.cursor/hooks.json"
  [ "$(jq '.hooks.postToolUse | length' "$cfg")" -eq 2 ]
  [ "$(jq -r '.hooks.postToolUse[0].command' "$cfg")" = "./hooks/work-event.sh" ]
  [ "$(jq -r '.hooks.postToolUse[1].matcher' "$cfg")" = "Shell" ]
  [ "$(jq -r '.hooks.postToolUse[1].command' "$cfg")" = "$HOME/.local/bin/visual-pr-hook cursor" ]
  [ "$(jq '.hooks.stop | length' "$cfg")" -eq 1 ]
  [ "$(jq '.hooks.beforeShellExecution | length' "$cfg")" -eq 1 ]
  [ "$(jq -r '.hooks.beforeShellExecution[0].command' "$cfg")" = "$HOME/.local/bin/self-review-gate cursor" ]
}

@test "cursor merge creates a missing hooks.json" {
  install_hook_binary
  run bash "$MERGE"
  [ "$status" -eq 0 ]
  [ "$(jq -r '.version' "$HOME/.cursor/hooks.json")" = "1" ]
  [ "$(jq '.hooks.postToolUse | length' "$HOME/.cursor/hooks.json")" -eq 1 ]
}

@test "cursor merge leaves an unparseable hooks.json alone" {
  install_hook_binary
  printf 'not json' >"$HOME/.cursor/hooks.json"
  run bash "$MERGE"
  [ "$status" -eq 0 ]
  [ "$(cat "$HOME/.cursor/hooks.json")" = "not json" ]
}

@test "cursor merge does nothing without a Cursor directory" {
  mkdir -p "$HOME/.local/bin"
  touch "$HOME/.local/bin/visual-pr-hook" "$HOME/.local/bin/self-review-gate"
  chmod +x "$HOME/.local/bin/visual-pr-hook" "$HOME/.local/bin/self-review-gate"
  run bash "$MERGE"
  [ "$status" -eq 0 ]
  [ ! -e "$HOME/.cursor" ]
}

# expect prompt|silent <command>...
expect() {
  local want="$1" command got
  shift
  for command in "$@"; do
    run_hook "$command"
    [ "$status" -eq 0 ]
    # Bats adds stderr to the output, so an error message is not a prompt.
    case "$output" in
      '') got=silent ;;
      *'visual-pr skill'*) got=prompt ;;
      *) got="$output" ;;
    esac
    if [ "$got" != "$want" ]; then
      printf 'expected %s, got %s for:\n%s\n' "$want" "$got" "$command"
      return 1
    fi
  done
}

@test "a PR command in a heredoc written to a file is text (quoted delimiter)" {
  expect silent \
    $'cat > t.bats <<\'EOF\'\ngh pr create --draft\nEOF' \
    $'cat > t.bats <<"EOF"\nfj pr create title\nEOF\necho done' \
    $'cat > t.bats <<\\EOF\necho $(gh pr create --draft)\nEOF'
}

@test "a PR command in a heredoc is text when the delimiter has a space" {
  expect silent \
    $'cat > t.md <<"END OF FILE"\ngh pr create --draft\nEND OF FILE' \
    $'cat > t.md <<\'END OF FILE\'\ngh pr create --draft\nEND OF FILE\necho done'
}

@test "a PR command in a heredoc written to a file is text (unquoted delimiter)" {
  expect silent \
    $'cat > t.bats <<EOF\ngh pr create --draft\nEOF' \
    $'cat <<-EOF > t.bats\n\tfj pr create title\n\tEOF' \
    $'cat > t.bats <<EOF\ndon\'t; it is $(date)\ngh pr create\nescaped \\$(gh pr create --draft)\nEOF'
}

@test "a PR command in a multi-line single-quoted string is text" {
  expect silent \
    $'git commit -m \'docs: x\n\ngh pr create --draft\n\'' \
    $'echo \'first\nfj pr create title\''
}

@test "a PR command in a multi-line double-quoted string is text" {
  expect silent \
    $'git commit -m "docs: x\n\ngh pr create --draft\n"' \
    $'gh pr edit 12 --body "first\nfj pr create title"'
}

@test "a PR command in a comment is text" {
  expect silent 'ls # ; gh pr create' 'ls # && fj pr create' $'# x; gh pr create --draft\nls'
}

@test "real PR commands prompt in every form, for gh and fj" {
  local cli
  for cli in gh fj; do
    expect prompt \
      "$cli pr create --draft" \
      "cd x && $cli pr create --draft" \
      "cd x; $cli pr create --draft" \
      $'cd x\n'"$cli pr create --draft" \
      "GH_HOST=example.com $cli pr create --draft" \
      "$cli -R owner/repo pr create --draft" \
      "$cli --repo owner/repo pr new --draft" \
      "url=\$($cli pr create --draft)" \
      "echo \"\$($cli pr create --draft)\"" \
      "$cli pr create \\"$'\n  --draft --title x' \
      "cd x && \\"$'\n  '"$cli pr create --draft" \
      "$cli pr create --draft --body \"\$(cat <<'EOF'"$'\nit\'s "a 5" (body\nEOF\n)"' \
      "$cli pr create --draft --body-file - <<'EOF'"$'\nbody\nEOF' \
      "bash <<'EOF'"$'\n'"$cli pr create --draft"$'\nEOF' \
      "cat <<'EOF' | sh"$'\n'"$cli pr create --draft"$'\nEOF' \
      "cat > body.md <<'EOF'"$'\ntext\nEOF\n'"$cli pr create --draft --body-file body.md" \
      "cat > body.md <<'EOF' && $cli pr create --draft --body-file body.md"$'\ntext\nEOF' \
      "cat > body.md <<'EOF' || exit 1"$'\ntext\nEOF\n'"$cli pr create --draft --body-file body.md"
  done
}

@test "PR commands the parser reads as text or arguments still prompt" {
  expect prompt \
    "bash -c 'cd x && gh pr create --draft'" \
    $'bash -lc "cd x\ngh pr create --draft"' \
    "eval 'cd x; fj pr create title'" \
    "ssh host 'cd x && gh pr create --draft'" \
    $'ssh host <<\'EOF\'\ngh pr create --draft\nEOF' \
    $'timeout 30 \\\n  gh pr create --draft' \
    $'cat > pr.txt <<EOF\n"it\'s" $(gh pr create --draft)\nEOF' \
    $'bash <<EOF\necho \'$(gh pr create --draft)\'\nEOF'
}

@test "a PR command in text that a shell runs still prompts" {
  expect prompt \
    "bash <<<'cd x && gh pr create --draft'" \
    "su me -c 'cd x && gh pr create --draft'" \
    "script -qc 'cd x; gh pr create --draft' /dev/null" \
    'mise exec -c "cd x && gh pr create --draft"' \
    '"$SHELL" -c "cd x && gh pr create --draft"' \
    "flock lock -c 'cd x && gh pr create --draft'" \
    "trap 'cd x; gh pr create --draft' EXIT" \
    "echo 'cd x && gh pr create --draft' | bash" \
    "echo 'cd x; fj pr create title' | tee x.sh | sh -s" \
    "echo 'cd x && gh pr create --draft' | ssh host" \
    $'bash -c "$(cat <<\'EOF\'\ncd x\ngh pr create --draft\nEOF\n)"' \
    $'c=\'cd x; gh pr create --draft\'; eval "$c"' \
    $'c=$(cat <<\'EOF\'\ngh pr create --draft\nEOF\n)\neval "$c"' \
    $'{ cat <<\'EOF\'\ngh pr create --draft\nEOF\n} | bash' \
    $'( cat <<\'EOF\'\nfj pr create title\nEOF\n) | sh -s' \
    $'for i in 1; do\ncat <<\'EOF\'\ngh pr create --draft\nEOF\ndone | bash' \
    $'bash <(cat <<\'EOF\'\ngh pr create --draft\nEOF\n)' \
    $'source /dev/stdin <<\'EOF\'\ngh pr create --draft\nEOF' \
    $'. /dev/stdin <<\'EOF\'\ngh pr create --draft\nEOF'
}

@test "text stays text when a shell runs something else" {
  expect silent \
    $'cat > t.bats <<\'EOF\'\ngh pr create --draft\nEOF\nbash -c \'bats t.bats\'' \
    $'cat > t.bats <<\'EOF\'\ngh pr create --draft\nEOF\nbash run-tests.sh t.bats' \
    $'git commit -m \'docs: x\n\ngh pr create --draft\' && bash run-tests.sh' \
    $'echo \'x; gh pr create\' > notes.md; bash -c ls' \
    $'eval "$(mise activate bash)"\ncat > t.bats <<\'EOF\'\ngh pr create --draft\nEOF' \
    $'cat > t.bats <<\'EOF\'\ngh pr create --draft\nEOF\ncurl example.com | bash' \
    $'python3 -c "open(\'t\', \'w\').write(\'\'\'\ngh pr create --draft\n\'\'\')"' \
    $'diff <(cat <<\'EOF\'\ngh pr create --draft\nEOF\n) notes.md' \
    $'bash -c "$setup"\ncat > t.bats <<\'EOF\'\ngh pr create --draft\nEOF'
}

@test "text stays text after a command that ends in a shell name" {
  expect silent \
    $'cd x && eval "$(mise activate bash)"\ncat > t.bats <<\'EOF\'\ngh pr create --draft\nEOF' \
    $'ls\n\ncommand -v bash\ncat > t.bats <<\'EOF\'\ngh pr create --draft\nEOF' \
    $'ls\n# setup\nwhich fish || true\ncat > t.bats <<\'EOF\'\ngh pr create --draft\nEOF'
}

@test "only a real pipe to a shell makes heredoc text a script" {
  expect prompt \
    $'{ cat <<\'EOF\'\ngh pr create --draft\nEOF\n} \\\n| bash' \
    $'cat <<\'EOF\' |\ngh pr create --draft\nEOF\nbash' \
    $'cat <<\'EOF\' | # run it\ngh pr create --draft\nEOF\n\nbash' \
    $'(cat <<\'EOF\'\ngh pr create --draft\nEOF\n)|bash' \
    $'{ cat <<\'EOF\'\ngh pr create --draft\nEOF\n} |& bash' \
    $'{ cat <<\'EOF\'\ngh pr create --draft\nEOF\n} | (bash)'
  expect silent \
    $'cd x && command -v bash\ncat > t.md <<\'EOF\'\n| Case (new) | ok |\ngh pr create --draft\nEOF' \
    $'(ls) || which bash\ncat > t.md <<\'EOF\'\ngh pr create --draft\nEOF' \
    $'(ls) || (which bash)\ncat > t.md <<\'EOF\'\ngh pr create --draft\nEOF'
}

@test "a shell in a group that another command feeds makes no heredoc a script" {
  expect silent \
    $'ls | {\n\nbash\n}\ncat > t.md <<\'EOF\'\ngh pr create --draft\nEOF' \
    $'ls | { # run it\n\nbash\n}\ncat > t.md <<\'EOF\'\ngh pr create --draft\nEOF'
}

@test "PR commands after syntax the parser can't follow still prompt" {
  expect prompt \
    $'(( x = 1 << 2 ))\ngh pr create --draft' \
    $'cat > t.md <<"END OF FILE"\ntext\nEND OF FILE\ngh pr create --draft' \
    $'echo $\'it\\\'s\'\ngh pr create --draft' \
    $'echo \001\ngh pr create --draft'
}

@test "a split gh pr and flags quoted in a title still prompt" {
  expect prompt \
    $'gh \\\n  pr create --draft' \
    'gh pr create --draft --title "document the --help flag"'
  expect silent $'gh pr create \\\n  --web'
}

@test "a command too long to parse is checked line by line" {
  local kind
  for kind in 'gh pr create --draft' 'gh pr view'; do
    jq -n --arg command "$kind" \
      '{tool_input: {command: ("echo pr create " + ("a" * 70000) + "\n" + $command)}}' \
      >"$TEST_HOME/big.json"
    run bash -c 'bash "$1" claude <"$2"' bash "$HOOK" "$TEST_HOME/big.json"
    [ "$status" -eq 0 ]
    if [ "$kind" = 'gh pr view' ]; then [ -z "$output" ]; else [ -n "$output" ]; fi
  done
}

@test "a PR command before any quote or heredoc is not parsed" {
  mkdir -p "$TEST_HOME/copy/lib"
  cp "$HOOK" "$TEST_HOME/copy/visual-pr-hook"
  HOOK="$TEST_HOME/copy/visual-pr-hook"
  # A parser that ends the hook shows which commands reach it.
  printf 'split_commands() { exit 0; }\nSHELL_COMMAND_PARSER_LOADED=1\n' \
    >"$TEST_HOME/copy/lib/shell-command-parser.sh"

  expect prompt \
    'gh pr create --draft --body "a long body"' \
    $'cd x\ngh pr create --draft --body-file - <<\'EOF\'\nbody\nEOF'
  expect silent \
    'echo "x" && gh pr create --draft' \
    'gh pr create --draft --body "the --web flag"'
}

@test "stays silent when the parser library doesn't load" {
  local lib="$TEST_HOME/copy/lib/shell-command-parser.sh" intact broken
  mkdir -p "$TEST_HOME/copy/lib"
  cp "$HOOK" "$TEST_HOME/copy/visual-pr-hook"
  cp "$REPO_ROOT/dot_local/bin/lib/shell-command-parser.sh" "$lib"
  HOOK="$TEST_HOME/copy/visual-pr-hook"
  expect prompt 'gh pr create --draft'

  intact="$(cat "$lib")"
  for broken in missing empty syntax-error truncated fails; do
    case "$broken" in
      missing) rm "$lib" ;;
      empty) : >"$lib" ;;
      syntax-error) printf '%s\nif then\n' "$intact" >"$lib" ;;
      truncated) printf '%s\n' "${intact%SHELL_COMMAND_PARSER_LOADED=1*}" >"$lib" ;;
      fails) printf '%s\nreturn 1\n' "$intact" >"$lib" ;;
    esac
    SHELL_COMMAND_PARSER_LOADED=1 expect silent 'gh pr create --draft'
  done
}
