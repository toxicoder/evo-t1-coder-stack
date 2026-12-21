#!/usr/bin/env bats
# shellcheck shell=bash
#
# ## host-ops.bats - the allowlisted host-command runner, driven hermetically.
#
# scripts/host-ops.sh puts the stack's twelve host commands inside the golden dev
# image, so this suite pins the parts that would otherwise fail silently on a live
# box:
#
#   - the allowlist is closed: a stem off it refuses with 2 before any docker call,
#     and each listed stem carries its tier (T1 read/local, T2 mutating) into the
#     help text and the list;
#   - check answers 0 only when the daemon, the golden tag and the checkout all hold,
#     and names the one that is missing when it does not;
#   - run mounts the proven checkout at its identical host path and the host socket,
#     and --dry-run prints the exact docker run line without starting anything;
#   - the exit-code contract stays 0/1/2/5, and --json keeps stdout to the document
#     with the prose on stderr.
#
# Usage: bazelisk test //tests:bats_host_ops_test   (from any cwd)
# Safety: drives docker through the per-test stub only; reads the checkout's
# scripts/host-ops.sh; writes nothing outside a scratch directory.

bats_require_minimum_version 1.5.0

# shellcheck source=/dev/null
load 'test_helper'

REPO_ROOT=""
SCRIPT=""
SCRATCH=""

setup() {
  REPO_ROOT="$(bats_canonical_repo_root)" || skip "cannot locate the repo root (no checkout marker)"
  SCRIPT="${REPO_ROOT}/scripts/host-ops.sh"
  if [ ! -f "${SCRIPT}" ]; then
    skip "scripts/host-ops.sh is not in the tree"
  fi
  SCRATCH="$(make_scratch)"
  # A shell inside a workspace or dev container changes what `check` says about which
  # daemon docker addresses. Unset both so the suite is not reading this machine.
  unset CODER_WORKSPACE_ID EVO_T1_DEVCONTAINER
  use_stubs docker timeout || skip "the docker and timeout stubs are not in the tree"
  export STUB_DOCKER_RC=0
}

# source_cli loads the whole script: the verbs call their helpers by name, so loading
# one at a time would leave the call chain unfinished.
source_cli() {
  # shellcheck source=/dev/null
  source "${SCRIPT}"
}

@test "host-ops: --help prints the verbs, the allowlist with tiers, and the exit codes" {
  run bash "${SCRIPT}" --help
  [ "${status}" = 0 ]
  [[ "${output}" == *"usage: bazelisk run //scripts:host-ops"* ]]
  [[ "${output}" == *"Verbs:"* ]]
  [[ "${output}" == *"run STEM [-- ARGS...]"* ]]
  [[ "${output}" == *"Allowlist (T1 = read or local-only, T2 = mutating):"* ]]
  [[ "${output}" == *"Exit codes:"* ]]
  # Every allowlisted stem rides its tier into the help text, built from the lib at
  # print time, so the help cannot drift from what `run` accepts.
  printf '%s\n' "${output}" | grep -qE '^  update-stack +T2 '
  printf '%s\n' "${output}" | grep -qE '^  github-auth +T1 '
  printf '%s\n' "${output}" | grep -qE '^  subagent-check +T1 '
  printf '%s\n' "${output}" | grep -qE '^  build-dev-image +T1 '
}

@test "host-ops: -h is the same help" {
  run bash "${SCRIPT}" -h
  [ "${status}" = 0 ]
  [[ "${output}" == *"usage: bazelisk run //scripts:host-ops"* ]]
}

@test "host-ops: an unknown verb exits 2" {
  run bash "${SCRIPT}" frobnicate
  [ "${status}" = 2 ]
  [[ "${output}" == *"unknown verb 'frobnicate'"* ]]
}

@test "host-ops: no verb exits 2" {
  run bash "${SCRIPT}"
  [ "${status}" = 2 ]
  [[ "${output}" == *"host-ops needs a verb"* ]]
}

@test "host-ops: an unknown option exits 2" {
  run bash "${SCRIPT}" --bogus check
  [ "${status}" = 2 ]
  [[ "${output}" == *"unknown option '--bogus'"* ]]
}

