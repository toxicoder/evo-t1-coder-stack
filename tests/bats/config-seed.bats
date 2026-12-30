#!/usr/bin/env bats
#
# ## config-seed.bats - the reseed manifest itself: what a workspace boot writes into
# the home has to stay repairable by the CLIs that drive seed_seed_targets.
#
# refresh-configs, update-configs, seed-dev-env and storage-clean all read the one
# manifest scripts/lib/config_seed.sh prints, so a boot-written target with no row is a
# file nobody can put back once the boot has run -- the boot bodies seed only what is
# absent. Pinned here in both directions: every home-relative target the twins write
# carries a row naming a payload that exists and carries the marker, and the repository
# tier of the skill homes carries no row, because that path is one per repository.
# The three rows this change adds name the remaining boot-written home files: the notes
# library both startup twins publish at ~/.grok/notes-setup.sh, and the two terminal
# launchers the shared launcher body writes under ~/.grok/bin and chmods +x.
# The drawio-diagrams pair is the one family here with no boot body behind it:
# the MCP lane is declared in the rendered profile, so the manifest alone seeds
# the skill, and both skill homes are pinned for that reason.
#
# Usage: bazelisk test //tests:bats_config_seed_test   (from any cwd)
# Safety: reads the seed lib, both startup twins, the repo-skills body, the launcher
# body and the payloads the rows name; writes only under the per-test scratch tree.

bats_require_minimum_version 1.5.0

# shellcheck source=/dev/null
load 'test_helper'

REPO_ROOT=""
LIB=""

setup() {
  REPO_ROOT="$(bats_canonical_repo_root)" || skip "cannot locate the repo root (no docker-compose.yml marker)"
  LIB="${REPO_ROOT}/scripts/lib/config_seed.sh"
  if [ ! -f "${LIB}" ]; then
    skip "the config_seed lib is not in the tree"
  fi
}

@test "config_seed: each boot-written home target has a row naming a payload that exists" {
  # shellcheck source=/dev/null
  source "${LIB}"
  local targets user_row proxy_row twin
  targets="$(seed_seed_targets)"

  # Row, kind and payload pinned as one exact line each: dropping the row, or
  # repointing it at a payload that is not the one the boot injects, fails by name
  # rather than only moving the total the sibling suite counts.
  user_row=$'~/.local/share/code-server/User/settings.json\trender:templates/workspace/settings.json.tftpl'
  proxy_row=$'~/.grok/mcp-cache-proxy/config.json\tfile:templates/common/mcp-cache-proxy.json'
  printf '%s\n' "${targets}" | grep -Fxq -- "${user_row}" ||
    fail "the code-server user settings have no exact row: ${user_row}"
  printf '%s\n' "${targets}" | grep -Fxq -- "${proxy_row}" ||
    fail "the context7 cache-proxy config has no exact row: ${proxy_row}"

  # The payload the row names has to be the file the boot injects, and it has to carry
  # the JSON marker: seed_target_owner reads a marker-free target as user-owned, so a
  # row aimed at an unmarked payload repairs nothing.
  assert_file_exists "the editor-settings payload exists" \
    "${REPO_ROOT}/templates/workspace/settings.json.tftpl"
  assert_contains_file "the editor-settings payload carries the marker" \
    "${REPO_ROOT}/templates/workspace/settings.json.tftpl" '"__evoT1Stack": true'
  assert_file_exists "the cache-proxy payload exists" \
    "${REPO_ROOT}/templates/common/mcp-cache-proxy.json"
  assert_contains_file "the cache-proxy payload carries the marker" \
    "${REPO_ROOT}/templates/common/mcp-cache-proxy.json" '"__evoT1Stack": true'

  # And the twins still write those two paths, so the rows track the boot rather than
  # a path the boot moved away from: a rename there fails here, where someone is
  # obliged to move the row with it.
  for twin in "${REPO_ROOT}/templates/workspace/startup.sh.tftpl" \
    "${REPO_ROOT}/templates/devcontainer/startup.sh.tftpl"; do
    assert_contains_file "the twin names the code-server user settings path" "${twin}" \
      '\$HOME/\.local/share/code-server/User/settings\.json'
    assert_contains_file "the twin names the cache-proxy config path" "${twin}" \
      '\$HOME/\.grok/mcp-cache-proxy/config\.json'
  done
}

