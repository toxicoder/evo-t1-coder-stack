#!/usr/bin/env bats
# shellcheck shell=bash
#
# ## push-template.bats — hermetic coverage for scripts/push-template.sh
#
# Hermetic by construction: docker, timeout, curl, psql and coder resolve to the
# tests/bats/tool_stubs/ copies (use_stubs), and every run happens inside a
# throwaway root built by fake_root (its own .env, its own template tree), so
# neither the checkout's real .env nor a live compose stack is consulted. The
# docker stub's `exec` passthrough (STUB_DOCKER_EXEC_RUN=1, the default)
# drives the whole CLI chain: the exec'd `coder` resolves through the same
# shadowed PATH, so the push, the versions list and the description edit all
# answer from the coder stub. STUB_DOCKER_EXEC_RUN=0 with STUB_DOCKER_EXEC_RC and
# STUB_DOCKER_EXEC_OUT is the "the daemon answered, and it said No" case.
#
# Seeding psql: tool_stubs/psql prints a fixed body, and this script only walks
# off the token mint when that body equals the api_keys id it just minted
# (random per run), so the chain cases swap in
# fixtures/push-template/psql-token — a psql that echoes the id back out of the
# statement, the way `returning id` answers on a real server.
#
# Usage: bazelisk test //tests:bats_push_template_test   (from any cwd)
#
# Safety: stub only. Nothing here needs a daemon, a database or a network.

bats_require_minimum_version 1.5.0

# shellcheck source=/dev/null
load 'test_helper'

REPO_ROOT=""
ACTIVE_ID="d162f0a4-1111-4444-8888-121212121212"

setup() {
  REPO_ROOT="$(bats_canonical_repo_root)" || skip "cannot locate the repo root (no docker-compose.yml marker)"
  export STUB_LOG="${BATS_TEST_TMPDIR}/stub-logs"
  mkdir -p "${STUB_LOG}"
  use_stubs docker timeout curl psql coder
  # bazelisk run exports BUILD_WORKSPACE_DIRECTORY; a leaked value would make
  # fake_root resolve the real checkout instead of the throwaway tree.
  unset BUILD_WORKSPACE_DIRECTORY GITHUB_WORKSPACE REPO_ROOT || true
  REPO_ROOT="$(bats_canonical_repo_root)"
}

# The payload files every template's main.tf reads from the staged copy;
# template_push_one names exactly these.
COMMON_PAYLOADS=(
  GROK_BUILD_AGENTS.md
  vscode-alt.svg
  notes-setup.sh
  tmux.conf
  grok-build-terminal.sh
  vscode-terminal-tmux.sh
  grok-build-delegation.SKILL.md
  ez-learn.SKILL.md
  ez-skillify.SKILL.md
  ez-create-skill.SKILL.md
  ez-bazel-first.SKILL.md
  ez-bazel-first.owned_files_check.py
  ez-bazel-first.glob_budget.py
  ez-strong-types.SKILL.md
  ez-strong-types.type_baseline.py
  ez-trunk-based-repo.SKILL.md
  ez-micro-plan.SKILL.md
  ez-micro-plan.plan_check.py
  stack-repo-commands.SKILL.md
  reflect-and-evolve.SKILL.md
  reflect-and-evolve.session_signals.py
  reflect-and-evolve.checklist.md
  reflect-and-evolve-repo.SKILL.md
  reflect-and-evolve-repo.checklist.md
  trunk-refactor.SKILL.md
  noca-ops.SKILL.md
  explorer.AGENT.md
  architect.AGENT.md
  implementer.AGENT.md
  tester.AGENT.md
  reviewer.AGENT.md
  security-auditor.AGENT.md
  thorough-researcher.PERSONA.toml
  senior-implementer.PERSONA.toml
  skeptical-reviewer.PERSONA.toml
  feature-implementation.SKILL.md
  skeptical-review.SKILL.md
  security-audit.SKILL.md
  bug-hunt.SKILL.md
  documenter.SKILL.md
  documenter.AGENT.md
  performance-optimizer.SKILL.md
  debugger.SKILL.md
  migrator.SKILL.md
  ez-code-index.SKILL.md
  ez-code-index.code_index.py
  builder-verifier.SKILL.md
  parallel-lanes.SKILL.md
  best-of-n.SKILL.md
  council-of-models.SKILL.md
  team-of-reviewers.SKILL.md
  hooks.evo-t1-hooks.json
  hooks.deny-patterns.txt
  hooks.secret-guard.sh
  hooks.dangerous-command-guard.sh
  hooks.post-edit-format.sh
  hooks.selective-test-runner.sh
  coder-agents.md
  mcp-cache-proxy.json
  gh-token-refresh.sh.tftpl
  infisical-secrets.sh.tftpl
  agents-seed.sh.tftpl
  stack-skills.sh.tftpl
  reflect-seed.sh.tftpl
  reflect-sweeper-seed.sh.tftpl
  boot-log.lib.sh
  tz-setup.sh.tftpl
  tz.sh
  terminal-launchers.sh.tftpl
  stack-repo-skills.sh.tftpl
  ez-micro-plan-seed.sh.tftpl
  ez-micro-plan-check-seed.sh.tftpl
  trunk-refactor-seed.sh.tftpl
  noca-ops-seed.sh.tftpl
  stack-advisors.sh.tftpl
  stack-patterns.sh.tftpl
  stack-hooks.sh.tftpl
  stack-workflows.sh.tftpl
  debug-fix.workflow.js
  fleet-verify.workflow.js
  implement-reviewed.workflow.js
  open-bugs.workflow.js
  stack-fleet.sh.tftpl
)

# write_common_payloads <dir> — stub each required common/ file so a throwaway
# tree satisfies template_push_one's missing-payload guard.
write_common_payloads() {
  local dest="$1"
  mkdir -p "${dest}"
  printf '%s\n' '# Role' >"${dest}/GROK_BUILD_AGENTS.md"
  printf '%s\n' '<svg/>' >"${dest}/vscode-alt.svg"
  printf '%s\n' '# notes library' >"${dest}/notes-setup.sh"
  printf '%s\n' 'set -g mouse on' >"${dest}/tmux.conf"
  printf '%s\n' '#!/bin/bash' >"${dest}/grok-build-terminal.sh"
  printf '%s\n' '#!/bin/bash' >"${dest}/vscode-terminal-tmux.sh"
  printf '%s\n' '# skill' >"${dest}/grok-build-delegation.SKILL.md"
  printf '%s\n' '# skill' >"${dest}/ez-learn.SKILL.md"
  printf '%s\n' '# skill' >"${dest}/ez-skillify.SKILL.md"
  printf '%s\n' '# skill' >"${dest}/ez-create-skill.SKILL.md"
  printf '%s\n' '# skill' >"${dest}/ez-bazel-first.SKILL.md"
  printf '%s\n' 'pass' >"${dest}/ez-bazel-first.owned_files_check.py"
  printf '%s\n' 'pass' >"${dest}/ez-bazel-first.glob_budget.py"
  printf '%s\n' '# skill' >"${dest}/ez-strong-types.SKILL.md"
  printf '%s\n' 'pass' >"${dest}/ez-strong-types.type_baseline.py"
  printf '%s\n' '# skill' >"${dest}/ez-trunk-based-repo.SKILL.md"
  printf '%s\n' '# skill' >"${dest}/ez-micro-plan.SKILL.md"
  printf '%s\n' 'pass' >"${dest}/ez-micro-plan.plan_check.py"
  printf '%s\n' 'recipes' >"${dest}/stack-repo-commands.SKILL.md"
  printf '%s\n' '# skill' >"${dest}/reflect-and-evolve.SKILL.md"
  printf '%s\n' 'pass' >"${dest}/reflect-and-evolve.session_signals.py"
  printf '%s\n' '# checklist' >"${dest}/reflect-and-evolve.checklist.md"
  printf '%s\n' '# skill' >"${dest}/reflect-and-evolve-repo.SKILL.md"
  printf '%s\n' '# checklist' >"${dest}/reflect-and-evolve-repo.checklist.md"
  printf '%s\n' '# skill' >"${dest}/trunk-refactor.SKILL.md"
  printf '%s\n' '# skill' >"${dest}/noca-ops.SKILL.md"
  printf '%s\n' '# agent' >"${dest}/explorer.AGENT.md"
  printf '%s\n' '# agent' >"${dest}/architect.AGENT.md"
  printf '%s\n' '# agent' >"${dest}/implementer.AGENT.md"
  printf '%s\n' '# agent' >"${dest}/tester.AGENT.md"
  printf '%s\n' '# agent' >"${dest}/reviewer.AGENT.md"
  printf '%s\n' '# agent' >"${dest}/security-auditor.AGENT.md"
  printf '%s\n' '# persona' >"${dest}/thorough-researcher.PERSONA.toml"
  printf '%s\n' '# persona' >"${dest}/senior-implementer.PERSONA.toml"
  printf '%s\n' '# persona' >"${dest}/skeptical-reviewer.PERSONA.toml"
  printf '%s\n' '# skill' >"${dest}/feature-implementation.SKILL.md"
  printf '%s\n' '# skill' >"${dest}/skeptical-review.SKILL.md"
  printf '%s\n' '# skill' >"${dest}/security-audit.SKILL.md"
  printf '%s\n' '# skill' >"${dest}/bug-hunt.SKILL.md"
  printf '%s\n' '# skill' >"${dest}/documenter.SKILL.md"
  printf '%s\n' '# agent' >"${dest}/documenter.AGENT.md"
  printf '%s\n' '# skill' >"${dest}/performance-optimizer.SKILL.md"
  printf '%s\n' '# skill' >"${dest}/debugger.SKILL.md"
  printf '%s\n' '# skill' >"${dest}/migrator.SKILL.md"
  printf '%s\n' '# skill' >"${dest}/ez-code-index.SKILL.md"
  printf '%s\n' 'pass' >"${dest}/ez-code-index.code_index.py"
  printf '%s\n' '# skill' >"${dest}/builder-verifier.SKILL.md"
  printf '%s\n' '# skill' >"${dest}/parallel-lanes.SKILL.md"
  printf '%s\n' '# skill' >"${dest}/best-of-n.SKILL.md"
  printf '%s\n' '# skill' >"${dest}/council-of-models.SKILL.md"
  printf '%s\n' '# skill' >"${dest}/team-of-reviewers.SKILL.md"
  printf '%s\n' '{}' >"${dest}/hooks.evo-t1-hooks.json"
  printf '%s\n' '# deny list' >"${dest}/hooks.deny-patterns.txt"
  printf '%s\n' '#!/bin/sh' >"${dest}/hooks.secret-guard.sh"
  printf '%s\n' '#!/bin/sh' >"${dest}/hooks.dangerous-command-guard.sh"
  printf '%s\n' '#!/bin/sh' >"${dest}/hooks.post-edit-format.sh"
  printf '%s\n' '#!/bin/sh' >"${dest}/hooks.selective-test-runner.sh"
  printf '%s\n' '# agents' >"${dest}/coder-agents.md"
  printf '%s\n' '{}' >"${dest}/mcp-cache-proxy.json"
  printf '%s\n' '#!/bin/bash' >"${dest}/gh-token-refresh.sh.tftpl"
  printf '%s\n' '#!/bin/bash' >"${dest}/infisical-secrets.sh.tftpl"
  printf '%s\n' '#!/bin/bash' >"${dest}/agents-seed.sh.tftpl"
  printf '%s\n' '#!/bin/bash' >"${dest}/stack-skills.sh.tftpl"
  printf '%s\n' '#!/bin/bash' >"${dest}/reflect-seed.sh.tftpl"
  printf '%s\n' '#!/bin/bash' >"${dest}/reflect-sweeper-seed.sh.tftpl"
  printf '%s\n' '#!/bin/sh' >"${dest}/boot-log.lib.sh"
  printf '%s\n' '#!/bin/bash' >"${dest}/tz-setup.sh.tftpl"
  printf '%s\n' '#!/bin/sh' >"${dest}/tz.sh"
  printf '%s\n' '#!/bin/sh' >"${dest}/terminal-launchers.sh.tftpl"
  printf '%s\n' '#!/bin/bash' >"${dest}/stack-repo-skills.sh.tftpl"
  printf '%s\n' '#!/bin/bash' >"${dest}/ez-micro-plan-seed.sh.tftpl"
  printf '%s\n' '#!/bin/bash' >"${dest}/ez-micro-plan-check-seed.sh.tftpl"
  printf '%s\n' '#!/bin/bash' >"${dest}/trunk-refactor-seed.sh.tftpl"
  printf '%s\n' '#!/bin/bash' >"${dest}/noca-ops-seed.sh.tftpl"
  printf '%s\n' '#!/bin/bash' >"${dest}/stack-advisors.sh.tftpl"
  printf '%s\n' '#!/bin/bash' >"${dest}/stack-patterns.sh.tftpl"
  printf '%s\n' '#!/bin/bash' >"${dest}/stack-hooks.sh.tftpl"
  printf '%s\n' '#!/bin/bash' >"${dest}/stack-workflows.sh.tftpl"
  printf '%s\n' '// workflow' >"${dest}/debug-fix.workflow.js"
  printf '%s\n' '// workflow' >"${dest}/fleet-verify.workflow.js"
  printf '%s\n' '// workflow' >"${dest}/implement-reviewed.workflow.js"
  printf '%s\n' '// workflow' >"${dest}/open-bugs.workflow.js"
  printf '%s\n' '#!/bin/bash' >"${dest}/stack-fleet.sh.tftpl"
}

# fake_root <script> [env-line...] — print a throwaway repo root holding the
# script under test, scripts/lib/ (the seams it sources after its own repo-root
# cd), a private .env, and the template tree: both template dirs plus their
# sibling common/ dir with the seed payloads every push stages. main.tf has to
# exist in a dir for that template to be selectable, the lockfile keeps the
# "missing lockfile" note out of the way unless a test wants it, and the
# common/ files have to exist because template_push_one refuses to push
# without each of them.
fake_root() {
  local root="${BATS_TEST_TMPDIR?}/root" script="${1}"
  shift
  mkdir -p "${root}/scripts/lib" "${root}/templates/workspace" "${root}/templates/devcontainer"
  mkdir -p "${root}/templates/common"
  : >"${root}/docker-compose.yml"
  if [ "$#" -gt 0 ]; then
    printf '%s\n' "$@" >"${root}/.env"
  else
    : >"${root}/.env"
  fi
  printf '%s\n' 'resource "coder_workspace_preset" "x" {' '  name = "x"' '  description = "short"' \
    >"${root}/templates/workspace/main.tf"
  printf '%s\n' 'resource "coder_workspace_preset" "y" {' '  name = "y"' '  description = "short"' \
    >"${root}/templates/devcontainer/main.tf"
  : >"${root}/templates/workspace/.terraform.lock.hcl"
  : >"${root}/templates/devcontainer/.terraform.lock.hcl"
  write_common_payloads "${root}/templates/common"
  cp "${REPO_ROOT}/scripts/${script}" "${root}/scripts/"
  cp "${REPO_ROOT}/scripts/lib/"*.sh "${root}/scripts/lib/"
  cp "${REPO_ROOT}/scripts/lib/"*.awk "${root}/scripts/lib/"
  printf '%s' "${root}"
}

# psql_token_variant — swap the copied psql stub for the fixture that answers the
# api_keys INSERT with its `returning id` value, so the run reaches the push.
psql_token_variant() {
  cp "${BATS_TEST_DIRNAME?}/fixtures/push-template/psql-token" "${BATS_TEST_TMPDIR?}/bin/psql"
  chmod 755 "${BATS_TEST_TMPDIR?}/bin/psql"
}

