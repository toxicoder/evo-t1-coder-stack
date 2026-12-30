#!/usr/bin/env bats
#
# ## devcontainer-template.bats — guardrails for the devcontainer template's
# "which folder does the editor open on" seam.
#
# Pins the seam behind VS Code's "Workspace does not exist. Please select
# another workspace to open." dialog: the inlined code-server fork bakes its
# folder argument into the app URL (?folder=<urlencoded>) and as a positional
# CLI argument with --ignore-last-opened, so that folder
# must resolve INSIDE the environment that hosts code-server —
# /workspaces/<repo-name> inside the dev container (the devcontainer CLI's
# default mount target), /srv/coder-devcontainers/<ws-id>/<repo-name> on the
# plain workspace container (the host bind), /home/coder when no repository
# was named. Also pins the empty-URL clone guard both startup.sh.tftpl
# twins keep, the truthful wording of the no-devcontainer.json warning, and the
# one common GROK_BUILD_AGENTS.md that the seed stage copies into place (line 1
# is still "# Role"; the managed-by marker sits on line 2 so a stack-owned copy
# reseeds), and the research lanes the seed and the config agree on: native
# web_search is on by a top-level disable_web_search key set to false above
# the first table in both grok-config.toml.tftpl twins, its web_search role
# dials the hosted [model."grok-web-search"] block, and the gated
# [mcp_servers.searxng] block is the self-hosted fallback lane the seed names
# (searxng, $SEARXNG_URL, http://host.docker.internal:8181) next to context7
# and the child digest contract. It also pins that both main.tf twins feed
# search_mcp/search_url
# into that render and carry SEARXNG_URL into the agent environment, and that
# both coder.tf twins declare the two template variables the pushes will pass. It
# also pins the context7 and github lanes: both gated MCP blocks exist
# identically in both grok-config.toml.tftpl twins, both coder.tf twins
# default github_mcp/search_mcp/context7_mcp to true, both main.tf twins feed
# context7_mcp/context7_api_key into that render and into the agent
# environment, and both startup.sh.tftpl twins seed the proxy config from an
# npx-free heredoc.
# Both main.tf twins pin public Docker DNS upstreams on the workspace and DinD
# containers so github.com does not SERVFAIL through host MagicDNS. It also
# pins the editor's agent_id: concat+splat of coder_devcontainer.repo so the
# ungated coder_app does not index [0] of an empty tuple during the stop plan.
# It also pins the two startup stages that make the default MCP lanes
# verifiable: the advisory probe that reads the RENDERED ~/.grok/config.toml,
# prints one warning per command= path the running golden image does not carry,
# and can never abort the boot, and the else-path note that tells a workspace
# left with an unmanaged config what it lost and how to get it back. Both twins
# have to carry both as identical text.
# It also pins the dotenv half of the [permission] tables in both config twins:
# every populated shape denied for Read and Edit, every secret-free template name
# allowed, the two tables byte-identical between the twins, and the .gitignore
# side that keeps a populated variant out of a commit while the key list a repo
# ships stays addable. It also pins the research half of the same tables: both
# twins pre-allow the three lane tools (searxng, context7, drawio), byte-identically,
# inside the [permission] table, with the write-capable github server left out.
# It also pins the GitHub issue etiquette the seed teaches and docs/branching.md
# restates: read the report before planning, search the tracker before filing,
# one closing keyword in the pull request body, a keyword that matches what that
# pull request settles, a failing-then-passing test as the proof of a bug fix,
# the close left to the merge, and tracker triage left to a human.
# It also pins that no repository is prepopulated: neither coder.tf twin defaults
# repo_url to a URL, no devcontainer preset restates a primary repo_url, the New
# project preset still carries the stack through additional_repos (that clone is
# what puts scripts/new-repo.sh in a fresh workspace), and a repository named on the
# create form still clones into the documented path.
#
# Usage: bazelisk test //tests:bats_devcontainer_template_test   (from any cwd)
# Safety: reads templates/devcontainer/main.tf, the two startup.sh.tftpl
# twins, the two grok-config.toml.tftpl twins, the two main.tf twins, the two
# coder.tf twins, .gitignore and templates/common/GROK_BUILD_AGENTS.md; writes
# only inside its own scratch directory.

bats_require_minimum_version 1.5.0

# shellcheck source=/dev/null
load 'test_helper'

REPO_ROOT=""
DC_TF=""
DC_STARTUP=""
WS_STARTUP=""
GITIGNORE=""

setup() {
  REPO_ROOT="$(bats_canonical_repo_root)" || skip "cannot locate the repo root (no docker-compose.yml marker)"
  DC_TF="${REPO_ROOT}/templates/devcontainer/main.tf"
  DC_STARTUP="${REPO_ROOT}/templates/devcontainer/startup.sh.tftpl"
  WS_STARTUP="${REPO_ROOT}/templates/workspace/startup.sh.tftpl"
  GITIGNORE="${REPO_ROOT}/.gitignore"
  [[ -f "${DC_TF}" && -f "${DC_STARTUP}" && -f "${WS_STARTUP}" && -f "${GITIGNORE}" ]] ||
    skip "template payload is not reachable from ${REPO_ROOT}"
}

@test "editor: code-server's folder URL names the per-mode editor_folder local" {
  # The inlined code-server fork carries the folder as the ?folder=
  # query on the app URL (coder_app has no folder argument) and as a
  # positional CLI argument with --ignore-last-opened.
  run grep -F 'folder=${urlencode(local.editor_folder)}' "${DC_TF}"
  [ "${status}" -eq 0 ]
  run grep -F 'code-server.sh.tftpl' "${DC_TF}"
  [ "${status}" -eq 0 ]
  local cs="${REPO_ROOT}/templates/devcontainer/code-server.sh.tftpl"
  [ -f "${cs}" ]
  run grep -F 'FOLDER="${editor_folder}"' "${cs}"
  [ "${status}" -eq 0 ]
  run grep -F -- '--ignore-last-opened "$${FOLDER}"' "${cs}"
  [ "${status}" -eq 0 ]
  # The clone runs in the startup script while this script starts beside it, so
  # the folder is created first and the launch waits (at most 60 s) for the
  # clone's .git: a folder code-server cannot stat gets VS Code's "Workspace
  # does not exist" dialog instead of the repository. /home/coder stays exempt.
  run grep -F 'mkdir -p -- "$${FOLDER}"' "${cs}"
  [ "${status}" -eq 0 ]
  run grep -F 'if [ "$${FOLDER}" != "/home/coder" ]; then' "${cs}"
  [ "${status}" -eq 0 ]
  run grep -F 'while [ ! -e "$${FOLDER}/.git" ] && [ "$${waited}" -lt 60 ]; do' "${cs}"
  [ "${status}" -eq 0 ]
  # templatefile interpolates ${...}; $$(( is two dollars and bash -c expands
  # $$ to the PID. The increment has to be written with one dollar.
  run grep -F 'waited=$((waited + 1))' "${cs}"
  [ "${status}" -eq 0 ]
  run grep -F 'waited=$$((waited + 1))' "${cs}"
  [ "${status}" -ne 0 ]
  # The one-path shape is what caused the dialog: with the dev-container
  # toggle on, code-server runs inside the dev container, where the host
  # /srv/coder-devcontainers/... spelling names no folder, so the URL must
  # never interpolate project_folder directly.
  run grep -F 'urlencode(local.project_folder)' "${DC_TF}"
  [ "${status}" -ne 0 ]
}

@test "editor: editor_folder spells the dev-container mount target and the no-repo fallback" {
  # One host-side path for every mode would open the editor on a folder
  # that exists nowhere the editor runs; the three branches below are the
  # per-hosting-environment spellings main.tf derives.
  run grep -F -- 'editor_folder = local.repo_set ? (local.use_dc ? "/workspaces/${local.repo_folder}" : local.project_folder) : "/home/coder"' "${DC_TF}"
  [ "${status}" -eq 0 ]
  # An empty repo_url clones nothing, so there is no clone folder to open;
  # this guard is what routes that case to /home/coder.
  run grep -F 'repo_set = trimspace(data.coder_parameter.repo_url.value) != ""' "${DC_TF}"
  [ "${status}" -eq 0 ]
}

@test "editor: code-server agent_id uses concat+splat instead of indexing repo[0] off use_dc" {
  # coder_devcontainer.repo is count-gated on use_dc AND start_count. Template
  # import's ephemeral (stop) plan is start_count=0, so the tuple is empty even
  # when use_dc is true (the default). Apps stay ungated (coder/preview plus
  # the stopped page), and a use_dc ? repo[0].subagent_id ternary then fails
  # with "Invalid index ... empty tuple". concat of the splat never indexes
  # an empty collection: the sub-agent wins when it exists, the parent agent
  # holds the button otherwise. Both the ungated app and the start_count-gated
  # script share that local so a later copy cannot reintroduce the ternary.
  run grep -F -- 'code_server_agent_id = concat(coder_devcontainer.repo[*].subagent_id, [coder_agent.main.id])[0]' "${DC_TF}"
  [ "${status}" -eq 0 ]
  n="$(grep -c -E 'agent_id[[:space:]]+=[[:space:]]+local\.code_server_agent_id' "${DC_TF}")"
  assert_eq "${DC_TF} wires code_server_agent_id on the script and the app" "2" "${n}"
  run grep -F 'coder_devcontainer.repo[0].subagent_id' "${DC_TF}"
  [ "${status}" -ne 0 ]
}

@test "editor: bind source and Web Terminal keep the host-side folder spelling" {
  # workspace_folder is where the devcontainer CLI reads the clone's
  # .devcontainer/devcontainer.json from, and the Web Terminal's cd runs on
  # the workspace container — both live where the /srv spelling is the real
  # one, so they keep project_folder while the editor moved to
  # editor_folder.
  run grep -F 'workspace_folder = local.project_folder' "${DC_TF}"
  [ "${status}" -eq 0 ]
  run grep -F -- 'cd ${local.project_folder} 2>/dev/null' "${DC_TF}"
  [ "${status}" -eq 0 ]
}

@test "startup: both twins stay quiet on an empty repository field" {
  # An empty field names nothing to clone. The dev-container twin stays out
  # of the clone chain by choice; the workspace twin wraps the chain in the
  # positive form. Either spelling keeps `git clone -- "" <target>` (and the
  # probe that would build a dev container against an empty folder) from
  # running on every start.
  run grep -F 'if [ -z "$repo_url_raw" ]; then' "${DC_STARTUP}"
  [ "${status}" -eq 0 ]
  run grep -F 'if [ -n "$repo_url_raw" ]; then' "${WS_STARTUP}"
  [ "${status}" -eq 0 ]
}