@test "config_seed: reseeding a host tree lands both boot-written targets as real files" {
  # shellcheck source=/dev/null
  source "${LIB}"
  local scratch home stage user_settings proxy_config
  scratch="$(make_scratch)"
  home="${scratch}/home"
  stage="${scratch}/stage"
  mkdir -p "${home}" "${stage}"
  seed_container_seed "" "${home}" "${REPO_ROOT}" "${stage}" >/dev/null

  user_settings="${home}/.local/share/code-server/User/settings.json"
  proxy_config="${home}/.grok/mcp-cache-proxy/config.json"
  assert_file_exists "the user settings landed" "${user_settings}"
  assert_file_exists "the parent directory was made for the proxy config" "${proxy_config}"
  assert_contains_file "the user settings carry the marker" "${user_settings}" \
    '"__evoT1Stack": true'
  # The repaired file is the workspace's own render, not an unsubstituted template:
  # the same two names the create-form parameter feeds Terraform are what the render
  # kind substitutes.
  assert_contains_file "the theme is rendered" "${user_settings}" \
    "\"workbench.colorTheme\": \"${STACK_VSCODE_COLOR_THEME}\""
  assert_contains_file "the LiteLLM url is rendered" "${user_settings}" \
    "\"cline.openAiCompatibleEndpoint\": \"${STACK_LITELLM_URL}\""
  assert_not_match "no placeholder survived the render" '\${vscode_color_theme}' \
    "$(cat "${user_settings}")"
  # The proxy config is the payload bytes, so the cache server the MCP declaration
  # points at still finds the server it was written for.
  assert_contains_file "the proxy config is the payload" "${proxy_config}" \
    '"command": "/opt/npm-global/bin/context7-mcp"'
}

@test "config_seed: the repository tier of the skill homes is no manifest target" {
  # shellcheck source=/dev/null
  source "${LIB}"
  local targets rows body
  targets="$(seed_seed_targets)"
  # The target column only: the source column legitimately reads out of
  # templates/workspace/, and it is the target that would have to be a repository path.
  rows="$(printf '%s\n' "${targets}" | cut -f1)"
  # <repo>/.grok/skills/ is the third discovery tier and the one a reseed cannot name:
  # it is a different path per repository, so a row would aim one repository's bytes at
  # another's, and it would seed a Bazel skill into a repository the boot turned away.
  # Pinned empty rather than merely unasserted, because a forced row is the mistake
  # this makes expensive.
  assert_not_match "no row claims the repository tier" '\.grok/skills/' "${rows}"
  assert_not_match "no row pretends a repository root is the home" '/workspace/' "${rows}"
  # The tier still exists where it belongs, so the assertion above is a claim about the
  # manifest and not about a body that moved the tier somewhere else.
  body="${REPO_ROOT}/templates/common/stack-repo-skills.sh.tftpl"
  assert_contains_file "the body still seeds the tier for ez-bazel-first" "${body}" \
    '\.grok/skills/ez-bazel-first'
  assert_contains_file "the body still seeds the tier for stack-repo-commands" "${body}" \
    '\.grok/skills/stack-repo-commands'
  assert_contains_file "the body discovers the tier per repository" "${body}" \
    'for evo_t1_repo in "\$evo_t1_workspace_root"(/\*)*/'
}