# running_stack — answer the daemon-wide `docker ps` probe with both services
# (the "service|container" shape stack_ps prints), let the buildinfo probe answer
# (empty body, rc 0) and pretend the dev image exists, so a failing
# `docker image inspect` does not add its note to every expected output.
running_stack() {
  export STUB_COMPOSE_PS=$'db|stack-db-1\ncoder|stack-coder-1'
  export STUB_COMPOSE_PS_RC=0
  export STUB_CURL_RC=0
  export STUB_DOCKER_INSPECT=1
}

# versions_answer <file> — feed the coder stub the table that `templates versions
# list --column id --column active` prints. The header row repeats the word
# ACTIVE, which is why the second row has to be spelled out too.
versions_answer() {
  printf '%s\n' 'ID                                    ACTIVE' "${ACTIVE_ID} Active" >"${1}"
  export STUB_CODER_OUT="${1}"
}

# logs_absent <regex> [log-file...] - fail unless no argv log line matches.
# A bare `! grep` cannot fail a bats test, so the negation lives in the helper.
logs_absent() {
  local pattern="$1"
  shift
  local f scanned=0
  for f in "$@"; do
    [ -e "${f}" ] || continue
    scanned=1
    if grep -qE -- "${pattern}" "${f}"; then
      printf 'leak: %s matches /%s/\n' "${f}" "${pattern}" >&2
      return 1
    fi
  done
  [ "${scanned}" -eq 1 ]
}

@test "push-template: skips when no service is running (empty daemon ps body)" {
  root="$(fake_root push-template.sh)"
  export STUB_COMPOSE_PS=''
  run --separate-stderr bash "${root}/scripts/push-template.sh"
  [ "${status}" -eq 0 ]
  [ "${output}" = "skipped: the coder service is not running yet (start the stack with: bazelisk run //scripts:prod-stack -- up)" ]
  [ "$(stub_log_count psql)" -eq 0 ]
}

@test "push-template: skips on a failed daemon ps probe (docker access, exit 22)" {
  root="$(fake_root push-template.sh)"
  export STUB_COMPOSE_PS='coder'
  export STUB_COMPOSE_PS_RC=22
  run --separate-stderr bash "${root}/scripts/push-template.sh"
  [ "${status}" -eq 0 ]
  [ "${lines[0]}" = "skipped: could not query the stack (coder) — this script needs docker access; run it with sudo, or add your user to the docker group" ]
  [ "$(stub_log_count psql)" -eq 0 ]
}

@test "push-template: skips when only coder runs (no db means no push token)" {
  root="$(fake_root push-template.sh)"
  export STUB_COMPOSE_PS='coder|stack-coder-1'
  run --separate-stderr bash "${root}/scripts/push-template.sh"
  [ "${status}" -eq 0 ]
  [ "${output}" = "skipped: the db service is not running, so no push token can be minted (start the stack with: bazelisk run //scripts:prod-stack -- up)" ]
}

@test "push-template: an unanswered buildinfo probe is a hard failure (curl 22)" {
  root="$(fake_root push-template.sh)"
  running_stack
  export STUB_CURL_RC=22
  run --separate-stderr bash "${root}/scripts/push-template.sh"
  [ "${status}" -eq 1 ]
  # shellcheck disable=SC2154 # $stderr is set by `run --separate-stderr`
  [[ ${stderr} == "error: the Coder API at http://127.0.0.1:3000 is not answering inside the coder container ()"* ]]
  [ "$(stub_log_last timeout)" = "timeout -k 2 20 docker exec -i stack-coder-1 curl -fsS -m 5 http://127.0.0.1:3000/api/v2/buildinfo" ]
  [ "$(stub_log_last docker)" = "docker exec -i stack-coder-1 curl -fsS -m 5 http://127.0.0.1:3000/api/v2/buildinfo" ]
  [ "$(stub_log_last curl)" = "curl -fsS -m 5 http://127.0.0.1:3000/api/v2/buildinfo" ]
}

@test "push-template: an unknown name is a user error and lists the known ones" {
  root="$(fake_root push-template.sh)"
  running_stack
  run --separate-stderr bash "${root}/scripts/push-template.sh" nope
  [ "${status}" -eq 1 ]
  [ "${stderr}" = "error: unknown template 'nope' (known: workspace, devcontainer)" ]
  # Names are validated before anything touches docker.
  [ "$(stub_log_count docker)" -eq 0 ]
}

@test "push-template: --dry-run is not a flag here (arguments are names)" {
  root="$(fake_root push-template.sh)"
  running_stack
  run --separate-stderr bash "${root}/scripts/push-template.sh" --dry-run
  [ "${status}" -eq 1 ]
  [ "${stderr}" = "error: unknown template '--dry-run' (known: workspace, devcontainer)" ]
}

@test "push-template: a missing main.tf stops the run (never a silent skip)" {
  root="$(fake_root push-template.sh)"
  running_stack
  psql_token_variant
  rm -f "${root}/templates/workspace/main.tf" "${root}/templates/devcontainer/main.tf"
  run --separate-stderr bash "${root}/scripts/push-template.sh"
  [ "${status}" -eq 1 ]
  [ "${stderr}" = "error: templates/workspace/main.tf not found (run this from the repo root)" ]
}

@test "push-template: a tree without the seed payload pushes nothing" {
  # Same never-a-silent-skip rule one level deeper: the seed payload is not
  # read by the CLI but by the server AFTER the push, so a tree that loses
  # templates/common/GROK_BUILD_AGENTS.md must fail locally instead of
  # shipping a copy whose Terraform apply dies on the missing file().
  root="$(fake_root push-template.sh)"
  running_stack
  psql_token_variant
  versions_answer "${BATS_TEST_TMPDIR}/versions.txt"
  rm -f "${root}/templates/common/GROK_BUILD_AGENTS.md"
  run --separate-stderr bash "${root}/scripts/push-template.sh"
  [ "${status}" -eq 1 ]
  [[ ${stderr} == *"GROK_BUILD_AGENTS.md is missing"* ]]
  [[ ${stderr} == *"2 of 2 template(s) did not reach an active version"* ]]
  logs_absent 'templates push' "${STUB_LOG}/docker.log"
}

@test "push-template: a tree without the ez-learn skill payload pushes nothing" {
  # Same never-a-silent-skip rule for the /ez-learn payload: main.tf reads it with
  # ez_learn_skill = chomp(file(...)), so a tree that lost
  # templates/common/ez-learn.SKILL.md has to fail locally by name rather than
  # ship a copy whose apply dies on the missing file().
  root="$(fake_root push-template.sh)"
  running_stack
  psql_token_variant
  versions_answer "${BATS_TEST_TMPDIR}/versions.txt"
  rm -f "${root}/templates/common/ez-learn.SKILL.md"
  run --separate-stderr bash "${root}/scripts/push-template.sh"
  [ "${status}" -eq 1 ]
  [[ ${stderr} == *"ez-learn.SKILL.md is missing"* ]]
  [[ ${stderr} == *"2 of 2 template(s) did not reach an active version"* ]]
  logs_absent 'templates push' "${STUB_LOG}/docker.log"
}

@test "push-template: a too-large vscode-alt.svg fails before templates push" {
  # Coder v2.39 stores workspace_apps.icon as varchar(256). A 5 KB SVG used
  # to survive every local check and die inside the provisioner with
  # pq: value too long. The guard has to fire before the CLI runs.
  root="$(fake_root push-template.sh)"
  running_stack
  psql_token_variant
  versions_answer "${BATS_TEST_TMPDIR}/versions.txt"
  printf 'x%.0s' {1..200} >"${root}/templates/common/vscode-alt.svg"
  run --separate-stderr bash "${root}/scripts/push-template.sh"
  [ "${status}" -eq 1 ]
  [[ ${stderr} == *"varchar(256)"* ]]
  logs_absent 'templates push' "${STUB_LOG}/docker.log"
}

@test "push-template: a missing lockfile is a note, and the push still happens" {
  root="$(fake_root push-template.sh)"
  running_stack
  psql_token_variant
  versions_answer "${BATS_TEST_TMPDIR}/versions.txt"
  rm -f "${root}/templates/workspace/.terraform.lock.hcl"
  run --separate-stderr bash "${root}/scripts/push-template.sh" workspace
  [ "${status}" -eq 0 ]
  [[ ${output} == *"note: templates/workspace/.terraform.lock.hcl is missing — regenerate it with:"* ]]
  [[ ${output} == *"      terraform -chdir=templates/workspace init -backend=false"* ]]
  [[ ${output} == *"template workspace pushed; active version ${ACTIVE_ID}"* ]]
}

