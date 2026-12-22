#!/usr/bin/env bats
# shellcheck shell=bash
#
# ## dev-stack.bats — hermetic coverage for scripts/dev-stack.sh.
#
# Five things are pinned here, because they are the whole contract of the
# script: the compose project defaults to evo-t1-dev and --project-name renames
# it, the env file that carries the host ports is chosen by project, an unknown
# subcommand is a usage error rather than an arbitrary action, `status` answers
# with one-line reports when the docker CLI is dead (both CLI spellings resolve
# through the tool stubs, which can be forced to refuse every probe with
# STUB_DOCKER_RC=1 — test hosts may carry a real CLI and a live daemon), and
# `reset` refuses to destroy a stack without its confirmation flag.
#
# The whole suite skips while scripts/dev-stack.sh is absent: a suite for a
# script that does not exist yet has no right to fail the gate.
#
# docker and docker-compose are stubs. Nothing here creates a compose project or
# talks to a daemon.
#
# Usage: bazelisk test //tests:bats_dev_stack_test   (from any cwd)

bats_require_minimum_version 1.5.0

# shellcheck source=/dev/null
load 'test_helper'

REPO_ROOT=""
STACK=""

setup() {
  REPO_ROOT="$(bats_canonical_repo_root)" || skip "cannot locate the repo root (no docker-compose.yml marker)"
  STACK="${REPO_ROOT}/scripts/dev-stack.sh"
  if [ ! -f "${STACK}" ]; then
    skip "scripts/dev-stack.sh is not in the tree"
  fi
  export STUB_LOG="${BATS_TEST_TMPDIR}/stub-logs"
  mkdir -p "${STUB_LOG}"
  use_stubs docker docker-compose
  # `up` refuses before compose when a clock file the coder service bind-mounts
  # read-only has no source on this host (scripts/lib/host_state.sh:
  # host_clock_files_report), and the compose file every `up` test copies binds
  # /etc/timezone through `${STACK_TIMEZONE_SOURCE:-/etc/timezone}`, which a host may
  # genuinely not ship. Point both seams at names no scratch compose file here
  # contains, so the preflight skips and those tests drive compose exactly as they
  # did before - and so the stand-in that fills a missing timezone file finds no zone
  # to name, and writes nothing. The clock tests below move the seams onto fixtures
  # they own.
  export HOST_TIMEZONE_FILE="${BATS_TEST_TMPDIR}/clock-skipped-timezone"
  export HOST_LOCALTIME_LINK="${BATS_TEST_TMPDIR}/clock-skipped-localtime"
  # A stand-in the last test grew must never reach this one, neither as the file the
  # bind reads nor as the export that makes a `${VAR:-default}` source resolve: every
  # clock test sets that export itself, by running the verb, and every other test
  # expects it absent.
  unset STACK_TIMEZONE_SOURCE
  # And no test may write under the real ~/.local/state, which is where
  # host_timezone_bind_source puts the stand-in when nothing overrides it.
  export HOST_TIMEZONE_FALLBACK_DIR="${BATS_TEST_TMPDIR}/tz-standin"
  # The reboot tripwire (host_state.sh: host_reboot_scheduled_report) reads two more
  # pieces of live host state, and both differ from host to host: a pending shutdown
  # exists whenever an operator or an updater ran 'shutdown -r +30', and
  # /etc/apt/apt.conf.d on a desktop may genuinely carry Automatic-Reboot "true".
  # Either one left at its default would decide whether these cases see a Host reboot
  # section, so both are pinned to names this suite keeps inert. A case that wants the
  # warning plants a fixture at one of these paths itself.
  export HOST_SHUTDOWN_SCHEDULED_FILE="${BATS_TEST_TMPDIR}/no-scheduled-shutdown"
  export HOST_APT_CONF_DIR="${BATS_TEST_TMPDIR}/empty-apt-conf"
  mkdir -p "${HOST_APT_CONF_DIR}"
}

@test "dev-stack: an unknown subcommand prints the usage and touches nothing" {
  run --separate-stderr bash "${STACK}" destroy
  [ "${status}" -ne 0 ]
  assert_match "usage" 'usage: bazelisk run //scripts:dev-stack --' "${output}"
  [ "$(stub_log_count docker)" -eq 0 ]
  [ "$(stub_log_count docker-compose)" -eq 0 ]
}

@test "dev-stack: status reports an unresponsive docker CLI and still exits 0" {
  # Hermetic on every host: both CLI spellings resolve through the tool stubs,
  # and STUB_DOCKER_RC=1 makes the stubs refuse every probe (info, compose
  # version, ps), so no daemon is reachable from here. Trusting the host to
  # lack docker was the old bug — a Linux CI runner carries /usr/bin/docker
  # and a live daemon, which flipped this case from the dead-CLI shape to the
  # daemon-reachable shape and pointed `ps` at the real daemon. The
  # docker-not-on-PATH shape keeps its coverage in the helper-level
  # report_stack test, which redefines has_tool and therefore never consults
  # the PATH at all.
  run --separate-stderr env STUB_DOCKER_RC=1 bash "${STACK}" status
  [ "${status}" -eq 0 ]
  assert_match "daemon line" 'daemon: not reachable' "${output}"
  assert_match "project line" '^project: evo-t1-dev$' "${output}"
}

@test "dev-stack: the compose project is evo-t1-dev unless --project-name says otherwise" {
  run --separate-stderr bash "${STACK}" status
  [ "${status}" -eq 0 ]
  assert_match "default project" 'evo-t1-dev' "$(stub_log docker)$(stub_log docker-compose)"
}

@test "dev-stack: --project-name renames the compose project it addresses" {
  run --separate-stderr bash "${STACK}" status --project-name evo-t1-review
  [ "${status}" -eq 0 ]
  assert_match "renamed project" 'evo-t1-review' "$(stub_log docker)$(stub_log docker-compose)"
  assert_not_match "default name" 'evo-t1-dev' "$(stub_log docker)$(stub_log docker-compose)"
}

@test "dev-stack: only the dev project takes dev-stack.env as its port source" {
  # One host runs both stacks, and the env file is where the host ports live.
  # Handing dev-stack.env to a run that names the stable project would republish
  # that stack on the dev ports, so the file is chosen by project name. The
  # scratch root stands in for the checkout: only its two files matter here.
  scratch="${BATS_TEST_TMPDIR}/two-stacks"
  mkdir -p "${scratch}"
  : >"${scratch}/docker-compose.yml"
  printf 'CODER_HTTP_PORT=13001\n' >"${scratch}/dev-stack.env"

  run --separate-stderr env REPO_ROOT="${scratch}" bash "${STACK}" status
  [ "${status}" -eq 0 ]
  assert_match "dev port source" '^env-file: .*/dev-stack\.env$' "${output}"

  # A named non-dev project reads the .env beside the compose file, exactly as a
  # plain `docker compose` call would, so the dev numbers stay out of it.
  run --separate-stderr env REPO_ROOT="${scratch}" bash "${STACK}" status --project-name evo-t1-coder-stack
  [ "${status}" -eq 0 ]
  assert_match "stable port source" '^env-file: none' "${output}"
  assert_not_match "no dev ports" 'dev-stack\.env' "${output}"

  # `up` prints the compose line it is about to run, and the URL summary reads
  # its ports from the same file: both have to name the stable stack's own.
  # OBSERVABILITY_ENABLED=false pins the profile off so this stays a test about
  # the env file: the profile's own two states are pinned in the argv test below.
  run --separate-stderr env REPO_ROOT="${scratch}" OBSERVABILITY_ENABLED=false \
    bash "${STACK}" up --project-name evo-t1-coder-stack
  [ "${status}" -eq 0 ]
  assert_match "compose line" 'run: docker compose -p evo-t1-coder-stack -f .*/docker-compose\.yml up -d' "${output}"
  assert_match "password line" 'HOMEPAGE_AUTH_PASSWORD in .*/\.env ' "${output}"
}

@test "dev-stack: reset without the confirmation flag destroys nothing" {
  run --separate-stderr bash "${STACK}" reset
  assert_match "refused" 'confirm' "${output}"
  assert_not_match "no teardown" '(^| )down( |$)' "$(stub_log docker)$(stub_log docker-compose)"
}

@test "dev-stack: logs passes --tail, --follow and any service names to compose" {
  run --separate-stderr bash "${STACK}" logs --tail 200 coder
  [ "${status}" -eq 0 ]
  assert_match "tail and service" '\-p evo-t1-dev .*-f .*/docker-compose\.yml logs --tail 200 coder$' "${output}"

  # `make stack-logs ARGS="--tail 200 coder"` spells the same call with the
  # project name between the subcommand and the tail, so the flags have to
  # resolve on either side of the subcommand — and the renamed project is the one
  # that has to reach compose.
  run --separate-stderr bash "${STACK}" logs --project-name evo-t1-review --tail 200 coder
  [ "${status}" -eq 0 ]
  assert_match "renamed project" '\-p evo-t1-review .*-f .*/docker-compose\.yml logs --tail 200 coder$' "${output}"

  # -f belongs to --file; --follow is the flag that follows, and it is the one
  # the usage block advertises.
  run --separate-stderr bash "${STACK}" logs --follow --tail 5 coder litellm
  [ "${status}" -eq 0 ]
  assert_match "follow" '\-f .*/docker-compose\.yml logs -f --tail 5 coder litellm$' "${output}"
}

@test "dev-stack: OBSERVABILITY_ENABLED decides whether compose is told about the profile" {
  # The bundle's six services all carry profiles: ["observability"] in
  # docker-compose.yml, so a compose call without --profile never brings them up
  # and one with it does. One key decides that in one place, so status, logs, up
  # and down cannot disagree about which stack they are addressing.
  local log="${STUB_LOG}/docker.log"

  : >"${log}"
  run --separate-stderr env OBSERVABILITY_ENABLED=false bash "${STACK}" logs --tail 20 coder
  [ "${status}" -eq 0 ]
  assert_not_match "off: no profile word reaches compose" 'observability' "$(stub_log docker)"

  : >"${log}"
  run --separate-stderr env OBSERVABILITY_ENABLED=true bash "${STACK}" logs --tail 20 coder
  [ "${status}" -eq 0 ]
  assert_match "on: the two profile words reach compose in order" \
    '\-p evo-t1-dev --profile observability -f .*/docker-compose\.yml logs --tail 20 coder$' \
    "$(stub_log docker)"

  # Unset is the shipped default: .env.example carries OBSERVABILITY_ENABLED=true,
  # so a fresh clone gets the bundle and the on answer must not need the key.
  : >"${log}"
  run --separate-stderr env -u OBSERVABILITY_ENABLED bash "${STACK}" logs --tail 20 coder
  [ "${status}" -eq 0 ]
  assert_match "unset: on by default" \
    '\-\-profile observability -f .*/docker-compose\.yml logs --tail 20 coder$' "$(stub_log docker)"

  # A value that is not one of truthy's four spellings is off, not on: a typo in
  # the file must not silently publish the metrics stack.
  : >"${log}"
  run --separate-stderr env OBSERVABILITY_ENABLED=maybe bash "${STACK}" logs --tail 20 coder
  [ "${status}" -eq 0 ]
  assert_not_match "junk: treated as off" 'observability' "$(stub_log docker)"
}

@test "dev-stack: INFISICAL_ENABLED decides whether compose is told about the secrets profile" {
  # The vault's three services carry profiles: ["secrets"] in docker-compose.yml,
  # so the same argv seam decides them: compose_prefix/run_compose append what
  # compose_infisical_args prints (scripts/lib/infisical.sh:329) after the
  # observability words and before -f.
  local log="${STUB_LOG}/docker.log"

  : >"${log}"
  run --separate-stderr env INFISICAL_ENABLED=false bash "${STACK}" logs --tail 20 coder
  [ "${status}" -eq 0 ]
  assert_not_match "off: no profile word reaches compose" 'secrets' "$(stub_log docker)"

  : >"${log}"
  run --separate-stderr env INFISICAL_ENABLED=true bash "${STACK}" logs --tail 20 coder
  [ "${status}" -eq 0 ]
  assert_match "on: the four profile words reach compose in order" \
    '\-p evo-t1-dev --profile observability --profile secrets -f .*/docker-compose\.yml logs --tail 20 coder$' \
    "$(stub_log docker)"

  # Unset is the shipped default and it means OFF here, the deliberate asymmetry
  # with OBSERVABILITY_ENABLED above, which answers ON to the same unset. One call
  # settles both halves: the bundle is addressed, the vault is not.
  : >"${log}"
  run --separate-stderr env -u INFISICAL_ENABLED bash "${STACK}" logs --tail 20 coder
  [ "${status}" -eq 0 ]
  assert_match "unset: off by default while the bundle stays on" \
    '\-\-profile observability -f .*/docker-compose\.yml logs --tail 20 coder$' "$(stub_log docker)"
  assert_not_match "unset: no secrets word reaches compose" 'secrets' "$(stub_log docker)"

  # A value that is not one of truthy's four spellings is off, not on: a typo in
  # the file must not start a vault nobody configured.
  : >"${log}"
  run --separate-stderr env INFISICAL_ENABLED=maybe bash "${STACK}" logs --tail 20 coder
  [ "${status}" -eq 0 ]
  assert_not_match "junk: treated as off" 'secrets' "$(stub_log docker)"
}