@test "config_seed: the notes library and both launchers have a row naming a payload that exists" {
  # shellcheck source=/dev/null
  source "${LIB}"
  local targets notes_row terminal_row tmux_row twin body
  targets="$(seed_seed_targets)"

  # Row, kind and payload pinned as one exact line each, in the shape the two rows above
  # pin theirs: dropping a row, or repointing it at a payload that is not the one the
  # boot inlines, fails by name rather than only moving the total the sibling suite
  # counts. exec: is the launchers' kind because the boot chmods +x on them and refuses
  # a launcher it cannot execute -- a file: row would land 644 and every tab exits 127.
  notes_row=$'~/.grok/notes-setup.sh\tfile:templates/common/notes-setup.sh'
  terminal_row=$'~/.grok/bin/grok-build-terminal\texec:templates/common/grok-build-terminal.sh'
  tmux_row=$'~/.grok/bin/vscode-terminal-tmux\texec:templates/common/vscode-terminal-tmux.sh'
  printf '%s\n' "${targets}" | grep -Fxq -- "${notes_row}" ||
    fail "the notes library has no exact row: ${notes_row}"
  printf '%s\n' "${targets}" | grep -Fxq -- "${terminal_row}" ||
    fail "the grok terminal launcher has no exact row: ${terminal_row}"
  printf '%s\n' "${targets}" | grep -Fxq -- "${tmux_row}" ||
    fail "the tmux attach launcher has no exact row: ${tmux_row}"

  # Each row's source has to be a file this checkout actually carries:
  # seed_container_seed notes and skips a target whose payload is missing, so a row
  # aimed at a path the repo never holds reads as a target while repairing nothing.
  assert_file_exists "the notes library payload exists" \
    "${REPO_ROOT}/templates/common/notes-setup.sh"
  assert_file_exists "the grok terminal launcher payload exists" \
    "${REPO_ROOT}/templates/common/grok-build-terminal.sh"
  assert_file_exists "the tmux attach launcher payload exists" \
    "${REPO_ROOT}/templates/common/vscode-terminal-tmux.sh"

  # And the boots still write these three paths, so the rows track the boot rather than
  # a path the boot moved away from: a rename there fails here, where someone is obliged
  # to move the row with it. Both twins publish the notes library at the same lines, and
  # the two launchers come from the one body both main.tf files render.
  for twin in "${REPO_ROOT}/templates/workspace/startup.sh.tftpl" \
    "${REPO_ROOT}/templates/devcontainer/startup.sh.tftpl"; do
    assert_contains_file "the twin names the notes library path" "${twin}" \
      '\$HOME/\.grok/notes-setup\.sh'
  done
  body="${REPO_ROOT}/templates/common/terminal-launchers.sh.tftpl"
  assert_contains_file "the launcher body names the grok launcher path" "${body}" \
    '\$HOME/\.grok/bin/grok-build-terminal'
  assert_contains_file "the launcher body names the tmux launcher path" "${body}" \
    '\$HOME/\.grok/bin/vscode-terminal-tmux'
}

@test "config_seed: reseeding a host tree lands the notes library and both launchers runnable" {
  # shellcheck source=/dev/null
  source "${LIB}"
  local scratch home stage notes_lib launcher pair name payload
  scratch="$(make_scratch)"
  home="${scratch}/home"
  stage="${scratch}/stage"
  mkdir -p "${home}" "${stage}"
  seed_container_seed "" "${home}" "${REPO_ROOT}" "${stage}" >/dev/null

  # Same code path the code-server settings and the cache-proxy config above travel:
  # absent is seeded, the parent directory is made by the seeder, and the bytes are the
  # row's own payload. Nothing here reads a marker, so the target being new is all it
  # takes -- which is exactly the case the three rows were added for.
  notes_lib="${home}/.grok/notes-setup.sh"
  assert_file_exists "the notes library landed" "${notes_lib}"
  assert_eq "the notes library is its payload's own bytes" \
    "$(printf '%s\n' "$(cat "${REPO_ROOT}/templates/common/notes-setup.sh")")" \
    "$(cat "${notes_lib}")"

  for pair in \
    "grok-build-terminal:templates/common/grok-build-terminal.sh" \
    "vscode-terminal-tmux:templates/common/vscode-terminal-tmux.sh"; do
    name="${pair%%:*}"
    payload="${pair#*:}"
    launcher="${home}/.grok/bin/${name}"
    assert_file_exists "the ${name} launcher landed under the directory the seeder made" \
      "${launcher}"
    assert_eq "the ${name} launcher carries the bit the terminal profile execs" "755" \
      "$(stat -c '%a' "${launcher}")"
    assert_eq "the ${name} launcher is its payload's own bytes" \
      "$(printf '%s\n' "$(cat "${REPO_ROOT}/${payload}")")" \
      "$(cat "${launcher}")"
  done
}

