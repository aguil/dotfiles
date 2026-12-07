#!/usr/bin/env bats

# Companion rule modules are pointers in global-instructions.md, read on demand.

setup() {
  REPO_ROOT="$(cd "${BATS_TEST_DIRNAME}/../../.." && pwd)"
  RULES="$REPO_ROOT/dot_agents/rules"
}

@test "global-instructions points agents without an output style to visuals.md" {
  [ -s "$RULES/visuals.md" ]
  # The pointer and its scope sit in one list item, so read them together.
  item="$(awk '/^- `visuals.md`/ { f = 1 } f && /^$/ { exit } f' "$RULES/global-instructions.md" | tr '\n' ' ')"
  [[ "$item" == *"agents without an output style"* ]]
  [[ "$item" == *"neon-terse-visual"* ]]
}