@test "presets: neither devcontainer preset preselects a repository" {
  # A preset that pins repo_url hands every fresh workspace a clone nobody asked
  # for, and the create form never shows the field blank. Both presets now pin
  # only the dev-container toggle, and (data.coder_parameter.<name>) is the shape
  # a pin takes, so the count below is the whole claim. The descriptions go with
  # the behaviour: one that still promised the default repository would describe
  # a clone that cannot happen.
  local n
  n="$(grep -c -F 'data.coder_parameter.repo_url.name' "${DC_TF}" || true)"
  assert_eq "${DC_TF} pins repo_url in no preset" "0" "${n}"
  n="$(grep -c -F '(data.coder_parameter.use_devcontainer.name) = "true"' "${DC_TF}" || true)"
  assert_eq "${DC_TF} pins the toggle true in the two dev-container presets" "2" "${n}"
  n="$(grep -c -F '(data.coder_parameter.use_devcontainer.name) = "false"' "${DC_TF}" || true)"
  assert_eq "${DC_TF} pins the toggle false in Plain clone" "1" "${n}"
  run grep -F "the template's default repository" "${DC_TF}"
  [ "${status}" -ne 0 ]
  run grep -F "Clone the default repository" "${DC_TF}"
  [ "${status}" -ne 0 ]
}

@test "presets: every devcontainer preset description is present and fits 128 bytes" {
  # The Coder provider refuses a preset description over 128 bytes at push time
  # (`expected length of description to be in the range (0 - 128)`), so the gate
  # asserts the bound itself rather than a sentence a reword would have to move.
  # The value is read the way scripts/lib/preset_desc.awk reads it (strip
  # `description = "` and the trailing quote, count bytes in the shell); that
  # parser reports only the first block of a file today, so this scan scopes each
  # block on its own and covers all three presets.
  local body bytes seen=0
  while IFS= read -r body; do
    seen=$((seen + 1))
    [ -n "${body}" ]
    bytes="$(printf '%s' "${body}" | wc -c)"
    bytes="${bytes//[[:space:]]/}"
    [ "${bytes}" -le 128 ]
  done < <(awk '/data "coder_workspace_preset"/ { inb = 1 }
            inb && /^[ \t]*description[ \t]*=/ {
              v = $0
              sub(/^[^=]*=[ \t]*"?/, "", v)
              sub(/"$/, "", v)
              print v
            }
            /^[ \t]*}[ \t]*$/ { inb = 0 }' "${DC_TF}")
  assert_eq "${DC_TF} carries a description on each of the three presets" "3" "${seen}"
}

@test "presets: neither coder.tf twin defaults repo_url to a URL" {
  # With no preset pinning it, the create form's starting value is the coder.tf
  # default, so a URL there re-prepopulates the field without touching a preset.
  # The devcontainer twin used to ship https://github.com/coder/coder; the
  # workspace twin has always shipped empty, and the two stay agreed.
  local f blank bad
  for f in "${REPO_ROOT}/templates/devcontainer/coder.tf" "${REPO_ROOT}/templates/workspace/coder.tf"; do
    [[ -f ${f} ]] || skip "coder.tf twin not reachable from ${REPO_ROOT}"
    blank="$(awk '/^variable "repo_url" \{/,/^\}/' "${f}" |
      grep -cE '^[[:space:]]*default[[:space:]]*=[[:space:]]*""[[:space:]]*$' || true)"
    assert_eq "${f} defaults repo_url to the empty string" "1" "${blank}"
    bad="$(awk '/^variable "repo_url" \{/,/^\}/' "${f}" |
      grep -cE '^[[:space:]]*default[[:space:]]*=[[:space:]]*([^"[:space:]]|"[^"])' || true)"
    assert_eq "${f} gives repo_url no other default" "0" "${bad}"
  done
}

@test "presets: New project still carries the stack as additional_repos" {
  # Emptying the primary default must not reach this preset: the stack clone is
  # what puts scripts/new-repo.sh in a fresh workspace, and it rides
  # additional_repos, so the scaffold stays available while the form's primary
  # repository field stays blank. One pin, in new_project alone.
  local n
  n="$(grep -c -F '(data.coder_parameter.additional_repos.name) = var.stack_repo_url' "${DC_TF}" || true)"
  assert_eq "${DC_TF} pins the stack as an additional repo once" "1" "${n}"
  run grep -F 'name        = "New project (scaffold ready)"' "${DC_TF}"
  [ "${status}" -eq 0 ]
  run grep -F 'Dev container plus this stack' "${DC_TF}"
  [ "${status}" -eq 0 ]
}

@test "startup: the no-devcontainer warning promises no editor fallback" {
  # With the toggle on and no devcontainer.json, there is no sub-agent to
  # attach code-server to, so the old "fall back to the plain workspace
  # container" sentence described a fallback that does not exist.
  run grep -F 'fall back to the plain workspace container' "${DC_STARTUP}"
  [ "${status}" -ne 0 ]
}

@test "agents seed: the orchestration protocol travels from one common GROK_BUILD_AGENTS.md" {
  # The protocol text used to be an inline heredoc body in both startup
  # twins, then one identical copy per template dir. It now lives once, in
  # templates/common/, and push-template stages that copy into each
  # template's pushed tar - a template travels as its own tarball and the
  # server reads the payload from inside the pushed copy, so every copy must
  # carry it. Two failures are pinned here: a line growing above "# Role"
  # (Grok reads that heading as the role), and either twin losing the
  # interpolation or the main.tf feed for it, which would leave the seed
  # stage writing an empty file. The managed-by marker sits on line 2 so
  # refresh-configs and the startup reseed can rewrite a stack-owned copy
  # without putting HTML above the heading. A marker-free hand edit is
  # left alone.
  local common_md="${REPO_ROOT}/templates/common/GROK_BUILD_AGENTS.md"
  [ -f "${common_md}" ] ||
    skip "no common GROK_BUILD_AGENTS.md payload under ${REPO_ROOT}/templates/common"
  run head -n 2 "${common_md}"
  [ "${status}" -eq 0 ]
  [ "${lines[0]}" = "# Role" ]
  [ "${lines[1]}" = "<!-- managed-by: evo-t1-coder-stack -->" ]
  # The seed sends the agent at the native tool first: it dials the hosted
  # grok-web-search model, and the gated searxng block beside it is the
  # self-hosted fallback. "# Research lanes" (pinned in its own test below)
  # is where the lane split is told.
  run grep -F 'use the native `web_search` tool' "${common_md}"
  [ "${status}" -eq 0 ]
  run grep -F 'search_tool' "${common_md}"
  [ "${status}" -eq 0 ]
  # The PR-stacking rule travels with the seed: follow-on changes opened against
  # main become a row of sibling PRs that each re-review the same base, and a
  # dependent PR based on main carries its parent's diff in its own review.
  run grep -F 'stack them' "${common_md}"
  [ "${status}" -eq 0 ]
  run grep -F 'names that branch as its base' "${common_md}"
  [ "${status}" -eq 0 ]
  # The rulebook no longer rides the startup argument: it is the largest payload the
  # template inlines, and the devcontainer twin was 196 bytes from the single-argument
  # budget. It travels in coder_script.agents_seed's own body instead, where it has its
  # own ceiling. docs/coder-templates.md#the-one-argument-ceiling.
  local seed_body="${REPO_ROOT}/templates/common/agents-seed.sh.tftpl"
  [ -f "${seed_body}" ] ||
    skip "no agents-seed.sh.tftpl payload under ${REPO_ROOT}/templates/common"
  run grep -F '${grok_build_agents}' "${seed_body}"
  [ "${status}" -eq 0 ]
  run grep -F 'if [ ! -f "$HOME/.grok/AGENTS.md" ]' "${seed_body}"
  [ "${status}" -eq 0 ]
  run grep -F '"$HOME/.grok/AGENTS.md"; then' "${seed_body}"
  [ "${status}" -eq 0 ]
  for tpl_dir in "${REPO_ROOT}/templates/workspace" "${REPO_ROOT}/templates/devcontainer"; do
    run grep -F 'resource "coder_script" "agents_seed"' "${tpl_dir}/main.tf"
    [ "${status}" -eq 0 ]
    run grep -F 'grok_build_agents = chomp(file("${path.module}/GROK_BUILD_AGENTS.md"))' "${tpl_dir}/main.tf"
    [ "${status}" -eq 0 ]
    run grep -F 'templatefile("${path.module}/agents-seed.sh.tftpl"' "${tpl_dir}/main.tf"
    [ "${status}" -eq 0 ]
    # And the startup argument has to be free of it: a payload that travels in both
    # bodies is billed to both, which is the wall this move exists to get off.
    run grep -F 'grok_build_agents' "${tpl_dir}/startup.sh.tftpl"
    [ "${status}" -ne 0 ] || {
      echo "${tpl_dir}/startup.sh.tftpl still renders the rulebook body" >&2
      return 1
    }
    # Same single-copy rule for the per-repo notes library: a twin that lost
    # this feed fails the push outright, because templatefile() rejects the
    # now-undefined ${notes_setup} interpolation while rendering the script.
    run grep -F 'notes_setup = chomp(file("${path.module}/notes-setup.sh"))' "${tpl_dir}/main.tf"
    [ "${status}" -eq 0 ]
  done
}

@test "agents seed: a dead child's relaunch never rides the parent's own box" {
  # Measured 2026-12-09 (sessions 01a24ddd, 01a22f1b): the worker-health line sent a
  # model-layer death to the default model, which the seed's own lane line defines as
  # grok_default_model = "agent-turbo" - the parent's pinned box holding roughly one
  # stream. Six implementer retries landed there and three failed, while the same seed
  # forbids sending children to that box. The negative pin is the point: with both
  # sentences in the file an agent obeys whichever it read last.
  local common_md="${REPO_ROOT}/templates/common/GROK_BUILD_AGENTS.md"
  [ -f "${common_md}" ] ||
    skip "no common GROK_BUILD_AGENTS.md payload under ${REPO_ROOT}/templates/common"
  run grep -F 'relaunch on the default model' "${common_md}"
  [ "${status}" -ne 0 ]
  run grep -F 'never on the default model' "${common_md}"
  [ "${status}" -eq 0 ]
  run grep -F 'relaunch on the pin-lifted fan-out lane' "${common_md}"
  [ "${status}" -eq 0 ]
}