@test "push-template: the full chain reaches an ACTIVE version for both templates" {
  root="$(fake_root push-template.sh)"
  running_stack
  psql_token_variant
  versions_answer "${BATS_TEST_TMPDIR}/versions.txt"
  run --separate-stderr bash "${root}/scripts/push-template.sh"
  [ "${status}" -eq 0 ]
  [[ ${output} == *"template workspace pushed; active version ${ACTIVE_ID}"* ]]
  [[ ${output} == *"template devcontainer pushed; active version ${ACTIVE_ID}"* ]]
  [[ ${output} == *"template workspace: description set (chat-agent routing hint)"* ]]
  [[ ${output} == *"autostop default set to disabled"* ]]
  [[ ${output} == *"litellm_key not passed (LITELLM_MASTER_KEY in .env is empty or still the sample placeholder)"* ]]
  # Every CLI line the seams build, with the token kept out of argv: the
  # passthrough resolves `coder` to the stub, so argv is the whole proof.
  grep -Fq -- 'coder templates push workspace --directory - --yes --var image=evo-t1-dev:latest' "${STUB_LOG}/docker.log"
  grep -Fq -- '--var github_auth_id=github' "${STUB_LOG}/docker.log"
  [[ ${output} == *"github_auth_id=github"* ]]
  grep -Fq -- 'coder templates versions list workspace --column id --column active' "${STUB_LOG}/docker.log"
  grep -Fq -- 'coder templates edit workspace --description' "${STUB_LOG}/docker.log"
  # Autostop is pinned off on both templates, so a new workspace starts with no deadline.
  grep -Fq -- 'coder templates edit workspace --default-ttl 0 --activity-bump 0' "${STUB_LOG}/docker.log"
  grep -Fq -- 'coder templates edit devcontainer --default-ttl 0 --activity-bump 0' "${STUB_LOG}/docker.log"
  grep -Fq -- 'coder whoami' "${STUB_LOG}/docker.log"
  grep -Fq -- '-e CODER_SESSION_TOKEN' "${STUB_LOG}/docker.log"
  logs_absent 'CODER_SESSION_TOKEN=|[0-9a-f]{10}-[0-9a-f]{22}' "${STUB_LOG}"/*.log
  # The whole chain addresses the daemon directly: not one call may resolve a
  # compose project from the cwd (the class of bug this shape exists to kill).
  logs_absent 'docker compose' "${STUB_LOG}/docker.log"
}

@test "push-template: an image already in the host store is never pulled" {
  root="$(fake_root push-template.sh)"
  running_stack
  psql_token_variant
  versions_answer "${BATS_TEST_TMPDIR}/versions.txt"
  run --separate-stderr bash "${root}/scripts/push-template.sh"
  [ "${status}" -eq 0 ]
  [[ ${output} == *"docker:29.10.2-dind is in the host store (present)"* ]]
  logs_absent 'docker pull' "${STUB_LOG}/docker.log"
}

@test "push-template: a dind pin missing from the host store is pulled before the push" {
  root="$(fake_root push-template.sh)"
  running_stack
  # Both fake main.tf hold no dind_image pin, so both read the helper's default
  # tag and the run arms that one ref once.
  unset STUB_DOCKER_INSPECT
  psql_token_variant
  versions_answer "${BATS_TEST_TMPDIR}/versions.txt"
  run --separate-stderr bash "${root}/scripts/push-template.sh"
  [ "${status}" -eq 0 ]
  [[ ${output} == *"docker:29.10.2-dind is in the host store (pulled)"* ]]
  grep -Fq -- 'docker pull docker:29.10.2-dind' "${STUB_LOG}/docker.log"
  # One ref two templates share is one pull, not one per template.
  [ "$(grep -cF -- 'docker pull docker:29.10.2-dind' "${STUB_LOG}/docker.log")" -eq 1 ]
  # Before the push, not after: the phase sits ahead of the token mint, so a slow
  # pull cannot spend a root-equivalent token on a network fetch.
  pull_line="$(grep -nF -- 'docker pull docker:29.10.2-dind' "${STUB_LOG}/docker.log" | cut -d: -f1)"
  push_line="$(grep -nF -- 'coder templates push workspace --directory - --yes' "${STUB_LOG}/docker.log" | cut -d: -f1)"
  [ -n "${pull_line}" ] && [ -n "${push_line}" ]
  [ "${pull_line}" -lt "${push_line}" ]
}

@test "push-template: the preflight arms the tag each template's main.tf pins" {
  root="$(fake_root push-template.sh)"
  running_stack
  # Two templates, two different pins: the run reads each main.tf through
  # dind_image_ref instead of the helper's fallback, and arms one ref apiece.
  printf '  dind_image = "docker:9.9.9-dind"\n' >>"${root}/templates/workspace/main.tf"
  printf '  dind_image = "docker:8.8.8-dind"\n' >>"${root}/templates/devcontainer/main.tf"
  unset STUB_DOCKER_INSPECT
  psql_token_variant
  versions_answer "${BATS_TEST_TMPDIR}/versions.txt"
  run --separate-stderr bash "${root}/scripts/push-template.sh"
  [ "${status}" -eq 0 ]
  grep -Fq -- 'docker pull docker:9.9.9-dind' "${STUB_LOG}/docker.log"
  grep -Fq -- 'docker pull docker:8.8.8-dind' "${STUB_LOG}/docker.log"
  [[ ${output} == *"docker:9.9.9-dind is in the host store (pulled)"* ]]
  [[ ${output} == *"docker:8.8.8-dind is in the host store (pulled)"* ]]
  # The fallback tag is not what either template pins, so it is not what gets pulled.
  logs_absent 'docker pull docker:29\.10\.2-dind' "${STUB_LOG}/docker.log"
}

@test "push-template: a dind image that cannot be pulled warns and still pushes" {
  root="$(fake_root push-template.sh)"
  running_stack
  # The inspect has to fail first (running_stack answers it with success) and the
  # pull has to fail after it, which is what STUB_DOCKER_RC decides.
  unset STUB_DOCKER_INSPECT
  export STUB_DOCKER_RC=1
  psql_token_variant
  versions_answer "${BATS_TEST_TMPDIR}/versions.txt"
  run --separate-stderr bash "${root}/scripts/push-template.sh"
  # Never fatal: the warning names every template pinning the ref, quotes the
  # plan-time error, gives the retry, and the pushes run anyway.
  [[ ${output} == *"warning: docker:29.10.2-dind is not in the host store and could not be pulled - the push of workspace, devcontainer can die at Terraform plan time with: Error: did not find docker image 'docker:29.10.2-dind'. Retry with: docker pull docker:29.10.2-dind"* ]]
  [ "${status}" -eq 0 ]
  [[ ${output} == *"template workspace pushed; active version ${ACTIVE_ID}"* ]]
  grep -Fq -- 'coder templates push workspace --directory - --yes' "${STUB_LOG}/docker.log"
}

@test "push-template: the guards measure the real twin with no ambient REPO_ROOT" {
  root="$(fake_root push-template.sh)"
  # The throwaway main.tf above has no templatefile() bodies, which is how the size
  # guard's templates/common branch went unexercised here while a real
  # `bazelisk run //scripts:push-template` aborted under the script's own
  # `set -euo pipefail` on a variable nothing in scripts/ ever sets - after Preflight
  # and Variables had already printed, so the failure looked like a template problem.
  # Copy in the twin production actually measures.
  cp "${REPO_ROOT}/templates/workspace/main.tf" "${root}/templates/workspace/"
  cp "${REPO_ROOT}"/templates/workspace/*.tftpl "${root}/templates/workspace/"
  running_stack
  psql_token_variant
  versions_answer "${BATS_TEST_TMPDIR}/versions.txt"
  run --separate-stderr bash "${root}/scripts/push-template.sh" workspace
  # shellcheck disable=SC2154 # $stderr is set by `run --separate-stderr`
  [[ ${stderr} != *"unbound variable"* ]] ||
    fail "a guard aborted on a variable the script never sets: ${stderr}"
  # Reaching the push line means all three guards, size guard included, said nothing.
  [[ ${output} == *"pushing templates/workspace as template workspace"* ]] ||
    fail "never reached the push phase: ${stderr}"
  [ "${status}" -eq 0 ] || fail "the run failed: ${stderr}"
  [[ ${output} == *"template workspace pushed; active version ${ACTIVE_ID}"* ]]
}

@test "push-template: coder.env CODER_EXTERNAL_AUTH_0_ID is forwarded as github_auth_id" {
  root="$(fake_root push-template.sh)"
  printf '%s\n' 'CODER_EXTERNAL_AUTH_0_ID=primary-github' 'CODER_EXTERNAL_AUTH_0_CLIENT_SECRET=s3cret' >"${root}/coder.env"
  running_stack
  psql_token_variant
  versions_answer "${BATS_TEST_TMPDIR}/versions.txt"
  run --separate-stderr bash "${root}/scripts/push-template.sh" workspace
  [ "${status}" -eq 0 ]
  [[ ${output} == *"github_auth_id=primary-github"* ]]
  [[ ${output} != *"s3cret"* ]]
  grep -Fq -- '--var github_auth_id=primary-github' "${STUB_LOG}/docker.log"
  logs_absent 's3cret' "${STUB_LOG}"/*.log
}

@test "push-template: an empty CODER_EXTERNAL_AUTH_0_ID still declares github" {
  root="$(fake_root push-template.sh)"
  printf '%s\n' 'CODER_EXTERNAL_AUTH_0_ID=' >"${root}/coder.env"
  running_stack
  psql_token_variant
  versions_answer "${BATS_TEST_TMPDIR}/versions.txt"
  run --separate-stderr bash "${root}/scripts/push-template.sh" workspace
  [ "${status}" -eq 0 ]
  grep -Fq -- '--var github_auth_id=github' "${STUB_LOG}/docker.log"
}

@test "push-template: a garbage CODER_EXTERNAL_AUTH_0_ID fails before templates push" {
  root="$(fake_root push-template.sh)"
  printf '%s\n' 'CODER_EXTERNAL_AUTH_0_ID=not a valid id' >"${root}/coder.env"
  running_stack
  psql_token_variant
  versions_answer "${BATS_TEST_TMPDIR}/versions.txt"
  run --separate-stderr bash "${root}/scripts/push-template.sh" workspace
  [ "${status}" -eq 1 ]
  [[ ${stderr} == *"not a Coder provider id"* ]]
  logs_absent 'templates push' "${STUB_LOG}/docker.log"
}

@test "push-template: no ACTIVE row counts both templates as failed (exit 1)" {
  root="$(fake_root push-template.sh)"
  running_stack
  psql_token_variant
  printf '%s\n' 'ID                                    ACTIVE' "${ACTIVE_ID}" >"${BATS_TEST_TMPDIR}/versions.txt"
  export STUB_CODER_OUT="${BATS_TEST_TMPDIR}/versions.txt"
  run --separate-stderr bash "${root}/scripts/push-template.sh"
  [ "${status}" -eq 1 ]
  [[ ${stderr} == *"error: pushed workspace but it has no active version"* ]]
  [[ ${stderr} == *"error: pushed devcontainer but it has no active version"* ]]
  [[ ${stderr} == *"2 of 2 template(s) did not reach an active version"* ]]
}

@test "push-template: a docker-exec that does not answer stops the whole run" {
  root="$(fake_root push-template.sh)"
  running_stack
  psql_token_variant
  export STUB_DOCKER_EXEC_RUN=0
  export STUB_DOCKER_EXEC_RC=1
  export STUB_DOCKER_EXEC_OUT='Cannot connect to the Docker daemon at unix:///var/run/docker.sock. Is the docker daemon running?'
  run --separate-stderr bash "${root}/scripts/push-template.sh"
  [ "${status}" -eq 1 ]
  # The stack probe answers (running_stack), so the first refused call is the
  # buildinfo exec: a daemon that will not answer the in-container calls reads
  # as an unreachable API — and nothing is pushed.
  [[ ${stderr} == *"Cannot connect to the Docker daemon at unix:///var/run/docker.sock"* ]]
  # shellcheck disable=SC2154 # $stderr is set by `run --separate-stderr`
  [[ ${stderr} == "error: the Coder API at http://127.0.0.1:3000 is not answering inside the coder container"* ]]
  [[ "$(stub_log docker)" == *"exec -i"* ]]
  logs_absent 'templates push' "${STUB_LOG}/docker.log"
  [ "$(stub_log_count psql)" -eq 0 ]
}

@test "push-template: a name filter pushes once, in TEMPLATES_DEFAULT order" {
  root="$(fake_root push-template.sh)"
  running_stack
  psql_token_variant
  versions_answer "${BATS_TEST_TMPDIR}/versions.txt"
  run --separate-stderr bash "${root}/scripts/push-template.sh" devcontainer workspace devcontainer
  [ "${status}" -eq 0 ]
  # Three names, two pushes, and workspace first despite being named second.
  [ "$(grep -Fc 'coder templates push' <<<"$(stub_log docker)")" -eq 2 ]
  [[ "$(grep -F 'coder templates push' <<<"$(stub_log docker)")" == *"templates push workspace --directory"*"templates push devcontainer"* ]]
  [[ ${output} == *"template workspace pushed; active version ${ACTIVE_ID}"* ]]
  [[ ${output} == *"template devcontainer pushed; active version ${ACTIVE_ID}"* ]]
}

@test "push-template: the placeholder LiteLLM key is not passed and never printed" {
  root="$(fake_root push-template.sh 'LITELLM_MASTER_KEY=change-me-litellm-zzz9')"
  running_stack
  psql_token_variant
  versions_answer "${BATS_TEST_TMPDIR}/versions.txt"
  run --separate-stderr bash "${root}/scripts/push-template.sh"
  if [ "${status}" -ne 0 ]; then
    printf 'status=%s\nstdout<<%s>>\nstderr<<%s>>\n' "${status}" "${output}" "${stderr}"
  fi
  [ "${status}" -eq 0 ]
  [[ ${output} == *"litellm_key not passed (LITELLM_MASTER_KEY in .env is empty or still the sample placeholder)"* ]]
  logs_absent 'change-me-litellm-zzz9' "${STUB_LOG}/docker.log"
  logs_absent 'change-me-litellm-zzz9' "${STUB_LOG}/coder.log"
}

@test "push-template: a real LiteLLM key travels as a --var and is never printed" {
  root="$(fake_root push-template.sh 'LITELLM_MASTER_KEY=sk-real-looking-0123456789abcdef')"
  running_stack
  psql_token_variant
  versions_answer "${BATS_TEST_TMPDIR}/versions.txt"
  run --separate-stderr bash "${root}/scripts/push-template.sh"
  [ "${status}" -eq 0 ]
  [[ ${output} == *"litellm_key passed from LITELLM_MASTER_KEY (value not shown)"* ]]
  [[ ${output} != *"sk-real-looking-0123456789abcdef"* ]]
  [[ ${stderr} != *"sk-real-looking-0123456789abcdef"* ]]
  # The key is a --var by design (visible in that one process's argv, inside the
  # container, for the length of the push). The session token never is.
  logs_absent 'CODER_SESSION_TOKEN=|[0-9a-f]{10}-[0-9a-f]{22}' "${STUB_LOG}"/*.log
  grep -Fq -- '-e CODER_SESSION_TOKEN' "${STUB_LOG}/docker.log"
}

@test "push-template: resolve_repo_root only accepts a directory holding docker-compose.yml" {
  load_shell_function "${REPO_ROOT}/scripts/push-template.sh" resolve_repo_root

  local nowhere="${BATS_TEST_TMPDIR}/nowhere"
  local proven="${BATS_TEST_TMPDIR}/proven"
  mkdir -p "${nowhere}" "${proven}/scripts"
  printf 'x\n' >"${proven}/docker-compose.yml"

  REPO_ROOT=""
  GITHUB_WORKSPACE=""
  BUILD_WORKSPACE_DIRECTORY=""
  SELF_DIR="${nowhere}"
  cd "${nowhere}"

  run --separate-stderr resolve_repo_root
  [ "${status}" -eq 5 ]
  [[ ${stderr} == *"unresolvable repo root"* ]]
  [[ ${stderr} == *"need docker-compose.yml"* ]]

  cd "${proven}"
  run --separate-stderr resolve_repo_root
  [ "${status}" -eq 0 ]
  [ "${output}" = "${proven}" ]

  cd "${nowhere}"
  REPO_ROOT="${proven}"
  run --separate-stderr resolve_repo_root
  [ "${status}" -eq 0 ]
  [ "${output}" = "${proven}" ]

  SELF_DIR="${proven}/scripts"
  REPO_ROOT=""
  cd "${nowhere}"
  run --separate-stderr resolve_repo_root
  [ "${status}" -eq 0 ]
  [ "${output}" = "${proven}/scripts/.." ]
}

@test "push-template: resolve_repo_root prefers the script tree over PWD" {
  # bazelisk test sets cwd to a runfiles tree that also has docker-compose.yml.
  # Whole-script tests launch bash /fake-root/scripts/push-template.sh from
  # there and must still resolve the fake root, not the harness cwd.
  load_shell_function "${REPO_ROOT}/scripts/push-template.sh" resolve_repo_root
  script_tree="$(make_scratch)/script-tree"
  harness_cwd="$(make_scratch)/harness-cwd"
  mkdir -p "${script_tree}/scripts" "${harness_cwd}"
  printf 'x\n' >"${script_tree}/docker-compose.yml"
  printf 'x\n' >"${harness_cwd}/docker-compose.yml"
  REPO_ROOT=""
  unset GITHUB_WORKSPACE
  BUILD_WORKSPACE_DIRECTORY=""
  SELF_DIR="${script_tree}/scripts"
  cd "${harness_cwd}"
  run --separate-stderr resolve_repo_root
  [ "${status}" -eq 0 ]
  [ "${output}" = "${script_tree}/scripts/.." ]
}

@test "push-template: resolve_repo_root prefers BUILD_WORKSPACE_DIRECTORY over PWD" {
  load_shell_function "${REPO_ROOT}/scripts/push-template.sh" resolve_repo_root
  workspace="$(make_scratch)/workspace"
  runfiles="$(make_scratch)/runfiles"
  mkdir -p "${workspace}" "${runfiles}/scripts"
  printf 'x\n' >"${workspace}/docker-compose.yml"
  printf 'x\n' >"${runfiles}/docker-compose.yml"
  REPO_ROOT=""
  unset GITHUB_WORKSPACE
  BUILD_WORKSPACE_DIRECTORY="${workspace}"
  cd "${runfiles}"
  SELF_DIR="${runfiles}/scripts"
  run --separate-stderr resolve_repo_root
  [ "${status}" -eq 0 ]
  [ "${output}" = "${workspace}" ]
}

@test "push-template: BUILD_WORKSPACE_DIRECTORY .env beats the script copy" {
  # bazelisk run launches the runfiles copy of the script; the live .env
  # lives in the checkout named by BUILD_WORKSPACE_DIRECTORY.
  root="$(fake_root push-template.sh 'LITELLM_MASTER_KEY=change-me-from-runfiles')"
  checkout="$(make_scratch)/checkout"
  mkdir -p "${checkout}/scripts/lib" "${checkout}/templates/workspace" \
    "${checkout}/templates/devcontainer" "${checkout}/templates/common"
  : >"${checkout}/docker-compose.yml"
  printf '%s\n' 'LITELLM_MASTER_KEY=sk-from-checkout-0123456789abcdef' >"${checkout}/.env"
  cp -R "${root}/templates/." "${checkout}/templates/"
  : >"${checkout}/templates/workspace/.terraform.lock.hcl"
  : >"${checkout}/templates/devcontainer/.terraform.lock.hcl"
  running_stack
  psql_token_variant
  versions_answer "${BATS_TEST_TMPDIR}/versions.txt"
  export BUILD_WORKSPACE_DIRECTORY="${checkout}"
  run --separate-stderr bash "${root}/scripts/push-template.sh"
  [ "${status}" -eq 0 ]
  [[ ${output} == *"litellm_key passed from LITELLM_MASTER_KEY (value not shown)"* ]]
  [[ ${output} != *"sk-from-checkout-0123456789abcdef"* ]]
  grep -Fq -- '--var litellm_key=sk-from-checkout-0123456789abcdef' "${STUB_LOG}/docker.log"
}

@test "push-template: SEARCH_MCP=false passes --var search_mcp=false for both templates" {
  root="$(fake_root push-template.sh 'SEARCH_MCP=false')"
  running_stack
  psql_token_variant
  versions_answer "${BATS_TEST_TMPDIR}/versions.txt"
  run --separate-stderr bash "${root}/scripts/push-template.sh"
  [ "${status}" -eq 0 ]
  [[ ${output} == *"search_mcp=false passed from SEARCH_MCP"* ]]
  grep -Fq -- '--var search_mcp=false' "${STUB_LOG}/docker.log"
  # One vars array serves both pushes, so the off switch cannot reach one template
  # only; the port still travels with it because searxng_url is always passed.
  [ "$(grep -cF -- '--var search_mcp=false' "${STUB_LOG}/docker.log")" -eq 2 ]
  grep -Fq -- '--var searxng_url=http://host.docker.internal:8181' "${STUB_LOG}/docker.log"
}

@test "push-template: SEARCH_MCP=true or unset passes no search_mcp var and keeps the default port" {
  # Default-ON polarity: the template declares search_mcp = true, so anything other
  # than an explicit false must push nothing at all.
  root="$(fake_root push-template.sh 'SEARCH_MCP=true')"
  running_stack
  psql_token_variant
  versions_answer "${BATS_TEST_TMPDIR}/versions.txt"
  run --separate-stderr bash "${root}/scripts/push-template.sh"
  [ "${status}" -eq 0 ]
  [[ ${output} != *"search_mcp"* ]]
  # A push did happen, so the absence below proves the script passed nothing.
  grep -Fq -- 'coder templates push workspace --directory - --yes' "${STUB_LOG}/docker.log"
  logs_absent 'search_mcp' "${STUB_LOG}/docker.log"
  grep -Fq -- '--var searxng_url=http://host.docker.internal:8181' "${STUB_LOG}/docker.log"
}

@test "push-template: STACK_SEARCH_PORT=18181 pushes the remapped search port" {
  # The dev stack may publish SearXNG somewhere other than 8181; the pushed URL has
  # to name that port or every workspace dials a port nothing listens on.
  root="$(fake_root push-template.sh 'STACK_SEARCH_PORT=18181')"
  running_stack
  psql_token_variant
  versions_answer "${BATS_TEST_TMPDIR}/versions.txt"
  run --separate-stderr bash "${root}/scripts/push-template.sh"
  [ "${status}" -eq 0 ]
  [[ ${output} == *"searxng_url=http://host.docker.internal:18181 passed from STACK_SEARCH_PORT in .env"* ]]
  grep -Fq -- '--var searxng_url=http://host.docker.internal:18181' "${STUB_LOG}/docker.log"
  logs_absent 'host.docker.internal:8181' "${STUB_LOG}/docker.log"
}

@test "push-template: a blank or non-numeric STACK_SEARCH_PORT falls back to 8181" {
  root="$(fake_root push-template.sh 'STACK_SEARCH_PORT=')"
  running_stack
  psql_token_variant
  versions_answer "${BATS_TEST_TMPDIR}/versions.txt"
  run --separate-stderr bash "${root}/scripts/push-template.sh"
  [ "${status}" -eq 0 ]
  [[ ${output} == *"searxng_url=http://host.docker.internal:8181 passed from the default"* ]]
  grep -Fq -- '--var searxng_url=http://host.docker.internal:8181' "${STUB_LOG}/docker.log"
}

@test "push-template: DRAWIO_MCP=false passes --var drawio_mcp=false for both templates" {
  root="$(fake_root push-template.sh 'DRAWIO_MCP=false')"
  running_stack
  psql_token_variant
  versions_answer "${BATS_TEST_TMPDIR}/versions.txt"
  run --separate-stderr bash "${root}/scripts/push-template.sh"
  [ "${status}" -eq 0 ]
  [[ ${output} == *"drawio_mcp=false passed from DRAWIO_MCP"* ]]
  grep -Fq -- '--var drawio_mcp=false' "${STUB_LOG}/docker.log"
  # One vars array serves both pushes, so the off switch cannot reach one template
  # only; the URL still rides with it because drawio_url is always passed.
  [ "$(grep -cF -- '--var drawio_mcp=false' "${STUB_LOG}/docker.log")" -eq 2 ]
  grep -Fq -- '--var drawio_url=http://host.docker.internal:8185' "${STUB_LOG}/docker.log"
}

@test "push-template: DRAWIO_MCP=true, empty or absent passes no drawio_mcp var" {
  # Default-ON polarity, the one github_mcp, context7_mcp and search_mcp already
  # ride: both coder.tf twins declare drawio_mcp = true, so anything short of an
  # explicit false has to push nothing and leave the template default standing.
  local flag
  for flag in 'DRAWIO_MCP=true' 'DRAWIO_MCP=' 'ABSENT'; do
    if [ "${flag}" = 'ABSENT' ]; then
      root="$(fake_root push-template.sh)"
    else
      root="$(fake_root push-template.sh "${flag}")"
    fi
    running_stack
    psql_token_variant
    versions_answer "${BATS_TEST_TMPDIR}/versions.txt"
    run --separate-stderr bash "${root}/scripts/push-template.sh"
    [ "${status}" -eq 0 ] || fail "DRAWIO_MCP case '${flag}': push failed: ${output}"
    [[ ${output} != *"drawio_mcp"* ]] ||
      fail "DRAWIO_MCP case '${flag}': the CLI reported a drawio_mcp var: ${output}"
    # A push did happen, so the absence below proves the script passed nothing.
    grep -Fq -- 'coder templates push workspace --directory - --yes' "${STUB_LOG}/docker.log"
    logs_absent 'drawio_mcp' "${STUB_LOG}/docker.log" "${STUB_LOG}/coder.log"
    rm -rf "${BATS_TEST_TMPDIR}/root"
  done
}

@test "push-template: DRAWIO_PORT=18185 pushes the remapped drawio port" {
  # compose publishes the drawio service on ${DRAWIO_PORT:-8185}:8080, and the
  # package concatenates DRAWIO_BASE_URL into the link it hands to a browser, so
  # a workspace handed the default port opens a port nothing listens on.
  root="$(fake_root push-template.sh 'DRAWIO_PORT=18185')"
  running_stack
  psql_token_variant
  versions_answer "${BATS_TEST_TMPDIR}/versions.txt"
  run --separate-stderr bash "${root}/scripts/push-template.sh"
  [ "${status}" -eq 0 ]
  [[ ${output} == *"drawio_url=http://host.docker.internal:18185 passed from DRAWIO_PORT in .env"* ]]
  grep -Fq -- '--var drawio_url=http://host.docker.internal:18185' "${STUB_LOG}/docker.log"
  logs_absent 'host.docker.internal:8185' "${STUB_LOG}/docker.log"
}

@test "push-template: a blank or non-numeric DRAWIO_PORT falls back to 8185" {
  # The same degradation the search port takes: a typo in .env falls back to the
  # port the stack actually publishes rather than pushing the typo into every
  # workspace's link. The lane is declared either way, so the URL is always passed.
  local port
  for port in '' 'abc'; do
    root="$(fake_root push-template.sh "DRAWIO_PORT=${port}")"
    running_stack
    psql_token_variant
    versions_answer "${BATS_TEST_TMPDIR}/versions.txt"
    run --separate-stderr bash "${root}/scripts/push-template.sh"
    [ "${status}" -eq 0 ] || fail "DRAWIO_PORT='${port}': push failed: ${output}"
    [[ ${output} == *"drawio_url=http://host.docker.internal:8185 passed from the default"* ]] ||
      fail "DRAWIO_PORT='${port}': the port did not fall back: ${output}"
    grep -Fq -- '--var drawio_url=http://host.docker.internal:8185' "${STUB_LOG}/docker.log"
    rm -rf "${BATS_TEST_TMPDIR}/root"
  done
}

@test "push-template: TZ=America/New_York passes --var tz=... on both templates" {
  # The twins resolve the agent zone as coalesce(var.tz, host /etc/timezone, Etc/UTC),
  # so an operator who pins a zone in .env only gets it once push-template forwards
  # it. One vars array serves both pushes, so both must carry the pair.
  root="$(fake_root push-template.sh 'TZ=America/New_York')"
  running_stack
  psql_token_variant
  versions_answer "${BATS_TEST_TMPDIR}/versions.txt"
  run --separate-stderr bash "${root}/scripts/push-template.sh"
  [ "${status}" -eq 0 ]
  [[ ${output} == *"tz=America/New_York passed from TZ in .env"* ]]
  grep -Fq -- '--var tz=America/New_York' "${STUB_LOG}/docker.log"
  [ "$(grep -cF -- '--var tz=America/New_York' "${STUB_LOG}/docker.log")" -eq 2 ]
}

@test "push-template: a blank or absent TZ passes no tz var at all" {
  # The template's own `default = ""` is what follows the host, so a blank or
  # absent TZ must push nothing rather than push an empty pin. An explicit empty
  # --var would still leave the default standing, but it would also silence the
  # one line that tells the operator the host path is in effect.
  local tz_line
  for tz_line in 'TZ=' 'ABSENT'; do
    if [ "${tz_line}" = 'ABSENT' ]; then
      root="$(fake_root push-template.sh)"
    else
      root="$(fake_root push-template.sh "${tz_line}")"
    fi
    running_stack
    psql_token_variant
    versions_answer "${BATS_TEST_TMPDIR}/versions.txt"
    run --separate-stderr bash "${root}/scripts/push-template.sh"
    [ "${status}" -eq 0 ] || fail "TZ case '${tz_line}': push failed: ${output}"
    [[ ${output} != *"tz="* ]] || fail "TZ case '${tz_line}': the CLI reported a tz var: ${output}"
    # A push did happen, so the absence below proves the script passed nothing.
    grep -Fq -- 'coder templates push workspace --directory - --yes' "${STUB_LOG}/docker.log"
    logs_absent '(^|[[:space:]])tz=' "${STUB_LOG}/docker.log" "${STUB_LOG}/coder.log"
    rm -rf "${BATS_TEST_TMPDIR}/root"
  done
}

# --- the derived fleet width vars -------------------------------------------
#
# The fleet's own width rides the push as a --var pair (grok_swarm_width and
# grok_fleet_note), derived from the recipe's PARALLEL and the deployment count in
# litellm/config.yaml, and only when both factors are measured. These cases pin the
# three states the derivation can land in: fully measured (the pair rides), not
# measured because the recipe is unreachable, not measured because the deployment
# list cannot be read. grok_subagent_max_concurrent is the operator override and is
# never forwarded by the script in any state, so every case below asserts its absence.

# write_fleet_fixture <root> <recipe|none> <config|none> -- lay the two factors the
# derivation reads under a fake root, so a case names the state it wants instead of
# rebuilding the fixture inline.
write_fleet_fixture() {
  local root="$1" recipe="$2" config="$3"
  if [ "${recipe}" != "none" ]; then
    printf '%s\n' 'keys="PARALLEL=8 CONTEXT=262144 PORT=8888 PROFILE=fast-plus \' \
      'SERVED_NAME=qwen4-35b-a3b-nvfp4 UNIT=qwen4-tensorfold"' \
      >"${root}/scripts/spark-configure.sh"
  fi
  if [ "${config}" != "none" ]; then
    # The deployment lines match the real config's shape, which is what
    # fleet_stream_count counts: `id: agent-swarm-spark-<n>` as a line's first
    # key under model_info, so the leading spaces plus id: is the grep's anchor.
    mkdir -p "${root}/litellm"
    printf '%s\n' 'model_list:' \
      '    model_info:' \
      '      id: agent-swarm-spark-1' \
      '      id: agent-swarm-spark-2' \
      '      id: agent-swarm-spark-3' \
      >"${root}/litellm/config.yaml"
  fi
}

@test "push-template: a fully derived fleet width rides the push as a --var pair on both templates" {
  root="$(fake_root push-template.sh)"
  write_fleet_fixture "${root}" recipe config
  running_stack
  psql_token_variant
  versions_answer "${BATS_TEST_TMPDIR}/versions.txt"
  run --separate-stderr bash "${root}/scripts/push-template.sh"
  [ "${status}" -eq 0 ] || fail "push failed: ${stderr}"
  [[ ${output} == *"grok_swarm_width=24 and grok_fleet_note passed from the fleet derivation"* ]]
  grep -Fq -- '--var grok_swarm_width=24' "${STUB_LOG}/docker.log"
  grep -Fq -- '--var grok_fleet_note=3 boxes x PARALLEL 8' "${STUB_LOG}/docker.log"
  # One vars array serves both pushes, so the pair rides both templates.
  [ "$(grep -cF -- '--var grok_swarm_width=24' "${STUB_LOG}/docker.log")" -eq 2 ]
  [ "$(grep -cF -- '--var grok_fleet_note=3 boxes x PARALLEL 8' "${STUB_LOG}/docker.log")" -eq 2 ]
  # The operator override is never forwarded by the script, derived or not.
  logs_absent 'grok_subagent_max_concurrent' "${STUB_LOG}/docker.log" "${STUB_LOG}/coder.log"
}

@test "push-template: an undetermined fleet width forwards no pair and says so" {
  # Two ways the figure stops being fully derived: the recipe is unreachable, so
  # PARALLEL would be assumed; or the recipe is read but the deployment list cannot
  # be counted, so the box count has no honest default. Either way no --var pair
  # rides and one note line says the typed defaults stand.
  local state
  for state in no-recipe no-config; do
    rm -rf "${BATS_TEST_TMPDIR}/root"
    root="$(fake_root push-template.sh)"
    case "${state}" in
      no-recipe) write_fleet_fixture "${root}" none config ;;
      no-config) write_fleet_fixture "${root}" recipe none ;;
    esac
    running_stack
    psql_token_variant
    versions_answer "${BATS_TEST_TMPDIR}/versions.txt"
    run --separate-stderr bash "${root}/scripts/push-template.sh"
    if [ "${status}" -ne 0 ]; then
      printf 'FAIL: %s exited %s: %s\n' "${state}" "${status}" "${stderr}" >&2
      return 1
    fi
    [[ ${output} == *"fleet width not forwarded"* ]] ||
      fail "${state}: the run never said the width was not forwarded: ${output}"
    # A push did happen, so the absence below proves the script passed no pair.
    grep -Fq -- 'coder templates push workspace --directory - --yes' "${STUB_LOG}/docker.log"
    logs_absent 'grok_swarm_width|grok_fleet_note|grok_subagent_max_concurrent' \
      "${STUB_LOG}/docker.log" "${STUB_LOG}/coder.log"
  done
}

@test "push-template: fleet_width_vars appends the derived pair and never the override" {
  # Driven at the seam rather than through the whole script: the derivation appends
  # exactly the two pairs and nothing else, and the fallback state appends nothing.
  source_libs
  # shellcheck disable=SC1091
  source "${REPO_ROOT}/scripts/lib/spark_recipe.sh"
  load_shell_function "${REPO_ROOT}/scripts/push-template.sh" fleet_width_vars

  local root="${BATS_TEST_TMPDIR}/fleet-root"
  mkdir -p "${root}/scripts" "${root}/litellm"
  printf '%s\n' 'keys="PARALLEL=8 CONTEXT=262144 PORT=8888 PROFILE=fast-plus \' \
    'SERVED_NAME=qwen4-35b-a3b-nvfp4 UNIT=qwen4-tensorfold"' \
    >"${root}/scripts/spark-configure.sh"
  printf '%s\n' 'model_list:' \
    '    model_info:' \
    '      id: agent-swarm-spark-1' \
    '      id: agent-swarm-spark-2' \
    '      id: agent-swarm-spark-3' \
    >"${root}/litellm/config.yaml"

  REPO_ROOT_RESOLVED="${root}"
  SPARK_RECIPE="${root}/scripts/spark-configure.sh"
  DEFAULT_PARALLEL=8
  vars=()
  fleet_width_vars >"${BATS_TEST_TMPDIR}/fleet-derived.out"

  # Two pairs, four words, and the override is not among them.
  [ "${#vars[@]}" -eq 4 ] || fail "expected 4 --var words, got ${#vars[@]}: ${vars[*]}"
  [ "${vars[0]}" = "--var" ] || fail "word 0 is '${vars[0]}' where --var belongs"
  [ "${vars[1]}" = "grok_swarm_width=24" ] || fail "word 1 is '${vars[1]}'"
  [ "${vars[2]}" = "--var" ] || fail "word 2 is '${vars[2]}' where --var belongs"
  [ "${vars[3]}" = "grok_fleet_note=3 boxes x PARALLEL 8" ] || fail "word 3 is '${vars[3]}'"
  [[ ${vars[*]} != *grok_subagent_max_concurrent* ]] || fail "the override rode the pair"
  [[ $(cat "${BATS_TEST_TMPDIR}/fleet-derived.out") == *"grok_swarm_width=24 and grok_fleet_note passed"* ]]

  # The fallback state appends nothing and says so.
  local empty="${BATS_TEST_TMPDIR}/fleet-empty"
  mkdir -p "${empty}/scripts"
  REPO_ROOT_RESOLVED="${empty}"
  SPARK_RECIPE="${empty}/scripts/spark-configure.sh"
  DEFAULT_PARALLEL=8
  vars=()
  fleet_width_vars >"${BATS_TEST_TMPDIR}/fleet-fallback.out"
  [ "${#vars[@]}" -eq 0 ] || fail "the fallback appended ${#vars[@]} words: ${vars[*]}"
  [[ $(cat "${BATS_TEST_TMPDIR}/fleet-fallback.out") == *"fleet width not forwarded"* ]]
}

@test "push-template: GITHUB_MCP=false passes --var github_mcp=false for both templates" {
  # Default-ON polarity, same shape as SEARCH_MCP: the templates declare
  # github_mcp = true, so only an explicit false has to say anything.
  root="$(fake_root push-template.sh 'GITHUB_MCP=false')"
  running_stack
  psql_token_variant
  versions_answer "${BATS_TEST_TMPDIR}/versions.txt"
  run --separate-stderr bash "${root}/scripts/push-template.sh"
  [ "${status}" -eq 0 ]
  [[ ${output} == *"github_mcp=false passed from GITHUB_MCP"* ]]
  grep -Fq -- '--var github_mcp=false' "${STUB_LOG}/docker.log"
  # One vars array serves both pushes, so the github server cannot be turned off
  # for one template only.
  [ "$(grep -cF -- '--var github_mcp=false' "${STUB_LOG}/docker.log")" -eq 2 ]
  # The toggle is the only thing that travels: the GitHub credential comes from
  # the External Auth provider, so no token-shaped var may ever ride the push.
  logs_absent '--var [Gg][Hh]_?[Tt]oken' "${STUB_LOG}/docker.log"
}

@test "push-template: GITHUB_MCP=true or unset passes no github_mcp var" {
  # Default-ON polarity: the template declares github_mcp = true, so anything other
  # than an explicit false must push nothing at all rather than a redundant on
  # switch (which would also be the one way to ask for a token the script must not
  # carry).
  root="$(fake_root push-template.sh 'GITHUB_MCP=true')"
  running_stack
  psql_token_variant
  versions_answer "${BATS_TEST_TMPDIR}/versions.txt"
  run --separate-stderr bash "${root}/scripts/push-template.sh"
  [ "${status}" -eq 0 ]
  [[ ${output} != *"github_mcp"* ]]
  # A push did happen, so the absence below proves the script passed nothing.
  grep -Fq -- 'coder templates push workspace --directory - --yes' "${STUB_LOG}/docker.log"
  logs_absent 'github_mcp' "${STUB_LOG}/docker.log"
}

@test "push-template: CONTEXT7_MCP=false passes --var context7_mcp=false for both templates" {
  root="$(fake_root push-template.sh 'CONTEXT7_MCP=false')"
  running_stack
  psql_token_variant
  versions_answer "${BATS_TEST_TMPDIR}/versions.txt"
  run --separate-stderr bash "${root}/scripts/push-template.sh"
  [ "${status}" -eq 0 ]
  [[ ${output} == *"context7_mcp=false passed from CONTEXT7_MCP"* ]]
  grep -Fq -- '--var context7_mcp=false' "${STUB_LOG}/docker.log"
  # One vars array serves both pushes, so the cached context7 server cannot be
  # turned off for one template only.
  [ "$(grep -cF -- '--var context7_mcp=false' "${STUB_LOG}/docker.log")" -eq 2 ]
}

@test "push-template: CONTEXT7_MCP=true or unset passes no context7_mcp var and keeps the default" {
  # Default-ON polarity: the templates declare context7_mcp = true, so anything
  # other than an explicit false must push nothing at all; true (like unset) leaves
  # the default untouched rather than pushing a redundant on switch. The key is
  # separate and stays empty here, which is the supported default shape.
  root="$(fake_root push-template.sh 'CONTEXT7_MCP=true')"
  running_stack
  psql_token_variant
  versions_answer "${BATS_TEST_TMPDIR}/versions.txt"
  run --separate-stderr bash "${root}/scripts/push-template.sh"
  [ "${status}" -eq 0 ]
  [[ ${output} != *"context7_mcp"* ]]
  # A push did happen, so the absence below proves the script passed nothing.
  grep -Fq -- 'coder templates push workspace --directory - --yes' "${STUB_LOG}/docker.log"
  logs_absent 'context7_mcp' "${STUB_LOG}/docker.log"
}

@test "push-template: a Context7 key travels as a --var and is never printed" {
  root="$(fake_root push-template.sh 'CONTEXT7_API_KEY=ctx7-secret-test-0123456789abcdef')"
  running_stack
  psql_token_variant
  versions_answer "${BATS_TEST_TMPDIR}/versions.txt"
  run --separate-stderr bash "${root}/scripts/push-template.sh"
  [ "${status}" -eq 0 ]
  [[ ${output} == *"context7_api_key passed from CONTEXT7_API_KEY (value not shown)"* ]]
  [[ ${output} != *"ctx7-secret-test-0123456789abcdef"* ]]
  [[ ${stderr} != *"ctx7-secret-test-0123456789abcdef"* ]]
  # The key is a --var by design (visible in that one process's argv, inside the
  # container, for the length of the push). The session token never is.
  grep -Fq -- '--var context7_api_key=ctx7-secret-test-0123456789abcdef' "${STUB_LOG}/docker.log"
  logs_absent 'CODER_SESSION_TOKEN=|[0-9a-f]{10}-[0-9a-f]{22}' "${STUB_LOG}"/*.log
}

@test "push-template: an empty Context7 key is not passed and never printed" {
  # A blank line in .env must not override the empty template default, and the
  # whole context7_api_key var must stay out of the push.
  root="$(fake_root push-template.sh 'CONTEXT7_API_KEY=')"
  running_stack
  psql_token_variant
  versions_answer "${BATS_TEST_TMPDIR}/versions.txt"
  run --separate-stderr bash "${root}/scripts/push-template.sh"
  [ "${status}" -eq 0 ]
  [[ ${output} != *"context7_api_key"* ]]
  grep -Fq -- 'coder templates push workspace --directory - --yes' "${STUB_LOG}/docker.log"
  logs_absent 'context7_api_key' "${STUB_LOG}/docker.log"
}

@test "push-template: an xAI key travels as a --var and never printed" {
  local xai_fixture='xai-secret-test-0123456789abcdef'
  local token_prefix='CODER_SESSION_TOKEN=|'
  local token_body='[0-9a-f]{10}-[0-9a-f]{22}'
  root="$(fake_root push-template.sh "XAI_API_KEY=${xai_fixture}")"
  running_stack
  psql_token_variant
  versions_answer "${BATS_TEST_TMPDIR}/versions.txt"
  run --separate-stderr bash "${root}/scripts/push-template.sh"
  [ "${status}" -eq 0 ]
  [[ ${output} == *"xai_api_key passed from XAI_API_KEY (value not shown)"* ]]
  [[ ${output} != *"xai_fixture"* ]]
  [[ ${stderr} != *"xai_fixture"* ]]
  # The key is a --var by design (visible in that one process's argv, inside the
  # container, for the length of the push). The session token never is.
  grep -Fq -- "--var xai_api_key=${xai_fixture}" "${STUB_LOG}/docker.log"
  logs_absent "${token_prefix}${token_body}" "${STUB_LOG}"/*.log
}

@test "push-template: an empty xAI key is not passed and never printed" {
  # A blank line in .env must not override the empty template default, and the
  # whole xai_api_key var must stay out of the push.
  root="$(fake_root push-template.sh 'XAI_API_KEY=')"
  running_stack
  psql_token_variant
  versions_answer "${BATS_TEST_TMPDIR}/versions.txt"
  run --separate-stderr bash "${root}/scripts/push-template.sh"
  [ "${status}" -eq 0 ]
  [[ ${output} != *"xai_api_key"* ]]
  grep -Fq -- 'coder templates push workspace --directory - --yes' "${STUB_LOG}/docker.log"
  logs_absent 'xai_api_key' "${STUB_LOG}/docker.log"
}

# --- the Infisical vault vars -----------------------------------------------
#
# Seven template variables (infisical_enabled plus the six values a workspace's boot
# fetch dials the vault with) are declared in both coder.tf twins, so each is either
# forwarded from .env or left to the template's own default. The flag defaults OFF -
# the deliberate inverse of OBSERVABILITY_ENABLED - so the shipped state must hand
# the word "infisical" to the CLI exactly zero times.

# Real .env bodies for the six values, each distinctive enough that an assertion
# about one cannot be satisfied by another word the script prints.
VAULT_ENV=(
  'INFISICAL_URL=http://vault.internal:18182'
  'INFISICAL_PORT=18182'
  'INFISICAL_PROJECT_ID=proj-aaaa-bbbb'
  'INFISICAL_MACHINE_IDENTITY_ID=mach-cccc-dddd'
  'INFISICAL_UNIVERSAL_AUTH_CLIENT_ID=ci-eeee-ffff'
  'INFISICAL_UNIVERSAL_AUTH_CLIENT_SECRET=cs-gggg-hhhh'
  'INFISICAL_ENVIRONMENT=staging-vault'
)

# The same six still carrying their .env.example bodies.
VAULT_PLACEHOLDER_ENV=(
  'INFISICAL_URL=change-me-infisical-url'
  'INFISICAL_PROJECT_ID=change-me-infisical-project'
  'INFISICAL_MACHINE_IDENTITY_ID=change-me-infisical-machine'
  'INFISICAL_UNIVERSAL_AUTH_CLIENT_ID=change-me-infisical-client-id'
  'INFISICAL_UNIVERSAL_AUTH_CLIENT_SECRET=change-me-infisical-client-secret'
  'INFISICAL_ENVIRONMENT=change-me-infisical-environment'
)

@test "push-template: env_get_forwardable accepts a real value and refuses a blank or placeholder one" {
  # The one rule the six vault values share, pinned at the seam itself rather than
  # six times through the whole CLI: a real body is printed and the key accepted,
  # while a blank line and a change-me* body print nothing and return non-zero,
  # which is what leaves their --var unpushed instead of pushing over a template
  # default. A key .env never carries reads the same as a blank one.
  load_shell_function "${REPO_ROOT}/scripts/push-template.sh" env_get
  load_shell_function "${REPO_ROOT}/scripts/push-template.sh" env_get_forwardable
  local dir="${BATS_TEST_TMPDIR}/forwardable"
  mkdir -p "${dir}"
  printf '%s\n' 'REAL_KEY=http://vault.internal:18182' 'BLANK_KEY=' \
    'PLACEHOLDER_KEY=change-me-infisical-machine' >"${dir}/.env"
  cd "${dir}"

  run --separate-stderr env_get_forwardable REAL_KEY
  [ "${status}" -eq 0 ]
  [ "${output}" = "http://vault.internal:18182" ]

  run --separate-stderr env_get_forwardable BLANK_KEY
  [ "${status}" -eq 1 ]
  [ "${output}" = "" ]

  run --separate-stderr env_get_forwardable PLACEHOLDER_KEY
  [ "${status}" -eq 1 ]
  [ "${output}" = "" ]

  run --separate-stderr env_get_forwardable ABSENT_KEY
  [ "${status}" -eq 1 ]
  [ "${output}" = "" ]

  # A placeholder only reads as a placeholder from the front: a real value that
  # happens to contain the word further along is still forwarded.
  printf '%s\n' 'MIDDLE_KEY=https://change-me.vault.internal:18182' >"${dir}/.env"
  run --separate-stderr env_get_forwardable MIDDLE_KEY
  [ "${status}" -eq 0 ]
  [ "${output}" = "https://change-me.vault.internal:18182" ]
}

@test "push-template: no INFISICAL_ENABLED in .env pushes no infisical var at all" {
  # Off is the shipped state: not one --var may name an infisical variable, so every
  # template default (false, "", "prod") stands untouched.
  root="$(fake_root push-template.sh)"
  running_stack
  psql_token_variant
  versions_answer "${BATS_TEST_TMPDIR}/versions.txt"
  run --separate-stderr bash "${root}/scripts/push-template.sh"
  [ "${status}" -eq 0 ]
  [[ ${output} != *"infisical"* ]]
  # A push did happen, so the absence below proves the script passed nothing.
  grep -Fq -- 'coder templates push workspace --directory - --yes' "${STUB_LOG}/docker.log"
  logs_absent 'infisical' "${STUB_LOG}/docker.log"
  logs_absent 'infisical' "${STUB_LOG}/coder.log"
}

@test "push-template: every INFISICAL_ENABLED spelling but a truthy one pushes nothing" {
  # Default-OFF polarity: only what common.sh's truthy() accepts is worth saying, so
  # false, 0, no, off, blank and garbage are all off and must push nothing rather
  # than a redundant switch the template already carries as its default.
  local spelling n=0
  for spelling in false FALSE 0 no off '' 'not-a-flag'; do
    n=$((n + 1))
    rm -rf "${BATS_TEST_TMPDIR}/root"
    root="$(fake_root push-template.sh "INFISICAL_ENABLED=${spelling}")"
    running_stack
    psql_token_variant
    versions_answer "${BATS_TEST_TMPDIR}/versions.txt"
    run --separate-stderr bash "${root}/scripts/push-template.sh" workspace
    if [ "${status}" -ne 0 ]; then
      printf 'FAIL: INFISICAL_ENABLED=%s exited %s: %s\n' \
        "${spelling}" "${status}" "${stderr}" >&2
      return 1
    fi
    if [[ ${output} == *"infisical"* ]]; then
      printf 'FAIL: INFISICAL_ENABLED=%s was read as on\n' "${spelling}" >&2
      return 1
    fi
    # A push ran every iteration, so the count below cannot be an empty log.
    if [ "$(grep -cF -- 'coder templates push workspace' "${STUB_LOG}/docker.log")" -ne "${n}" ]; then
      printf 'FAIL: INFISICAL_ENABLED=%s did not reach the push\n' "${spelling}" >&2
      return 1
    fi
    if grep -qF -- 'infisical' "${STUB_LOG}/docker.log"; then
      printf 'FAIL: INFISICAL_ENABLED=%s reached the push argv\n' "${spelling}" >&2
      return 1
    fi
  done
}

@test "push-template: a truthy INFISICAL_ENABLED pushes --var infisical_enabled=true on both templates" {
  # One vars array serves both pushes, so the vault cannot be switched on for one
  # template only. Every truthy spelling is normalised to the literal true, so
  # Terraform is handed a bool and not whichever of them .env happened to carry.
  local spelling n=0 both
  for spelling in true TRUE on 1 yes; do
    n=$((n + 1))
    both=$((2 * n))
    rm -rf "${BATS_TEST_TMPDIR}/root"
    root="$(fake_root push-template.sh "INFISICAL_ENABLED=${spelling}")"
    running_stack
    psql_token_variant
    versions_answer "${BATS_TEST_TMPDIR}/versions.txt"
    run --separate-stderr bash "${root}/scripts/push-template.sh"
    if [ "${status}" -ne 0 ]; then
      printf 'FAIL: INFISICAL_ENABLED=%s exited %s: %s\n' \
        "${spelling}" "${status}" "${stderr}" >&2
      return 1
    fi
    [[ ${output} == *"infisical_enabled=true passed from INFISICAL_ENABLED"* ]] ||
      fail "INFISICAL_ENABLED=${spelling} passed the var without saying so: ${output}"
    # Two pushes per iteration, every one of them carrying the normalised bool and
    # none carrying the raw spelling: equal counts, and both equal to 2n.
    if [ "$(grep -cF -- '--var infisical_enabled=' "${STUB_LOG}/docker.log")" -ne "${both}" ]; then
      printf 'FAIL: INFISICAL_ENABLED=%s did not push the toggle exactly twice\n' \
        "${spelling}" >&2
      return 1
    fi
    if [ "$(grep -cF -- '--var infisical_enabled=true' "${STUB_LOG}/docker.log")" -ne "${both}" ]; then
      printf 'FAIL: INFISICAL_ENABLED=%s was pushed verbatim instead of as true\n' \
        "${spelling}" >&2
      return 1
    fi
  done
}

@test "push-template: the pull-on-start gate is forwarded only under the vault flag" {
  # Two gates, and the second is meaningless without the first: an off vault pushes
  # neither word, an on vault with the gate off pushes only the first, and only an on
  # vault with the gate on pushes both. A pushed --var infisical_pull_on_start=false
  # would be the same shape as a pushed true once Terraform has it, so the off cases
  # have to be *absent*, not present-and-false - that is what leaves each template's
  # own `default = false` standing.
  local case want_enabled want_pulled pulled enabled
  for case in "off" "vault-only" "both"; do
    rm -rf "${BATS_TEST_TMPDIR}/root"
    case "${case}" in
      off)
        root="$(fake_root push-template.sh "INFISICAL_PULL_ON_START=true")"
        want_enabled=0
        want_pulled=0
        ;;
      vault-only)
        root="$(fake_root push-template.sh "INFISICAL_ENABLED=true" "INFISICAL_PULL_ON_START=false")"
        want_enabled=2
        want_pulled=0
        ;;
      both)
        root="$(fake_root push-template.sh "INFISICAL_ENABLED=true" "INFISICAL_PULL_ON_START=on")"
        want_enabled=4
        want_pulled=2
        ;;
    esac
    running_stack
    psql_token_variant
    versions_answer "${BATS_TEST_TMPDIR}/versions.txt"
    run --separate-stderr bash "${root}/scripts/push-template.sh"
    [ "${status}" -eq 0 ] || fail "${case} exited ${status}: ${stderr}"
    # The stub log is one file per test and fake_root does not clear it, so these
    # counts are cumulative across the three cases: 0, then 2, then 4 pushes of the
    # vault flag, and 2 pushes of the gate from the last case alone.
    pulled="$(grep -oF -- '--var infisical_pull_on_start' "${STUB_LOG}/docker.log" | wc -l)"
    [ "${pulled}" -eq "${want_pulled}" ] ||
      fail "${case}: expected ${want_pulled} pushes of the gate, saw ${pulled}"
    if [ "${case}" = "both" ]; then
      # The truthy spelling normalises to the one literal Terraform wants.
      [ "$(grep -oF -- '--var infisical_pull_on_start=true' "${STUB_LOG}/docker.log" | wc -l)" -eq 2 ] ||
        fail "${case}: the spelling was pushed verbatim instead of as true"
      [[ ${output} == *"infisical_pull_on_start=true passed from INFISICAL_PULL_ON_START"* ]] ||
        fail "${case}: passed the gate without saying so: ${output}"
    else
      [[ ${output} != *"infisical_pull_on_start"* ]] ||
        fail "${case}: talked about a gate it did not push: ${output}"
    fi
    # The primary flag keeps its own shape in every case: absent while the vault is
    # off, the literal true once it is on.
    enabled="$(grep -oF -- '--var infisical_enabled=true' "${STUB_LOG}/docker.log" | wc -l)"
    [ "${enabled}" -eq "${want_enabled}" ] ||
      fail "${case}: expected ${want_enabled} pushes of the vault flag, saw ${enabled}"
  done
}

@test "push-template: the six vault values are forwarded when .env carries real ones" {
  # The values travel whether or not the flag is on, so turning the vault on later is
  # one more push rather than a re-config of six keys. Note the name shift on the
  # Universal Auth pair: .env spells them the way the Infisical CLI reads them and
  # the templates spell them the way the workspace sees them.
  root="$(fake_root push-template.sh "${VAULT_ENV[@]}")"
  running_stack
  psql_token_variant
  versions_answer "${BATS_TEST_TMPDIR}/versions.txt"
  run --separate-stderr bash "${root}/scripts/push-template.sh"
  [ "${status}" -eq 0 ]
  grep -Fq -- '--var infisical_project_id=proj-aaaa-bbbb' "${STUB_LOG}/docker.log"
  grep -Fq -- '--var infisical_machine_identity_id=mach-cccc-dddd' "${STUB_LOG}/docker.log"
  grep -Fq -- '--var infisical_client_id=ci-eeee-ffff' "${STUB_LOG}/docker.log"
  grep -Fq -- '--var infisical_client_secret=cs-gggg-hhhh' "${STUB_LOG}/docker.log"
  grep -Fq -- '--var infisical_environment=staging-vault' "${STUB_LOG}/docker.log"
  # Five values, one vars array, both templates: ten --var words across the two
  # recorded push lines (grep -o, not -c, because both words of a pair sit on one
  # line and a line count would read 2 however many vars rode it). The sixth,
  # infisical_url, is composed inside the flag gate rather than forwarded here, so a
  # stack that never opted in still pushes no vault word at all.
  [ "$(grep -oF -- '--var infisical_' "${STUB_LOG}/docker.log" | wc -l)" -eq 10 ]
  [[ $(grep -cF -- '--var infisical_url=' "${STUB_LOG}/docker.log" || true) -eq 0 ]]
  # None of the six values is echoed: each forward names the .env key it came from
  # and stops there, the way litellm_key and context7_api_key already do.
  [[ ${output} == *"infisical_environment passed from INFISICAL_ENVIRONMENT in .env (value not shown)"* ]]
  [[ ${output} != *"http://vault.internal:18182"* ]]
  [[ ${output} != *"proj-aaaa-bbbb"* ]]
  [[ ${output} != *"mach-cccc-dddd"* ]]
  [[ ${output} != *"ci-eeee-ffff"* ]]
  [[ ${output} != *"cs-gggg-hhhh"* ]]
  [[ ${output} != *"staging-vault"* ]]
  [[ ${stderr} != *"cs-gggg-hhhh"* ]]
}

@test "push-template: blank vault values are not forwarded" {
  # A blank line in .env must not override a template default - above all the
  # environment's "prod", which an empty INFISICAL_ENVIRONMENT= would otherwise
  # replace with nothing at all.
  root="$(fake_root push-template.sh 'INFISICAL_ENABLED=true' 'INFISICAL_URL=' \
    'INFISICAL_PROJECT_ID=' 'INFISICAL_MACHINE_IDENTITY_ID=' \
    'INFISICAL_UNIVERSAL_AUTH_CLIENT_ID=' 'INFISICAL_UNIVERSAL_AUTH_CLIENT_SECRET=' \
    'INFISICAL_ENVIRONMENT=')"
  running_stack
  psql_token_variant
  versions_answer "${BATS_TEST_TMPDIR}/versions.txt"
  run --separate-stderr bash "${root}/scripts/push-template.sh"
  [ "${status}" -eq 0 ]
  # The flag is on and the URL is composed from a port this fixture never set, so two
  # infisical vars reach the CLI on each push: the flag and the host-gateway URL at the
  # published default. A blank INFISICAL_URL must not reach the CLI as an empty origin.
  [ "$(grep -oF -- '--var infisical_' "${STUB_LOG}/docker.log" | wc -l)" -eq 4 ]
  grep -Fq -- '--var infisical_enabled=true' "${STUB_LOG}/docker.log"
  grep -Fq -- '--var infisical_url=http://host.docker.internal:8182' "${STUB_LOG}/docker.log"
  logs_absent 'infisical_url=http=$|infisical_project_id|infisical_machine_identity_id' "${STUB_LOG}/docker.log"
  logs_absent 'infisical_client_id|infisical_client_secret|infisical_environment' "${STUB_LOG}/docker.log"
}

@test "push-template: a change-me vault placeholder is never forwarded" {
  # .env.example ships change-me* bodies; pushing one verbatim would put a public
  # constant into every workspace, so it reads as unset and the default stands.
  root="$(fake_root push-template.sh "${VAULT_PLACEHOLDER_ENV[@]}")"
  running_stack
  psql_token_variant
  versions_answer "${BATS_TEST_TMPDIR}/versions.txt"
  run --separate-stderr bash "${root}/scripts/push-template.sh"
  [ "${status}" -eq 0 ]
  grep -Fq -- 'coder templates push workspace --directory - --yes' "${STUB_LOG}/docker.log"
  logs_absent 'infisical' "${STUB_LOG}/docker.log"
  logs_absent 'change-me' "${STUB_LOG}/docker.log"
}

@test "push-template: a workspace dials the vault through the host gateway, never the host's own origin" {
  # INFISICAL_URL is the operator CLI's origin on the stack host, where
  # 127.0.0.1:8182 reaches the published port. Handed to a workspace unchanged, the
  # same spelling dials that container's own loopback and every Universal Auth login
  # fails against a dead address - so the workspace gets the host gateway, with the
  # port taken from INFISICAL_PORT so a stack on a non-default port still resolves.
  root="$(fake_root push-template.sh 'INFISICAL_ENABLED=true' "${VAULT_ENV[@]}")"
  running_stack
  psql_token_variant
  versions_answer "${BATS_TEST_TMPDIR}/versions.txt"
  run --separate-stderr bash "${root}/scripts/push-template.sh"
  [ "${status}" -eq 0 ]
  grep -Fq -- '--var infisical_url=http://host.docker.internal:18182' "${STUB_LOG}/docker.log"
  # The host's own origin never travels, in the argv or in what the run printed.
  [[ $(grep -cF -- 'vault.internal' "${STUB_LOG}/docker.log" || true) -eq 0 ]]
  [[ ${output} != *'vault.internal'* ]]
  [[ ${stderr} != *'vault.internal'* ]]
  [[ ${output} == *'infisical_url=http://host.docker.internal:18182 passed from INFISICAL_PORT in .env'* ]]
}

@test "push-template: the vault client secret is forwarded and its value is never printed" {
  root="$(fake_root push-template.sh 'INFISICAL_ENABLED=true' "${VAULT_ENV[@]}")"
  running_stack
  psql_token_variant
  versions_answer "${BATS_TEST_TMPDIR}/versions.txt"
  run --separate-stderr bash "${root}/scripts/push-template.sh"
  [ "${status}" -eq 0 ]
  [[ ${output} == *"infisical_client_secret passed from INFISICAL_UNIVERSAL_AUTH_CLIENT_SECRET in .env (value not shown)"* ]]
  # The value is not in anything the CLI printed, in either stream.
  [[ ${output} != *"cs-gggg-hhhh"* ]] || fail "the vault client secret was printed on stdout"
  [[ ${stderr} != *"cs-gggg-hhhh"* ]] || fail "the vault client secret was printed on stderr"
  # The secret is a --var by design: it reaches the CLI as an argument, so it is in
  # that one process's argv (recorded on the docker line and the coder line, visible
  # inside the container for the length of the push). Every log that carries no argv
  # must hold nothing of it, and neither stream the CLI printed may name it.
  grep -Fq -- '--var infisical_client_secret=cs-gggg-hhhh' "${STUB_LOG}/docker.log"
  grep -Fq -- '--var infisical_client_secret=cs-gggg-hhhh' "${STUB_LOG}/coder.log"
  logs_absent 'cs-gggg-hhhh' "${STUB_LOG}/psql.log" "${STUB_LOG}/curl.log"
}

@test "push-template: the vault vars ride the same --var bundle and each keeps its own value" {
  # Every --var must be followed by its own name=value word: a value that reached the
  # CLI as a bare word would let the flag after it (-f, --file, --directory) be read
  # as that value and swallow the rest of the bundle. The stub records argv
  # space-joined, so walking the words after the first --var is the whole proof.
  root="$(fake_root push-template.sh 'INFISICAL_ENABLED=true' "${VAULT_ENV[@]}")"
  running_stack
  psql_token_variant
  versions_answer "${BATS_TEST_TMPDIR}/versions.txt"
  run --separate-stderr bash "${root}/scripts/push-template.sh" workspace
  [ "${status}" -eq 0 ]
  local -a argv=()
  read -r -a argv <<<"$(grep -F 'coder templates push workspace' <<<"$(stub_log docker)")"
  [ "${#argv[@]}" -gt 0 ] || fail "no push argv was recorded"
  local i first=-1 pairs=0 saw_vault=0 value_word
  for ((i = 0; i < ${#argv[@]}; i++)); do
    if [ "${argv[i]}" = "--var" ]; then
      first=${i}
      break
    fi
  done
  [ "${first}" -ge 0 ] || fail "the push argv carries no --var at all"
  # The bundle runs to the very end of argv, so it is one contiguous --var/word run
  # and an odd length can only mean a value was dropped or split off its --var.
  [ $(((${#argv[@]} - first) % 2)) -eq 0 ] ||
    fail "the --var bundle is odd-length, so a value was dropped or split: ${argv[*]}"
  for ((i = first; i < ${#argv[@]}; i += 2)); do
    [ "${argv[i]}" = "--var" ] ||
      fail "bundle word ${i} is '${argv[i]}' where --var belongs"
    value_word="${argv[i + 1]}"
    case "${value_word}" in
      '' | -* | *=)
        printf 'FAIL: bundle word %s is %s: --var must be followed by a name=value pair\n' \
          "$((i + 1))" "'${value_word}'" >&2
        return 1
        ;;
      *=*) ;;
      *)
        printf 'FAIL: bundle word %s is %s: no =, so a value reached the CLI bare\n' \
          "$((i + 1))" "'${value_word}'" >&2
        return 1
        ;;
    esac
    case "${value_word}" in
      infisical_*) saw_vault=1 ;;
    esac
    pairs=$((pairs + 1))
  done
  # image, github_auth_id, searxng_url and drawio_url are always passed; the seven
  # vault vars joined them in the one array, so the bundle is exactly eleven pairs.
  [ "${pairs}" -eq 11 ] || fail "expected 11 --var pairs in one bundle, saw ${pairs}"
  [ "${saw_vault}" -eq 1 ] || fail "no infisical_* pair rode the bundle"
  # Contiguous from --yes onward: nothing but --var pairs follows it.
  [[ ${argv[*]} == *'--yes --var image=evo-t1-dev:latest'* ]]
  logs_absent '(^|[[:space:]])-f([[:space:]]|$)|--file' "${STUB_LOG}/docker.log"
}

# --- the push freshness guard -------------------------------------------------
#
# A push deploys the bytes this checkout holds, and nothing on the server records
# which commit they came from, so a checkout that never pulled deploys template
# bytes main has already moved past. The guard measures the resolved root against
# origin/main once, before the push loop, and refuses a checkout that is behind.
#
# The shared tool_stubs/git answers rev-parse and rev-list alike with silence and
# rc 0, which cannot drive a behind/ahead pair, so these cases put a suite-local
# git stub in this test's own bin/ (the bazel-map.bats pattern) and name the state
# each one wants. Every pre-existing case above runs without it: the fake root is
# not a git checkout, so the guard notes and proceeds, which is the same shape a
# stack without a clone takes.

# git_freshness_stub - the suite-local git the guard measures with. Every argv the
# guard sends is answered from a STUB_* the test exports; an argv it never sends is
# an error rather than a silent pass, so a guard that starts asking git something
# new fails here instead of reading the silence as a clean checkout.
git_freshness_stub() {
  cat >"${BATS_TEST_TMPDIR?}/bin/git" <<'FAKE_GIT'
#!/usr/bin/env bash
set -u
if [ -n "${STUB_LOG:-}" ]; then printf '%s\n' "git $*" >>"${STUB_LOG}/git.log"; fi
case "$*" in
  *" rev-parse --is-inside-work-tree")
    if [ -n "${STUB_GIT_NOT_A_REPO:-}" ]; then
      printf 'fatal: not a git repository (or any of the parent directories): .git\n' >&2
      exit 128
    fi
    printf 'true\n'
    ;;
  *" remote get-url origin")
    if [ -n "${STUB_GIT_NO_ORIGIN:-}" ]; then
      printf 'error: No such remote %s\n' "'origin'" >&2
      exit 2
    fi
    printf 'https://stack.invalid/evo-t1.git\n'
    ;;
  *" fetch origin")
    if [ -n "${STUB_GIT_FETCH_RC:-}" ] && [ "${STUB_GIT_FETCH_RC}" != "0" ]; then
      printf 'fatal: unable to access %s\n' "https://stack.invalid/evo-t1.git" >&2
      exit "${STUB_GIT_FETCH_RC}"
    fi
    ;;
  *" rev-parse --verify --quiet origin/main")
    if [ -n "${STUB_GIT_NO_MAIN:-}" ]; then
      exit 1
    fi
    printf '%s\n' "${STUB_GIT_MAIN_SHA:-0123456789abcdef0123456789abcdef01234567}"
    ;;
  *" rev-list --count HEAD..origin/main") printf '%s\n' "${STUB_GIT_BEHIND:-0}" ;;
  *" rev-list --count origin/main..HEAD") printf '%s\n' "${STUB_GIT_AHEAD:-0}" ;;
  *" rev-parse --abbrev-ref HEAD") printf '%s\n' "${STUB_GIT_BRANCH:-main}" ;;
  *" rev-parse --short HEAD") printf '%s\n' "${STUB_GIT_SHA:-980665e}" ;;
  *)
    printf 'stub git: unhandled argv: %s\n' "$*" >&2
    exit 127
    ;;
esac
exit 0
FAKE_GIT
  chmod 755 "${BATS_TEST_TMPDIR?}/bin/git"
}

# The refusal, word for word as the guard has to print it: the count, the two
# commands that fix it, and the escape hatch. Kept in one place because four cases
# turn on it.
REFUSAL='template push refused - this checkout is 3 commits behind origin/main, so the push would deploy stale template bytes (a stuck subagent width in a workspace is what that looks like from the inside). Pull first (git pull --ff-only) or run bazelisk run //scripts:update-stack, which pulls before it pushes; ALLOW_STALE_TEMPLATE_PUSH=1 pushes these bytes anyway.'

@test "push-template: the freshness guard runs once, before the push loop" {
  local script="${REPO_ROOT}/scripts/push-template.sh"
  local calls guard_line loop_line
  # Inside the loop it would run per template and a refused push would still have
  # pushed the ones before it; after the loop the stale bytes are already on the
  # server. One call, ahead of the loop, is the whole contract.
  calls="$(grep -cE '^[[:space:]]*template_freshness_guard ' "${script}" || true)"
  [ "${calls}" -eq 1 ] || fail "expected exactly one guard call in ${script}, found ${calls}"
  guard_line="$(grep -nE '^[[:space:]]*template_freshness_guard ' "${script}" | cut -d: -f1)"
  loop_line="$(grep -nE '^for entry in ' "${script}" | cut -d: -f1)"
  [ -n "${loop_line}" ] || fail "no push loop found in ${script}"
  [ "${guard_line}" -lt "${loop_line}" ] ||
    fail "the guard is called at line ${guard_line}, behind the push loop at ${loop_line}"
}

@test "push-template: a checkout behind origin/main is refused before anything is pushed" {
  root="$(fake_root push-template.sh)"
  running_stack
  psql_token_variant
  versions_answer "${BATS_TEST_TMPDIR}/versions.txt"
  git_freshness_stub
  export STUB_GIT_BEHIND=3
  run --separate-stderr bash "${root}/scripts/push-template.sh"
  [ "${status}" -eq 1 ]
  grep -qF -- "${REFUSAL}" <<<"${stderr}" ||
    fail "the refusal did not name the count and the way out: ${stderr}"
  # The verdict was measured rather than guessed: origin was fetched first.
  [[ "$(stub_log git)" == *"fetch origin"* ]]
  # Nothing reached the server: the loop never ran.
  logs_absent 'templates push' "${STUB_LOG}/docker.log"
}

@test "push-template: ALLOW_STALE_TEMPLATE_PUSH=1 warns about a stale checkout and pushes anyway" {
  root="$(fake_root push-template.sh)"
  running_stack
  psql_token_variant
  versions_answer "${BATS_TEST_TMPDIR}/versions.txt"
  git_freshness_stub
  export STUB_GIT_BEHIND=3 ALLOW_STALE_TEMPLATE_PUSH=1
  run --separate-stderr bash "${root}/scripts/push-template.sh" workspace
  [ "${status}" -eq 0 ]
  [[ ${output} == *"warning: ALLOW_STALE_TEMPLATE_PUSH=1 - pushing 3 commits behind origin/main"* ]]
  [[ ${output} == *"template push provenance: 980665e on main, 3 behind and 0 ahead of origin/main"* ]]
  grep -Fq -- 'coder templates push workspace --directory - --yes' "${STUB_LOG}/docker.log"
}

@test "push-template: a checkout ahead of origin/main warns and still pushes" {
  root="$(fake_root push-template.sh)"
  running_stack
  psql_token_variant
  versions_answer "${BATS_TEST_TMPDIR}/versions.txt"
  git_freshness_stub
  export STUB_GIT_AHEAD=2
  run --separate-stderr bash "${root}/scripts/push-template.sh" workspace
  [ "${status}" -eq 0 ]
  [[ ${output} == *"warning: this checkout is 2 commits ahead of origin/main - the push deploys commits main does not have yet"* ]]
  [[ ${output} == *"template push provenance: 980665e on main, 0 behind and 2 ahead of origin/main"* ]]
  grep -Fq -- 'coder templates push workspace --directory - --yes' "${STUB_LOG}/docker.log"
}

@test "push-template: an up-to-date checkout records its provenance and pushes" {
  # Both counts read 0, which is the state every other case in this suite is in by
  # accident: no refusal, no warning, and one line saying what was pushed from.
  root="$(fake_root push-template.sh)"
  running_stack
  psql_token_variant
  versions_answer "${BATS_TEST_TMPDIR}/versions.txt"
  git_freshness_stub
  run --separate-stderr bash "${root}/scripts/push-template.sh" workspace
  [ "${status}" -eq 0 ]
  [[ ${output} == *"template push provenance: 980665e on main, 0 behind and 0 ahead of origin/main"* ]]
  [[ ${output} != *"warning:"* ]]
  grep -Fq -- 'coder templates push workspace --directory - --yes' "${STUB_LOG}/docker.log"
}

@test "push-template: a checkout that cannot be measured is a note, and the push still happens" {
  # Four ways the verdict cannot be read: no repository, no origin remote, a fetch
  # that fails, and an origin/main that does not resolve. None of them is a push
  # failure - the guard refuses only a state it measured - so each names the
  # missing verdict and the push goes ahead.
  local state n=0
  for state in not-a-repo no-origin fetch-fails no-main; do
    n=$((n + 1))
    rm -rf "${BATS_TEST_TMPDIR}/root"
    root="$(fake_root push-template.sh)"
    running_stack
    psql_token_variant
    versions_answer "${BATS_TEST_TMPDIR}/versions.txt"
    git_freshness_stub
    case "${state}" in
      not-a-repo) export STUB_GIT_NOT_A_REPO=1 ;;
      no-origin) export STUB_GIT_NO_ORIGIN=1 ;;
      fetch-fails) export STUB_GIT_FETCH_RC=128 ;;
      no-main) export STUB_GIT_NO_MAIN=1 ;;
    esac
    run --separate-stderr bash "${root}/scripts/push-template.sh" workspace
    if [ "${status}" -ne 0 ]; then
      printf 'FAIL: %s exited %s: %s\n' "${state}" "${status}" "${stderr}" >&2
      return 1
    fi
    if [[ ${output} != *"pushing without a freshness verdict"* ]]; then
      printf 'FAIL: %s never said the verdict was missing\n' "${state}" >&2
      return 1
    fi
    # A state that was never measured must not read as a measured 0/0 either.
    if [[ ${output} == *"template push provenance:"* ]]; then
      printf 'FAIL: %s printed a provenance it never measured\n' "${state}" >&2
      return 1
    fi
    # The stub log is one file per test, so the push count is cumulative: n by now.
    if [ "$(grep -cF -- 'coder templates push workspace' "${STUB_LOG}/docker.log")" -ne "${n}" ]; then
      printf 'FAIL: %s did not reach the push\n' "${state}" >&2
      return 1
    fi
  done
}

@test "push-template: no git on PATH is a note, not a refusal" {
  # Driven at the seam rather than through the whole script: git shares /usr/bin
  # with bash and every tool the push needs, so a PATH without git is a PATH
  # without an interpreter. The branch itself returns before it calls anything
  # external, so an empty directory is the whole fixture.
  source_libs
  load_shell_function "${REPO_ROOT}/scripts/push-template.sh" template_freshness_guard
  root="$(fake_root push-template.sh)"
  mkdir -p "${BATS_TEST_TMPDIR}/no-git-bin"
  local note_out rc=0
  # Driven through a command substitution rather than `run`: bats' own `run` needs
  # mktemp off the PATH it is handed, and the branch under test emits builtins only,
  # so the empty PATH needs nothing in it to be captured.
  note_out="$(PATH="${BATS_TEST_TMPDIR}/no-git-bin" template_freshness_guard "${root}" 2>&1)" ||
    rc=$?
  [ "${rc}" -eq 0 ]
  [[ ${note_out} == *"git is not on PATH"*"pushing without a freshness verdict"* ]]
  # Nothing was measured, so nothing about the checkout may be claimed either.
  [[ ${note_out} != *"template push provenance:"* ]]
}

# ── template-push.sh (moved from lib.bats; keep these assertions) ──────────

# The payload files every template's main.tf reads from the staged copy; the
# template_push_one guard has to name exactly these and nothing else.
payloads=("${COMMON_PAYLOADS[@]}")

source_libs() {
  # shellcheck disable=SC1091
  source "${REPO_ROOT}/scripts/lib/common.sh"
  # shellcheck disable=SC1091
  source "${REPO_ROOT}/scripts/lib/coder_api.sh"
  # shellcheck disable=SC1091
  source "${REPO_ROOT}/scripts/lib/template-push.sh"
}

@test "template-push: template_push_one streams the dir and passes --var args through" {
  source_libs
  mkdir -p "${BATS_TEST_TMPDIR}/tpl/.terraform" "${BATS_TEST_TMPDIR}/common"
  printf '%s\n' 'resource "coder_script" "x" {}' > "${BATS_TEST_TMPDIR}/tpl/main.tf"
  printf 'junk' > "${BATS_TEST_TMPDIR}/tpl/.terraform/provider.cache"
  write_common_payloads "${BATS_TEST_TMPDIR}/common"
  export CONTAINER_API_URL="http://coder:3002"
  export session_token="kid-secret"
  export CODER_CONTAINER=stack-coder-1
  run --separate-stderr template_push_one tpl1 "${BATS_TEST_TMPDIR}/tpl" --var image=tag
  [ "${status}" -eq 0 ]
  [[ "$(stub_log_last docker)" == *"coder templates push tpl1 --directory - --yes --var image=tag"* ]]
  [[ "$(stub_log_last docker)" != *kid-secret* ]]
}

@test "template-push: an unresolved CODER_CONTAINER refuses before anything runs" {
  source_libs
  # A run that never resolved a container (daemon down, wrong service name)
  # must fail locally with a named cause — never stream a tar at nothing.
  mkdir -p "${BATS_TEST_TMPDIR}/tpl-nopc" "${BATS_TEST_TMPDIR}/common"
  printf '%s\n' 'resource "coder_script" "w" {}' > "${BATS_TEST_TMPDIR}/tpl-nopc/main.tf"
  write_common_payloads "${BATS_TEST_TMPDIR}/common"
  export CONTAINER_API_URL="http://coder:3002"
  export session_token="kid-secret"
  run --separate-stderr template_push_one tpl4 "${BATS_TEST_TMPDIR}/tpl-nopc"
  [ "${status}" -eq 1 ]
  [[ ${stderr} == *"no coder container was resolved (CODER_CONTAINER is empty) - nothing was pushed"* ]]
  [ -z "$(stub_log docker)" ]
  [ -z "$(stub_log coder)" ]
}

@test "template-push: the seed payloads ride inside the pushed tar" {
  source_libs
  # The server-side Terraform reads GROK_BUILD_AGENTS.md (file(), into the
  # startup script), notes-setup.sh (file(), into the same script) and
  # vscode-alt.svg (filebase64(), into the editor icon) from inside the pushed
  # copy, so the staging must drop all three common copies into the tar and
  # .terraform/ must stay out. The sink DOCKER_BIN stands in
  # for `docker exec -i`: it drains stdin into a file instead of
  # exec'ing the coder stub, which is how the tar stream becomes inspectable.
  mkdir -p "${BATS_TEST_TMPDIR}/tpl/.terraform" "${BATS_TEST_TMPDIR}/common"
  printf '%s\n' 'resource "coder_script" "x" {}' > "${BATS_TEST_TMPDIR}/tpl/main.tf"
  printf 'junk' > "${BATS_TEST_TMPDIR}/tpl/.terraform/provider.cache"
  write_common_payloads "${BATS_TEST_TMPDIR}/common"
  printf '%s\n' '#!/usr/bin/env bash' 'cat > "${STUB_LOG}/push.tar"' > "${BATS_TEST_TMPDIR}/bin/tar-sink"
  chmod 755 "${BATS_TEST_TMPDIR}/bin/tar-sink"
  export DOCKER_BIN=tar-sink
  export CODER_CONTAINER=stack-coder-1
  template_push_one tpl1 "${BATS_TEST_TMPDIR}/tpl"
  if [ ! -f "${STUB_LOG}/push.tar" ]; then
    printf 'FAIL: no tar stream reached the sink\n' >&2
    return 1
  fi
  tar -tf "${STUB_LOG}/push.tar" > "${BATS_TEST_TMPDIR}/members.txt"
  grep -Fxq './main.tf' "${BATS_TEST_TMPDIR}/members.txt"
  local payload
  for payload in "${payloads[@]}"; do
    grep -Fxq "./${payload}" "${BATS_TEST_TMPDIR}/members.txt"
  done
  if grep -qF '.terraform' "${BATS_TEST_TMPDIR}/members.txt"; then
    printf 'leak: .terraform reached the pushed tar\n' >&2
    return 1
  fi
}

@test "template-push: runfiles symlinks land as regular files in the tar" {
  source_libs
  # bazelisk run materializes templates/** as symlinks into the execroot.
  # Coder unpacks the archive in an empty workdir and does not follow those
  # host paths, so a stored symlink plans as "No configuration files".
  mkdir -p "${BATS_TEST_TMPDIR}/real" "${BATS_TEST_TMPDIR}/runfiles/tpl" \
    "${BATS_TEST_TMPDIR}/runfiles/common"
  printf '%s\n' 'resource "coder_script" "x" {}' >"${BATS_TEST_TMPDIR}/real/main.tf"
  printf '%s\n' 'startup-body' >"${BATS_TEST_TMPDIR}/real/startup.sh.tftpl"
  write_common_payloads "${BATS_TEST_TMPDIR}/real"
  printf '%s\n' 'notes_materialize() { :; }' >"${BATS_TEST_TMPDIR}/real/notes-setup.sh"
  ln -s "${BATS_TEST_TMPDIR}/real/main.tf" "${BATS_TEST_TMPDIR}/runfiles/tpl/main.tf"
  ln -s "${BATS_TEST_TMPDIR}/real/startup.sh.tftpl" "${BATS_TEST_TMPDIR}/runfiles/tpl/startup.sh.tftpl"
  local payload
  for payload in "${payloads[@]}"; do
    ln -s "${BATS_TEST_TMPDIR}/real/${payload}" "${BATS_TEST_TMPDIR}/runfiles/common/${payload}"
  done
  printf '%s\n' '#!/usr/bin/env bash' 'cat > "${STUB_LOG}/push.tar"' >"${BATS_TEST_TMPDIR}/bin/tar-sink"
  chmod 755 "${BATS_TEST_TMPDIR}/bin/tar-sink"
  export DOCKER_BIN=tar-sink
  export CODER_CONTAINER=stack-coder-1
  template_push_one tpl-runfiles "${BATS_TEST_TMPDIR}/runfiles/tpl"
  if [ ! -f "${STUB_LOG}/push.tar" ]; then
    printf 'FAIL: no tar stream reached the sink\n' >&2
    return 1
  fi
  tar -tvf "${STUB_LOG}/push.tar" >"${BATS_TEST_TMPDIR}/listing.txt"
  # One alternation over every staged name, built from the same array the guard
  # test counts, so a payload added there cannot pass this check unnamed.
  local symlink_re='main\.tf|startup\.sh\.tftpl'
  for payload in "${payloads[@]}"; do
    symlink_re+='|'"${payload//./\\.}"
  done
  if grep -E "${symlink_re}" "${BATS_TEST_TMPDIR}/listing.txt" | grep -q ' -> '; then
    printf 'FAIL: archive stored a symlink instead of file contents:\n%s\n' "$(cat "${BATS_TEST_TMPDIR}/listing.txt")" >&2
    return 1
  fi
  mkdir -p "${BATS_TEST_TMPDIR}/extracted"
  tar -xf "${STUB_LOG}/push.tar" -C "${BATS_TEST_TMPDIR}/extracted"
  [ -f "${BATS_TEST_TMPDIR}/extracted/main.tf" ]
  [ ! -L "${BATS_TEST_TMPDIR}/extracted/main.tf" ]
  [ "$(cat "${BATS_TEST_TMPDIR}/extracted/main.tf")" = 'resource "coder_script" "x" {}' ]
  [ "$(cat "${BATS_TEST_TMPDIR}/extracted/startup.sh.tftpl")" = 'startup-body' ]
  [ "$(cat "${BATS_TEST_TMPDIR}/extracted/GROK_BUILD_AGENTS.md")" = '# Role' ]
  [ "$(cat "${BATS_TEST_TMPDIR}/extracted/vscode-alt.svg")" = '<svg/>' ]
  [ "$(cat "${BATS_TEST_TMPDIR}/extracted/notes-setup.sh")" = 'notes_materialize() { :; }' ]
  [ "$(cat "${BATS_TEST_TMPDIR}/extracted/tmux.conf")" = 'set -g mouse on' ]
  [ "$(cat "${BATS_TEST_TMPDIR}/extracted/ez-skillify.SKILL.md")" = '# skill' ]
  [ "$(cat "${BATS_TEST_TMPDIR}/extracted/ez-create-skill.SKILL.md")" = '# skill' ]
  [ "$(cat "${BATS_TEST_TMPDIR}/extracted/stack-skills.sh.tftpl")" = '#!/bin/bash' ]
  [ "$(cat "${BATS_TEST_TMPDIR}/extracted/reflect-seed.sh.tftpl")" = '#!/bin/bash' ]
  [ "$(cat "${BATS_TEST_TMPDIR}/extracted/agents-seed.sh.tftpl")" = '#!/bin/bash' ]
  [ "$(cat "${BATS_TEST_TMPDIR}/extracted/stack-fleet.sh.tftpl")" = '#!/bin/bash' ]
  [ "$(cat "${BATS_TEST_TMPDIR}/extracted/explorer.AGENT.md")" = '# agent' ]
  [ "$(cat "${BATS_TEST_TMPDIR}/extracted/thorough-researcher.PERSONA.toml")" = '# persona' ]
  [ "$(cat "${BATS_TEST_TMPDIR}/extracted/bug-hunt.SKILL.md")" = '# skill' ]
}

@test "template-push: a tree without the seed payload is refused before the CLI runs" {
  source_libs
  # Without the seed the server-side Terraform would die on main.tf's file()
  # reference anyway; the point of the guard is that it fails locally, loudly,
  # and before the CLI runs, so the operator sees the missing file by name.
  mkdir -p "${BATS_TEST_TMPDIR}/tpl-noseed"
  printf '%s\n' 'resource "coder_script" "y" {}' > "${BATS_TEST_TMPDIR}/tpl-noseed/main.tf"
  export CODER_CONTAINER=stack-coder-1
  run --separate-stderr template_push_one tpl2 "${BATS_TEST_TMPDIR}/tpl-noseed"
  [ "${status}" -eq 1 ]
  local payload
  for payload in "${payloads[@]}"; do
    [[ ${stderr} == *"common/${payload} is missing"* ]]
  done
  [ "$(grep -c ' is missing' <<<"${stderr}")" -eq "${#payloads[@]}" ]
  [ -z "$(stub_log docker)" ]
  [ -z "$(stub_log coder)" ]
}

@test "template-push: a common dir missing one payload names only that payload" {
  source_libs
  # The guard lists the payloads, not the directory. For each payload in turn the
  # ones that are present must stay unnamed and the one that is gone must be
  # named - and every run must still refuse before the CLI runs.
  local gone keep
  for gone in "${payloads[@]}"; do
    rm -rf "${BATS_TEST_TMPDIR}/tpl-one" "${BATS_TEST_TMPDIR}/common"
    mkdir -p "${BATS_TEST_TMPDIR}/tpl-one" "${BATS_TEST_TMPDIR}/common"
    printf '%s\n' 'resource "coder_script" "z" {}' >"${BATS_TEST_TMPDIR}/tpl-one/main.tf"
    for keep in "${payloads[@]}"; do
      if [ "${keep}" != "${gone}" ]; then
        printf '%s\n' "payload ${keep}" >"${BATS_TEST_TMPDIR}/common/${keep}"
      fi
    done
    export CODER_CONTAINER=stack-coder-1
    run --separate-stderr template_push_one tpl-fold "${BATS_TEST_TMPDIR}/tpl-one"
    if [ "${status}" -ne 1 ]; then
      printf 'FAIL: a common dir without %s was pushed anyway\n' "${gone}" >&2
      return 1
    fi
    if [[ ${stderr} != *"common/${gone} is missing"* ]]; then
      printf 'FAIL: %s went unnamed; stderr:\n%s\n' "${gone}" "${stderr}" >&2
      return 1
    fi
    # Exactly one name in the output, so the payloads that are present stayed
    # unnamed without walking the list a second time.
    [ "$(grep -c ' is missing' <<<"${stderr}")" -eq 1 ]
    [ -z "$(stub_log docker)" ]
    [ -z "$(stub_log coder)" ]
  done
}

@test "template-push: the three payload lists name the same files" {
  # Three hand-written lists describe one set: template_push_one's refusal loop, this
  # suite's COMMON_PAYLOADS, which drives the probes above, and write_common_payloads,
  # which builds the throwaway common dir they read. Add a payload to the script and
  # forget the suite and every test here still passes while a real
  # `bazelisk run //scripts:push-template` refuses - which is exactly what happened
  # when the terminal launchers moved into their own coder_script body.
  local script_list stub_list
  script_list="$(sed -n '/^  for payload in/,/; do$/p' "${REPO_ROOT}/scripts/lib/template-push.sh" |
    sed -e 's/^  for payload in//' -e 's/; do$//' -e 's/\\$//' \
      -e 's/^[[:space:]]*//' -e 's/[[:space:]]*$//' | grep -v '^$' | sort -u)"
  stub_list="$(sed -n '/^write_common_payloads()/,/^}/p' "${BASH_SOURCE[0]}" |
    grep -oE '\$\{dest\}/[^"]+' | sed 's|.*/||' | sort -u)"

  [ -n "${script_list}" ] || {
    echo "the payload list in scripts/lib/template-push.sh reads as empty;" >&2
    echo "the extraction is what this test depends on, so fix it before trusting anything below" >&2
    return 1
  }
  [ "${script_list}" = "$(printf '%s\n' "${payloads[@]}" | sort -u)" ] || {
    echo "scripts/lib/template-push.sh and this suite's COMMON_PAYLOADS disagree (< suite, > script):" >&2
    diff <(printf '%s\n' "${payloads[@]}" | sort -u) <(printf '%s\n' "${script_list}") >&2
    return 1
  }
  [ "${stub_list}" = "${script_list}" ] || {
    echo "write_common_payloads and scripts/lib/template-push.sh disagree (< stub, > script):" >&2
    diff <(printf '%s\n' "${script_list}") <(printf '%s\n' "${stub_list}") >&2
    return 1
  }
}