# --- the vault feeds the env file compose renders from --------------------------
# `up` is the seam: when INFISICAL_ENABLED is on it refreshes the env file from
# Infisical before compose interpolates it, so a credential rotated in the vault
# reaches coder, litellm, homepage, hermes, grafana and searxng on that bring-up
# instead of waiting for a human to run the pull verb. What is pinned here is the
# call the deploy makes - the fetch itself is pinned in infisical_lib.bats - so the
# driver replaces infisical_pull with a recorder that cannot reach a vault. Each
# call it takes appends the env-file argument to $PULL_LOG and answers $VAULT_RC.

vault_up_driver() {
  local f="${BATS_TEST_TMPDIR}/vault-up.sh"
  cat >"${f}" <<'DRV'
#!/usr/bin/env bash
source "$1"
infisical_pull() {
  printf '%s\n' "${1:-}" >>"${PULL_LOG}"
  return "${VAULT_RC:-0}"
}
main up
DRV
  printf '%s' "${f}"
}

# vault_workspace - a scratch checkout holding only what `up` needs to resolve.
vault_workspace() {
  local workspace="${1}"
  mkdir -p "${workspace}"
  cp "${REPO_ROOT}/docker-compose.yml" "${workspace}/docker-compose.yml"
  printf 'CODER_HTTP_PORT=13001\n' >"${workspace}/dev-stack.env"
}

@test "dev-stack: up pulls the env file from the vault before compose renders" {
  # The order is the whole requirement: compose interpolates ${VAR} when it parses
  # the file, so a fetch that lands after `up -d` is a fetch no container saw.
  workspace="$(make_scratch)/workspace"
  vault_workspace "${workspace}"
  pull_log="${BATS_TEST_TMPDIR}/pulls.log"
  : >"${pull_log}"

  run --separate-stderr env -u REPO_ROOT -u GITHUB_WORKSPACE \
    BUILD_WORKSPACE_DIRECTORY="${workspace}" OBSERVABILITY_ENABLED=false \
    INFISICAL_ENABLED=true PULL_LOG="${pull_log}" VAULT_RC=0 \
    bash "$(vault_up_driver)" "${STACK}"
  [ "${status}" -eq 0 ]
  assert_match "phase line" '^-> vault: refreshing the env file from Infisical$' "${output}"
  assert_eq "exactly one pull" "1" "$(wc -l <"${pull_log}" | tr -d '[:space:]')"
  assert_eq "the file compose reads" "${workspace}/dev-stack.env" "$(cat "${pull_log}")"

  local phase_line compose_line
  phase_line="$(grep -nF -e '-> vault: refreshing' <<<"${output}" | head -n1 | cut -d: -f1 || true)"
  compose_line="$(grep -nF -e 'up -d' <<<"${output}" | head -n1 | cut -d: -f1 || true)"
  [ -n "${phase_line}" ] && [ -n "${compose_line}" ]
  [ "${phase_line}" -lt "${compose_line}" ]
}

@test "dev-stack: up with the vault flag off fetches nothing and says nothing about it" {
  # Off is the shipped default, and the off path is byte-identical to the one that
  # predates the vault: no call, no phase line, no warning. The `infisical:` row in
  # the endpoint summary is not part of this branch - it is an URL line that prints
  # whatever the flag says - so the assertions name the fetch, not the report.
  workspace="$(make_scratch)/workspace"
  vault_workspace "${workspace}"
  pull_log="${BATS_TEST_TMPDIR}/pulls.log"

  : >"${pull_log}"
  run --separate-stderr env -u REPO_ROOT -u GITHUB_WORKSPACE \
    BUILD_WORKSPACE_DIRECTORY="${workspace}" OBSERVABILITY_ENABLED=false \
    INFISICAL_ENABLED=false PULL_LOG="${pull_log}" VAULT_RC=0 \
    bash "$(vault_up_driver)" "${STACK}"
  [ "${status}" -eq 0 ]
  assert_eq "false: no pull" "0" "$(wc -l <"${pull_log}" | tr -d '[:space:]')"
  assert_not_match "false: no phase line" 'vault' "${output}"
  assert_not_match "false: no vault warning" 'not refreshed from Infisical' "${output}"
  assert_match "false: compose still runs" 'up -d' "$(stub_log docker)"

  # Unset is what a fresh clone carries, and it means off here.
  : >"${pull_log}"
  run --separate-stderr env -u REPO_ROOT -u GITHUB_WORKSPACE -u INFISICAL_ENABLED \
    BUILD_WORKSPACE_DIRECTORY="${workspace}" OBSERVABILITY_ENABLED=false \
    PULL_LOG="${pull_log}" VAULT_RC=0 \
    bash "$(vault_up_driver)" "${STACK}"
  [ "${status}" -eq 0 ]
  assert_eq "unset: no pull" "0" "$(wc -l <"${pull_log}" | tr -d '[:space:]')"
  assert_not_match "unset: no phase line" 'vault' "${output}"
  assert_match "unset: compose still runs" 'up -d' "$(stub_log docker)"
}

@test "dev-stack: an unreachable vault is one warning and the stack comes up anyway" {
  # A dev stack whose vault is down must still come up: the env file keeps the
  # credentials it already has, and the warning names the retry rather than the
  # key, because a key name is the half of the pair a log must not carry.
  workspace="$(make_scratch)/workspace"
  vault_workspace "${workspace}"
  pull_log="${BATS_TEST_TMPDIR}/pulls.log"
  : >"${pull_log}"

  run --separate-stderr env -u REPO_ROOT -u GITHUB_WORKSPACE \
    BUILD_WORKSPACE_DIRECTORY="${workspace}" OBSERVABILITY_ENABLED=false \
    INFISICAL_ENABLED=true PULL_LOG="${pull_log}" VAULT_RC=1 \
    bash "$(vault_up_driver)" "${STACK}"
  [ "${status}" -eq 0 ]
  assert_eq "still exactly one attempt" "1" "$(wc -l <"${pull_log}" | tr -d '[:space:]')"
  assert_match "one warning naming the file" \
    '^warning: the env file was not refreshed from Infisical; .*/dev-stack\.env keeps the credentials it already has' \
    "${output}"
  assert_eq "one such warning" "1" \
    "$(grep -c -e 'not refreshed from Infisical' <<<"${output}" || true)"
  assert_match "it names the retry" \
    'bazelisk run //scripts:infisical -- pull' "${output}"
  assert_match "the bring-up continued" 'up -d' "$(stub_log docker)"
  assert_match "the summary still closes the run" '^summary: ' "${output}"
}

# ── Helper-level coverage ----------------------------------------------------
# The tests above drive the script as a whole; the ones below the rule load one
# helper at a time (tests/extract_fn.py), because //tests:shell_inventory fails
# when a function under scripts/ is named by no asserting test. docker and
# docker-compose are still stubs: nothing here reaches a daemon.

load_fn() {
  load_shell_function "${REPO_ROOT}/$1" "$2"
}

@test "dev-stack: resolve_repo_root needs a compose file AND a docker CLI" {
  load_fn scripts/lib/common.sh has_tool
  load_fn scripts/dev-stack.sh resolve_repo_root
  SELF_DIR="${REPO_ROOT}"
  run resolve_repo_root
  [ "${status}" -eq 0 ]
  # ${REPO_ROOT} is the checkout under `bats` and the runfiles copy under Bazel;
  # either way it is the one directory this test knows holds docker-compose.yml.
  assert_eq "proven root" "${REPO_ROOT}" "${output}"

  # Neither half alone is proof: this scratch dir has no compose file, and the
  # shadowed has_tool says no docker CLI either, which is the sandbox case.
  scratch="${BATS_TEST_TMPDIR}/unproven"
  mkdir -p "${scratch}"
  cd "${scratch}"
  SELF_DIR="${scratch}"
  REPO_ROOT="${scratch}"
  has_tool() { return 1; }
  run resolve_repo_root
  [ "${status}" -eq 5 ]
  assert_match "unproven root" 'unresolvable repo root' "${output}"
}

@test "dev-stack: resolve_repo_root prefers BUILD_WORKSPACE_DIRECTORY over PWD" {
  # bazelisk run sets cwd to the runfiles copy (which has docker-compose.yml)
  # and BUILD_WORKSPACE_DIRECTORY to the checkout. Compose bind mounts and
  # `.env` have to come from the checkout: proxy/certs/ is bazelignored.
  load_fn scripts/lib/common.sh has_tool
  load_fn scripts/dev-stack.sh resolve_repo_root
  workspace="$(make_scratch)/workspace"
  runfiles="$(make_scratch)/runfiles"
  mkdir -p "${workspace}" "${runfiles}/scripts"
  touch "${workspace}/docker-compose.yml" "${runfiles}/docker-compose.yml"
  REPO_ROOT=""
  unset GITHUB_WORKSPACE
  BUILD_WORKSPACE_DIRECTORY="${workspace}"
  cd "${runfiles}"
  SELF_DIR="${runfiles}/scripts"
  run resolve_repo_root
  [ "${status}" -eq 0 ]
  assert_eq "workspace wins" "${workspace}" "${output}"
}

@test "dev-stack: status reports the BUILD_WORKSPACE_DIRECTORY compose file" {
  workspace="$(make_scratch)/workspace"
  mkdir -p "${workspace}"
  cp "${REPO_ROOT}/docker-compose.yml" "${workspace}/docker-compose.yml"
  run --separate-stderr env -u REPO_ROOT -u GITHUB_WORKSPACE \
    BUILD_WORKSPACE_DIRECTORY="${workspace}" bash "${STACK}" status
  [ "${status}" -eq 0 ]
  assert_match "workspace compose file" "file: ${workspace}/docker-compose.yml" "${output}"
}

@test "dev-stack: compose_cli and compose_prefix name the CLI and the project" {
  load_fn scripts/lib/common.sh has_tool
  load_fn scripts/dev-stack.sh compose_cli
  [ "$(compose_cli)" = "docker compose" ]
  # compose_prefix asks the flag helper for the profile words, so the helper has
  # to be loaded too: load_shell_function pulls one function, not its closure.
  load_fn scripts/lib/common.sh compose_observability_args
  load_fn scripts/lib/common.sh env_get
  load_fn scripts/lib/common.sh truthy

  PROJECT="evo-t1-review"
  COMPOSE_FILE="${REPO_ROOT}/docker-compose.yml"
  ENV_FILE=""
  load_fn scripts/dev-stack.sh compose_prefix
  # Flag off: the argv is the one this suite pinned before the bundle existed,
  # which is what an OBSERVABILITY_ENABLED=false deployment still runs.
  OBSERVABILITY_ENABLED=false
  assert_eq "no env file" \
    "docker compose -p evo-t1-review -f ${REPO_ROOT}/docker-compose.yml" \
    "$(compose_prefix)"
  # Flag unset: the default is on, and the two profile words travel as arguments
  # between the project selector and -f, so the printed prefix stays pasteable.
  unset OBSERVABILITY_ENABLED
  assert_eq "default on carries the profile" \
    "docker compose -p evo-t1-review --profile observability -f ${REPO_ROOT}/docker-compose.yml" \
    "$(compose_prefix)"
  ENV_FILE="${BATS_TEST_TMPDIR}/dev-stack.env"
  assert_match "env file" '\-\-env-file .*/dev-stack\.env' "$(compose_prefix)"
}

@test "dev-stack: default_env_file picks the host-port file by project" {
  load_fn scripts/dev-stack.sh default_env_file
  scratch="${BATS_TEST_TMPDIR}/port-file"
  mkdir -p "${scratch}"
  ENV_FILE=""
  DEV_PROJECT="evo-t1-dev"

  # No dev-stack.env beside the compose file: nothing is chosen, so compose
  # interpolates its ${VAR:-default} ports, and the shell never sees a --file.
  assert_eq "no dev-stack.env" "" "$(default_env_file "${scratch}" evo-t1-dev)"

  printf 'CODER_HTTP_PORT=13001\n' >"${scratch}/dev-stack.env"
  assert_eq "dev project" "${scratch}/dev-stack.env" "$(default_env_file "${scratch}" evo-t1-dev)"

  # Every other project is a stack of its own, so it gets no file here: that is
  # what keeps the dev port numbers out of a run aimed at the stable stack.
  assert_eq "stable project" "" "$(default_env_file "${scratch}" evo-t1-coder-stack)"
  assert_eq "review project" "" "$(default_env_file "${scratch}" evo-t1-review)"

  # An explicit --env-file still outranks the default, whoever the project is.
  ENV_FILE="${scratch}/custom.env"
  assert_eq "explicit file wins" "${scratch}/custom.env" "$(default_env_file "${scratch}" evo-t1-dev)"
}