@test "git policy: the seed branches before the first edit, commits per unit, and defers the push" {
  # The seed used to close its own Done Means checklist with "Commit, push, and
  # git config happen only when explicitly asked or required to open the PR",
  # which is the line an agent quotes when it hands over a day of uncommitted
  # work sitting on main. The three obligations below are what replaced it, and
  # the negative pin is the point of the test: with both sentences in the file
  # an agent obeys whichever it read last, so the contradiction has to stay out.
  local common_md="${REPO_ROOT}/templates/common/GROK_BUILD_AGENTS.md"
  [ -f "${common_md}" ] ||
    skip "no common GROK_BUILD_AGENTS.md payload under ${REPO_ROOT}/templates/common"
  run grep -F '# Git, Commits, and Pull Requests' "${common_md}"
  [ "${status}" -eq 0 ]
  local phrase
  for phrase in \
    '**Branch before the first edit.**' \
    '**Commit each unit as it lands.**' \
    '**Push once, when the PR opens.**' \
    '**Stage by path.**' \
    'git switch -c' \
    'git log --oneline main..HEAD' \
    '**Watch the CI after it opens.**'; do
    run grep -F -- "${phrase}" "${common_md}"
    [ "${status}" -eq 0 ] || {
      echo "the seed dropped: ${phrase}" >&2
      return 1
    }
  done
  run grep -F 'happen only when explicitly asked' "${common_md}"
  [ "${status}" -ne 0 ] || {
    echo "the seed forbids the commits this policy asks for" >&2
    return 1
  }
  # The rule of record carries the same three obligations, so the doc an
  # operator reads and the text every workspace seeds cannot drift apart.
  local branching="${REPO_ROOT}/docs/branching.md"
  run grep -F '## Commits, and when they happen' "${branching}"
  [ "${status}" -eq 0 ]
  for phrase in \
    '**Branch first, then edit.**' \
    '**Commit each unit as it lands.**' \
    '**A local commit is free, a push is not.**' \
    '**Push once, when the pull request opens**' \
    '**Watch the CI after the push.**'; do
    run grep -F -- "${phrase}" "${branching}"
    [ "${status}" -eq 0 ] || {
      echo "docs/branching.md dropped: ${phrase}" >&2
      return 1
    }
  done
  # The always-loaded copy in .grok/rules/ is pinned for the same rule by
  # tests/bats/trunk-refactor-skill.bats, which is the suite that already owns
  # that file. AGENTS.md restates the rule in prose and defers to
  # docs/branching.md as the rule of record.
}

@test "review panel: the per-unit fan-out mandate survives in seed, roles, skills, and workflows" {
  # The review panel used to close each angle with a serial self-pass. The
  # per-unit mandate - one unit mapper per acceptance check, per done: line,
  # per surface family, three per angle as the floor - replaced it in the
  # seed, the three skeptic role definitions, the two review skills, and the
  # three workflow bodies. One common tree feeds all nine, so the loop pins
  # the phrase in every one of them; a drop in any of them is a regression to
  # serial.
  local common="${REPO_ROOT}/templates/common"
  [ -d "${common}" ] || skip "no common payload directory at ${common}"
  local file
  for file in \
    GROK_BUILD_AGENTS.md \
    reviewer.AGENT.md \
    security-auditor.AGENT.md \
    tester.AGENT.md \
    skeptical-review.SKILL.md \
    feature-implementation.SKILL.md \
    fleet-verify.workflow.js \
    implement-reviewed.workflow.js \
    debug-fix.workflow.js; do
    run grep -F -- "one per unit" "${common}/${file}"
    [ "${status}" -eq 0 ] || {
      echo "the fan-out mandate left: ${file}" >&2
      return 1
    }
  done
}

@test "issue policy: the seed reads the issue, links it once, and closes only on a full fix" {
  # A bug fixed without touching the tracker lies twice: the report stays open
  # for the next person to spend a session on, and a closing keyword written
  # against a number nobody opened, or against work that covers half the
  # report, retires a bug that is still live. The obligations below are what the
  # seed teaches to end that - read before planning, search before filing, say
  # so before a long fix, one closing keyword in the PR body, a keyword that
  # matches what the PR settles, a failing-then-passing test as the proof, and
  # the tracker left to the humans. One common copy feeds both twins, so a
  # lapse here is every workspace.
  local common_md="${REPO_ROOT}/templates/common/GROK_BUILD_AGENTS.md"
  [ -f "${common_md}" ] ||
    skip "no common GROK_BUILD_AGENTS.md payload under ${REPO_ROOT}/templates/common"
  run grep -F '# GitHub issues and bug reports' "${common_md}"
  [ "${status}" -eq 0 ]
  local phrase
  for phrase in \
    '**Read the issue before you plan.**' \
    'gh issue view' \
    '**Search before you open one.**' \
    'gh issue list --state open --search' \
    'gh issue create' \
    '**Say so before a long fix.**' \
    'fix/<n>-<slug>' \
    'gh pr create --body-file' \
    '**Match the keyword to what the PR actually settles.**' \
    '`Closes #<n>`' \
    '`Refs #<n>`' \
    '**A bug fix lands with its proof.**' \
    'Cannot reproduce' \
    '**The tracker is shared, and you are not a human in it.**' \
    '**Run issue work through `gh`, not the `github` MCP lane.**' \
    'token age' \
    'takes effect only on a merge'; do
    run grep -F -- "${phrase}" "${common_md}"
    [ "${status}" -eq 0 ] || {
      echo "the seed dropped: ${phrase}" >&2
      return 1
    }
  done
  # The Done Means checklist is what makes it verifiable at the end of the run:
  # the number and its keyword have to be in the PR body, and an acceptance
  # criterion the change missed has to be admitted, not implied by the merge.
  run grep -F 'the keyword that matches what this PR settles' "${common_md}"
  [ "${status}" -eq 0 ]
  # Negative pins: the close belongs to the merge, so the seed must not hand the
  # agent a close or a triage verb to run itself.
  run grep -F 'gh issue close' "${common_md}"
  [ "${status}" -ne 0 ] || {
    echo "the seed tells the agent to close an issue by hand" >&2
    return 1
  }
  run grep -F 'gh issue edit' "${common_md}"
  [ "${status}" -ne 0 ] || {
    echo "the seed hands the agent tracker triage" >&2
    return 1
  }
  # The rule of record carries the same etiquette, so the doc an operator reads
  # and the text every workspace seeds cannot drift apart.
  local branching="${REPO_ROOT}/docs/branching.md"
  run grep -F '## Issues, and how they close' "${branching}"
  [ "${status}" -eq 0 ]
  for phrase in \
    '**Read the report before you plan.**' \
    '**Search before you file.**' \
    '**Name the issue in the branch, close it in one place.**' \
    '**Let the merge close it.**' \
    '**A bug fix ships with its proof.**' \
    '**Triage belongs to a person.**'; do
    run grep -F -- "${phrase}" "${branching}"
    [ "${status}" -eq 0 ] || {
      echo "docs/branching.md dropped: ${phrase}" >&2
      return 1
    }
  done
}

@test "search lane: both config twins carry the gated searxng block and the enabled native-search key" {
  # search_mcp (template default: true) gates the [mcp_servers.searxng] block,
  # and push-template.sh passes its --var array to BOTH pushes, so the block and
  # its gate have to exist in each twin; a twin that lost the gate would render
  # the server unconditionally or never, depending on the pushed default. The
  # literal greps pin the block shape (absolute binary path, threaded
  # SEARXNG_URL) and the position rule for disable_web_search: the key is ON,
  # the value is a top-level false, and a top-level key must land before the
  # first [table] header or the render is invalid TOML. The web_search role
  # dials the hosted [model."grok-web-search"] block; the greps below pin that
  # block and the comment that names searxng the self-hosted fallback lane,
  # and the absence checks keep the twin from reverting to the parked
  # wording.
  local tpl dw ft
  for tpl in "${REPO_ROOT}/templates/workspace/grok-config.toml.tftpl" \
    "${REPO_ROOT}/templates/devcontainer/grok-config.toml.tftpl"; do
    [[ -f "${tpl}" ]] || skip "config template not reachable from ${REPO_ROOT}"
    run grep -F '%{if search_mcp~}' "${tpl}"
    [ "${status}" -eq 0 ]
    run grep -F 'command = "/opt/npm-global/bin/searxng-mcp-server"' "${tpl}"
    [ "${status}" -eq 0 ]
    run grep -A 4 -F '[mcp_servers.searxng]' "${tpl}"
    [ "${status}" -eq 0 ]
    [[ "${output}" == *"enabled = true"* ]]
    run grep -F '[mcp_servers.searxng.env]' "${tpl}"
    [ "${status}" -eq 0 ]
    run grep -F 'SEARXNG_URL = "${search_url}"' "${tpl}"
    [ "${status}" -eq 0 ]
    # The tuning surface the stack sets rather than trusting the server's
    # compiled-in defaults. Each of these is a key the bridge reads and the
    # stack pins, so a twin that lost one would silently ship the vendor
    # default - which for the cache is "no caching at all".
    local knob
    for knob in SEARXNG_TIMEOUT_MS SEARXNG_CACHE_TTL_MS SEARXNG_MAX_RESULTS \
      SEARXNG_DEFAULT_SAFESEARCH SEARXNG_DEFAULT_LANGUAGE; do
      run grep -F "${knob} = " "${tpl}"
      [ "${status}" -eq 0 ] || return 1
    done
    # -x anchors the key at column 0, so a comment that merely mentions the key
    # (the [models] note does) cannot satisfy the position rule on its own.
    dw="$(grep -n -m1 -Fx 'disable_web_search = false' "${tpl}" | cut -d: -f1)"
    ft="$(grep -n -m1 -e '^\[' "${tpl}" | cut -d: -f1)"
    [ -n "${dw}" ]
    [ -n "${ft}" ]
    [ "${dw}" -lt "${ft}" ]
    # The searxng block is the fallback lane behind the native tool, so the
    # closing comment says so, and the old lane claims stay absent. The
    # greps below pin the hosted model block the web_search role dials.
    run grep -F 'the fallback lane' "${tpl}"
    [ "${status}" -eq 0 ]
    run grep -F 'This is the search lane: native' "${tpl}"
    [ "${status}" -ne 0 ]
    run grep -F 'Native search is already on' "${tpl}"
    [ "${status}" -ne 0 ]
    run grep -F '[model."grok-web-search"]' "${tpl}"
    [ "${status}" -eq 0 ]
    run grep -F 'supports_backend_search = true' "${tpl}"
    [ "${status}" -eq 0 ]
    run grep -F 'web_search = "grok-web-search"' "${tpl}"
    [ "${status}" -eq 0 ]
    # Exactly one hosted endpoint and exactly one backend-search flag per twin:
    # a stray second true or a second api.x.ai reference means a role or block
    # picked up the hosted lane it must not ride.
    run grep -cF 'api.x.ai' "${tpl}"
    [ "${status}" -eq 0 ]
    [ "${output}" = "1" ]
    run grep -cF 'supports_backend_search = true' "${tpl}"
    [ "${status}" -eq 0 ]
    [ "${output}" = "1" ]
  done
}