@test "template-push: template_verify_active reads the ACTIVE row and fails without one" {
  source_libs
  export CODER_CONTAINER=stack-coder-1
  printf 'ID ACTIVE\ndeadbeef-1234-4abc-9999-aabbccddeeff Active\n' > "${BATS_TEST_TMPDIR}/out1.txt"
  export STUB_CODER_OUT="${BATS_TEST_TMPDIR}/out1.txt"
  id="$(template_verify_active tpl1)"
  [ "${id}" = "deadbeef-1234-4abc-9999-aabbccddeeff" ]

  printf 'ID ACTIVE\nnone-active-here\n' > "${BATS_TEST_TMPDIR}/out2.txt"
  export STUB_CODER_OUT="${BATS_TEST_TMPDIR}/out2.txt"
  rc=0
  template_verify_active tpl1 > "${BATS_TEST_TMPDIR}/got.txt" 2> "${BATS_TEST_TMPDIR}/got.err" || rc=$?
  [ "${rc}" -ne 0 ]
  grep -q "no active version" "${BATS_TEST_TMPDIR}/got.err"
}

@test "template-push: template_set_description skips empty text and pushes real text" {
  source_libs
  export CODER_CONTAINER=stack-coder-1
  template_set_description tpl1 ""
  [ "$(stub_log_count coder)" -eq 0 ]
  template_set_description tpl1 "General dev workspace"
  [ "$(stub_log_last coder)" = "coder templates edit tpl1 --description General dev workspace" ]
}