@test "dev-stack: report_stack reports a missing docker and an unproven root" {
  load_fn scripts/lib/common.sh has_tool
  load_fn scripts/lib/common.sh env_get
  PROJECT="evo-t1-dev"
  COMPOSE_FILE=""
  ENV_FILE=""
  load_fn scripts/dev-stack.sh report_stack
  load_fn scripts/dev-stack.sh compose_cli
  load_fn scripts/dev-stack.sh compose_prefix
  # report_stack builds its `command:` line through compose_prefix, which needs
  # the profile helper present even in the branches that never print it.
  load_fn scripts/lib/common.sh compose_observability_args
  load_fn scripts/lib/common.sh truthy

  # No docker CLI at all: four lines, and the report still exits 0.
  has_tool() { return 1; }
  run report_stack
  [ "${status}" -eq 0 ]
  assert_match "docker line" '^docker: not on PATH' "${output}"
  assert_match "daemon line" '^daemon: not checked' "${output}"

  # docker on PATH but no proven checkout: the file line says so, and the `ps`
  # command that would have needed a compose file is never built.
  has_tool() { command -v "${1}" >/dev/null 2>&1; }
  run report_stack
  [ "${status}" -eq 0 ]
  assert_match "no compose file" 'no candidate holds' "${output}"
  assert_not_match "no ps" ' ps$' "${output}"
}

@test "dev-stack: report_urls prints the origins and where the password lives" {
  load_fn scripts/lib/common.sh env_get
  load_fn scripts/dev-stack.sh report_urls
  ENV_FILE="${BATS_TEST_TMPDIR}/dev-stack.env"
  COMPOSE_FILE="${REPO_ROOT}/docker-compose.yml"
  cat >"${ENV_FILE}" <<'ENV'
STACK_LAN_HOST=box.example
CODER_HTTP_PORT=13001
LITELLM_PORT=14000
KASM_UI_PORT=14443
HOMEPAGE_HTTPS_PORT=1443
GRAFANA_PORT=13005
PROMETHEUS_PORT=19090
STACK_DASHBOARD_URL=https://dashboard.example
STACK_CODER_URL=https://coder.example
STACK_LITELLM_URL=http://litellm.example:14000
HOMEPAGE_AUTH_PASSWORD=s3cr3t-not-printed
ENV
  run report_urls
  [ "${status}" -eq 0 ]
  assert_match "dashboard origin" '^dashboard: https://dashboard.example$' "${output}"
  assert_match "litellm origin" '^litellm: +http://litellm.example:14000$' "${output}"
  assert_match "hermes origin" '^hermes: +http://box.example:9120$' "${output}"
  # The bundle's two published endpoints: Grafana rides the LAN host, Prometheus
  # is printed on 127.0.0.1 because that is the only address compose publishes
  # it on, and the label says so in the same line.
  assert_match "grafana origin" '^grafana: +http://box\.example:13005$' "${output}"
  assert_match "prometheus origin" '^prom: +http://127\.0\.0\.1:19090 \(loopback-only' "${output}"
  assert_match "password lives" 'HOMEPAGE_AUTH_PASSWORD in .*/dev-stack.env' "${output}"
  assert_match "next command" '^next: +bazelisk run //scripts:dev-stack -- logs' "${output}"
  assert_not_match "no secret" 's3cr3t-not-printed' "${output}"

  # An env file that does not exist keeps the port fallbacks, not empty URLs.
  # The load_fn copies run with Bats' own options; the strict-shell duplicate
  # of this case lives in the next test, where production's errexit is active.
  ENV_FILE="${BATS_TEST_TMPDIR}/missing.env"
  run report_urls
  assert_match "fallback dashboard" '^dashboard: https://localhost:443$' "${output}"
  assert_match "fallback coder" '^coder: +https://localhost:3001$' "${output}"
  assert_match "fallback hermes" '^hermes: +http://localhost:9120$' "${output}"
  assert_match "fallback grafana" '^grafana: +http://localhost:3005$' "${output}"
  assert_match "fallback prometheus" '^prom: +http://127\.0\.0\.1:9090 \(loopback-only' "${output}"

  # An exported GRAFANA_URL / PROMETHEUS_URL outranks the file, the same way the
  # six STACK_*_URL keys do: that is what an auto deploy composes for itself.
  export GRAFANA_URL='https://grafana.example' PROMETHEUS_URL='http://127.0.0.1:29090'
  run report_urls
  assert_match "grafana override" '^grafana: +https://grafana\.example$' "${output}"
  assert_match "prometheus override" '^prom: +http://127\.0\.0\.1:29090 \(loopback-only' "${output}"
  unset GRAFANA_URL PROMETHEUS_URL
}

@test "dev-stack: report_urls survives a missing env file under strict shell options" {
  # Production runs report_urls inside `set -euo pipefail`, where a failing
  # env_get would abort the whole script on a fresh clone (no .env yet). The
  # driver below reproduces those options so `run` can never mask the abort:
  # sourcing common.sh is exactly what dev-stack.sh itself does.
  local f="${BATS_TEST_TMPDIR}/strict-report-urls.sh"
  {
    printf '%s\n' '#!/usr/bin/env bash' 'set -euo pipefail' \
      "source '${REPO_ROOT}/scripts/lib/common.sh'" \
      "source '${REPO_ROOT}/tests/test_helpers.sh'" \
      "load_shell_function '${REPO_ROOT}/scripts/dev-stack.sh' report_urls" \
      "ENV_FILE='${BATS_TEST_TMPDIR}/missing.env'" \
      "COMPOSE_FILE='${REPO_ROOT}/docker-compose.yml'" \
      'report_urls'
  } > "${f}"
  chmod +x "${f}"
  run --separate-stderr bash "${f}"
  [ "${status}" -eq 0 ]
  assert_match "fallback dashboard" '^dashboard: https://localhost:443$' "${output}"
  assert_match "fallback coder" '^coder: +https://localhost:3001$' "${output}"
  assert_match "fallback hermes" '^hermes: +http://localhost:9120$' "${output}"
  assert_match "next command" '^next: +bazelisk run //scripts:dev-stack -- logs' "${output}"
}

@test "dev-stack: report_urls prints the decision row only once a box is named" {
  # The Decision classifier is box-side and no compose service answers for it, so the
  # one thing an operator can read off this report is which box the front door dials.
  # DECISION_HOST is the switch: named, the row prints with the port the env file
  # carries; blank -- what .env.example ships for a stack that never deployed the
  # model -- no row prints at all, rather than a row pointing at an empty host.
  load_fn scripts/lib/common.sh env_get
  load_fn scripts/dev-stack.sh report_urls
  ENV_FILE="${BATS_TEST_TMPDIR}/decision.env"
  COMPOSE_FILE="${REPO_ROOT}/docker-compose.yml"
  cat >"${ENV_FILE}" <<'ENV'
STACK_LAN_HOST=box.example
DECISION_HOST=decision.example
DECISION_PORT=9999
ENV
  run report_urls
  [ "${status}" -eq 0 ]
  assert_match "the box the classifier answers on" \
    '^decision: +http://decision\.example:9999 \(box-side' "${output}"
  assert_match "the row says where the front door reaches it" \
    '/v1/decisions pass-through' "${output}"

  # Unset is the shipped default and takes the row away with it.
  cat >"${ENV_FILE}" <<'ENV'
STACK_LAN_HOST=box.example
ENV
  run report_urls
  [ "${status}" -eq 0 ]
  assert_not_match "no box named, no decision row" '^decision:' "${output}"
  assert_not_match "no decision host leaks into the report" 'decision\.example' "${output}"
}

@test "dev-stack: run_compose refuses to guess and prints the command it runs" {
  load_fn scripts/lib/common.sh has_tool
  load_fn scripts/dev-stack.sh compose_cli
  load_fn scripts/dev-stack.sh run_compose
  load_fn scripts/lib/common.sh compose_observability_args
  load_fn scripts/lib/common.sh env_get
  load_fn scripts/lib/common.sh truthy
  PROJECT="evo-t1-dev"
  COMPOSE_FILE="${REPO_ROOT}/docker-compose.yml"
  ENV_FILE=""

  has_tool() { return 1; }
  run --separate-stderr run_compose ps
  [ "${status}" -eq 1 ]
  assert_match "refused" 'no compose CLI' "${stderr}"

  has_tool() { command -v "${1}" >/dev/null 2>&1; }
  # Off path: OBSERVABILITY_ENABLED=false has to leave the argv exactly as it was
  # before the bundle existed, so a stack that does not want it pays nothing.
  OBSERVABILITY_ENABLED=false
  run --separate-stderr run_compose logs --tail 20 coder
  [ "${status}" -eq 0 ]
  # The project name and the compose file travel with the subcommand: compose
  # reads them before it, and a call that leaves them out addresses whichever
  # project the calling folder implies, so this pins the whole command line.
  assert_match "command line" \
    'docker compose -p evo-t1-dev -f .*/docker-compose\.yml logs --tail 20 coder' "${output}"
  assert_match "service forwarded" ' -p evo-t1-dev -f .*/docker-compose\.yml logs --tail 20 coder$' \
    "$(stub_log docker)"

  # On path (the default): the same argv plus the two profile words, and only
  # them, between the project selector and -f.
  unset OBSERVABILITY_ENABLED
  : >"${STUB_LOG}/docker.log"
  run --separate-stderr run_compose logs --tail 20 coder
  [ "${status}" -eq 0 ]
  assert_match "command line with the profile" \
    'docker compose -p evo-t1-dev --profile observability -f .*/docker-compose\.yml logs --tail 20 coder' "${output}"
  assert_match "profile reached compose" \
    ' -p evo-t1-dev --profile observability -f .*/docker-compose\.yml logs --tail 20 coder$' \
    "$(stub_log docker)"
}