@test "search lane: the main.tf twins feed the gate and the probe agrees with the lane" {
  # search_mcp/search_url are render-map keys in both main.tf twins (the
  # boolean arrives as a real Terraform bool, so coder.tf has to declare it),
  # and searxng_url also travels into the coder agent env as SEARXNG_URL, so
  # search-check.sh (which reads $SEARXNG_URL first) probes the same port the
  # rendered [mcp_servers.searxng] block dials.
  local tf ctf
  for tf in "${REPO_ROOT}/templates/workspace/main.tf" "${REPO_ROOT}/templates/devcontainer/main.tf"; do
    run grep -Eq 'search_mcp[[:space:]]+=[[:space:]]+var\.search_mcp' "${tf}"
    [ "${status}" -eq 0 ]
    run grep -Eq 'search_url[[:space:]]+=[[:space:]]+var\.searxng_url' "${tf}"
    [ "${status}" -eq 0 ]
    run grep -F 'SEARXNG_URL = var.searxng_url' "${tf}"
    [ "${status}" -eq 0 ]
  done
  for ctf in "${REPO_ROOT}/templates/workspace/coder.tf" "${REPO_ROOT}/templates/devcontainer/coder.tf"; do
    run grep -F 'variable "search_mcp"' "${ctf}"
    [ "${status}" -eq 0 ]
    run grep -F 'variable "searxng_url"' "${ctf}"
    [ "${status}" -eq 0 ]
    run grep -F 'variable "xai_api_key"' "${ctf}"
    [ "${status}" -eq 0 ]
  done
}

@test "research lanes: the seed names the native web_search lane, context7, and the searxng fallback" {
  # Both config twins enable native search and keep the gated searxng block
  # (pinned above) as the self-hosted fallback, and the seed is what tells the
  # agent to use the native tool first and fall back to searxng. So the seed
  # has to carry the same story as the config it ships beside: the lane's name,
  # the variable it dials, the context7 lane the config renders next to it, the
  # enabled key, and the digest contract that keeps raw tool output in the child.
  # One common copy feeds both twins, so a lapse here is every workspace.
  local common_md="${REPO_ROOT}/templates/common/GROK_BUILD_AGENTS.md"
  [ -f "${common_md}" ] ||
    skip "no common GROK_BUILD_AGENTS.md payload under ${REPO_ROOT}/templates/common"
  run grep -F '# Research lanes' "${common_md}"
  [ "${status}" -eq 0 ]
  run grep -F '# Tool output stays out of the parent context' "${common_md}"
  [ "${status}" -eq 0 ]
  run grep -F 'the `searxng` MCP tools' "${common_md}"
  [ "${status}" -eq 0 ]
  run grep -F '$SEARXNG_URL' "${common_md}"
  [ "${status}" -eq 0 ]
  run grep -F 'http://host.docker.internal:8181' "${common_md}"
  [ "${status}" -eq 0 ]
  run grep -F '`context7` first' "${common_md}"
  [ "${status}" -eq 0 ]
  run grep -F 'disable_web_search = false' "${common_md}"
  [ "${status}" -eq 0 ]
  run grep -F 'the digest contract' "${common_md}"
  [ "${status}" -eq 0 ]
  run grep -F 'source URL' "${common_md}"
  [ "${status}" -eq 0 ]
  # The native lane is the default web lane and carries its own no-leak rule:
  # the query rides to the hosted endpoint, so no secret, token, .env value,
  # personal data, or stack-private detail may ride inside it. The quota gate
  # that held the lane to questions the local lanes cannot answer is stale.
  run grep -F 'a current fact, a news item, release notes, upstream behavior' "${common_md}"
  [ "${status}" -eq 0 ]
  run grep -F 'the query leaves the host' "${common_md}"
  [ "${status}" -eq 0 ]
  run grep -F 'spend it on questions the local lanes cannot answer' "${common_md}"
  [ "${status}" -ne 0 ]
  # Stale wording: the old seed promised a parked key and called the native
  # tool off-limits; both phrasings must stay out of the new copy.
  run grep -F 'Native search is on by default' "${common_md}"
  [ "${status}" -ne 0 ]
  run grep -F 'the fallback lane' "${common_md}"
  [ "${status}" -ne 0 ]
}

@test "research lanes: a fetched 404 sends the lane back to search, not to a URL variant" {
  # Measured across this store: 98 of 416 fetch_content calls across 29 sessions came
  # back as an HTTP error, led by constructed raw-source paths - a tag or path that does
  # not exist - retried as variants after the first 404. The seed has to name the remedy
  # where it names the tool: fetch what a search result handed you, and read a 404 as a
  # wrong path to replace, never a guessed URL to retry.
  local common_md="${REPO_ROOT}/templates/common/GROK_BUILD_AGENTS.md"
  [ -f "${common_md}" ] ||
    skip "no common GROK_BUILD_AGENTS.md payload under ${REPO_ROOT}/templates/common"
  run grep -F 'A URL you composed yourself is a guess' "${common_md}"
  [ "${status}" -eq 0 ]
  run grep -F 'means the path is wrong, not the host dead' "${common_md}"
  [ "${status}" -eq 0 ]
  run grep -F 'never retry a variant of a URL you composed' "${common_md}"
  [ "${status}" -eq 0 ]
}

@test "git policy: both twins pre-allow ordinary work with Bash(*) and keep the push gated" {
  # `Bash(*)` is the ordinary-work grant: allow rules run before a mode's prompt
  # policy, so builds, tests, git verbs, and cd/echo chains stop prompting in
  # Normal-mode and subagent sessions, and an unattended run (`grok -p`, how the
  # delegation skill launches its children) has nobody to ask and so finishes its
  # work committed. What that line must not swallow is the dangerous set, which
  # outranks it in every mode (deny > ask > allow): the lists carrying it are
  # pinned here, the trunk push and `--delete` in ask, the force forms in deny.
  local tpl allow ask deny allow_block="" deny_block="" ask_block="" first=1
  local verbs=(
    '"Bash(git switch *)"'
    '"Bash(git checkout -b *)"'
    '"Bash(git checkout -B *)"'
    '"Bash(git add *)"'
    '"Bash(git commit *)"')
  local asked=(
    '"Bash(git push --delete*)"'
    '"Bash(git push *main)"'
    '"Bash(git push *master)"')
  local denied=(
    '"Bash(git push -f*)"'
    '"Bash(git push --force*)"'
    '"Bash(git push --force-with-lease*)"')
  local escapes=(
    '"Bash(git commit --no-verify *)"'
    '"Bash(git commit -n *)"'
    '"Bash(git add -f *)"'
    '"Bash(git add --force *)"')
  local item
  for tpl in "${REPO_ROOT}/templates/workspace/grok-config.toml.tftpl" \
    "${REPO_ROOT}/templates/devcontainer/grok-config.toml.tftpl"; do
    [[ -f "${tpl}" ]] || skip "config template not reachable from ${REPO_ROOT}"
    run sed -n '/^allow = \[/,/^\]/p' "${tpl}"
    [ "${status}" -eq 0 ]
    allow="${output}"
    run sed -n '/^deny = \[/,/^\]/p' "${tpl}"
    [ "${status}" -eq 0 ]
    deny="${output}"
    run sed -n '/^ask = \[/,/^\]/p' "${tpl}"
    [ "${status}" -eq 0 ]
    ask="${output}"
    for item in "${verbs[@]}"; do
      [[ "${allow}" == *"${item}"* ]] || {
        echo "${tpl} never pre-allows ${item}" >&2
        return 1
      }
    done
    # The grant every other check in this test depends on: without it the
    # prompts come back, and a headless run has nobody to ask.
    [[ "${allow}" == *'"Bash(*)"'* ]] || {
      echo "${tpl} never pre-allows Bash(*)" >&2
      return 1
    }
    # The dangerous set the allow line must not swallow: first the ask list.
    for item in "${asked[@]}"; do
      [[ "${ask}" == *"${item}"* ]] || {
        echo "${tpl} never asks for ${item}" >&2
        return 1
      }
    done
    # A commit that skipped the hermetic pre-commit hook, or an add that forced
    # past .gitignore, would reach the branch with no gate having seen it.
    for item in "${escapes[@]}"; do
      [[ "${deny}" == *"${item}"* ]] || {
        echo "${tpl} does not deny ${item}" >&2
        return 1
      }
    done
    # Then the deny list's force forms, which no later command on the remote undoes.
    for item in "${denied[@]}"; do
      [[ "${deny}" == *"${item}"* ]] || {
        echo "${tpl} deny block never carries ${item}" >&2
        return 1
      }
    done
    if [ "${first}" -eq 1 ]; then
      first=0
    else
      [ "${allow}" = "${allow_block}" ] || {
        echo "the two twins no longer ship one allow list" >&2
        return 1
      }
      [ "${deny}" = "${deny_block}" ] || {
        echo "the two twins no longer ship one deny list" >&2
        return 1
      }
      [ "${ask}" = "${ask_block}" ] || {
        echo "the two twins no longer ship one ask list" >&2
        return 1
      }
    fi
    allow_block="${allow}"
    deny_block="${deny}"
    ask_block="${ask}"
  done
}