@test "template-push: template_set_autostop_off pins the default TTL and the activity bump" {
  source_libs
  export CODER_CONTAINER=stack-coder-1
  # Both halves of the pair travel on one `templates edit`: the default TTL is what
  # decides whether a new workspace starts with an autostop deadline, and the activity
  # bump only ever extends one.
  template_set_autostop_off tpl1
  [ "$(stub_log_last coder)" = "coder templates edit tpl1 --default-ttl 0 --activity-bump 0" ]
}

# --- the six stack-owned payload writes are marker-guarded -------------------
#
# The delegation runbook in both skill homes, ~/.coder/AGENTS.md with its ~/.agents
# INSTRUCTIONS.md twin, the shared editor settings, and the context7 cache-proxy config
# are the stack's own files. Behind a bare [ ! -f ] each froze at first boot, so a fix
# landing on main never reached a workspace that had booted once. Both twins now ask one
# predicate, stack_seed_wanted, before each of the six, which is the reseed contract
# scripts/lib/config_seed.sh states in the shape stack-skills.sh.tftpl settled on for the
# same one-argument bound: absent seeds, a marker-carrying copy gets this build's bytes
# again, a copy whose marker a person deleted stays theirs, and a link is refused.
#
# These tests read the shipped body rather than a copy of the predicate: they extract it
# from each twin and run it, so a twin that dropped the guard, the marker probe, or the
# link test that runs ahead of it fails here instead of on someone's workspace.
#
# Usage: env -u DOCKER_HOST bats tests/bats/push-template.bats
# Safety: writes only under BATS_TEST_TMPDIR.