@test "config_seed: the drawio skill has a row in both skill homes naming a payload that exists" {
  # shellcheck source=/dev/null
  source "${LIB}"
  local targets coder_row agents_row
  targets="$(seed_seed_targets)"

  # This skill has no seed body behind it: the drawio MCP lane is declared in the
  # rendered ~/.grok/config.toml, not laid by a coder_script, so these two rows
  # are the only thing that puts the skill into either home. Both homes are
  # pinned because the two readers never dedupe each other - the Coder Agents
  # chat reads ~/.coder/skills and the Grok Build CLI reads ~/.agents/skills -
  # and a row dropped from one side leaves that reader without the skill while
  # the other keeps working, which is the failure a single row would hide.
  coder_row=$'~/.coder/skills/drawio-diagrams/SKILL.md	file:templates/common/drawio-diagrams.SKILL.md'
  agents_row=$'~/.agents/skills/drawio-diagrams/SKILL.md	file:templates/common/drawio-diagrams.SKILL.md'
  printf '%s\n' "${targets}" | grep -Fxq -- "${coder_row}" ||
    fail "the Coder home has no exact row for the drawio skill: ${coder_row}"
  printf '%s\n' "${targets}" | grep -Fxq -- "${agents_row}" ||
    fail "the CLI home has no exact row for the drawio skill: ${agents_row}"

  # The payload the rows name has to be a file this checkout carries, and it has
  # to carry the marker: seed_target_owner reads a marker-free target as
  # user-owned, so a row aimed at an unmarked payload repairs nothing.
  assert_file_exists "the drawio skill payload exists" \
    "${REPO_ROOT}/templates/common/drawio-diagrams.SKILL.md"
  assert_contains_file "the drawio skill payload carries the marker" \
    "${REPO_ROOT}/templates/common/drawio-diagrams.SKILL.md" \
    'managed-by: evo-t1-coder-stack'
}

@test "config_seed: reseeding a host tree lands the drawio skill in both skill homes" {
  # shellcheck source=/dev/null
  source "${LIB}"
  local scratch home stage log skill pair
  scratch="$(make_scratch)"
  home="${scratch}/home"
  stage="${scratch}/stage"
  log="${scratch}/reseed.log"
  mkdir -p "${home}" "${stage}"
  seed_container_seed "" "${home}" "${REPO_ROOT}" "${stage}" >/dev/null

  # Absent is all it takes for a file: row, and the seeder makes the parent
  # directory, so a home that never ran a boot still gets both copies.
  for pair in \
    ".coder/skills/drawio-diagrams/SKILL.md" \
    ".agents/skills/drawio-diagrams/SKILL.md"; do
    skill="${home}/${pair}"
    assert_file_exists "the drawio skill landed in ${pair}" "${skill}"
    assert_eq "the copy in ${pair} is its payload's own bytes" \
      "$(printf '%s\n' "$(cat "${REPO_ROOT}/templates/common/drawio-diagrams.SKILL.md")")" \
      "$(cat "${skill}")"
  done

  # A second pass is the idempotence the reseed contract rests on: the copies now
  # carry the marker and match the checkout, so the run reports them as matching
  # rather than rewriting them.
  seed_container_seed "" "${home}" "${REPO_ROOT}" "${stage}" >"${log}"
  assert_contains_file "the second pass reports the copies as already matching" \
    "${log}" 'drawio-diagrams/SKILL.md: already matches this checkout'
}