@test "context7 lane: both config twins carry the gated cached context7 block" {
  # context7_mcp (template default: true) gates the [mcp_servers.context7]
  # block, and push-template.sh passes one --var array to BOTH pushes, so the
  # gate and the block have to exist in each twin; a twin that lost the gate
  # would render the server unconditionally or never, depending on the pushed
  # default. The greps pin the block shape: the mcp-cache-proxy wrapper by
  # absolute path, the proxy config it is pointed at, and the CONTEXT7_API_KEY
  # reference the CLI expands from the environment ($$ is the Terraform escape,
  # so the file itself spells the doubled dollars). npx is allowed only in the
  # comments that explain why it is wrong, so the ban is scoped to the heredoc
  # the startup twins use to seed that proxy config.
  local tpl st blob
  for tpl in "${REPO_ROOT}/templates/workspace/grok-config.toml.tftpl" \
    "${REPO_ROOT}/templates/devcontainer/grok-config.toml.tftpl"; do
    [[ -f "${tpl}" ]] || skip "config template not reachable from ${REPO_ROOT}"
    run grep -F '%{if context7_mcp~}' "${tpl}"
    [ "${status}" -eq 0 ]
    run grep -F '[mcp_servers.context7]' "${tpl}"
    [ "${status}" -eq 0 ]
    run grep -F 'command = "/opt/npm-global/bin/mcp-cache-proxy"' "${tpl}"
    [ "${status}" -eq 0 ]
    run grep -F 'args = ["--config", "/home/coder/.grok/mcp-cache-proxy/config.json"]' "${tpl}"
    [ "${status}" -eq 0 ]
    run grep -F 'env = { CONTEXT7_API_KEY = "$${CONTEXT7_API_KEY}" }' "${tpl}"
    [ "${status}" -eq 0 ]
    run grep -A 6 -F '[mcp_servers.context7]' "${tpl}"
    [ "${status}" -eq 0 ]
    [[ "${output}" == *"enabled = true"* ]]
  done
  # The seed names the real context7 binary, baked into the golden image, so a
  # new workspace never hits the npm registry on first boot.
  local proxy="${REPO_ROOT}/templates/common/mcp-cache-proxy.json"
  [ -f "${proxy}" ]
  run grep -F '"command": "/opt/npm-global/bin/context7-mcp"' "${proxy}"
  [ "${status}" -eq 0 ]
  if grep -Fq 'npx' "${proxy}"; then
    printf 'leak: templates/common/mcp-cache-proxy.json launches npx\n' >&2
    return 1
  fi
  for st in "${DC_STARTUP}" "${WS_STARTUP}"; do
    [[ -f "${st}" ]] || skip "startup template not reachable from ${REPO_ROOT}"
    run grep -F '${mcp_cache_proxy}' "${st}"
    [ "${status}" -eq 0 ]
  done
}

@test "drawio lane: both config twins carry the gated drawio block, whole inside its gate" {
  # drawio_mcp (template default: true) gates the [mcp_servers.drawio] block, and
  # push-template.sh passes one --var array to BOTH pushes, so the gate and the
  # block have to exist in each twin; a twin that lost the gate would render the
  # server unconditionally or never, depending on the pushed default. The body is
  # sliced out between its own %{if drawio_mcp~} and %{endif~} rather than merely
  # grepped, because that pair is the whole drop mechanism: DRAWIO_MCP=false
  # reaches the render as --var drawio_mcp=false (pinned in push-template.bats),
  # so a lane line that sat outside the pair would survive the switch the
  # template's own comment tells the operator to use.
  local tpl line block ctf tf vblock
  for tpl in "${REPO_ROOT}/templates/workspace/grok-config.toml.tftpl" \
    "${REPO_ROOT}/templates/devcontainer/grok-config.toml.tftpl"; do
    [[ -f "${tpl}" ]] || skip "config template not reachable from ${REPO_ROOT}"
    run grep -F '%{if drawio_mcp~}' "${tpl}"
    [ "${status}" -eq 0 ]
    block="$(sed -n '/^%{if drawio_mcp~}$/,/^%{endif~}$/p' "${tpl}")"
    [ -n "${block}" ]
    # The pinned body: the binary the golden image bakes, both sub-tables, and the
    # three env keys the package reads. DRAWIO_BASE_URL is the one interpolated
    # value, and its source is pinned below with the render map.
    for line in '[mcp_servers.drawio]' \
      'command = "/opt/npm-global/bin/drawio-mcp"' \
      'enabled = true' \
      '[mcp_servers.drawio.env]' \
      'DRAWIO_BASE_URL = "${drawio_url}"' \
      'DRAWIO_ICON_SERVICE_URL = "off"' \
      'DRAWIO_BROWSER = "off"'; do
      [[ "${block}" == *"${line}"* ]] || {
        printf 'FAIL: %s: the drawio gate does not render %s\n' "${tpl}" "${line}" >&2
        return 1
      }
    done
    # Both of the lane's tables sit inside the slice, so the switch drops the lane
    # whole: a third [mcp_servers.drawio...] line anywhere in the twin is a table
    # rendered ungated, which is the half-lane failure this counts for.
    [ "$(grep -cF '[mcp_servers.drawio' "${tpl}")" -eq 2 ]
    [ "$(printf '%s\n' "${block}" | grep -cF '[mcp_servers.drawio')" -eq 2 ]
    # One gate, spelled the way the render reads it: a second %{if drawio_mcp~}
    # would be a second copy of the lane, and a stray space is not that gate.
    [ "$(grep -cF '%{if drawio_mcp~}' "${tpl}")" -eq 1 ]
  done
  # Both coder.tf twins declare the pair, both defaulting on, and both main.tf
  # twins feed the render map and the agent environment. A ${drawio_url} with no
  # map entry renders empty, which is the compiled-in app.diagrams.net default the
  # lane exists to override.
  for ctf in "${REPO_ROOT}/templates/workspace/coder.tf" "${REPO_ROOT}/templates/devcontainer/coder.tf"; do
    run grep -F 'variable "drawio_mcp"' "${ctf}"
    [ "${status}" -eq 0 ]
    vblock="$(sed -n '/variable "drawio_mcp"/,/^}/p' "${ctf}")"
    [[ "${vblock}" == *"default     = true"* ]]
    run grep -F 'variable "drawio_url"' "${ctf}"
    [ "${status}" -eq 0 ]
    vblock="$(sed -n '/variable "drawio_url"/,/^}/p' "${ctf}")"
    [[ "${vblock}" == *"default     = \"http://host.docker.internal:8185\""* ]]
  done
  for tf in "${REPO_ROOT}/templates/workspace/main.tf" "${REPO_ROOT}/templates/devcontainer/main.tf"; do
    run grep -Eq 'drawio_mcp[[:space:]]+=[[:space:]]+var\.drawio_mcp' "${tf}"
    [ "${status}" -eq 0 ]
    run grep -Eq 'drawio_url[[:space:]]+=[[:space:]]+var\.drawio_url' "${tf}"
    [ "${status}" -eq 0 ]
    run grep -Eq 'DRAWIO_BASE_URL[[:space:]]+=[[:space:]]+var\.drawio_url' "${tf}"
    [ "${status}" -eq 0 ]
  done
}

@test "research lanes: both config twins pre-allow the read-only lane tools" {
  # A declared MCP server still needs a grant per tool call, and a headless run
  # (`grok -p`, which is how the delegation skill launches its children) has
  # nobody to ask: the call comes back "headless run cannot ask for approval"
  # and the session loses the web, the docs and the diagram lanes outright. Both
  # twins therefore ship one identical allow list for the three pre-allowed lanes
  # (searxng, context7 and drawio). The github server is deliberately absent: its
  # tools write with the owner's minted token, so those keep prompting for a human.
  local tpl allow_block="" seen=""
  for tpl in "${REPO_ROOT}/templates/workspace/grok-config.toml.tftpl" \
    "${REPO_ROOT}/templates/devcontainer/grok-config.toml.tftpl"; do
    [[ -f "${tpl}" ]] || skip "config template not reachable from ${REPO_ROOT}"
    run sed -n '/^allow = \[/,/^\]/p' "${tpl}"
    [ "${status}" -eq 0 ]
    [[ "${output}" == *'"MCPTool(searxng__*)"'* ]]
    [[ "${output}" == *'"MCPTool(context7__*)"'* ]]
    [[ "${output}" == *'"MCPTool(drawio__*)"'* ]]
    if [[ -z "${seen}" ]]; then
      seen="1"
      allow_block="${output}"
    else
      [ "${output}" = "${allow_block}" ]
    fi
    # The grant has to sit inside the [permission] table to load at all, and that
    # table can carry one allow key only: a second `allow = [` is a duplicate TOML
    # key, and the CLI keeps the last one, which would drop the dotenv list.
    run awk '/^\[permission\]/{inblock=1; next} /^\[/{inblock=0} inblock' "${tpl}"
    [ "${status}" -eq 0 ]
    [[ "${output}" == *'"MCPTool(searxng__*)"'* ]]
    [[ "${output}" == *'"MCPTool(context7__*)"'* ]]
    [[ "${output}" == *'"MCPTool(drawio__*)"'* ]]
    [ "$(printf '%s\n' "${output}" | grep -c '^allow = \[')" -eq 1 ]
  done
  # A write-capable server pre-allowed would be a quiet privilege grant.
  run grep -F 'MCPTool(github__*)' "${REPO_ROOT}/templates/workspace/grok-config.toml.tftpl"
  [ "${status}" -ne 0 ]
  run grep -F 'MCPTool(github__*)' "${REPO_ROOT}/templates/devcontainer/grok-config.toml.tftpl"
  [ "${status}" -ne 0 ]
}

@test "context7 lane: both main.tf twins feed the gate and both coder.tf twins declare the variables" {
  # context7_mcp/context7_api_key are render-map keys in both main.tf twins
  # (the boolean arrives as a real Terraform bool, so coder.tf has to declare
  # it), and the key joins the agent environment only when it is non-empty -
  # that guard is what keeps a blank .env line from overriding the template
  # default. The startup twins carry the quoted heredoc that seeds the proxy
  # config, including the SQLite cache file the wrapper writes.
  local tf ctf st
  for tf in "${REPO_ROOT}/templates/workspace/main.tf" "${REPO_ROOT}/templates/devcontainer/main.tf"; do
    run grep -Eq 'context7_mcp[[:space:]]+=[[:space:]]+var\.context7_mcp' "${tf}"
    [ "${status}" -eq 0 ]
    run grep -F 'CONTEXT7_API_KEY = var.context7_api_key' "${tf}"
    [ "${status}" -eq 0 ]
    run grep -F 'length(var.context7_api_key) > 0 ? { CONTEXT7_API_KEY = var.context7_api_key } : {}' "${tf}"
    [ "${status}" -eq 0 ]
  done
  for ctf in "${REPO_ROOT}/templates/workspace/coder.tf" "${REPO_ROOT}/templates/devcontainer/coder.tf"; do
    run grep -F 'variable "context7_mcp"' "${ctf}"
    [ "${status}" -eq 0 ]
    run grep -F 'variable "context7_api_key"' "${ctf}"
    [ "${status}" -eq 0 ]
  done
  for st in "${DC_STARTUP}" "${WS_STARTUP}"; do
    run grep -F "<<'MCP_CACHE_PROXY_EOF'" "${st}"
    [ "${status}" -eq 0 ]
    run grep -F '${mcp_cache_proxy}' "${st}"
    [ "${status}" -eq 0 ]
    # The script writes the file under $HOME (the coder user's own ~/.grok, so
    # a shared grok-profile volume reuses the cache); only the cache path the
    # proxy itself opens is spelled absolutely inside the payload.
    run grep -F 'cat >"$HOME/.grok/mcp-cache-proxy/config.json"' "${st}"
    [ "${status}" -eq 0 ]
  done
  run grep -F '/home/coder/.grok/mcp-cache-proxy/cache.db' \
    "${REPO_ROOT}/templates/common/mcp-cache-proxy.json"
  [ "${status}" -eq 0 ]
}