T231_TWINS=(
  "templates/workspace/startup.sh.tftpl"
  "templates/devcontainer/startup.sh.tftpl"
)

# Pull one twin's predicate out of the body into a sourceable file and stub the boot
# vocabulary it logs through.
t231_guard() {
  local twin="$1"
  T231_HOME="${BATS_TEST_TMPDIR}/home/${twin}"
  mkdir -p "$T231_HOME"
  awk '/^stack_seed_wanted\(\)/,/^}$/' "$REPO_ROOT/$twin" >"${BATS_TEST_TMPDIR}/guard.sh"
  [ -s "${BATS_TEST_TMPDIR}/guard.sh" ] || return 1
  boot_ok() { printf 'ok: %s\n' "$1"; }
  boot_note() { printf 'note: %s\n' "$1"; }
  boot_warn() { printf 'warn: %s\n' "$1"; }
  # shellcheck source=/dev/null
  . "${BATS_TEST_TMPDIR}/guard.sh"
}

# The six targets, spelled the way the body spells them.
T231_TARGETS=(
  '$HOME/.coder/skills/grok-build-delegation/SKILL.md'
  '$HOME/.agents/skills/grok-build-delegation/SKILL.md'
  '$HOME/.coder/AGENTS.md'
  '$HOME/.agents/INSTRUCTIONS.md'
  '$shared_settings'
  '$HOME/.grok/mcp-cache-proxy/config.json'
)