@test "dev-stack: routing_image_build_gate builds only the images its on flags name" {
  # The `up`-side half of the routing options: the profile words address the
  # services, and this gate builds the images behind them before the up that
  # starts them, so a flag flipped on in the env file cannot fail the bring-up
  # on a missing image. The end-to-end cases in the routing section drive it
  # through `up`; this one loads the function itself and replaces run_compose
  # with a recorder - the way the vault driver replaces infisical_pull - so the
  # build argv, the phase line, and the return code are asserted without a
  # compose call. docker stays the stub: `image inspect` answers "no such
  # image" by default and a present image under STUB_DOCKER_INSPECT=1.
  load_fn scripts/lib/common.sh env_get
  load_fn scripts/lib/common.sh truthy
  load_fn scripts/lib/common.sh routing_flag_on
  load_fn scripts/lib/common.sh log
  load_fn scripts/lib/common.sh phase
  load_fn scripts/dev-stack.sh routing_image_build_gate
  PROJECT="evo-t1-dev"
  COMPOSE_FILE="${REPO_ROOT}/docker-compose.yml"
  ENV_FILE=""
  unset JSON_MODE
  GATE_BUILD_LOG="${BATS_TEST_TMPDIR}/gate-builds.log"
  GATE_BUILD_RC=0
  : >"${GATE_BUILD_LOG}"
  run_compose() {
    printf '%s\n' "$*" >>"${GATE_BUILD_LOG}"
    return "${GATE_BUILD_RC}"
  }
  local envf="${BATS_TEST_TMPDIR}/routing.env"
  unset SWITCHYARD_ENABLED SWITCHYARD_API_ENABLED PAIR_ENABLED

  # Absent is off, the shipped default: nothing is inspected, nothing is
  # built, and the gate stays silent with a zero return.
  printf 'CODER_HTTP_PORT=13001\n' >"${envf}"
  : >"${STUB_LOG}/docker.log"
  run routing_image_build_gate "${envf}"
  [ "${status}" -eq 0 ]
  assert_not_match "absent: no phase line" '^-> build:' "${output}"
  assert_eq "absent: nothing is built" "" "$(cat "${GATE_BUILD_LOG}")"
  assert_not_match "absent: nothing is inspected" 'image inspect' "$(stub_log docker)"

  # All three on and the store empty: one phase line, every option's image
  # inspected, and all three built on one call in the order the flags append
  # their profile words.
  printf 'SWITCHYARD_ENABLED=true\nSWITCHYARD_API_ENABLED=true\nPAIR_ENABLED=true\n' >"${envf}"
  : >"${GATE_BUILD_LOG}"
  : >"${STUB_LOG}/docker.log"
  run routing_image_build_gate "${envf}"
  [ "${status}" -eq 0 ]
  assert_match "on: the phase line names the gate" \
    '^-> build: the routing options need their images before the up$' "${output}"
  assert_eq "on: one build call, three images in order" \
    "build switchyard switchyard-api pair" "$(cat "${GATE_BUILD_LOG}")"
  assert_match "switchyard is inspected" 'docker image inspect evo-t1-switchyard$' "$(stub_log docker)"
  assert_match "switchyard-api is inspected" 'docker image inspect evo-t1-switchyard-api$' "$(stub_log docker)"
  assert_match "pair is inspected" 'docker image inspect evo-t1-pair$' "$(stub_log docker)"

  # Junk and blank are off, the same reading every other routing flag takes.
  printf 'SWITCHYARD_ENABLED=maybe\nSWITCHYARD_API_ENABLED=0\nPAIR_ENABLED=\n' >"${envf}"
  : >"${GATE_BUILD_LOG}"
  : >"${STUB_LOG}/docker.log"
  run routing_image_build_gate "${envf}"
  [ "${status}" -eq 0 ]
  assert_not_match "junk: no phase line" '^-> build:' "${output}"
  assert_eq "junk: nothing is built" "" "$(cat "${GATE_BUILD_LOG}")"
  assert_not_match "junk: nothing is inspected" 'image inspect' "$(stub_log docker)"

  # Each option is independent: one flag on builds one image.
  printf 'SWITCHYARD_ENABLED=false\nSWITCHYARD_API_ENABLED=false\nPAIR_ENABLED=true\n' >"${envf}"
  : >"${GATE_BUILD_LOG}"
  run routing_image_build_gate "${envf}"
  [ "${status}" -eq 0 ]
  assert_eq "only the on option is built" "build pair" "$(cat "${GATE_BUILD_LOG}")"

  # The flags are on and the store already holds the images: the gate stays
  # silent and returns 0, because an image that exists is not rebuilt.
  printf 'SWITCHYARD_ENABLED=true\nSWITCHYARD_API_ENABLED=true\nPAIR_ENABLED=true\n' >"${envf}"
  : >"${GATE_BUILD_LOG}"
  export STUB_DOCKER_INSPECT=1
  run routing_image_build_gate "${envf}"
  unset STUB_DOCKER_INSPECT
  [ "${status}" -eq 0 ]
  assert_not_match "present: no phase line" '^-> build:' "${output}"
  assert_eq "present: nothing is built" "" "$(cat "${GATE_BUILD_LOG}")"

  # routing_flag_on holds the precedence the gate documents: an exported flag
  # wins over the file, in both directions.
  printf 'SWITCHYARD_ENABLED=false\nSWITCHYARD_API_ENABLED=false\nPAIR_ENABLED=false\n' >"${envf}"
  : >"${GATE_BUILD_LOG}"
  SWITCHYARD_ENABLED=true
  run routing_image_build_gate "${envf}"
  unset SWITCHYARD_ENABLED
  [ "${status}" -eq 0 ]
  assert_eq "the export turned its option on against the file" "build switchyard" "$(cat "${GATE_BUILD_LOG}")"

  printf 'SWITCHYARD_ENABLED=true\nSWITCHYARD_API_ENABLED=true\nPAIR_ENABLED=true\n' >"${envf}"
  : >"${GATE_BUILD_LOG}"
  SWITCHYARD_ENABLED=false SWITCHYARD_API_ENABLED=false PAIR_ENABLED=false
  run routing_image_build_gate "${envf}"
  unset SWITCHYARD_ENABLED SWITCHYARD_API_ENABLED PAIR_ENABLED
  [ "${status}" -eq 0 ]
  assert_eq "the export kept its options off against the file" "" "$(cat "${GATE_BUILD_LOG}")"

  # A build the recorder refuses surfaces as the gate's own failure: the up
  # must not start on images that failed to build.
  printf 'SWITCHYARD_ENABLED=true\nSWITCHYARD_API_ENABLED=true\nPAIR_ENABLED=true\n' >"${envf}"
  : >"${GATE_BUILD_LOG}"
  GATE_BUILD_RC=1
  run routing_image_build_gate "${envf}"
  GATE_BUILD_RC=0
  [ "${status}" -eq 1 ]
  assert_eq "the refused build was still attempted" "build switchyard switchyard-api pair" "$(cat "${GATE_BUILD_LOG}")"
}

@test "dev-stack: up restarts coder when recent logs show postgres password auth failure" {
  workspace="$(make_scratch)/workspace"
  mkdir -p "${workspace}"
  cp "${REPO_ROOT}/docker-compose.yml" "${workspace}/docker-compose.yml"
  run --separate-stderr env -u REPO_ROOT -u GITHUB_WORKSPACE \
    BUILD_WORKSPACE_DIRECTORY="${workspace}" \
    STUB_COMPOSE_LOGS='pq: password authentication failed for user "coder"' \
    bash "${STACK}" up
  [ "${status}" -eq 0 ]
  assert_match "compose up" 'up -d' "$(stub_log docker)"
  assert_match "read coder logs" 'logs --tail 30 coder' "$(stub_log docker)"
  assert_match "bounced coder" 'restart coder' "$(stub_log docker)"
  assert_match "announced" 'restarting coder' "${output}"
}

@test "dev-stack: up does not restart coder when postgres auth is clean" {
  workspace="$(make_scratch)/workspace"
  mkdir -p "${workspace}"
  cp "${REPO_ROOT}/docker-compose.yml" "${workspace}/docker-compose.yml"
  run --separate-stderr env -u REPO_ROOT -u GITHUB_WORKSPACE \
    BUILD_WORKSPACE_DIRECTORY="${workspace}" \
    STUB_COMPOSE_LOGS='Started HTTP listener at http://0.0.0.0:3000' \
    bash "${STACK}" up
  [ "${status}" -eq 0 ]
  assert_match "compose up" 'up -d' "$(stub_log docker)"
  assert_not_match "no bounce" 'restart coder' "$(stub_log docker)"
}

@test "dev-stack: up prints db logs when compose up fails" {
  workspace="$(make_scratch)/workspace"
  mkdir -p "${workspace}"
  cp "${REPO_ROOT}/docker-compose.yml" "${workspace}/docker-compose.yml"
  run --separate-stderr env -u REPO_ROOT -u GITHUB_WORKSPACE \
    BUILD_WORKSPACE_DIRECTORY="${workspace}" \
    STUB_COMPOSE_UP_RC=1 \
    STUB_COMPOSE_LOGS='dependency failed to start: container evo-t1-prod-db-1 is unhealthy' \
    bash "${STACK}" up
  [ "${status}" -ne 0 ]
  assert_match "compose up" 'up -d' "$(stub_log docker)"
  assert_match "db logs" 'logs --tail 80 db' "$(stub_log docker)"
  assert_match "note" 'last db logs follow' "${stderr}"
  assert_match "unhealthy body" 'is unhealthy' "${output}"
  assert_not_match "no bounce" 'restart coder' "$(stub_log docker)"
}

# --- the three routing options: profiles, and the images behind them -------------
# switchyard, switchyard-api and pair are off by default and each is one compose
# profile, so two seams decide whether an operator ever sees them: the profile words
# run_compose appends to every argv, and the image the option's service runs. Both are
# driven here through the fixture env file rather than through exports, because the
# env file is what an operator edits: the flag lives in dev-stack.env, and the same
# file is what compose interpolates and what the profile helpers read.

# routing_workspace - a scratch checkout carrying the three routing options in its env
# file: the compose file the CLI resolves, plus a dev-stack.env holding
# SWITCHYARD_ENABLED, SWITCHYARD_API_ENABLED and PAIR_ENABLED at <value>. The dev
# project is the one that takes dev-stack.env as its port source
# (scripts/dev-stack.sh: default_env_file), so the flags ride the file compose reads.
# <value> `unset` writes the file with no routing keys at all, which is the shape a
# fresh clone carries.
routing_workspace() {
  local workspace="${1}" value="${2:-false}"
  mkdir -p "${workspace}"
  cp "${REPO_ROOT}/docker-compose.yml" "${workspace}/docker-compose.yml"
  printf 'CODER_HTTP_PORT=13001\n' >"${workspace}/dev-stack.env"
  if [ "${value}" = "unset" ]; then
    return 0
  fi
  printf 'SWITCHYARD_ENABLED=%s\nSWITCHYARD_API_ENABLED=%s\nPAIR_ENABLED=%s\n' \
    "${value}" "${value}" "${value}" >>"${workspace}/dev-stack.env"
}

@test "dev-stack: the three routing flags append their profile words after the two bundles" {
  # The three services carry profiles: ["switchyard"], ["switchyard-api"] and
  # ["pair"] in docker-compose.yml, so a call without the words never brings them up
  # and one with them does. The words append after the observability and secrets pair
  # and before -f -- the shape run_compose's own comment names
  # (scripts/dev-stack.sh:566) -- so `up` and `down` address the same set of services
  # the flags selected. The --env-file word sits between the project selector and the
  # profiles because the flags were read out of that very file.
  local workspace
  workspace="$(make_scratch)/workspace"
  routing_workspace "${workspace}" true

  run --separate-stderr env -u REPO_ROOT -u GITHUB_WORKSPACE \
    BUILD_WORKSPACE_DIRECTORY="${workspace}" \
    OBSERVABILITY_ENABLED=true INFISICAL_ENABLED=true \
    bash "${STACK}" logs --tail 20 coder
  [ "${status}" -eq 0 ]
  assert_match "the five profile words reach compose in order" \
    '\-p evo-t1-dev --env-file .*/dev-stack\.env --profile observability --profile secrets --profile switchyard --profile switchyard-api --profile pair -f .*/docker-compose\.yml logs --tail 20 coder$' \
    "$(stub_log docker)"
}

@test "dev-stack: routing flags off or absent append no profile word" {
  # Off is the shipped default and absent reads as off: .env.example ships the three
  # keys unset, so a fresh clone composes the argv that predates the options and pays
  # nothing for them. A junk value is off as well, the same reading the two bundle
  # flags take -- a typo in the file must not publish a service nobody configured.
  local workspace value
  for value in false unset junk; do
    workspace="$(make_scratch)/${value}"
    routing_workspace "${workspace}" "${value}"
    : >"${STUB_LOG}/docker.log"
    run --separate-stderr env -u REPO_ROOT -u GITHUB_WORKSPACE \
      BUILD_WORKSPACE_DIRECTORY="${workspace}" \
      OBSERVABILITY_ENABLED=true INFISICAL_ENABLED=true \
      bash "${STACK}" logs --tail 20 coder
    [ "${status}" -eq 0 ]
    assert_match "${value}: the two bundle words still reach compose" \
      '\-p evo-t1-dev --env-file .*/dev-stack\.env --profile observability --profile secrets -f .*/docker-compose\.yml logs --tail 20 coder$' \
      "$(stub_log docker)"
    assert_not_match "${value}: no routing word reaches compose" \
      '(switchyard|pair)' "$(stub_log docker)"
  done
}

@test "dev-stack: up builds a routing image only when its flag is on and the store lacks it" {
  # A flag flipped on in the env file cannot be allowed to fail the bring-up on a
  # missing image, so `up` inspects each option's image first and builds what is not
  # there, on the same argv as the up that follows it. The docker stub answers
  # `image inspect` with "no such image" by default and with a present image under
  # STUB_DOCKER_INSPECT=1, so all three states are driven without a daemon.
  local workspace log build_line up_line

  workspace="$(make_scratch)/missing"
  routing_workspace "${workspace}" true
  : >"${STUB_LOG}/docker.log"
  run --separate-stderr env -u REPO_ROOT -u GITHUB_WORKSPACE \
    BUILD_WORKSPACE_DIRECTORY="${workspace}" \
    bash "${STACK}" up
  [ "${status}" -eq 0 ]
  assert_match "the phase line names the gate" \
    '^-> build: the routing options need their images before the up$' "${output}"
  assert_match "each option's image is inspected" \
    'docker image inspect evo-t1-switchyard$' "$(stub_log docker)"
  assert_match "all three are built on one call" \
    ' -p evo-t1-dev .*-f .*/docker-compose\.yml build switchyard switchyard-api pair$' \
    "$(stub_log docker)"
  # The order is the requirement: an image built after `up -d` is an image the up
  # already failed on.
  log="$(stub_log docker)"
  build_line="$(grep -nF -e 'build switchyard switchyard-api pair' <<<"${log}" | head -n1 | cut -d: -f1)"
  up_line="$(grep -nF -e 'up -d' <<<"${log}" | head -n1 | cut -d: -f1)"
  [ -n "${build_line}" ] && [ -n "${up_line}" ]
  [ "${build_line}" -lt "${up_line}" ]

  # Off: no flag is on, so no image is inspected and nothing is built.
  workspace="$(make_scratch)/off"
  routing_workspace "${workspace}" false
  : >"${STUB_LOG}/docker.log"
  run --separate-stderr env -u REPO_ROOT -u GITHUB_WORKSPACE \
    BUILD_WORKSPACE_DIRECTORY="${workspace}" \
    bash "${STACK}" up
  [ "${status}" -eq 0 ]
  assert_not_match "off: nothing is inspected" 'image inspect' "$(stub_log docker)"
  assert_not_match "off: nothing is built" '(^| )build ' "$(stub_log docker)"
  assert_not_match "off: no build phase" '^-> build:' "${output}"

  # Present: the flags are on and the store has the images, so the gate stays silent.
  workspace="$(make_scratch)/present"
  routing_workspace "${workspace}" true
  : >"${STUB_LOG}/docker.log"
  run --separate-stderr env -u REPO_ROOT -u GITHUB_WORKSPACE -u STUB_DOCKER_INSPECT \
    BUILD_WORKSPACE_DIRECTORY="${workspace}" STUB_DOCKER_INSPECT=1 \
    bash "${STACK}" up
  [ "${status}" -eq 0 ]
  assert_not_match "present: nothing is built" '(^| )build ' "$(stub_log docker)"
  assert_not_match "present: no build phase" '^-> build:' "${output}"
  assert_match "present: the up still runs" 'up -d' "$(stub_log docker)"
}