@test "host-ops: check answers 0 when daemon, image and checkout all hold" {
  export STUB_DOCKER_INSPECT=1
  run bash "${SCRIPT}" check
  [ "${status}" = 0 ]
  [[ "${output}" == *"docker daemon up"* ]]
  [[ "${output}" == *"golden image evo-t1-dev:latest present"* ]]
  [[ "${output}" == *"checkout resolves at"* ]]
  [[ "${output}" == *"0 failed"* ]]
}

@test "host-ops: check reports the missing golden image and exits 1" {
  # The stub answers "no such image" unless STUB_DOCKER_INSPECT=1.
  run bash "${SCRIPT}" check
  [ "${status}" = 1 ]
  [[ "${output}" == *"docker daemon up"* ]]
  [[ "${output}" == *"golden image evo-t1-dev:latest missing"* ]]
  [[ "${output}" == *"build it with build-dev-image"* ]]
}

@test "host-ops: check reports a daemon that does not answer and exits 1" {
  export STUB_DOCKER_RC=1
  export STUB_DOCKER_INSPECT=1
  run bash "${SCRIPT}" check
  [ "${status}" = 1 ]
  [[ "${output}" == *"docker daemon down: docker info does not answer"* ]]
  [[ "${output}" == *"the daemon does not answer, so the tag cannot be inspected"* ]]
}

@test "host-ops: check --json keeps stdout to the one object" {
  export STUB_DOCKER_INSPECT=1
  run --separate-stderr bash "${SCRIPT}" --json check
  [ "${status}" = 0 ]
  printf '%s' "${output}" >"${SCRATCH}/check.json"
  python3 - "${SCRATCH}/check.json" <<'PY'
import json, sys
doc = json.load(open(sys.argv[1]))
assert doc["daemon"] == "up", doc
assert doc["image"] == "present", doc
assert doc["checkout"], doc
PY
  [[ "${stderr}" == *"host-ops readiness"* ]]
  [[ "${stderr}" == *"docker daemon up"* ]]
}

@test "host-ops: list prints all twelve stems with their purposes" {
  run bash "${SCRIPT}" list
  [ "${status}" = 0 ]
  [[ "${output}" == *"12 allowlisted stems"* ]]
  local stem
  for stem in update-stack push-template refresh-configs update-configs pull-models \
    storage-clean new-workspace new-repo github-auth test-in-image subagent-check \
    build-dev-image; do
    [[ "${output}" == *"${stem} - "* ]]
  done
  # Every stem line carries purpose text after the dash.
  [ "$(printf '%s\n' "${output}" | grep -cE '^[A-Za-z0-9-]+ - .+$')" -ge 12 ]
}

@test "host-ops: list --json is a bare twelve-row array" {
  run --separate-stderr bash "${SCRIPT}" --json list
  [ "${status}" = 0 ]
  printf '%s' "${output}" >"${SCRATCH}/list.json"
  python3 - "${SCRATCH}/list.json" <<'PY'
import json, sys
rows = json.load(open(sys.argv[1]))
assert len(rows) == 12, len(rows)
tiers = {r["stem"]: r["tier"] for r in rows}
assert tiers["update-stack"] == "T2", tiers
assert tiers["new-repo"] == "T2", tiers
assert tiers["github-auth"] == "T1", tiers
assert tiers["build-dev-image"] == "T1", tiers
assert all(r["purpose"] for r in rows), rows
PY
  [[ "${stderr}" == *"host-ops allowlist"* ]]
}

@test "host-ops: run mounts the proven checkout and the socket" {
  export STUB_DOCKER_INSPECT=1
  run bash "${SCRIPT}" check
  [ "${status}" = 0 ]
  local root
  root="$(printf '%s\n' "${output}" | sed -nE 's/^ok: checkout resolves at //p')"
  [ -n "${root}" ]
  run bash "${SCRIPT}" run github-auth
  [ "${status}" = 0 ]
  [[ "${output}" == *"ok: github-auth completed in evo-t1-dev:latest"* ]]
  local last
  last="$(stub_log_last docker)"
  [[ "${last}" == "docker run --rm --user "* ]]
  [[ "${last}" == *" -v ${root}:${root} "* ]]
  [[ "${last}" == *"-v /var/run/docker.sock:/var/run/docker.sock"* ]]
  [[ "${last}" == *"-w ${root}"* ]]
  [[ "${last}" == *"-e HOME=/tmp"* ]]
  [[ "${last}" == *"--add-host=host.docker.internal:host-gateway"* ]]
  [[ "${last}" == *"evo-t1-dev:latest"* ]]
  [[ "${last}" == *"bazelisk run //scripts:github-auth"* ]]
}