@test "startup seed guard: both twins ask it before every stack-owned write" {
  local twin target body
  for twin in "${T231_TWINS[@]}"; do
    for target in "${T231_TARGETS[@]}"; do
      grep -qF -- "if stack_seed_wanted \"${target}\"; then" "${REPO_ROOT}/${twin}" || {
        echo "${twin}: nothing asks the guard before writing ${target}"
        return 1
      }
      if grep -qF -- "[ ! -f \"${target}\" ]; then" "${REPO_ROOT}/${twin}"; then
        echo "${twin}: ${target} is still behind a bare absent test"
        return 1
      fi
    done
    # The link test has to run ahead of the marker probe: grep reads a marker straight
    # through a planted symlink.
    body="$(awk '/^stack_seed_wanted\(\)/,/^}$/' "${REPO_ROOT}/${twin}")"
    [ "$(printf '%s\n' "${body}" | grep -nF -- '[ -L "$1" ]' | cut -d: -f1)" -eq 2 ] || {
      echo "${twin}: the predicate no longer tests the symlink first"
      return 1
    }
    printf '%s\n' "${body}" | grep -qF -- "managed-by: evo-t1-coder-stack" || {
      echo "${twin}: the predicate no longer asks the marker"
      return 1
    }
  done
}

@test "startup seed guard: a marker-free operator file survives the boot in both twins" {
  local twin target
  for twin in "${T231_TWINS[@]}"; do
    t231_guard "$twin" || {
      echo "${twin}: no stack_seed_wanted to extract"
      return 1
    }
    target="${T231_HOME}/AGENTS.md"
    printf 'my own rulebook, not the stack\n' >"${target}"
    run stack_seed_wanted "${target}"
    [ "${status}" -eq 1 ] || {
      echo "${twin}: the boot would overwrite a file with no stack marker"
      return 1
    }
    [ "$(cat "${target}")" = "my own rulebook, not the stack" ] || {
      echo "${twin}: the guard itself rewrote the operator's file"
      return 1
    }
    [[ "${output}" == note:*"no evo-t1-coder-stack marker"* ]] || {
      echo "${twin}: left the copy alone without saying so: [${output}]"
      return 1
    }
  done
}