# --- the clock binds are proven before compose is asked -------------------------
# The coder service bind-mounts the host's timezone file and localtime link
# read-only, both with bind.create_host_path: false, so a host that ships neither
# used to fail mid-`up`: the daemon refused the create partway through the
# project, its line named no remedy, and the only advice this verb then printed
# was the db logs. `up` asks that question before compose runs. Ubuntu 26.04
# retired the timezone file outright - its tzdata postinst deletes the file and
# dpkg-reconfigure tzdata no longer writes it - so the verb first grows one
# stack-owned stand-in holding the zone this host already answers, or the zone the
# env file pins, and hands compose that path through STACK_TIMEZONE_SOURCE. Only
# what no stand-in can serve still refuses. Pinned here: the stand-in (its one note
# line, its exact content, the bring-up it unlocks, the TZ pin that names a zone for
# a host that answers none), the refusals that stay (no zone to name, a stand-in
# that cannot be grown, the vault never dialed), the silent bring-up on a host that
# carries both sources, and the two shapes the guard has to stay silent about: a
# compose file that binds neither path, and a source no answer exists for.
#
# Every fixture lives in the compose file, not just on disk: before the check
# looks at the host it asks host_state.sh:compose_binds_host_path whether a bind
# SOURCE names that path exactly, and skips a path that file does not bind. That
# is also how the setup() seam keeps the other `up` tests off this path - the
# seams name paths no compose file here binds. So a refusing case writes the
# fixture path into a `source:` line, and a proceeding case either turns that
# record into a comment or spells it so no answer exists. A `${VAR:-path}` default
# is NOT unresolvable: compose resolves it from the environment it is handed and so
# does the guard, which is what keeps the shipped
# `${STACK_TIMEZONE_SOURCE:-/etc/timezone}` bind visible to this check at all. The
# unresolvable witness is the bare `${VAR}`, which stays one on purpose.

# clock_renamed_sources <tz_src> <localtime_src> - print the shipped compose file
# with the two clock paths rewritten to the ones the test hands it. The timezone
# bind spells its source ${STACK_TIMEZONE_SOURCE:-/etc/timezone}, so this rewrites
# the default inside the braces and keeps the override: with STACK_TIMEZONE_SOURCE
# unset, which is what every `up` test here starts from, that bind is the scratch
# path, exactly as it was when the compose file named the host path plainly.
clock_renamed_sources() {
  local tz_src="${1}" localtime_src="${2}"
  sed -e "s|/etc/timezone|${tz_src}|g" \
    -e "s|/etc/localtime|${localtime_src}|g" \
    "${REPO_ROOT}/docker-compose.yml"
}

# clock_workspace <workspace> <tz_src> <localtime_src> - a scratch checkout whose
# compose file names the two clock bind sources at the paths the test hands it.
clock_workspace() {
  local workspace="${1}" tz_src="${2}" localtime_src="${3}"
  mkdir -p "${workspace}"
  clock_renamed_sources "${tz_src}" "${localtime_src}" >"${workspace}/docker-compose.yml"
}

# clock_workspace_unbound <workspace> <tz_src> <localtime_src> - a scratch checkout
# whose compose file keeps every coder-service mount but binds neither clock path:
# each `source:` record that carries one of the two paths becomes a comment that
# still names the host path, and the `target:` line stays under it. Reading the file
# as text would find both paths in it; only an exact bind-source reading tells a
# mount from a mention. The rewrite matches the PATH, so it unbinds the record
# whatever spelling the shipped file uses for that source.
clock_workspace_unbound() {
  local workspace="${1}" tz_src="${2}" localtime_src="${3}"
  mkdir -p "${workspace}"
  clock_renamed_sources "${tz_src}" "${localtime_src}" |
    sed -E \
      -e "s|^([[:space:]]*)source:[[:space:]]*.*${tz_src}.*\$|\1# unbound: ${tz_src} stays inside the image|" \
      -e "s|^([[:space:]]*)source:[[:space:]]*.*${localtime_src}.*\$|\1# unbound: ${localtime_src} stays inside the image|" \
      >"${workspace}/docker-compose.yml"
}

# clock_workspace_interpolated <workspace> <tz_src> <localtime_src> [form] - a
# scratch checkout that binds the two clock paths the way a parameterised compose
# file does. form "default" (the shipped shape, and the one the guard has to be able
# to read) spells each source ${STACK_TZ:-<path>}, which compose and this shell both
# resolve to <path> while STACK_TZ is unset. form "bare" spells it ${STACK_TZ}: no
# default, so neither has an answer for it and the guard must treat it as unbound.
clock_workspace_interpolated() {
  local workspace="${1}" tz_src="${2}" localtime_src="${3}" form="${4:-default}"
  local tz_expr lt_expr
  if [[ "${form}" == "bare" ]]; then
    tz_expr='${STACK_TZ}'
    lt_expr='${STACK_TZ}'
  else
    tz_expr="\${STACK_TZ:-${tz_src}}"
    lt_expr="\${STACK_TZ:-${localtime_src}}"
  fi
  mkdir -p "${workspace}"
  clock_renamed_sources "${tz_src}" "${localtime_src}" |
    sed -E \
      -e "s|^([[:space:]]*)source:[[:space:]]*.*${tz_src}.*\$|\1source: ${tz_expr}|" \
      -e "s|^([[:space:]]*)source:[[:space:]]*.*${localtime_src}.*\$|\1source: ${lt_expr}|" \
      >"${workspace}/docker-compose.yml"
}

# clock_zoneinfo <dir> - the one-zone tree the fix line names, under <dir>. The
# directory keeps the literal zoneinfo component because that component is what
# tells a zone name from a stray string when the fix line is composed.
clock_zoneinfo() {
  local dir="${1}"
  mkdir -p "${dir}/zoneinfo/Europe"
  : >"${dir}/zoneinfo/Europe/Berlin"
}

@test "dev-stack: up grows a stand-in for the timezone file the distro retired" {
  # The regression this branch exists for: Ubuntu 26.04 deletes /etc/timezone as
  # "now unused" and writes nothing back, so this is the shape a current LTS host
  # actually carries - no timezone file, a healthy localtime link. The bring-up has
  # to go through on one note line, with the zone read off the host's own link and
  # written to one stack-owned file, and the absent host path has to stay absent:
  # the stand-in goes under HOST_TIMEZONE_FALLBACK_DIR and nowhere else. The bind in
  # this fixture still DEFAULTS to the absent path, so the only thing between this
  # run and the refusal is the path the runner exports for compose to interpolate.
  local workspace compose clock tz lt standin
  workspace="$(make_scratch)/workspace"
  clock="${BATS_TEST_TMPDIR}/clock"
  tz="${clock}/absent-timezone"
  lt="${clock}/host-localtime"
  standin="${HOST_TIMEZONE_FALLBACK_DIR}/timezone"
  clock_workspace "${workspace}" "${tz}" "${lt}"
  compose="${workspace}/docker-compose.yml"
  clock_zoneinfo "${clock}"
  ln -s "${clock}/zoneinfo/Europe/Berlin" "${lt}"
  assert_contains_file "the bind still defaults to the absent host path" "${compose}" \
    "source: .*STACK_TIMEZONE_SOURCE:-${tz}"

  run --separate-stderr env -u REPO_ROOT -u GITHUB_WORKSPACE \
    BUILD_WORKSPACE_DIRECTORY="${workspace}" OBSERVABILITY_ENABLED=false \
    HOST_TIMEZONE_FILE="${tz}" HOST_LOCALTIME_LINK="${lt}" \
    HOST_ZONEINFO_DIR="${clock}/zoneinfo" \
    bash "${STACK}" up
  [ "${status}" -eq 0 ]

  local standin_note
  standin_note="$(grep -F -e "is absent on this host" <<<"${output}" | head -n1 || true)"
  assert_eq "one note, naming the zone the host's own link points at" \
    "note: ${tz} is absent on this host (Ubuntu 26.04 and Debian trixie retire it), so the coder service reads 'Europe/Berlin' from ${standin} instead. To retire the stand-in: printf '%s\n' Europe/Berlin | sudo tee ${tz} >/dev/null" \
    "${standin_note}"
  assert_eq "exactly one such note" "1" \
    "$(grep -c -e 'is absent on this host' <<<"${output}" || true)"
  assert_file_exists "the stand-in sits at the path the note names" "${standin}"
  assert_eq "the stand-in holds the zone" "Europe/Berlin" "$(cat "${standin}")"
  assert_eq "on one line, and nothing after it" "1" \
    "$(wc -l <"${standin}" | tr -d '[:space:]')"
  assert_not_match "nothing is refused" 'compose up refused' "${output}${stderr}"
  assert_not_match "the preflight blamed no source" '^error: ' "${stderr}"
  assert_match "compose up" 'up -d' "$(stub_log docker)"
  assert_match "compose was handed that very file" \
    " -p evo-t1-dev -f ${compose} up -d\$" "$(stub_log docker)"
  assert_file_not_exists "the host path itself was never invented" "${tz}"
}

@test "dev-stack: up comes up when the host carries both clock sources" {
  # The same compose file with both sources present: the preflight has nothing to
  # say, says nothing, grows nothing, and the bring-up is the run the tests below
  # pin. Silence here is the contract - a host that ships the file must not read a
  # note about one it has.
  local workspace compose clock tz lt
  workspace="$(make_scratch)/workspace"
  clock="${BATS_TEST_TMPDIR}/clock"
  tz="${clock}/host-timezone"
  lt="${clock}/host-localtime"
  clock_workspace "${workspace}" "${tz}" "${lt}"
  compose="${workspace}/docker-compose.yml"
  clock_zoneinfo "${clock}"
  printf 'Europe/Berlin\n' >"${tz}"
  ln -s "${clock}/zoneinfo/Europe/Berlin" "${lt}"

  run --separate-stderr env -u REPO_ROOT -u GITHUB_WORKSPACE \
    BUILD_WORKSPACE_DIRECTORY="${workspace}" OBSERVABILITY_ENABLED=false \
    HOST_TIMEZONE_FILE="${tz}" HOST_LOCALTIME_LINK="${lt}" \
    HOST_ZONEINFO_DIR="${clock}/zoneinfo" \
    bash "${STACK}" up
  [ "${status}" -eq 0 ]
  assert_not_match "nothing is refused" 'compose up refused' "${output}${stderr}"
  assert_not_match "no fix note on a healthy host" 'Fix on the host' "${output}"
  assert_not_match "no stand-in note on a host that ships the file" \
    'is absent on this host' "${output}"
  assert_match "compose up" 'up -d' "$(stub_log docker)"
  assert_match "compose was handed that very file" \
    " -p evo-t1-dev -f ${compose} up -d\$" "$(stub_log docker)"
  assert_file_not_exists "and no stand-in was grown beside it" \
    "${HOST_TIMEZONE_FALLBACK_DIR}/timezone"
}

@test "dev-stack: up proceeds when the compose file binds neither clock path" {
  # A bring-up this host cannot satisfy is only a problem if something asks for
  # it. This compose file still names both missing paths - once in the comment
  # that replaced the bind and once as a `target:` - but binds neither, so
  # refusing here would block a create no one asked the daemon to make. The seams
  # name paths that do not exist on this host, which is what makes the guard's
  # reading of the file the only thing between this run and a dead bring-up.
  local workspace bound compose tz lt log
  workspace="$(make_scratch)/workspace"
  clock="${BATS_TEST_TMPDIR}/clock"
  tz="${clock}/absent-timezone"
  lt="${clock}/absent-localtime"
  clock_workspace_unbound "${workspace}" "${tz}" "${lt}"
  compose="${workspace}/docker-compose.yml"
  assert_contains_file "the missing path is still named in the file" "${compose}" "${tz}"
  assert_not_match "but no bind source names it" "source:[[:space:]]*${tz}" "$(cat "${compose}")"

  # The control that keeps the two assertions below honest: same host, same
  # seams, and the same two paths written as a bind source, which does refuse. A
  # run that proceeded here would mean the check never fired at all.
  clock_workspace "${workspace}-bound" "${tz}" "${lt}"
  bound="${workspace}-bound/docker-compose.yml"
  log="${STUB_LOG}/docker.log"
  run --separate-stderr env -u REPO_ROOT -u GITHUB_WORKSPACE \
    BUILD_WORKSPACE_DIRECTORY="${workspace}" OBSERVABILITY_ENABLED=false \
    HOST_TIMEZONE_FILE="${tz}" HOST_LOCALTIME_LINK="${lt}" \
    HOST_ZONEINFO_DIR="${clock}/zoneinfo" \
    bash "${STACK}" up --file "${bound}"
  [ "${status}" -ne 0 ]
  assert_match "the bound spelling of the same paths is refused" \
    'compose up refused: this host lacks a clock file' "${stderr}"

  : >"${log}"
  run --separate-stderr env -u REPO_ROOT -u GITHUB_WORKSPACE \
    BUILD_WORKSPACE_DIRECTORY="${workspace}" OBSERVABILITY_ENABLED=false \
    HOST_TIMEZONE_FILE="${tz}" HOST_LOCALTIME_LINK="${lt}" \
    HOST_ZONEINFO_DIR="${clock}/zoneinfo" \
    bash "${STACK}" up --file "${compose}"
  [ "${status}" -eq 0 ]
  assert_not_match "nothing is refused" 'compose up refused' "${output}${stderr}"
  assert_not_match "the preflight stayed silent" "^error: ${tz}" "${stderr}"
  assert_match "compose up" 'up -d' "$(stub_log docker)"
  assert_match "compose was handed that very file" \
    " -p evo-t1-dev -f ${compose} up -d\$" "$(stub_log docker)"
}