@test "xai lane: both main.tf twins forward the key and both coder.tf twins declare the variable" {
  local tf ctf
  local xai_merge_head='length(var.xai_api_key) > 0 ? {'
  local xai_merge_tail=' XAI_API_KEY = var.xai_api_key } : {}'
  for tf in "${REPO_ROOT}/templates/workspace/main.tf" "${REPO_ROOT}/templates/devcontainer/main.tf"; do
    run grep -F "${xai_merge_head}${xai_merge_tail}" "${tf}"
    [ "${status}" -eq 0 ]
  done
  for ctf in "${REPO_ROOT}/templates/workspace/coder.tf" "${REPO_ROOT}/templates/devcontainer/coder.tf"; do
    run grep -F 'variable "xai_api_key"' "${ctf}"
    [ "${status}" -eq 0 ]
  done
}

@test "mcp gates: github, searxng and context7 default on in both twins" {
  # Each lane this test names ships unless a push passes --var <name>=false. The
  # coder.tf defaults are the contract push-template.sh relies on (it only
  # forwards an explicit false). A twin that flipped one default back to
  # false would drop that server from every workspace that did not also set
  # the matching .env key to true, which the push no longer does.
  local tpl ctf var
  for tpl in "${REPO_ROOT}/templates/workspace/grok-config.toml.tftpl" \
    "${REPO_ROOT}/templates/devcontainer/grok-config.toml.tftpl"; do
    [[ -f "${tpl}" ]] || skip "config template not reachable from ${REPO_ROOT}"
    run grep -F '%{if github_mcp~}' "${tpl}"
    [ "${status}" -eq 0 ]
    run grep -F '[mcp_servers.github]' "${tpl}"
    [ "${status}" -eq 0 ]
    run grep -F 'url = "https://api.githubcopilot.com/mcp/"' "${tpl}"
    [ "${status}" -eq 0 ]
    run grep -A 4 -F '[mcp_servers.github]' "${tpl}"
    [ "${status}" -eq 0 ]
    [[ "${output}" == *"enabled = true"* ]]
    run grep -F '%{if search_mcp~}' "${tpl}"
    [ "${status}" -eq 0 ]
    run grep -F '[mcp_servers.searxng]' "${tpl}"
    [ "${status}" -eq 0 ]
    run grep -F '%{if context7_mcp~}' "${tpl}"
    [ "${status}" -eq 0 ]
    run grep -F '[mcp_servers.context7]' "${tpl}"
    [ "${status}" -eq 0 ]
  done
  for ctf in "${REPO_ROOT}/templates/workspace/coder.tf" "${REPO_ROOT}/templates/devcontainer/coder.tf"; do
    for var in github_mcp search_mcp context7_mcp; do
      run grep -F "variable \"${var}\"" "${ctf}"
      [ "${status}" -eq 0 ]
      block="$(sed -n "/variable \"${var}\"/,/^}/p" "${ctf}")"
      [[ "${block}" == *"default     = true"* ]]
    done
  done
}

@test "mcp lanes: both twins probe every rendered command= against the image" {
  # Every [mcp_servers.*] block the config template writes names its binary by
  # the absolute path the golden image bakes (/opt/npm-global/bin/...), so the
  # rendered config and the running image are two artifacts that have to agree.
  # Measured failure: a workspace on an image built before that binary existed
  # booted with the search lane declared and no lane at all, silently, because
  # only the CLI's own MCP log knew. The advisory stage that follows the render
  # is the startup-log notice: grep/sed over the rendered file, deduped, one
  # warning per path that is not an executable, naming the image-remedy and the
  # npm-remedy at the version images/dev/tool-versions.env pins.
  local st l l_cfg l_stage l_ctx
  for st in "${DC_STARTUP}" "${WS_STARTUP}"; do
    [[ -f "${st}" ]] || skip "startup template not reachable from ${REPO_ROOT}"
    run grep -F 'MCP command reachability (advisory)' "${st}"
    [ "${status}" -eq 0 ]
    run grep -F 'check_mcp_commands() {' "${st}"
    [ "${status}" -eq 0 ]
    # The extraction shape: only a command= line, only a double-quoted value,
    # iterated over the unique sorted list.
    run grep -F '^[[:space:]]*command[[:space:]]*=' "${st}"
    [ "${status}" -eq 0 ]
    run grep -F '\([^"]*\)' "${st}"
    [ "${status}" -eq 0 ]
    run grep -F 'sort -u' "${st}"
    [ "${status}" -eq 0 ]
    # The line a stuck workspace has to be able to act on.
    run grep -F 'declares an MCP command that is not executable:' "${st}"
    [ "${status}" -eq 0 ]
    run grep -F 'npm i -g --prefix /opt/npm-global' "${st}"
    [ "${status}" -eq 0 ]
    run grep -F 'images/dev/tool-versions.env' "${st}"
    [ "${status}" -eq 0 ]
    # Position is the whole point: the probe runs on the file the stage above
    # just wrote, and before the cache-proxy seed beside it.
    l_cfg="$(grep -n -m1 -F '${grok_config}' "${st}" | cut -d: -f1)"
    l_stage="$(grep -n -m1 -F 'check_mcp_commands() {' "${st}" | cut -d: -f1)"
    l_ctx="$(grep -n -m1 -F 'Context7 cache-proxy config' "${st}" | cut -d: -f1)"
    for l in "${l_cfg}" "${l_stage}" "${l_ctx}"; do
      [ -n "${l}" ] || { echo "${st}: cannot locate the render/proxy stages" >&2; return 1; }
    done
    if [[ ! "${l_cfg}" -lt "${l_stage}" || ! "${l_stage}" -lt "${l_ctx}" ]]; then
      echo "${st}: the advisory stage is not between the config render and the cache-proxy seed" >&2
      return 1
    fi
  done
}

@test "mcp lanes: the advisory stage can never abort a boot" {
  # This runs on every workspace start, before the clone, so a probe that could
  # fail is worse than no probe: it would take the terminal and the editor down
  # with it. Everything optional is swallowed, a missing config returns early,
  # and the config is read as data (no eval) - then the generated script has to
  # parse, because a stray ${ or %{ ships verbatim out of templatefile() and
  # dies at boot rather than at a gate.
  local st n script
  for st in "${DC_STARTUP}" "${WS_STARTUP}"; do
    [[ -f "${st}" ]] || skip "startup template not reachable from ${REPO_ROOT}"
    run grep -E '^check_mcp_commands \|\| true$' "${st}"
    [ "${status}" -eq 0 ]
    n="$(grep -c -F 'check_mcp_commands || true' "${st}")"
    assert_eq "${st} calls the probe once and only guarded" "1" "${n}"
    run grep -F '[ -f "$mcp_cfg" ] || return 0' "${st}"
    [ "${status}" -eq 0 ]
    run grep -F '"$mcp_cfg" 2>/dev/null' "${st}"
    [ "${status}" -eq 0 ]
    run grep -Fw 'eval' "${st}"
    [ "${status}" -ne 0 ]
    # Render the way templatefile() would: no %{...} gate exists in these two
    # files, and every ${name} becomes one inert token.
    script="$(sed -E 's/\$\{[A-Za-z0-9_]+\}/RENDERED/g' "${st}")"
    [[ -n "${script}" ]] || { echo "${st}: rendered nothing" >&2; return 1; }
    if ! printf '%s\n' "${script}" | bash -n; then
      echo "${st}: rendered startup script is not valid bash" >&2
      return 1
    fi
  done
}

@test "mcp lanes: an unmanaged config says what it costs in both twins" {
  # The guard re-renders only while the file is absent, a fresh install, or
  # stack-marked; the else path used to be silent. A config that lost both
  # markers (or was hand-written) opts the workspace out of every default lane
  # and the model catalog forever, and nothing ever said so. Semantics must not
  # move: the same three conditions, with the marker condition now satisfied by
  # either spelling, plus one note naming the consequence and
  # the two ways back.
  local st s e block
  for st in "${DC_STARTUP}" "${WS_STARTUP}"; do
    [[ -f "${st}" ]] || skip "startup template not reachable from ${REPO_ROOT}"
    s="$(grep -n -m1 -F 'if [ ! -f "$HOME/.grok/config.toml" ]' "${st}" | cut -d: -f1)"
    e="$(grep -n -m1 -F 'check_mcp_commands || true' "${st}" | cut -d: -f1)"
    [[ -n "${s}" && -n "${e}" ]] || { echo "${st}: cannot locate the config render guard" >&2; return 1; }
    block="$(sed -n "${s},${e}p" "${st}")"
    [[ "${block}" == *'[ ! -f "$HOME/.grok/config.toml" ]'* ]] ||
      { echo "${st}: the render guard lost its absent-file condition" >&2; return 1; }
    [[ "${block}" == *'[ "$GROK_FRESH_INSTALL" = "1" ]'* ]] ||
      { echo "${st}: the render guard lost the fresh-install condition" >&2; return 1; }
    [[ "${block}" == *"grep -qFs -e 'managed-by: evo-t1-coder-stack' -e '__evoT1Stack = true'"* ]] ||
      { echo "${st}: the render guard lost one of the two marker conditions" >&2; return 1; }
    [[ "${block}" == *$'\nelse'$'\n'* ]] ||
      { echo "${st}: the render guard has no else path" >&2; return 1; }
    [[ "${block}" == *'WARNING: $HOME/.grok/config.toml carries neither stack marker'* ]] ||
      { echo "${st}: the unmanaged-config note is gone" >&2; return 1; }
    [[ "${block}" == *'running a config the stack does not manage'* ]] ||
      { echo "${st}: the note names no consequence" >&2; return 1; }
    [[ "${block}" == *'bazelisk run //scripts:seed-dev-env -- --force'* ]] ||
      { echo "${st}: the note names no remedy" >&2; return 1; }
  done
}