@test "startup seed guard: absent seeds, a stale marker copy is written again, a link is refused" {
  local twin target outside
  for twin in "${T231_TWINS[@]}"; do
    t231_guard "$twin" || {
      echo "${twin}: no stack_seed_wanted to extract"
      return 1
    }
    target="${T231_HOME}/SKILL.md"
    run stack_seed_wanted "${target}"
    [ "${status}" -eq 0 ] || {
      echo "${twin}: refused to seed an absent file"
      return 1
    }
    [ -z "${output}" ] || {
      echo "${twin}: logged [${output}] about a file that was never there"
      return 1
    }
    printf '<!-- managed-by: evo-t1-coder-stack -->\nthe runbook from an older build\n' >"${target}"
    run stack_seed_wanted "${target}"
    [ "${status}" -eq 0 ] || {
      echo "${twin}: left a stale marker-carrying copy alone"
      return 1
    }
    outside="${T231_HOME}/elsewhere.md"
    printf 'a file outside the stack-owned set\n' >"${outside}"
    ln -s "${outside}" "${T231_HOME}/AGENTS.md"
    run stack_seed_wanted "${T231_HOME}/AGENTS.md"
    [[ "${output}" == warn:*symlink* ]] || {
      echo "${twin}: followed a symlink instead of refusing it: [${output}]"
      return 1
    }
    [ "$(cat "${outside}")" = "a file outside the stack-owned set" ] || {
      echo "${twin}: wrote through the symlink to a file outside the set"
      return 1
    }
  done
}