@test "host-ops: run --dry-run prints the line and starts nothing" {
  run bash "${SCRIPT}" --dry-run run github-auth
  [ "${status}" = 0 ]
  [[ "${output}" == *"dry run: docker run --rm"* ]]
  [[ "${output}" == *"evo-t1-dev:latest"* ]]
  [[ "${output}" == *"github-auth"* ]]
  [[ "${output}" == *"dry run: nothing started"* ]]
  [ ! -f "${STUB_LOG}/docker.log" ]
}

@test "host-ops: a T2 stem is named mutating before it runs" {
  run bash "${SCRIPT}" run update-stack
  [ "${status}" = 0 ]
  [[ "${output}" == *"update-stack is tier T2 (mutating)"* ]]
  [[ "$(stub_log_last docker)" == *"bazelisk run //scripts:update-stack"* ]]
}

@test "host-ops: a stem off the allowlist refuses with 2 and starts nothing" {
  run bash "${SCRIPT}" run frobnicate
  [ "${status}" = 2 ]
  [[ "${output}" == *"unknown stem 'frobnicate': it is not on the allowlist"* ]]
  [[ "${output}" == *"allowlist: update-stack"* ]]
  [[ "${output}" == *"run 'list' for the table with tiers and purposes"* ]]
  [ ! -f "${STUB_LOG}/docker.log" ]
}

@test "host-ops: run without a stem exits 2" {
  run bash "${SCRIPT}" run
  [ "${status}" = 2 ]
  [[ "${output}" == *"run needs a stem"* ]]
}

@test "host-ops: a failed command inside the image exits 1" {
  export STUB_DOCKER_RC=1
  run bash "${SCRIPT}" run github-auth
  [ "${status}" = 1 ]
  [[ "${output}" == *"github-auth exited 1 inside evo-t1-dev:latest"* ]]
}

@test "host-ops: --json says the document contract is for check and list only" {
  run --separate-stderr bash "${SCRIPT}" --json run github-auth
  [ "${status}" = 0 ]
  [[ "${stderr}" == *"machine-readable for check and list only"* ]]
}

@test "host-ops: run exits 5 when no checkout can be proven" {
  source_cli
  resolve_checkout() { return 5; }
  run verb_run github-auth
  [ "${status}" = 5 ]
  [ ! -f "${STUB_LOG}/docker.log" ]
}

@test "host-ops: verb_run drives the container argv when called directly" {
  source_cli
  run verb_run github-auth
  [ "${status}" = 0 ]
  [[ "$(stub_log_last docker)" == *"bazelisk run //scripts:github-auth"* ]]
}

@test "host-ops: the allowlist functions answer directly" {
  source_cli
  [ "$(host_ops_stems | wc -l | tr -d ' ')" = 12 ]
  [ "$(host_ops_field update-stack tier)" = T2 ]
  [ "$(host_ops_field github-auth tier)" = T1 ]
  [ "$(host_ops_field github-auth purpose)" = "workspace GitHub credential doctor and one-line auth (entry point)" ]
  if host_ops_field nosuch tier; then
    printf 'an off-allowlist stem must have no tier\n' >&2
    return 1
  fi
  if host_ops_field update-stack bogus; then
    printf 'an unknown field must answer nothing\n' >&2
    return 1
  fi
  host_ops_is_allowed update-stack
  if host_ops_is_allowed frobnicate; then
    printf 'an off-allowlist stem must not be allowed\n' >&2
    return 1
  fi
}

@test "host-ops: host_ops_tier maps every stem to its tier" {
  source_cli
  local stem
  for stem in update-stack push-template refresh-configs update-configs pull-models \
    storage-clean new-workspace new-repo; do
    [ "$(host_ops_tier "${stem}")" = T2 ]
  done
  for stem in github-auth test-in-image subagent-check build-dev-image; do
    [ "$(host_ops_tier "${stem}")" = T1 ]
  done
  if host_ops_tier frobnicate; then
    printf 'an unlisted stem has no tier\n' >&2
    return 1
  fi
}