@test "config marker: both twins emit the key that survives a CLI rewrite" {
  # The comment marker alone does not last. The CLI persists its own settings by
  # rewriting ~/.grok/config.toml, and that write deletes every comment line, so
  # a stack-managed config used to fall into the user column with nobody touching
  # it and its default lanes never arrived again. A top-level key survives the same
  # write, so both config twins emit one; TOML needs top-level keys ahead of the
  # first table. And because a re-render replaces the file, both startup twins
  # carry the CLI-owned tables over: [ui] holds permission_mode, so adopting a
  # file back must never flip an operator from always-approve back to prompting.
  local tpl key_line models_line
  for tpl in "${REPO_ROOT}/templates/workspace/grok-config.toml.tftpl" \
    "${REPO_ROOT}/templates/devcontainer/grok-config.toml.tftpl"; do
    [[ -f "${tpl}" ]] || skip "config template not reachable from ${REPO_ROOT}"
    key_line="$(grep -n -m1 -Fx '__evoT1Stack = true' "${tpl}" | cut -d: -f1)"
    [[ -n "${key_line}" ]] || { echo "${tpl}: no top-level ownership key" >&2; return 1; }
    models_line="$(grep -n -m1 -Fx '[models]' "${tpl}" | cut -d: -f1)"
    [[ "${key_line}" -lt "${models_line}" ]] || {
      echo "${tpl}: the ownership key sits at or after the first table" >&2
      return 1
    }
    grep -qF 'managed-by: evo-t1-coder-stack' "${tpl}" || {
      echo "${tpl}: the comment marker went away along with the key" >&2
      return 1
    }
  done

  local st
  for st in "${DC_STARTUP}" "${WS_STARTUP}"; do
    [[ -f "${st}" ]] || skip "startup template not reachable from ${REPO_ROOT}"
    # Two passes, not one: [cli], [marketplace] and [privacy] come across whole,
    # and [ui] comes across only in a pass that drops the five keys the render
    # owns, since carrying that table whole would render a second [ui] and give
    # the table two copies of every key the render also emits.
    grep -qF '/^\[(cli|marketplace|privacy)\][[:space:]]*$/{f=1;print;next}' "${st}" || {
      echo "${st}: the re-render no longer carries [cli], [marketplace] and [privacy] across whole" >&2
      return 1
    }
    grep -qF '/^\[ui\][[:space:]]*$/{f=1;next}' "${st}" || {
      echo "${st}: the re-render has no separate [ui] carry-over pass" >&2
      return 1
    }
    grep -qF '(theme|auto_dark_theme|auto_light_theme|ui_theme|permission_mode)[[:space:]]*=' "${st}" || {
      echo "${st}: the [ui] pass does not drop the four template-owned theme keys and the approval mode" >&2
      return 1
    }
  done
}

@test "mcp lanes: both twins carry the new stage and note as identical text" {
  # The twins are independent payload copies (repo rule: edit both when
  # changing one), so parity here is byte-for-byte on the two new blocks, not a
  # key string one twin could satisfy with drifted wording.
  local stage_ws stage_dc note_ws note_dc
  stage_ws="$(sed -n '/^# --- MCP command reachability/,/^check_mcp_commands || true$/p' "${WS_STARTUP}")"
  stage_dc="$(sed -n '/^# --- MCP command reachability/,/^check_mcp_commands || true$/p' "${DC_STARTUP}")"
  note_ws="$(sed -n '/WARNING: \$HOME\/\.grok\/config\.toml carries neither stack marker/,/>&2$/p' "${WS_STARTUP}")"
  note_dc="$(sed -n '/WARNING: \$HOME\/\.grok\/config\.toml carries neither stack marker/,/>&2$/p' "${DC_STARTUP}")"
  [[ -n "${stage_ws}" ]] || { echo "${WS_STARTUP}: no advisory stage to compare" >&2; return 1; }
  [[ -n "${note_ws}" ]] || { echo "${WS_STARTUP}: no note to compare" >&2; return 1; }
  if [ "${stage_ws}" != "${stage_dc}" ]; then
    printf 'drift: the advisory stage differs between the twins\n%s\n' \
      "$(diff <(printf '%s\n' "${stage_ws}") <(printf '%s\n' "${stage_dc}"))" >&2
    return 1
  fi
  if [ "${note_ws}" != "${note_dc}" ]; then
    printf 'drift: the unmanaged-config note differs between the twins\n%s\n' \
      "$(diff <(printf '%s\n' "${note_ws}") <(printf '%s\n' "${note_dc}"))" >&2
    return 1
  fi
}

@test "dns: both templates pin public Docker DNS upstreams on workspace and dind containers" {
  # Host MagicDNS-only resolv.conf is what made terraform init inside coder
  # SERVFAIL registry.terraform.io; the same lookup fails github.com from a
  # workspace. Compose pins the pair on coder; the twins pin it on every
  # terraform-created container so a later git clone does not need a second
  # host DNS fix. MagicDNS is not a container nameserver.
  local tf n
  for tf in "${REPO_ROOT}/templates/workspace/main.tf" "${REPO_ROOT}/templates/devcontainer/main.tf"; do
    [[ -f "${tf}" ]] || skip "template not reachable from ${REPO_ROOT}"
    run grep -F 'container_dns = ["1.1.1.1", "8.8.8.8"]' "${tf}"
    [ "${status}" -eq 0 ]
    n="$(grep -c -F 'dns = local.container_dns' "${tf}")"
    assert_eq "${tf} applies container_dns twice (dind + workspace)" "2" "${n}"
    run grep -F 'dns = ["100.100.100.100"' "${tf}"
    [ "${status}" -ne 0 ]
  done
}

# permission_section <tftpl> — print the [permission] tables, deny and allow.
permission_section() {
  awk '/^\[permission\]$/{f=1} f{print; if ($0 == "]" && ++closes == 2) exit}' "$1"
}

@test "dotenv permissions: populated shapes denied, committed templates allowed" {
  # A deny rule cannot be overridden by an allow rule, so the blanket
  # Read/Edit(**/.env.*) the seed used to ship locked the agent out of
  # .env.example and .env.sample as well: the secret-free key list a repo ships,
  # and the file that keeps a real .env honest. The seed now names the populated
  # shapes in deny and the template names in allow. Both halves are pinned because
  # they fail in opposite directions: a template name that drifts back into deny
  # quietly stops an agent maintaining the key list, and a populated shape that
  # drifts into allow hands a secret to the easy path.
  local tpl section allow_block shape
  local -a secrets=(
    .env .env.local '.env.*.local' .env.production .env.prod .env.staging
    .env.stage .env.development .env.dev .env.test .env.testing .env.ci
    .env.override
  )
  local -a templates=(
    .env.example .env.sample .env.template .env.dist .env.defaults
    '.env.*.example' '.env.*.sample'
  )
  for tpl in "${REPO_ROOT}/templates/workspace/grok-config.toml.tftpl" \
    "${REPO_ROOT}/templates/devcontainer/grok-config.toml.tftpl"; do
    [[ -f "${tpl}" ]] || skip "config template not reachable from ${REPO_ROOT}"
    section="$(permission_section "${tpl}")"
    [[ -n "${section}" ]] || { echo "${tpl}: no [permission] tables" >&2; return 1; }
    if ! grep -qF 'Bash(rm -rf *)' <<<"${section}"; then
      echo "${tpl}: the destructive-rm guard is gone" >&2
      return 1
    fi
    if grep -qF 'Read(**/.env.*)' <<<"${section}"; then
      echo "${tpl}: deny went back to the blanket dotenv glob" >&2
      return 1
    fi
    for shape in "${secrets[@]}"; do
      if ! grep -qF "Read(**/${shape})" <<<"${section}"; then
        echo "${tpl}: ${shape} is not denied for read" >&2
        return 1
      fi
      if ! grep -qF "Edit(**/${shape})" <<<"${section}"; then
        echo "${tpl}: ${shape} is not denied for edit" >&2
        return 1
      fi
    done
    allow_block="$(awk '/^allow = \[$/{f=1} f{print; if ($0 == "]") exit}' "${tpl}")"
    [[ -n "${allow_block}" ]] || { echo "${tpl}: no allow table" >&2; return 1; }
    for shape in "${templates[@]}"; do
      if ! grep -qF "Read(**/${shape})" <<<"${allow_block}"; then
        echo "${tpl}: ${shape} is not allowed for read" >&2
        return 1
      fi
      if ! grep -qF "Edit(**/${shape})" <<<"${allow_block}"; then
        echo "${tpl}: ${shape} is not allowed for edit" >&2
        return 1
      fi
    done
    for shape in "${secrets[@]}"; do
      if grep -qF "(**/${shape})" <<<"${allow_block}"; then
        echo "${tpl}: allow claims ${shape}, which deny already holds" >&2
        return 1
      fi
    done
  done

  # The twins are independent payload copies (repo rule: change both), so the
  # whole table pair is pinned byte for byte rather than by a key one twin could
  # satisfy with drifted wording.
  local ws dc
  ws="$(permission_section "${REPO_ROOT}/templates/workspace/grok-config.toml.tftpl")"
  dc="$(permission_section "${REPO_ROOT}/templates/devcontainer/grok-config.toml.tftpl")"
  [[ -n "${ws}" ]] || { echo "no [permission] tables to compare" >&2; return 1; }
  if [ "${ws}" != "${dc}" ]; then
    printf 'drift: the [permission] tables differ between the twins\n%s\n' \
      "$(diff <(printf '%s\n' "${ws}") <(printf '%s\n' "${dc}"))" >&2
    return 1
  fi
}

@test "dotenv hygiene: populated variants stay git-ignored, templates stay visible" {
  # The permission change opens the committed templates to the agent, so git
  # carries the other half of the guardrail: a live .env or a populated suffixed
  # variant never reaches a commit, while the key list a repo ships stays
  # addable. Asked of git's own matcher rather than grepped out of .gitignore, so
  # a pattern that stops matching fails here.
  local scratch name
  scratch="$(make_scratch)"
  cp "${GITIGNORE}" "${scratch}/.gitignore"
  run git -C "${scratch}" init -q
  [ "${status}" -eq 0 ]
  for name in .env .env.local .env.production .env.test .env.override; do
    : >"${scratch}/${name}"
    if ! git -C "${scratch}" check-ignore -q "${name}"; then
      echo "${name} is not ignored: a populated dotenv can be committed" >&2
      return 1
    fi
  done
  for name in .env.example .env.sample .env.template .env.dist .env.defaults \
    .env.local.example .env.dev.sample; do
    : >"${scratch}/${name}"
    if git -C "${scratch}" check-ignore -q "${name}"; then
      echo "${name} is ignored: an agent cannot ship an updated key list" >&2
      return 1
    fi
  done
}

