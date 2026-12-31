#!/usr/bin/env bats

# When run_after_23 reports that it cannot write the Codeberg public key.

setup() {
  command -v chezmoi >/dev/null 2>&1 || skip "chezmoi not installed"
  REPO_ROOT="$(cd "${BATS_TEST_DIRNAME}/../../.." && pwd)"
  TEST_HOME="$(mktemp -d)"
  mkdir -p "$TEST_HOME/bin"
}

teardown() {
  [ -z "${TEST_HOME:-}" ] || rm -rf "$TEST_HOME"
}

# run_script <profile> <sshKeyOpRef> <op exit status>
run_script() {
  printf '[data]\nprofile = "%s"\n[data.codeberg]\nsshKeyOpRef = "%s"\n' \
    "$1" "$2" >"$TEST_HOME/chezmoi.toml"
  printf '#!/bin/sh\necho "ssh-ed25519 TESTKEY"\nexit %s\n' "$3" >"$TEST_HOME/bin/op"
  chmod +x "$TEST_HOME/bin/op"
  chezmoi --config "$TEST_HOME/chezmoi.toml" --source "$REPO_ROOT" execute-template \
    <"$REPO_ROOT/.chezmoiscripts/run_after_23-codeberg-ssh-key.sh.tmpl" >"$TEST_HOME/script.sh"
  run env -i HOME="$TEST_HOME" PATH="$TEST_HOME/bin:/usr/bin:/bin" bash "$TEST_HOME/script.sh"
}

@test "work profile without a reference says nothing" {
  run_script work "" 1
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "work profile with a reference that fails still warns" {
  run_script work "op://Vault/Item/private key" 1
  [ "$status" -eq 0 ]
  [[ "$output" == *"could not write"* ]]
}

@test "work profile with a working reference writes the public key" {
  run_script work "op://Vault/Item/private key" 0
  [ "$status" -eq 0 ]
  [[ "$output" == *"wrote Codeberg SSH public key"* ]]
  grep -rq "TESTKEY" "$TEST_HOME/.ssh"
}

@test "personal profile without a reference still warns" {
  run_script personal "" 1
  [ "$status" -eq 0 ]
  [[ "$output" == *"could not write"* ]]
}