@test "host-ops: the ascii fold and the header read keep a purpose pure" {
  source_cli
  # The em dash is the lookalike the stack headers actually carry; the rest of the
  # fold is generic over any future header.
  [ "$(host_ops_ascii_fold "$(printf 'a\xe2\x80\x94b')")" = "a-b" ]
  [ "$(host_ops_ascii_fold "$(printf 'q\xe2\x80\x9cs\xe2\x80\x9d')")" = 'q"s"' ]
  [ "$(host_ops_ascii_fold "$(printf 'a\xc2\xa0b')")" = "a b" ]
  # A scratch header with a folded dash: the read must leave no Unicode behind.
  printf '# ## ghost.sh - a purpose with an \xe2\x80\x94 folded dash\n' >"${SCRATCH}/ghost.sh"
  [ "$(host_ops_header_purpose ghost "${SCRATCH}/ghost.sh")" = "a purpose with an - folded dash" ]
  if host_ops_header_purpose ghost "${SCRATCH}/absent.sh"; then
    printf 'a missing header file must answer nothing\n' >&2
    return 1
  fi
  # The built-in row answers when no directory is named, and the header wins when
  # one is.
  [ "$(host_ops_purpose build-dev-image)" = "build the local golden Coder workspace image" ]
  [ "$(host_ops_purpose ghost "${SCRATCH}")" = "a purpose with an - folded dash" ]
  if host_ops_purpose nosuch; then
    printf 'an off-allowlist stem has no purpose\n' >&2
    return 1
  fi
}

@test "host-ops: build_run_argv and the dry-run line carry the whole contract" {
  source_cli
  host_ops_build_run_argv "${REPO_ROOT}" github-auth -- check --source=env
  [[ "${HOST_OPS_DOCKER_ARGV[*]}" == "docker run --rm --user "* ]]
  [[ "${HOST_OPS_DOCKER_ARGV[*]}" == *"-v ${REPO_ROOT}:${REPO_ROOT}"* ]]
  [[ "${HOST_OPS_DOCKER_ARGV[*]}" == *"bazelisk run //scripts:github-auth"* ]]
  [[ "${HOST_OPS_DOCKER_ARGV[*]}" == *"-- check --source=env"* ]]
  local line
  line="$(host_ops_dry_run_line)"
  [[ "${line}" == "docker run --rm "* ]]
  [[ "${line}" == *"github-auth"* ]]
  if host_ops_build_run_argv "" github-auth; then
    printf 'an empty root must not build an argv\n' >&2
    return 1
  fi
}

@test "host-ops: build_run_argv survives a runner uid the image has no name for" {
  source_cli
  # A CI runner uid need not appear in the golden image passwd file, so `id -un`
  # fails for it. The argv is one array assignment, and under `set -e` a failing
  # command substitution inside an assignment aborts the whole call: the old
  # ${USER:-$(id -un)} left that substitution in the array, so every `run` test
  # went red on a nameless-uid runner while passing on a named-uid laptop. Shadow
  # id so -un fails (uid 1001 has no name, as on the runner) but -u/-g still
  # answer, clear USER to force the fallback, and prove the argv is built with
  # USER falling back to the numeric uid.
  id() {
    case "${1:-}" in
      -un) return 1 ;;
      -u | -g) printf '1001\n' ;;
      *) return 0 ;;
    esac
  }
  unset USER
  host_ops_build_run_argv "${REPO_ROOT}" github-auth -- check --source=env
  [[ "${HOST_OPS_DOCKER_ARGV[*]}" == "docker run --rm --user 1001:1001 "* ]]
  [[ "${HOST_OPS_DOCKER_ARGV[*]}" == *"-e USER=1001"* ]]
}

@test "host-ops: parse_args splits options from the verb and the stem's words" {
  source_cli
  parse_args --json --dry-run run github-auth -- check --source=env
  [ "${JSON_MODE_WANTED}" = 1 ]
  [ "${DRY_RUN}" = 1 ]
  [ "${VERB}" = run ]
  [ "${ARGS[*]}" = "github-auth check --source=env" ]
  if parse_args frobnicate; then
    printf 'an unknown verb must parse as 2\n' >&2
    return 1
  fi
  if parse_args --bogus check; then
    printf 'an unknown option must parse as 2\n' >&2
    return 1
  fi
  if parse_args; then
    printf 'a missing verb must parse as 2\n' >&2
    return 1
  fi
}