@test "permission: the operator docs name a cleanup the deny does not block" {
  # Bash(rm -rf *) is a prefix glob, so the benign per-path cleanup an agent reaches
  # for first is denied alongside the destruction it is there to stop. Measured over
  # 271 workspace sessions: 86 recorded at least one denied tool call and 56 attempted
  # an rm -rf, with 55 sessions in both sets. The two counts are independent, since no
  # event field carries command text, so an attempt is not a denial. The seeded agent
  # prompt carried the way out from the start; no operator page did, so the person
  # reading the docs met the guard and never the alternative. The pair stays together.
  local doc="${REPO_ROOT}/docs/grok-build-and-agents.md"
  [[ -f "${doc}" ]] || skip "the CLI doc is not reachable from ${REPO_ROOT}"

  assert_contains_file "the doc still documents the rm guard it is answering for" \
    "${doc}" 'Bash\(rm -rf \*\)'
  assert_contains_file "the doc names a cleanup the deny leaves alone" \
    "${doc}" 'find <dir> -type f -delete'
}

@test "permission: the self-teardown family is denied in both twins" {
  # The Bash tool runs inside the workspace's own tmux session, so a command that
  # closes "stray" sessions or kills "stray" processes ends the agent's own run along
  # with them: the tab dies reporting exit code 1, the tool call never returns, and no
  # agent is left to finish the task. That is a failure an operator hit in a workspace,
  # so the verbs are denied rather than only discouraged. Each entry earns its place:
  # tmux's own session verbs, the process killers aimed at what the agent runs on, and
  # the shell forms that signal a whole process group. Pinned entry by entry because
  # the glob spelling is the guard: a rewrite to a blanket form would clear a test
  # that only counted entries, and would take the second list below with it.
  local -a teardown=(
    '"Bash(*kill-server*)"'
    '"Bash(*kill-session*)"'
    '"Bash(*kill-window*)"'
    '"Bash(*kill-pane*)"'
    '"Bash(*restart-server*)"'
    '"Bash(*pkill*tmux*)"'
    '"Bash(*killall*tmux*)"'
    '"Bash(*pkill*code-server*)"'
    '"Bash(*killall*code-server*)"'
    '"Bash(*pkill*node*)"'
    '"Bash(*killall*node*)"'
    '"Bash(*pkill*grok*)"'
    '"Bash(*killall*grok*)"'
    '"Bash(*pkill*bash*)"'
    '"Bash(*killall*bash*)"'
    '"Bash(*pkill -u *)"'
    '"Bash(*pkill -U *)"'
    '"Bash(*pkill -P *)"'
    '"Bash(*kill 0*)"'
    '"Bash(*kill -- -*)"'
    '"Bash(*kill -1 -1*)"'
    '"Bash(*kill -9 -1*)"'
  )
  # The blanket forms would take the agent's own process hygiene with them. A bracketed
  # sweep is a pattern the seed text teaches, and `kill -0 <pid>` is how a script asks
  # whether a pid is alive. Both stay reachable, so the deny stays a fence around the
  # session rather than around process work in general.
  local -a stays_open=(
    '"Bash(*pkill*)"'
    '"Bash(*kill*)"'
    '"Bash(*killall*)"'
    '"Bash(*kill -0 *)"'
  )
  local tpl item deny_block
  for tpl in "${REPO_ROOT}/templates/workspace/grok-config.toml.tftpl" \
    "${REPO_ROOT}/templates/devcontainer/grok-config.toml.tftpl"; do
    [[ -f "${tpl}" ]] || skip "config template not reachable from ${REPO_ROOT}"
    deny_block="$(awk '/^deny = \[$/{f=1} f{print; if ($0 == "]") exit}' "${tpl}")"
    [[ -n "${deny_block}" ]] || {
      echo "${tpl}: no deny table" >&2
      return 1
    }
    for item in "${teardown[@]}"; do
      [[ "${deny_block}" == *"${item}"* ]] || {
        echo "${tpl} does not deny ${item}" >&2
        return 1
      }
    done
    for item in "${stays_open[@]}"; do
      if [[ "${deny_block}" == *"${item}"* ]]; then
        echo "${tpl} denies ${item}: the agent loses its own process hygiene" >&2
        return 1
      fi
    done
  done
}

@test "permission: the docs name what an agent uses instead of a sweep" {
  # The same pairing the rm guard is pinned on: an agent that meets the deny mid-task
  # has to be handed the alternative in the same breath, or it reads a refusal as a
  # missing grant and goes hunting for a workaround. The troubleshooting page carries
  # the editor's own wording because that string is what gets pasted into a search.
  local doc="${REPO_ROOT}/docs/grok-build-and-agents.md"
  local ts="${REPO_ROOT}/docs/troubleshooting.md"
  [[ -f "${doc}" ]] || skip "the CLI doc is not reachable from ${REPO_ROOT}"
  [[ -f "${ts}" ]] || skip "the troubleshooting page is not reachable from ${REPO_ROOT}"

  assert_contains_file "the doc names the tool that stops one process it started" \
    "${doc}" 'kill_command_or_subagent'
  assert_contains_file "the doc still names the denied family it is answering for" \
    "${doc}" 'tmux kill-server'
  assert_contains_file "the troubleshooting page carries the editor symptom verbatim" \
    "${ts}" 'terminated with exit code: 1'
  assert_contains_file "the troubleshooting page names the profile that skips tmux" \
    "${ts}" 'bash.*profile'
}

# guard_block <startup-template> <warn-text> - the three lines of the
# duplicate-table guard: the if that counts the headers, the boot_warn it
# guards, and the closing fi. Located by the warn's own text, so a comment added
# above the guard moves the block with it instead of off it.
guard_block() {
  awk -v want="${2}" '
    { lines[NR] = $0; if (index($0, want)) hit = NR }
    END {
      if (!hit) exit 1
      for (i = hit - 1; i <= hit + 1; i++) if (lines[i] != "") print lines[i]
    }' "${1}"
}

@test "notifications: both twins name a duplicate [ui.notifications] table instead of shipping it" {
  # grok_config_extra is appended verbatim at the foot of the config, so an operator
  # who used that create-form parameter for notifications now lands a second
  # [ui.notifications] after the seed's own: invalid TOML the boot used to write
  # behind a green ok: line. Pin the guard's text, its place immediately above that
  # ok, its parity between the twins, and its behaviour - one table stays silent,
  # two warn.
  local st guard count_re ws_guard dc_guard n_ok n_fi
  guard='boot_warn "config.toml defines [ui.notifications] twice - invalid TOML; grok_config_extra appends after the seed'
  # The count has to read a header the way the TOML parser does: an appended
  # table that arrives indented, or with its brackets spaced, is still a second
  # declaration, and a narrower pattern ships the invalid file behind the ok.
  count_re='^[[:space:]]*\[[[:space:]]*ui\.notifications[[:space:]]*\]'
  for st in "${WS_STARTUP}" "${DC_STARTUP}"; do
    [[ -f "${st}" ]] || skip "startup template not reachable from ${REPO_ROOT}"
    grep -qF "${guard}" "${st}" || {
      echo "${st}: a duplicated [ui.notifications] still ships behind the ok: line" >&2
      return 1
    }
    grep -qF -- "grep -c '${count_re}'" "${st}" || {
      echo "${st}: the guard counts headers with a pattern narrower than the parser" >&2
      return 1
    }
    n_ok="$(grep -nF -m1 'boot_ok "config.toml re-materialized with the stack markers"' "${st}" | cut -d: -f1)"
    n_fi="$(awk -v want="${guard}" 'index($0, want){hit = NR} hit && NR > hit && $0 == "  fi" {print NR; exit}' "${st}")"
    [[ -n "${n_ok}" && -n "${n_fi}" ]] || {
      echo "${st}: neither the re-materialize ok line nor a closed guard" >&2
      return 1
    }
    [ "$((n_ok - n_fi))" -eq 1 ] || {
      echo "${st}: the guard closes $((n_ok - n_fi)) lines above the ok it answers for" >&2
      return 1
    }
  done

  # Independent payload copies, so parity is byte-for-byte on the whole block:
  # the counting if, the warn it guards, and the fi. Lifted by the warn's own text
  # rather than by a pattern, so the block stays the block if it gains a comment.
  ws_guard="$(guard_block "${WS_STARTUP}" "${guard}")"
  dc_guard="$(guard_block "${DC_STARTUP}" "${guard}")"
  [[ -n "${ws_guard}" ]] || { echo "${WS_STARTUP}: no duplicate-table guard to compare" >&2; return 1; }
  if [ "${ws_guard}" != "${dc_guard}" ]; then
    printf 'drift: the duplicate [ui.notifications] guard differs between the twins\n%s\n' \
      "$(diff <(printf '%s\n' "${ws_guard}") <(printf '%s\n' "${dc_guard}"))" >&2
    return 1
  fi

  # Drive the guard rather than read it: one header prints nothing, two name the file.
  local cfg stub body
  cfg="$(make_scratch)"
  mkdir -p "${cfg}/.grok"
  stub='boot_warn() { printf "warning: %s\n" "$*"; }'
  body="${stub}"$'\n'"${ws_guard}"
  printf '[ui]\ntheme = "x"\n\n[ui.notifications]\nmethod = "bel"\n' >"${cfg}/.grok/config.toml"
  run env HOME="${cfg}" bash -c "${body}"
  [ "${status}" -eq 0 ] || {
    echo "the guard exited ${status} over a single table: ${output}" >&2
    return 1
  }
  [[ -z "${output}" ]] || {
    echo "the guard warned over a single [ui.notifications]: ${output}" >&2
    return 1
  }

  printf '[ui]\n\n[ui.notifications]\nmethod = "bel"\n\n[ui.notifications]\ncondition = "always"\n' \
    >"${cfg}/.grok/config.toml"
  run env HOME="${cfg}" bash -c "${body}"
  [[ "${output}" == *"defines [ui.notifications] twice"* ]] || {
    echo "a duplicated [ui.notifications] produced no warning: ${output}" >&2
    return 1
  }

  # The spelling an operator's appended block really arrives with: indented, with
  # its brackets spaced. tomllib reads that as a second declaration of the same
  # table, so silence here is the boot shipping invalid TOML behind the ok:.
  printf '[ui]\n\n[ui.notifications]\nmethod = "bel"\n\n  [ ui.notifications ]\ncondition = "always"\n' \
    >"${cfg}/.grok/config.toml"
  run env HOME="${cfg}" bash -c "${body}"
  [[ "${output}" == *"defines [ui.notifications] twice"* ]] || {
    echo "an indented [ui.notifications] duplicate produced no warning: ${output}" >&2
    return 1
  }
}