@test "dev-stack: up refuses when a defaulted clock bind resolves to a missing path" {
  # `${STACK_TZ:-<path>}` is not a spelling this shell gets to walk past: compose
  # interpolates it from the environment it is handed, and host_state.sh's parser
  # applies the same rule from the same environment. That agreement is the only
  # reason the shipped `${STACK_TIMEZONE_SOURCE:-/etc/timezone}` bind is checkable
  # at all, so the defaulted form has to answer "bound" - here with both resolved
  # paths missing, and a host that names no zone, so nothing stands in.
  local workspace compose clock tz lt
  workspace="$(make_scratch)/workspace"
  clock="${BATS_TEST_TMPDIR}/clock"
  tz="${clock}/absent-timezone"
  lt="${clock}/absent-localtime"
  clock_workspace_interpolated "${workspace}" "${tz}" "${lt}"
  compose="${workspace}/docker-compose.yml"
  assert_contains_file "the defaulted source names the missing path" "${compose}" \
    "source: .*STACK_TZ:-${tz}"

  run --separate-stderr env -u REPO_ROOT -u GITHUB_WORKSPACE \
    BUILD_WORKSPACE_DIRECTORY="${workspace}" OBSERVABILITY_ENABLED=false \
    HOST_TIMEZONE_FILE="${tz}" HOST_LOCALTIME_LINK="${lt}" \
    HOST_ZONEINFO_DIR="${clock}/zoneinfo" \
    bash "${STACK}" up --file "${compose}"
  [ "${status}" -ne 0 ]
  assert_match "the resolved default is blamed" \
    "^error: ${tz} does not exist on this host" "${stderr}"
  assert_match "it says why compose would refuse" \
    'the coder service bind-mounts it read-only with create_host_path: false, so docker compose will refuse the create' \
    "${stderr}"
  assert_match "refused" 'compose up refused: this host lacks a clock file' "${stderr}"
  assert_not_match "compose never ran" 'up -d' "$(stub_log docker)"
  [ "$(stub_log_count docker)" -eq 0 ]
  assert_file_not_exists "nothing was created at the resolved source" "${tz}"
}

@test "dev-stack: up proceeds when a clock bind source cannot be resolved at all" {
  # The unresolvable witness, and the reason the rule above is not "refuse on any
  # source string". A bare `source: ${STACK_TZ}` carries no default, so neither
  # compose nor this shell has an answer for it, and the guard answers "not bound"
  # on purpose: holding the stack down over a value it cannot see would be worse
  # than letting compose - and the daemon behind it - answer for the spelling the
  # operator wrote. Both paths stay missing under it.
  local workspace bound compose clock tz lt log
  workspace="$(make_scratch)/workspace"
  clock="${BATS_TEST_TMPDIR}/clock"
  tz="${clock}/absent-timezone"
  lt="${clock}/absent-localtime"
  clock_workspace_interpolated "${workspace}" "${tz}" "${lt}" bare
  compose="${workspace}/docker-compose.yml"
  assert_contains_file "the source is the bare interpolation" "${compose}" \
    "source:[[:space:]]*[^[:space:]]*STACK_TZ[^[:space:]]*$"
  assert_not_match "carrying no default to resolve" 'STACK_TZ:-' "$(cat "${compose}")"

  # Same control as the case above: the literal spelling of those two sources,
  # which this host cannot satisfy, does refuse. Without it, a run that proceeded
  # here could just mean the check never fired.
  clock_workspace "${workspace}-bound" "${tz}" "${lt}"
  bound="${workspace}-bound/docker-compose.yml"
  log="${STUB_LOG}/docker.log"
  run --separate-stderr env -u REPO_ROOT -u GITHUB_WORKSPACE \
    BUILD_WORKSPACE_DIRECTORY="${workspace}" OBSERVABILITY_ENABLED=false \
    HOST_TIMEZONE_FILE="${tz}" HOST_LOCALTIME_LINK="${lt}" \
    HOST_ZONEINFO_DIR="${clock}/zoneinfo" \
    bash "${STACK}" up --file "${bound}"
  [ "${status}" -ne 0 ]
  assert_match "the bound spelling of the same paths is refused" \
    'compose up refused: this host lacks a clock file' "${stderr}"

  : >"${log}"
  run --separate-stderr env -u REPO_ROOT -u GITHUB_WORKSPACE \
    BUILD_WORKSPACE_DIRECTORY="${workspace}" OBSERVABILITY_ENABLED=false \
    HOST_TIMEZONE_FILE="${tz}" HOST_LOCALTIME_LINK="${lt}" \
    HOST_ZONEINFO_DIR="${clock}/zoneinfo" \
    bash "${STACK}" up --file "${compose}"
  [ "${status}" -eq 0 ]
  assert_not_match "nothing is refused" 'compose up refused' "${output}${stderr}"
  assert_not_match "the preflight stayed silent" "^error: ${tz}" "${stderr}"
  assert_match "compose up" 'up -d' "$(stub_log docker)"
  assert_match "compose was handed that very file" \
    " -p evo-t1-dev -f ${compose} up -d\$" "$(stub_log docker)"
}

@test "dev-stack: up follows a defaulted clock bind through the environment" {
  # The other half of resolving `${VAR:-path}` the way compose does: the value wins
  # over the default, so the path this check reads is the path the run would really
  # mount. The fixture holds both halves apart - the default inside the braces names
  # one file, STACK_TZ names another - and the two runs move only the environment.
  # The first run has the DEFAULT on disk and the env path missing, and still
  # refuses for the env path; the second has the default missing and the env path
  # present, and comes up.
  local workspace compose clock env_tz tz lt log
  workspace="$(make_scratch)/workspace"
  clock="${BATS_TEST_TMPDIR}/clock"
  mkdir -p "${clock}"
  env_tz="${clock}/env-timezone"
  tz="${clock}/default-timezone"
  lt="${clock}/absent-localtime"
  clock_workspace_interpolated "${workspace}" "${tz}" "${lt}"
  compose="${workspace}/docker-compose.yml"
  printf 'Europe/Berlin\n' >"${tz}"
  log="${STUB_LOG}/docker.log"

  run --separate-stderr env -u REPO_ROOT -u GITHUB_WORKSPACE \
    BUILD_WORKSPACE_DIRECTORY="${workspace}" OBSERVABILITY_ENABLED=false \
    STACK_TZ="${env_tz}" \
    HOST_TIMEZONE_FILE="${env_tz}" HOST_LOCALTIME_LINK="${lt}" \
    HOST_ZONEINFO_DIR="${clock}/zoneinfo" \
    bash "${STACK}" up --file "${compose}"
  [ "${status}" -ne 0 ]
  assert_match "it checked the path the environment answers" \
    "^error: ${env_tz} does not exist on this host" "${stderr}"
  assert_not_match "not the default sitting inside the braces" "^error: ${tz} " "${stderr}"
  assert_match "refused" 'compose up refused: this host lacks a clock file' "${stderr}"
  [ "$(stub_log_count docker)" -eq 0 ]

  : >"${log}"
  printf 'Europe/Berlin\n' >"${env_tz}"
  rm -f "${tz}"
  run --separate-stderr env -u REPO_ROOT -u GITHUB_WORKSPACE \
    BUILD_WORKSPACE_DIRECTORY="${workspace}" OBSERVABILITY_ENABLED=false \
    STACK_TZ="${env_tz}" \
    HOST_TIMEZONE_FILE="${env_tz}" HOST_LOCALTIME_LINK="${lt}" \
    HOST_ZONEINFO_DIR="${clock}/zoneinfo" \
    bash "${STACK}" up --file "${compose}"
  [ "${status}" -eq 0 ]
  assert_not_match "nothing is refused once that path exists" \
    'compose up refused' "${output}${stderr}"
  assert_match "compose up" 'up -d' "$(stub_log docker)"
  assert_match "compose was handed that very file" \
    " -p evo-t1-dev -f ${compose} up -d\$" "$(stub_log docker)"
}

@test "dev-stack: up still refuses when the host cannot name a zone to stand in" {
  # The stand-in is only ever grown from a zone somebody named. This host has no
  # timezone file, no localtime link, no zoneinfo tree and no TZ in the env file, so
  # there is nothing honest to write and the bring-up still refuses - with the
  # remedy, and with nothing created anywhere. An empty stand-in would move the UTC
  # bug inside the container, which is the one outcome this seam exists to prevent.
  local workspace clock tz lt fix_line
  workspace="$(make_scratch)/workspace"
  clock="${BATS_TEST_TMPDIR}/clock"
  tz="${clock}/absent-timezone"
  lt="${clock}/absent-localtime"
  clock_workspace "${workspace}" "${tz}" "${lt}"

  run --separate-stderr env -u REPO_ROOT -u GITHUB_WORKSPACE \
    BUILD_WORKSPACE_DIRECTORY="${workspace}" OBSERVABILITY_ENABLED=false \
    HOST_TIMEZONE_FILE="${tz}" HOST_LOCALTIME_LINK="${lt}" \
    HOST_ZONEINFO_DIR="${clock}/zoneinfo" \
    bash "${STACK}" up
  [ "${status}" -ne 0 ]
  assert_match "the error names the missing source" \
    "^error: ${tz} does not exist on this host" "${stderr}"
  assert_match "it says why compose would refuse" \
    'the coder service bind-mounts it read-only with create_host_path: false, so docker compose will refuse the create' \
    "${stderr}"

  fix_line="$(grep -F -e "sudo tee ${tz} >/dev/null" <<<"${output}" | head -n1 || true)"
  assert_eq "the note carries the host command, with the placeholder for a zone nobody named" \
    "note: Fix on the host: printf '%s\n' Area/City | sudo tee ${tz} >/dev/null" "${fix_line}"
  assert_match "the closing note retires the dpkg claim and names the stand-in" \
    'is a Debian convention current releases retire; sudo dpkg-reconfigure tzdata will not bring it back' \
    "${output}"
  assert_match "and names the pin that would rescue this run" \
    'TZ=<zone> in the env file, or a host clock that answers one) and the runner grows the stand-in itself' \
    "${output}"
  assert_match "the link note names the command that still writes one" \
    'sudo timedatectl set-timezone Area/City writes one' "${output}"
  assert_match "the clock note names the command that repoints it" \
    'sudo timedatectl set-timezone Area/City repoints' "${output}"
  assert_not_match "the retired claim is gone" \
    'dpkg-reconfigure tzdata writes both files' "${output}"
  assert_not_match "no stand-in note without a zone to name" \
    'is absent on this host' "${output}"
  assert_match "refused" 'compose up refused: this host lacks a clock file' "${stderr}"

  assert_not_match "compose never ran" 'up -d' "$(stub_log docker)"
  [ "$(stub_log_count docker)" -eq 0 ]
  assert_file_not_exists "nothing was created at the bind source" "${tz}"
  assert_file_not_exists "and nothing where a stand-in would go" \
    "${HOST_TIMEZONE_FALLBACK_DIR}/timezone"
}

