#!/usr/bin/env bats

# .chezmoi.toml.tmpl writes [data.claude] outputStyle. chezmoi init must keep
# an operator's choice (such as switching back to neon-terse), let
# CHEZMOI_CLAUDE_OUTPUT_STYLE override it, and default to neon-terse-visual.

setup() {
  REPO_ROOT="$(cd "${BATS_TEST_DIRNAME}/../../.." && pwd)"
  command -v chezmoi >/dev/null 2>&1 || skip "chezmoi not installed"
  [ "$(uname -s)" = Linux ] || skip "the template also probes Windows monitors"
  : >"$BATS_TEST_TMPDIR/chezmoi.toml"
}

# Print the rendered outputStyle line. Extra arguments go to chezmoi. An empty
# config and simulated prompts keep the operator's own config out of it.
rendered_style() {
  chezmoi execute-template --init --config "$BATS_TEST_TMPDIR/chezmoi.toml" \
    --source "$REPO_ROOT" "$@" \
    --promptChoice profile=personal \
    --promptString gitPersonalGithubUser=u,gitPersonalName=n,gitPersonalEmail=e@example.com \
    --promptString gitPersonalGithubHostAlias=a,gitPersonalCodebergUser=c,ghHost=github.com \
    --promptString ghTokenOpRefPersonal=r,codebergHost=codeberg.org,codebergTokenOpRef=r \
    --promptString codebergSshKeyOpRef=r,sshPersonalCodebergIdentityFile=f \
    <"$REPO_ROOT/.chezmoi.toml.tmpl" |
    sed -n '/^\[data\.claude\]$/{n;s/^ *outputStyle = //p;}'
}

@test "a new config defaults outputStyle to neon-terse-visual" {
  unset CHEZMOI_CLAUDE_OUTPUT_STYLE
  run rendered_style
  [ "$status" -eq 0 ]
  [ "$output" = '"neon-terse-visual"' ]
}

@test "chezmoi init keeps an existing outputStyle" {
  unset CHEZMOI_CLAUDE_OUTPUT_STYLE
  run rendered_style --override-data '{"claude":{"outputStyle":"neon-terse"}}'
  [ "$status" -eq 0 ]
  [ "$output" = '"neon-terse"' ]
}

@test "CHEZMOI_CLAUDE_OUTPUT_STYLE overrides the existing value" {
  CHEZMOI_CLAUDE_OUTPUT_STYLE=custom run rendered_style --override-data '{"claude":{"outputStyle":"neon-terse"}}'
  [ "$status" -eq 0 ]
  [ "$output" = '"custom"' ]
}