@test "dev-stack: a TZ pin in the env file names the zone the stand-in holds" {
  # The second way a host that answers nothing still comes up: the operator pinned
  # TZ in the env file, so the stand-in holds that zone - the same string compose is
  # about to hand the container, which is why the pin is read before the host clock.
  # This host names no zone of its own: its localtime is a copied blob rather than a
  # link into a zoneinfo tree, which is the shape host_clock_zone_name refuses to
  # read a name out of.
  local workspace compose clock tz lt blob standin
  workspace="$(make_scratch)/workspace"
  clock="${BATS_TEST_TMPDIR}/clock"
  mkdir -p "${clock}"
  tz="${clock}/absent-timezone"
  lt="${clock}/host-localtime"
  blob="${clock}/copied-tzif"
  standin="${HOST_TIMEZONE_FALLBACK_DIR}/timezone"
  clock_workspace "${workspace}" "${tz}" "${lt}"
  compose="${workspace}/docker-compose.yml"
  : >"${blob}"
  ln -s "${blob}" "${lt}"
  printf 'TZ=America/New_York\n' >"${workspace}/.env"

  run --separate-stderr env -u REPO_ROOT -u GITHUB_WORKSPACE \
    BUILD_WORKSPACE_DIRECTORY="${workspace}" OBSERVABILITY_ENABLED=false \
    HOST_TIMEZONE_FILE="${tz}" HOST_LOCALTIME_LINK="${lt}" \
    HOST_ZONEINFO_DIR="${clock}/zoneinfo" \
    bash "${STACK}" up
  [ "${status}" -eq 0 ]
  assert_match "one note, and it carries the pinned zone" \
    "reads 'America/New_York' from ${standin}" "${output}"
  assert_file_exists "the stand-in sits at the path the note names" "${standin}"
  assert_eq "the stand-in holds the pinned zone" "America/New_York" "$(cat "${standin}")"
  assert_eq "on one line, and nothing after it" "1" \
    "$(wc -l <"${standin}" | tr -d '[:space:]')"
  assert_not_match "nothing is refused" 'compose up refused' "${output}${stderr}"
  assert_not_match "the preflight blamed no source" '^error: ' "${stderr}"
  assert_match "compose up" 'up -d' "$(stub_log docker)"
  assert_match "compose was handed that very file" \
    " -p evo-t1-dev -f ${compose} up -d\$" "$(stub_log docker)"
  assert_file_not_exists "the host path itself was never invented" "${tz}"
}

@test "dev-stack: up still refuses when the stand-in cannot be grown" {
  # The same host as the stand-in case - no timezone file, a healthy localtime link
  # naming Europe/Berlin - with nowhere to write the stand-in: its parent is a file,
  # so mkdir fails whatever user this runs as. The refusal, the fix line and the
  # compose silence all have to survive that, because a half-served clock is the bug
  # this preflight exists to keep off the containers.
  local workspace clock tz lt block fix_line
  workspace="$(make_scratch)/workspace"
  clock="${BATS_TEST_TMPDIR}/clock"
  tz="${clock}/absent-timezone"
  lt="${clock}/host-localtime"
  block="${BATS_TEST_TMPDIR}/not-a-dir"
  clock_workspace "${workspace}" "${tz}" "${lt}"
  clock_zoneinfo "${clock}"
  ln -s "${clock}/zoneinfo/Europe/Berlin" "${lt}"
  : >"${block}"

  run --separate-stderr env -u REPO_ROOT -u GITHUB_WORKSPACE \
    BUILD_WORKSPACE_DIRECTORY="${workspace}" OBSERVABILITY_ENABLED=false \
    HOST_TIMEZONE_FILE="${tz}" HOST_LOCALTIME_LINK="${lt}" \
    HOST_ZONEINFO_DIR="${clock}/zoneinfo" \
    HOST_TIMEZONE_FALLBACK_DIR="${block}/tz-standin" \
    bash "${STACK}" up
  [ "${status}" -ne 0 ]
  assert_match "it says where it could not write" \
    "^warning: cannot create ${block}/tz-standin to stand in for the missing ${tz}$" \
    "${output}"
  assert_match "the error names the missing source" \
    "^error: ${tz} does not exist on this host" "${stderr}"
  assert_match "it says why compose would refuse" \
    'the coder service bind-mounts it read-only with create_host_path: false, so docker compose will refuse the create' \
    "${stderr}"
  assert_not_match "the healthy source is not blamed" "^error: ${lt}" "${stderr}"

  fix_line="$(grep -F -e "sudo tee ${tz} >/dev/null" <<<"${output}" | head -n1 || true)"
  assert_eq "the note carries the host command, naming the zone the host runs in" \
    "note: Fix on the host: printf '%s\n' Europe/Berlin | sudo tee ${tz} >/dev/null" "${fix_line}"
  assert_match "and the closing note names the stand-in, not the retired dpkg line" \
    'sudo dpkg-reconfigure tzdata will not bring it back' "${output}"
  assert_not_match "the retired claim is gone" \
    'dpkg-reconfigure tzdata writes both files' "${output}"
  assert_match "refused" 'compose up refused: this host lacks a clock file' "${stderr}"

  assert_not_match "compose never ran" 'up -d' "$(stub_log docker)"
  [ "$(stub_log_count docker)" -eq 0 ]
  assert_file_not_exists "nothing was created at the bind source" "${tz}"
  assert_file_not_exists "and nothing where the stand-in would go" \
    "${block}/tz-standin/timezone"
}

@test "dev-stack: a refused clock preflight dials neither the vault nor compose" {
  # The check sits before the vault pull, so the refusing run has to leave PULL_LOG
  # empty: fetching the managed credentials and then dying on a bind mount is the run
  # this ordering prevents. The host names no zone - no localtime link, no tree, no
  # pin - because a host that could name one would get a stand-in and come up.
  local workspace clock tz lt pull_log
  workspace="$(make_scratch)/workspace"
  clock="${BATS_TEST_TMPDIR}/clock"
  tz="${clock}/absent-timezone"
  lt="${clock}/absent-localtime"
  clock_workspace "${workspace}" "${tz}" "${lt}"
  pull_log="${BATS_TEST_TMPDIR}/pulls.log"
  : >"${pull_log}"

  run --separate-stderr env -u REPO_ROOT -u GITHUB_WORKSPACE \
    BUILD_WORKSPACE_DIRECTORY="${workspace}" OBSERVABILITY_ENABLED=false \
    INFISICAL_ENABLED=true PULL_LOG="${pull_log}" VAULT_RC=0 \
    HOST_TIMEZONE_FILE="${tz}" HOST_LOCALTIME_LINK="${lt}" \
    HOST_ZONEINFO_DIR="${clock}/zoneinfo" \
    bash "$(vault_up_driver)" "${STACK}"
  [ "${status}" -ne 0 ]
  assert_eq "the vault was never dialed" "0" "$(wc -l <"${pull_log}" | tr -d '[:space:]')"
  assert_not_match "no vault phase line" 'vault: refreshing' "${output}"
  assert_match "refused" 'compose up refused: this host lacks a clock file' "${stderr}"
  assert_not_match "compose never ran" 'up -d' "$(stub_log docker)"
}

# --- the reboot promise is said out loud before compose is asked -----------------
# A box that systemd or apt has already promised to go down takes this bring-up, and
# any agent session attached to it, down with it, and nothing in a compose file hints
# at it - which is how this stack's host was last rebooted, by the desktop package
# updater, unattended and mid-session. `up` says so after the clock preflight and
# before the vault is dialed, and says nothing at all on a host that promised neither.
# What is pinned here is that the advice never gates: every case below still hands
# compose the same `up -d`, and a run that warns gains exactly one warning in the
# summary. The seams are the two setup() pins; a case that wants a finding plants its
# fixture at the path the verb will read and hands that path over itself.

# reboot_pending <path> <mode> - the file logind leaves behind for a scheduled
# shutdown, in the shape it writes it. MODE= is the promise and USEC= the instant;
# MONOTONIC= and WARN_WALL= sit in the same file and mean nothing to this report.
reboot_pending() {
  local path="${1}" mode="${2}"
  mkdir -p "$(dirname "${path}")"
  printf 'USEC=1767225600000000\nMONOTONIC=42949672960\nWARN_WALL=1\nMODE=%s\n' \
    "${mode}" >"${path}"
}

# apt_reboot_opted_in <dir> - an apt conf dir whose unattended upgrade is allowed to
# reboot the box when it finishes: the line a desktop updater uncomments, next to a
# commented neighbour the matcher has to leave alone.
apt_reboot_opted_in() {
  local dir="${1}"
  mkdir -p "${dir}"
  printf '//Unattended-Upgrade::Automatic-Reboot-Time "02:00";\nUnattended-Upgrade::Automatic-Reboot "true";\n' \
    >"${dir}/50unattended-upgrades"
}

# apt_reboot_shipped <dir> - the same conf dir as the Ubuntu default: the Automatic-Reboot
# line present but commented out with //, which is every line of it a host that has
# promised nothing carries. A matcher that reads the key without the comment guard sees
# an opt-in on every box this stack is deployed on.
apt_reboot_shipped() {
  local dir="${1}"
  mkdir -p "${dir}"
  printf '//Unattended-Upgrade::Automatic-Reboot-Time "02:00";\n//Unattended-Upgrade::Automatic-Reboot "true";\n//Unattended-Upgrade::Automatic-Reboot-WithUsers "true";\n' \
    >"${dir}/50unattended-upgrades"
}

@test "dev-stack: up warns about a pending systemd reboot and still brings the stack up" {
  # 'shutdown -r +30' by anyone on the host parks this file under /run and nothing
  # else in the verb ever mentions it. The report has to name the mode, the file and
  # the undo - and still let the bring-up through, because bringing the stack back is
  # exactly what a host that keeps rebooting needs.
  local workspace compose clock tz lt scheduled
  workspace="$(make_scratch)/workspace"
  clock="${BATS_TEST_TMPDIR}/clock"
  tz="${clock}/host-timezone"
  lt="${clock}/host-localtime"
  scheduled="${BATS_TEST_TMPDIR}/run/systemd/shutdown/scheduled"
  clock_workspace "${workspace}" "${tz}" "${lt}"
  compose="${workspace}/docker-compose.yml"
  clock_zoneinfo "${clock}"
  printf 'Europe/Berlin\n' >"${tz}"
  ln -s "${clock}/zoneinfo/Europe/Berlin" "${lt}"
  reboot_pending "${scheduled}" reboot

  run --separate-stderr env -u REPO_ROOT -u GITHUB_WORKSPACE \
    BUILD_WORKSPACE_DIRECTORY="${workspace}" OBSERVABILITY_ENABLED=false \
    HOST_TIMEZONE_FILE="${tz}" HOST_LOCALTIME_LINK="${lt}" \
    HOST_ZONEINFO_DIR="${clock}/zoneinfo" \
    HOST_SHUTDOWN_SCHEDULED_FILE="${scheduled}" \
    bash "${STACK}" up
  [ "${status}" -eq 0 ]
  assert_match "the section is printed" '^== Host reboot ==$' "${output}"
  assert_match "the warning names the pending reboot and the file" \
    "^warning: systemd has this box scheduled to reboot .*\\(${scheduled}\\)\$" "${output}"
  assert_match "the note names the undo" 'sudo shutdown --cancel' "${output}"
  assert_not_match "nothing is refused" 'compose up refused' "${output}${stderr}"
  assert_match "compose up" 'up -d' "$(stub_log docker)"
  assert_match "compose was handed that very file" \
    " -p evo-t1-dev -f ${compose} up -d\$" "$(stub_log docker)"
}

@test "dev-stack: up warns when apt may reboot the box and still brings the stack up" {
  # The other door, and the one that actually took this host down: an unattended
  # upgrade with Automatic-Reboot "true" reboots on its own once it finishes. The
  # warning names the file that opted in, because that file is the fix.
  local workspace compose clock tz lt apt
  workspace="$(make_scratch)/workspace"
  clock="${BATS_TEST_TMPDIR}/clock"
  tz="${clock}/host-timezone"
  lt="${clock}/host-localtime"
  apt="${BATS_TEST_TMPDIR}/opted-in-apt-conf"
  clock_workspace "${workspace}" "${tz}" "${lt}"
  compose="${workspace}/docker-compose.yml"
  clock_zoneinfo "${clock}"
  printf 'Europe/Berlin\n' >"${tz}"
  ln -s "${clock}/zoneinfo/Europe/Berlin" "${lt}"
  apt_reboot_opted_in "${apt}"

  run --separate-stderr env -u REPO_ROOT -u GITHUB_WORKSPACE \
    BUILD_WORKSPACE_DIRECTORY="${workspace}" OBSERVABILITY_ENABLED=false \
    HOST_TIMEZONE_FILE="${tz}" HOST_LOCALTIME_LINK="${lt}" \
    HOST_ZONEINFO_DIR="${clock}/zoneinfo" \
    HOST_APT_CONF_DIR="${apt}" \
    bash "${STACK}" up
  [ "${status}" -eq 0 ]
  assert_match "the section is printed" '^== Host reboot ==$' "${output}"
  assert_match "the warning names apt and the file that opted in" \
    "^warning: apt's unattended upgrade is allowed to reboot this box when it finishes \\(50unattended-upgrades sets Unattended-Upgrade::Automatic-Reboot \"true\"\\)\$" \
    "${output}"
  assert_match "the note names the undo" 'sudo shutdown --cancel' "${output}"
  assert_not_match "no systemd promise was invented" 'systemd has this box' "${output}"
  assert_match "compose up" 'up -d' "$(stub_log docker)"
  assert_match "compose was handed that very file" \
    " -p evo-t1-dev -f ${compose} up -d\$" "$(stub_log docker)"
}

@test "dev-stack: up on a host that promised nothing prints no Host reboot section" {
  # Silence is the contract on the common path, and it is the reason the section can be
  # read at all when it does appear. The apt dir is not left empty here: a real Ubuntu
  # host always carries 50unattended-upgrades with Automatic-Reboot commented out with
  # //, and that host has promised nothing either. The two setup() pins are what make
  # this a claim about the code rather than about the gate host. The section title is
  # pinned whole, because an assertion on the bare word 'reboot' would be satisfied by
  # any unrelated line.
  local workspace compose clock tz lt
  workspace="$(make_scratch)/workspace"
  clock="${BATS_TEST_TMPDIR}/clock"
  tz="${clock}/host-timezone"
  lt="${clock}/host-localtime"
  clock_workspace "${workspace}" "${tz}" "${lt}"
  compose="${workspace}/docker-compose.yml"
  clock_zoneinfo "${clock}"
  printf 'Europe/Berlin\n' >"${tz}"
  ln -s "${clock}/zoneinfo/Europe/Berlin" "${lt}"
  apt_reboot_shipped "${HOST_APT_CONF_DIR}"

  run --separate-stderr env -u REPO_ROOT -u GITHUB_WORKSPACE \
    BUILD_WORKSPACE_DIRECTORY="${workspace}" OBSERVABILITY_ENABLED=false \
    HOST_TIMEZONE_FILE="${tz}" HOST_LOCALTIME_LINK="${lt}" \
    HOST_ZONEINFO_DIR="${clock}/zoneinfo" \
    bash "${STACK}" up
  [ "${status}" -eq 0 ]
  assert_not_match "no reboot section at all" '^== Host reboot ==$' "${output}"
  assert_not_match "not even its bare title" 'Host reboot' "${output}"
  assert_not_match "no systemd promise" 'systemd has this box scheduled' "${output}"
  assert_not_match "no apt promise" 'unattended upgrade is allowed to reboot' "${output}"
  assert_not_match "no undo note" 'sudo shutdown --cancel' "${output}"
  assert_match "compose up" 'up -d' "$(stub_log docker)"
  assert_match "compose was handed that very file" \
    " -p evo-t1-dev -f ${compose} up -d\$" "$(stub_log docker)"
}

@test "dev-stack: a reboot warning costs one warning in the summary and nothing else" {
  # The advice is counted, never obeyed: the same bring-up closes 0 ok, 0 warnings,
  # 0 failed on a host that promised nothing and exactly one warning on one that did,
  # with compose handed the identical argv either way. Should the report ever start
  # refusing, the failed count moves and this is the case that says so.
  local workspace compose clock tz lt scheduled log clean_log
  workspace="$(make_scratch)/workspace"
  clock="${BATS_TEST_TMPDIR}/clock"
  tz="${clock}/host-timezone"
  lt="${clock}/host-localtime"
  scheduled="${BATS_TEST_TMPDIR}/run/systemd/shutdown/scheduled"
  clock_workspace "${workspace}" "${tz}" "${lt}"
  compose="${workspace}/docker-compose.yml"
  clock_zoneinfo "${clock}"
  printf 'Europe/Berlin\n' >"${tz}"
  ln -s "${clock}/zoneinfo/Europe/Berlin" "${lt}"
  log="${STUB_LOG}/docker.log"

  run --separate-stderr env -u REPO_ROOT -u GITHUB_WORKSPACE \
    BUILD_WORKSPACE_DIRECTORY="${workspace}" OBSERVABILITY_ENABLED=false \
    HOST_TIMEZONE_FILE="${tz}" HOST_LOCALTIME_LINK="${lt}" \
    HOST_ZONEINFO_DIR="${clock}/zoneinfo" \
    bash "${STACK}" up
  [ "${status}" -eq 0 ]
  assert_match "a quiet bring-up still closes clean" \
    '^summary: 0 ok, 0 warnings, 0 failed$' "${output}"
  clean_log="$(stub_log docker)"

  reboot_pending "${scheduled}" poweroff
  : >"${log}"
  run --separate-stderr env -u REPO_ROOT -u GITHUB_WORKSPACE \
    BUILD_WORKSPACE_DIRECTORY="${workspace}" OBSERVABILITY_ENABLED=false \
    HOST_TIMEZONE_FILE="${tz}" HOST_LOCALTIME_LINK="${lt}" \
    HOST_ZONEINFO_DIR="${clock}/zoneinfo" \
    HOST_SHUTDOWN_SCHEDULED_FILE="${scheduled}" \
    bash "${STACK}" up
  [ "${status}" -eq 0 ]
  assert_match "the warned bring-up gains one warning and no failure" \
    '^summary: 0 ok, 1 warnings, 0 failed$' "${output}"
  assert_eq "and compose was handed the same argv" "${clean_log}" "$(stub_log docker)"
}

# --- public name composition at deploy time ------------------------------------
# `up` derives the public names only when the env file asks for it. The rule has
# three states, and two of them must export NOTHING: an empty STACK_PUBLIC_HOSTS
# keeps the stack LAN-only and a hand-written list is honoured verbatim, so a
# deploy never silently gains public names. Only `auto` composes, and the dev
# project is the only one that gets an environment label by default.
#
# Each case runs in its own subshell with the naming keys cleared, because the
# library reads them from the environment and a leftover key would change every
# expected name.
#
# domain.sh ships no zone, so this suite exports the example one itself:
# STACK_DOMAIN_BASE=example.com with STACK_SUBDOMAIN_SUFFIX=mybox, which reads
# coder-dev-mybox.example.com with the dev label. A case whose file names its own
# STACK_DOMAIN_BASE leaves that export off and lets the file answer, which is the
# precedence public_deploy_env applies anyway.

composed_public_env() {
  local content="$1" project="${2:-evo-t1-dev}" envf="${BATS_TEST_TMPDIR}/envfile"
  printf '%s' "${content}" >"${envf}"
  (
    set -uo pipefail
    # shellcheck source=/dev/null
    source "${REPO_ROOT}/scripts/lib/common.sh"
    unset JSON_MODE
    # shellcheck source=/dev/null
    source "${REPO_ROOT}/scripts/lib/domain.sh"
    PROJECT="${project}"
    DEV_PROJECT="evo-t1-dev"
    ENV_FILE="${envf}"
    COMPOSE_FILE="${REPO_ROOT}/docker-compose.yml"
    unset STACK_DOMAIN_BASE STACK_SUBDOMAIN_SUFFIX STACK_ENV_LABEL STACK_DASHBOARD_NAME
    unset STACK_CODER_NAME STACK_KASM_NAME STACK_LITELLM_NAME STACK_HERMES_NAME
    unset STACK_GRAFANA_NAME STACK_INFISICAL_NAME
    unset STACK_NOTEDISCOVERY_NAME STACK_ANCHOR_NAME STACK_DRAWIO_NAME
    unset STACK_PUBLIC_HOSTS STACK_PUBLIC_HOSTS_MODE
    unset STACK_DASHBOARD_URL STACK_CODER_URL STACK_KASM_URL STACK_LITELLM_URL STACK_HERMES_URL
    unset STACK_GRAFANA_URL STACK_INFISICAL_URL
    unset STACK_NOTEDISCOVERY_URL STACK_ANCHOR_URL STACK_DRAWIO_URL
    # No zone is exported when the file names one, so the file answers through the
    # same precedence public_deploy_env uses in production.
    if [[ ${content} != *STACK_DOMAIN_BASE=* ]]; then
      export STACK_DOMAIN_BASE=example.com
      export STACK_SUBDOMAIN_SUFFIX=mybox
    fi
    load_shell_function "${REPO_ROOT}/scripts/dev-stack.sh" public_deploy_env
    # The function only ever speaks on the failure path, so its stderr travels with
    # the printed facts and a test can assert on the warning it emits.
    public_deploy_env "${envf}" 2>&1
    printf 'hosts=%s\n' "${STACK_PUBLIC_HOSTS:-<unset>}"
    printf 'coder=%s\n' "${STACK_CODER_URL:-<unset>}"
    printf 'hermes=%s\n' "${STACK_HERMES_URL:-<unset>}"
    printf 'infisical=%s\n' "${STACK_INFISICAL_URL:-<unset>}"
    printf 'notediscovery=%s\n' "${STACK_NOTEDISCOVERY_URL:-<unset>}"
    printf 'anchor=%s\n' "${STACK_ANCHOR_URL:-<unset>}"
    printf 'drawio=%s\n' "${STACK_DRAWIO_URL:-<unset>}"
    printf 'label=%s\n' "${STACK_ENV_LABEL:-<unset>}"
  )
}

@test "dev-stack: auto mode composes the dev-labelled names for the dev project" {
  run composed_public_env 'STACK_PUBLIC_HOSTS=auto
'
  [ "${status}" -eq 0 ]
  assert_match "label defaults to dev" '^label=dev$' "${output}"
  assert_match "coder is dev-labelled" '^coder=https://coder-dev-mybox\.example\.com$' "${output}"
  assert_match "hermes is dev-labelled" '^hermes=https://hermes-dev-mybox\.example\.com$' "${output}"
  assert_match "the secrets UI is dev-labelled too" '^infisical=https://infisical-dev-mybox\.example\.com$' "${output}"
  assert_match "notediscovery is dev-labelled" '^notediscovery=https://notediscovery-dev-mybox\.example\.com$' "${output}"
  assert_match "anchor is dev-labelled" '^anchor=https://anchor-dev-mybox\.example\.com$' "${output}"
  assert_match "drawio is dev-labelled" '^drawio=https://drawio-dev-mybox\.example\.com$' "${output}"
  assert_match "the allow list carries it too" 'coder-dev-mybox\.example\.com' "${output}"
  assert_match "and it ends with the three new names" ',notediscovery-dev-mybox\.example\.com,anchor-dev-mybox\.example\.com,drawio-dev-mybox\.example\.com$' "${output}"
}

@test "dev-stack: an empty STACK_PUBLIC_HOSTS exports nothing at all" {
  run composed_public_env 'STACK_PUBLIC_HOSTS=
'
  [ "${status}" -eq 0 ]
  assert_match "hosts stay unset" '^hosts=<unset>$' "${output}"
  assert_match "no coder url" '^coder=<unset>$' "${output}"
  assert_match "no composed drawio url either" '^drawio=<unset>$' "${output}"
  assert_match "no invented label" '^label=<unset>$' "${output}"
}

@test "dev-stack: a hand-written list is passed through with nothing exported" {
  run composed_public_env 'STACK_PUBLIC_HOSTS=coder-pin.example.com
STACK_CODER_URL=https://stale.example.com
'
  [ "${status}" -eq 0 ]
  assert_match "hosts stay unset" '^hosts=<unset>$' "${output}"
  assert_match "the file keeps its value" '^coder=<unset>$' "${output}"
  assert_not_match "no composed name leaks in" 'mybox\.example\.com' "${output}"
}

@test "dev-stack: a label pinned in the env file beats the automatic dev default" {
  run composed_public_env 'STACK_PUBLIC_HOSTS=auto
STACK_ENV_LABEL=staging
'
  [ "${status}" -eq 0 ]
  assert_match "staging wins" '^label=staging$' "${output}"
  assert_match "coder is staging-labelled" '^coder=https://coder-staging-mybox\.example\.com$' "${output}"
}

@test "dev-stack: a run aimed at another project gets no automatic label" {
  run composed_public_env 'STACK_PUBLIC_HOSTS=auto
' evo-t1-review
  [ "${status}" -eq 0 ]
  assert_match "no label for a stack of its own" '^label=<unset>$' "${output}"
  assert_match "names stay unlabelled" '^coder=https://coder-mybox\.example\.com$' "${output}"
}

@test "dev-stack: MODE=auto re-derives from edited parts, not from the stale list" {
  run composed_public_env 'STACK_PUBLIC_HOSTS=mybox.example.com,coder-mybox.example.com
STACK_PUBLIC_HOSTS_MODE=auto
STACK_DOMAIN_BASE=example.com
STACK_SUBDOMAIN_SUFFIX=beastbox
'
  [ "${status}" -eq 0 ]
  assert_match "the edited suffix is followed" '^coder=https://coder-dev-beastbox\.example\.com$' "${output}"
  assert_not_match "the stale name is gone" 'coder-mybox\.example\.com' "${output}"
}

@test "dev-stack: parts that cannot compose keep the deploy LAN-only and say so" {
  run composed_public_env 'STACK_PUBLIC_HOSTS=auto
STACK_DOMAIN_BASE=not a domain!
'
  [ "${status}" -eq 0 ]
  assert_match "it warns rather than failing" 'warning:' "${output}"
  assert_match "and names the key to fix" 'STACK_DOMAIN_BASE' "${output}"
  assert_match "no names are exported" '^coder=<unset>$' "${output}"
}
