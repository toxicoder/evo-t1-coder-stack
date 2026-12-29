#!/usr/bin/env bats
# shellcheck shell=bash
#
# ## voice-check.bats - hermetic coverage for scripts/voice-check.sh and
# scripts/lib/voice_check.sh
#
# The voice profile is opt-in, so the wiring that makes it work is spread over three
# files no single one of them checks. What this suite pins is the CLI's own verdicts:
#
#   - the offline run reads docker-compose.yml and the two env twins and opens no
#     socket. --probe is the only flag that reaches the network and no test here
#     passes it to the CLI, so a run that grew a connect would surface as a probe
#     phase line this suite does not expect;
#   - a voice service that lost its `profiles: ["voice"]` line starts with the core
#     stack, which is the one thing the profile exists to prevent, so it is a
#     failure and not a note;
#   - the env twins are checked per twin and only then compared. A key missing from
#     BOTH compares byte-identical, so `cmp` on the pair cannot see it; the test that
#     drops one key from both twins is the one that proves the per-twin pass is what
#     catches it;
#   - a missing key, a compose file with no voice service, and twins that are not
#     byte-identical each leave 1 with one readable error: line; a bad argument
#     leaves 2, the code that means the check could not run at all;
#   - a voice service that invents VOICE_HERMES_API_KEY is refused, because the
#     voice path introduces no secret of its own.
#
# Every test builds its own checkout under BATS_TEST_TMPDIR and hands it to the CLI
# through REPO_ROOT, the first candidate resolve_checkout tries. Nothing here reads
# this checkout's compose file or env twins, so a sibling edit landing mid-run can
# neither turn this suite red nor hide a defect in it, and no test dials anything off
# the machine.
#
# One function cannot be tested without a socket path: ws_upgrade_handshake opens
# bash's own /dev/tcp, which no PATH stub intercepts. It is called with 127.0.0.1:0,
# a port nothing can be listening on, so the connect is refused by the local kernel
# in the same instant, no packet leaves the host and no name is resolved. The frame
# reader is fed a regular file instead - read -u is a descriptor read, not a network
# read - so the session.created branch is tested with no socket in it at all.
#
# Usage: bazelisk test //tests:bats_voice_check_test   (from any cwd)
# Safety: fixture only. Nothing here runs docker, reaches the network, or edits the tree.

bats_require_minimum_version 1.5.0

# shellcheck source=/dev/null
load 'test_helper'

REPO_ROOT=""
SCRIPT=""
LIB=""

# The fifteen pinned VOICE_* keys, spelled out from the contract rather than read out
# of the lib's own VOICE_KEYS array: a fixture built from the implementation would
# still agree with it after a key went missing, which is the drift this CLI exists to
# catch. A lib that drops one makes the "carries all 15" assertion below fail.
PINNED_VOICE_KEYS=(
  VOICE_ENABLED VOICE_PORT VOICE_IMAGE VOICE_DEVICE
  VOICE_STT_MODEL VOICE_TTS_MODEL VOICE_LLM_BACKEND VOICE_LLM_MODEL
  VOICE_LITELLM_URL VOICE_HERMES_URL VOICE_HERMES_MODEL
  VOICE_VAD_THRESHOLD VOICE_INTERRUPT_RESPONSE VOICE_ECHO_CANCELLATION
  VOICE_BLOCK_MIC_DURING_PLAYBACK
)

setup() {
  REPO_ROOT="$(bats_canonical_repo_root)" ||
    skip "cannot locate the repo root (no docker-compose.yml marker)"
  SCRIPT="${REPO_ROOT}/scripts/voice-check.sh"
  LIB="${REPO_ROOT}/scripts/lib/voice_check.sh"
  [[ -f "${SCRIPT}" ]] || skip "scripts/voice-check.sh is not in the tree"
  [[ -f "${LIB}" ]] || skip "scripts/lib/voice_check.sh is not in the tree"
}

# ---------------------------------------------------------------------------
# Helpers
# ---------------------------------------------------------------------------

# load_lib - bring the predicates into this test's shell. common.sh comes first
# because every predicate reports through its log/ok/warn/fail_item, exactly as the
# CLI sources them in that order, and JSON_MODE is unset for the same reason the CLI
# unsets it: a leftover value would route every report line to stderr.
load_lib() {
  # shellcheck source=/dev/null
  source "${REPO_ROOT}/scripts/lib/common.sh"
  unset JSON_MODE
  # shellcheck source=/dev/null
  source "${LIB}"
}

# reset_counters - the SUMMARY_* globals accumulate across calls inside one test, so
# a test that asserts a count starts from a known zero.
reset_counters() {
  SUMMARY_OK=0
  SUMMARY_WARN=0
  SUMMARY_FAIL=0
  SUMMARY_FAIL_ITEMS=""
}

# LIB_OUT / LIB_RC - the output and exit status of the last call_lib.
#
# call_lib <fn> [args...] - call one predicate in a subshell and keep what it printed
# and the status it left. The subshell is the point: require_value, parse_args and
# the CLI's argument path answer a bad argument with `exit 2`, and an exit in the
# test's own shell would end the test rather than report on it.
LIB_OUT=""
LIB_RC=0

call_lib() {
  LIB_OUT=""
  LIB_RC=0
  LIB_OUT="$( "$@" 2>&1 )" || LIB_RC=$?
  return 0
}

# counters - print the SUMMARY_* globals where a caller can read them.
#
# `run` executes the call in a subshell, and the lib's counters accumulate inside it,
# so a test that read SUMMARY_FAIL back in its own shell would be reading the zero
# reset_counters left behind and pass no matter what the audit recorded. Every
# counter assertion below therefore goes through one of the three wrappers, which
# print the counters from inside the subshell they ran in.
counters() {
  printf 'counters ok=%s warn=%s fail=%s\n' \
    "${SUMMARY_OK:-0}" "${SUMMARY_WARN:-0}" "${SUMMARY_FAIL:-0}"
  printf 'items=%s\n' "${SUMMARY_FAIL_ITEMS:-}"
}

audit_section() {
  audit_compose_voice_service "$@"
  counters
}

audit_twins() {
  audit_env_twins
  counters
}

probe_run() {
  probe_realtime_endpoint
  counters
}

# env_twin <path> - an env twin carrying every pinned key. VOICE_PORT is 8899, not
# the contract's 8765, so a test that asserts resolve_probe_endpoint read the file
# can tell the two apart.
env_twin() {
  local path="$1"
  {
    printf '%s\n' \
      'VOICE_ENABLED=false' \
      'VOICE_PORT=8899' \
      'VOICE_IMAGE=evo-t1-voice' \
      'VOICE_DEVICE=cpu' \
      'VOICE_STT_MODEL=nvidia/parakeet-tdt-0.6b-v3' \
      'VOICE_TTS_MODEL=hexgrad/Kokoro-82M' \
      'VOICE_LLM_BACKEND=litellm' \
      'VOICE_LLM_MODEL=agent' \
      'VOICE_LITELLM_URL=http://litellm:4000/v1' \
      'VOICE_HERMES_URL=http://hermes:8642/v1' \
      'VOICE_HERMES_MODEL=hermes' \
      'VOICE_VAD_THRESHOLD=0.5' \
      'VOICE_INTERRUPT_RESPONSE=true' \
      'VOICE_ECHO_CANCELLATION=false' \
      'VOICE_BLOCK_MIC_DURING_PLAYBACK=false'
  } >"${path}"
}

# voice_compose <path> [variant] - a compose file with one of five voice shapes.
# The comment run sits immediately above `  voice:` with no intervening line, which
# is the shape voice_service_section's awk requires to carry it.
voice_compose() {
  local path="$1" variant="${2:-gated}"
  {
    printf 'services:\n'
    case "${variant}" in
      no-service)
        printf '  litellm:\n    image: example/litellm:1\n'
        ;;
      no-profiles)
        printf '  # Voice: the opt-in cascade, gated by VOICE_ENABLED.\n'
        printf '  voice:\n    image: ${VOICE_IMAGE:-evo-t1-voice}\n'
        ;;
      no-gate)
        printf '  # Voice: the opt-in cascade.\n'
        printf '  voice:\n    profiles: ["voice"]\n    image: ${VOICE_IMAGE:-evo-t1-voice}\n'
        ;;
      http-healthcheck)
        printf '  # Voice: the opt-in cascade, gated by VOICE_ENABLED.\n'
        printf '  voice:\n    profiles: ["voice"]\n    healthcheck:\n'
        printf '      test: ["CMD-SHELL", "curl -f http://127.0.0.1:8765/ || exit 1"]\n'
        ;;
      *)
        printf '  # Voice: the opt-in cascade. Off until VOICE_ENABLED.\n'
        printf '  voice:\n    profiles: ["voice"]\n    image: ${VOICE_IMAGE:-evo-t1-voice}\n'
        printf '    ports:\n      - "${VOICE_PORT:-8899}:8765"\n'
        ;;
    esac
    printf '  hermes:\n    image: example/hermes:1\n'
  } >"${path}"
}

# scratch_checkout [variant] - a directory resolve_checkout accepts, holding a copy
# of the CLI and the libs it sources, the compose file, and both env twins. The copy
# is what keeps the run off this checkout: REPO_ROOT is handed to it explicitly
# because under Bazel the cwd and BUILD_WORKSPACE_DIRECTORY both name the real tree.
scratch_checkout() {
  local root variant="${1:-gated}"
  root="$(make_scratch)"
  mkdir -p "${root}/scripts/lib"
  cp "${SCRIPT}" "${root}/scripts/voice-check.sh"
  cp "${REPO_ROOT}/scripts/lib/"*.sh "${root}/scripts/lib/"
  voice_compose "${root}/docker-compose.yml" "${variant}"
  env_twin "${root}/.env.sample"
  cp "${root}/.env.sample" "${root}/.env.example"
  printf '%s' "${root}"
}

# run_voice <root> [args...] - the CLI in a fixture checkout.
run_voice() {
  local root="$1"
  shift
  run env REPO_ROOT="${root}" bash "${root}/scripts/voice-check.sh" "$@"
}

# ---------------------------------------------------------------------------
# usage and argument parsing
# ---------------------------------------------------------------------------

@test "voice-check: usage names every flag and says which one reaches the network" {
  load_lib
  run usage
  [ "${status}" -eq 0 ]
  [[ "${output}" == *"Usage: voice-check.sh [--probe] [--host HOST] [--port PORT] [--timeout SECS]"* ]]
  [[ "${output}" == *"--probe         reach the network"* ]]
  [[ "${output}" == *"The default run is offline and opens"* ]]
}

@test "voice-check: require_value keeps a usable value and leaves 2 without one" {
  load_lib
  require_value --host 8765
  [ "${VALUE}" = "8765" ]
  # A value that looks like a flag is not a value: `--host --port` would otherwise
  # swallow the next flag as its host.
  call_lib require_value --host --port
  [ "${LIB_RC}" -eq 2 ]
  [[ "${LIB_OUT}" == *"error: --host needs a value"* ]]
  call_lib require_value --port
  [ "${LIB_RC}" -eq 2 ]
  [[ "${LIB_OUT}" == *"error: --port needs a value"* ]]
}

@test "voice-check: parse_args fills the options and leaves the run offline by default" {
  load_lib
  DO_PROBE=0
  PROBE_HOST=""
  PROBE_PORT=0
  PROBE_TIMEOUT=5
  parse_args
  [ "${DO_PROBE}" -eq 0 ]
  # --probe only sets the flag. Nothing in parse_args dials anything: the socket is
  # opened by the probe functions, which the CLI reaches only when this is 1.
  parse_args --probe
  [ "${DO_PROBE}" -eq 1 ]
  DO_PROBE=0
  parse_args --host 10.0.0.5 --port 8899 --timeout 9
  [ "${PROBE_HOST}" = "10.0.0.5" ]
  [ "${PROBE_PORT}" = "8899" ]
  [ "${PROBE_TIMEOUT}" = "9" ]
  # The =form carries the same value the two-argument form does.
  parse_args --host=10.0.0.6 --port=8900 --timeout=3
  [ "${PROBE_HOST}" = "10.0.0.6" ]
  [ "${PROBE_PORT}" = "8900" ]
  [ "${PROBE_TIMEOUT}" = "3" ]
}

@test "voice-check: parse_args leaves 2 on an argument it cannot use" {
  load_lib
  call_lib parse_args --nope
  [ "${LIB_RC}" -eq 2 ]
  [[ "${LIB_OUT}" == *"error: unknown argument: --nope"* ]]
  call_lib parse_args --port abc
  [ "${LIB_RC}" -eq 2 ]
  [[ "${LIB_OUT}" == *"error: --port wants a whole number, got: abc"* ]]
  call_lib parse_args --timeout zero
  [ "${LIB_RC}" -eq 2 ]
  [[ "${LIB_OUT}" == *"error: --timeout wants a whole number of seconds, got: zero"* ]]
  call_lib parse_args --timeout 0
  [ "${LIB_RC}" -eq 2 ]
  [[ "${LIB_OUT}" == *"error: --timeout wants at least one second"* ]]
  # --help is not an error: it prints the usage and leaves 0.
  call_lib parse_args --help
  [ "${LIB_RC}" -eq 0 ]
  [[ "${LIB_OUT}" == *"Usage: voice-check.sh"* ]]
}

# ---------------------------------------------------------------------------
# The compose half
# ---------------------------------------------------------------------------

@test "voice-check: voice_service_section prints the comment run and the block, and stops at the next service" {
  local dir
  dir="$(make_scratch)"
  voice_compose "${dir}/docker-compose.yml"
  load_lib
  COMPOSE_FILE="${dir}/docker-compose.yml"
  call_lib voice_service_section
  [ "${LIB_RC}" -eq 0 ]
  # The comment run is part of the answer: it is where the gating flag is named.
  [[ "${LIB_OUT}" == *"Off until VOICE_ENABLED."* ]]
  [[ "${LIB_OUT}" == *"  voice:"* ]]
  [[ "${LIB_OUT}" == *'profiles: ["voice"]'* ]]
  # The block is one service: the service below it is not carried along.
  [[ "${LIB_OUT}" != *"example/hermes:1"* ]]
  # A file that is not there is not a service, it is a read that failed.
  COMPOSE_FILE="${dir}/absent.yml"
  call_lib voice_service_section
  [ "${LIB_RC}" -eq 1 ]
}

@test "voice-check: audit_compose_voice_service passes a service that is gated and profiled" {
  local dir section
  dir="$(make_scratch)"
  voice_compose "${dir}/docker-compose.yml"
  load_lib
  COMPOSE_FILE="${dir}/docker-compose.yml"
  section="$(voice_service_section)"
  reset_counters
  run audit_section "${section}"
  [ "${status}" -eq 0 ]
  [[ "${output}" == *"declares the voice service"* ]]
  [[ "${output}" == *'one-element profiles: ["voice"] line'* ]]
  [[ "${output}" == *"names the VOICE_ENABLED gate"* ]]
  [[ "${output}" == *"counters ok=3 warn=0 fail=0"* ]]
}

@test "voice-check: audit_compose_voice_service fails a service that starts with the core stack" {
  local dir section
  dir="$(make_scratch)"
  voice_compose "${dir}/docker-compose.yml" no-profiles
  load_lib
  COMPOSE_FILE="${dir}/docker-compose.yml"
  section="$(voice_service_section)"
  reset_counters
  run audit_section "${section}"
  [ "${status}" -eq 0 ]
  [[ "${output}" == *"carries no profiles: [\"voice\"] line, so it would start with the core stack"* ]]
  [[ "${output}" == *"counters ok=2 warn=0 fail=1"* ]]
  # The same file's gate is named in its comment, so only the profile is the finding.
  [[ "${output}" == *"names the VOICE_ENABLED gate"* ]]
}

@test "voice-check: audit_compose_voice_service fails a block that never names the gate" {
  local dir section
  dir="$(make_scratch)"
  voice_compose "${dir}/docker-compose.yml" no-gate
  load_lib
  COMPOSE_FILE="${dir}/docker-compose.yml"
  section="$(voice_service_section)"
  reset_counters
  run audit_section "${section}"
  [ "${status}" -eq 0 ]
  [[ "${output}" == *"never names VOICE_ENABLED; the profile gate is undocumented"* ]]
  [[ "${output}" == *"counters ok=2 warn=0 fail=1"* ]]
}

@test "voice-check: audit_compose_voice_service warns on a healthcheck that fetches a path the server does not serve" {
  local dir section
  dir="$(make_scratch)"
  voice_compose "${dir}/docker-compose.yml" http-healthcheck
  load_lib
  COMPOSE_FILE="${dir}/docker-compose.yml"
  section="$(voice_service_section)"
  reset_counters
  run audit_section "${section}"
  [ "${status}" -eq 0 ]
  [[ "${output}" == *"the server exposes no HTTP health endpoint on its port"* ]]
  # A warning, not a failure: the verdict belongs to the file's owner.
  [[ "${output}" == *"counters ok=3 warn=1 fail=0"* ]]
}

@test "voice-check: audit_compose_voice_service fails a compose file with no voice service" {
  local dir
  dir="$(make_scratch)"
  voice_compose "${dir}/docker-compose.yml" no-service
  load_lib
  COMPOSE_FILE="${dir}/docker-compose.yml"
  reset_counters
  # The section is empty, which is the only signal audit takes.
  run audit_section ""
  [ "${status}" -eq 0 ]
  [[ "${output}" == *"declares no voice service; the voice profile has nothing to start"* ]]
  [[ "${output}" == *"counters ok=0 warn=0 fail=1"* ]]
}

# ---------------------------------------------------------------------------
# The env half
# ---------------------------------------------------------------------------

@test "voice-check: the lib's key list is the contract's list, in both directions" {
  load_lib
  # The twin audits count whatever VOICE_KEYS holds, so a lib that dropped a key
  # would still report every twin as carrying all of them - the fixture and the
  # assertion would shrink together and stay green. This is the test that notices.
  [ "${#VOICE_KEYS[@]}" -eq "${#PINNED_VOICE_KEYS[@]}" ]
  local key
  for key in "${PINNED_VOICE_KEYS[@]}"; do
    [[ " ${VOICE_KEYS[*]} " == *" ${key} "* ]]
  done
  # And no key the contract does not name, which is how VOICE_HERMES_API_KEY would
  # sneak back in as a fourteenth secret the voice path does not introduce.
  for key in "${VOICE_KEYS[@]}"; do
    [[ " ${PINNED_VOICE_KEYS[*]} " == *" ${key} "* ]]
  done
}

@test "voice-check: env_missing_keys reports exactly what a twin is missing" {
  local dir
  dir="$(make_scratch)"
  load_lib
  env_twin "${dir}/full"
  run env_missing_keys "${dir}/full"
  [ "${status}" -eq 0 ]
  [ "${output}" = "" ]
  # One key out of both: the name comes back, in the contract's order.
  grep -v '^VOICE_TTS_MODEL=' "${dir}/full" >"${dir}/one-out"
  run env_missing_keys "${dir}/one-out"
  [ "${output}" = "VOICE_TTS_MODEL" ]
  # A leading indent and an `export` are the same setting written two ways.
  {
    printf '  export VOICE_TTS_MODEL=hexgrad/Kokoro-82M\n'
    grep -v '^VOICE_TTS_MODEL=' "${dir}/full"
  } >"${dir}/exported"
  run env_missing_keys "${dir}/exported"
  [ "${output}" = "" ]
  # Two out, reported together rather than as two runs.
  grep -v -e '^VOICE_TTS_MODEL=' -e '^VOICE_DEVICE=' "${dir}/full" >"${dir}/two-out"
  run env_missing_keys "${dir}/two-out"
  [ "${output}" = "VOICE_DEVICE VOICE_TTS_MODEL" ]
}

@test "voice-check: audit_env_twins passes byte-identical twins that carry every key" {
  local dir
  dir="$(make_scratch)"
  load_lib
  env_twin "${dir}/.env.sample"
  cp "${dir}/.env.sample" "${dir}/.env.example"
  ENV_SAMPLE="${dir}/.env.sample"
  ENV_EXAMPLE="${dir}/.env.example"
  reset_counters
  run audit_twins
  [ "${status}" -eq 0 ]
  [[ "${output}" == *"${dir}/.env.sample carries all 15 pinned VOICE_* keys"* ]]
  [[ "${output}" == *"${dir}/.env.example carries all 15 pinned VOICE_* keys"* ]]
  [[ "${output}" == *"${dir}/.env.sample and ${dir}/.env.example are byte-identical"* ]]
  [[ "${output}" == *"counters ok=3 warn=0 fail=0"* ]]
}

@test "voice-check: audit_env_twins catches a key missing from both twins, which cmp cannot see" {
  local dir
  dir="$(make_scratch)"
  load_lib
  # Both twins identical AND both missing the same key. cmp compares them equal, so
  # the only check that can catch this is the per-twin one.
  env_twin "${dir}/.env.sample"
  grep -v '^VOICE_TTS_MODEL=' "${dir}/.env.sample" >"${dir}/.env.example"
  cp "${dir}/.env.example" "${dir}/.env.sample"
  ENV_SAMPLE="${dir}/.env.sample"
  ENV_EXAMPLE="${dir}/.env.example"
  reset_counters
  run audit_twins
  [ "${status}" -eq 0 ]
  [[ "${output}" == *"${dir}/.env.sample lacks 1 pinned VOICE_* key(s): VOICE_TTS_MODEL"* ]]
  [[ "${output}" == *"${dir}/.env.example lacks 1 pinned VOICE_* key(s): VOICE_TTS_MODEL"* ]]
  # cmp still calls the pair identical: that is exactly why the per-twin pass exists.
  [[ "${output}" == *"are byte-identical"* ]]
  [[ "${output}" == *"counters ok=1 warn=0 fail=2"* ]]
}

@test "voice-check: audit_env_twins fails twins that are not byte-identical" {
  local dir
  dir="$(make_scratch)"
  load_lib
  env_twin "${dir}/.env.sample"
  env_twin "${dir}/.env.example"
  printf 'VOICE_DEVICE=cuda\n' >>"${dir}/.env.example"
  ENV_SAMPLE="${dir}/.env.sample"
  ENV_EXAMPLE="${dir}/.env.example"
  reset_counters
  run audit_twins
  [ "${status}" -eq 0 ]
  [[ "${output}" == *"${dir}/.env.sample and ${dir}/.env.example differ; CI runs cmp on the twins and this fails it"* ]]
  [[ "${output}" == *"counters ok=2 warn=0 fail=1"* ]]
}

@test "voice-check: audit_env_twins refuses a twin that invents a secret" {
  local dir
  dir="$(make_scratch)"
  load_lib
  # In the secret in BOTH twins, so the pair stays byte-identical and the only
  # finding is the invented key rather than the drift it would also cause.
  env_twin "${dir}/.env.sample"
  env_twin "${dir}/.env.example"
  printf 'VOICE_HERMES_API_KEY=\n' >>"${dir}/.env.sample"
  printf 'VOICE_HERMES_API_KEY=\n' >>"${dir}/.env.example"
  ENV_SAMPLE="${dir}/.env.sample"
  ENV_EXAMPLE="${dir}/.env.example"
  reset_counters
  run audit_twins
  [ "${status}" -eq 0 ]
  [[ "${output}" == *"declares VOICE_HERMES_API_KEY; the voice path introduces no secret"* ]]
  [[ "${output}" == *"counters ok=3 warn=0 fail=2"* ]]
}

@test "voice-check: audit_env_twins names a twin that is not in the checkout" {
  local dir
  dir="$(make_scratch)"
  load_lib
  env_twin "${dir}/.env.sample"
  ENV_SAMPLE="${dir}/.env.sample"
  ENV_EXAMPLE="${dir}/.env.example"
  reset_counters
  run audit_twins
  [ "${status}" -eq 0 ]
  [[ "${output}" == *"${dir}/.env.example is not in the checkout"* ]]
  # A missing twin ends the comparison rather than turning it into a second finding.
  [[ "${output}" != *"byte-identical"* ]]
  [[ "${output}" == *"counters ok=1 warn=0 fail=1"* ]]
}

# ---------------------------------------------------------------------------
# The probe half, offline
# ---------------------------------------------------------------------------

@test "voice-check: resolve_probe_endpoint defaults the host and reads the port out of the twin" {
  local dir
  dir="$(make_scratch)"
  load_lib
  env_twin "${dir}/.env.sample"
  ENV_SAMPLE="${dir}/.env.sample"
  PROBE_HOST=""
  PROBE_PORT=0
  run resolve_probe_endpoint
  # 8899 is the twin's value and 8765 is the fallback, so they cannot be confused.
  [ "${output}" = "127.0.0.1:8899" ]
  # An explicit flag beats the twin.
  PROBE_HOST="10.0.0.5"
  PROBE_PORT=9000
  run resolve_probe_endpoint
  [ "${output}" = "10.0.0.5:9000" ]
}

@test "voice-check: resolve_probe_endpoint falls back to the upstream port when the twin cannot answer" {
  local dir
  dir="$(make_scratch)"
  load_lib
  PROBE_HOST=""
  PROBE_PORT=0
  # No twin at all.
  ENV_SAMPLE="${dir}/absent"
  run resolve_probe_endpoint
  [ "${output}" = "127.0.0.1:8765" ]
  # A twin whose VOICE_PORT is not a number.
  printf 'VOICE_PORT=eighty-eight\n' >"${dir}/bad"
  ENV_SAMPLE="${dir}/bad"
  run resolve_probe_endpoint
  [ "${output}" = "127.0.0.1:8765" ]
}

# read_event_from <file> - hand the frame reader a regular file instead of a socket.
# `read -u` is a descriptor read, so the session.created branch is exercised with no
# socket in it; the descriptor is opened inside the call, which `run` puts in a
# subshell, so nothing leaks into the next test.
read_event_from() {
  local rc=0
  exec {PROBE_FD}<"$1"
  read_realtime_event || rc=$?
  printf 'rc=%s event=[%s]\n' "${rc}" "${PROBE_EVENT}"
}

read_event_without_fd() {
  local rc=0
  PROBE_FD=""
  read_realtime_event || rc=$?
  printf 'rc=%s event=[%s]\n' "${rc}" "${PROBE_EVENT}"
}

@test "voice-check: read_realtime_event finds session.created in the first frame, and says so without it" {
  local dir
  dir="$(make_scratch)"
  load_lib
  PROBE_TIMEOUT=2
  printf 'data: {"type": "session.created", "id": "sess-1"}' >"${dir}/event"
  printf 'data: {"type": "error", "message": "no stt stage"}' >"${dir}/other"
  run read_event_from "${dir}/event"
  [ "${status}" -eq 0 ]
  [[ "${output}" == "rc=0 event=[data: {\"type\": \"session.created\", \"id\": \"sess-1\"}]"* ]]
  run read_event_from "${dir}/other"
  [ "${status}" -eq 0 ]
  # A first frame that is not the event is a different finding from no frame at all,
  # and PROBE_EVENT is what tells them apart.
  [[ "${output}" == *"rc=1 event=[data:"* ]]
  [[ "${output}" == *"no stt stage"* ]]
  # No descriptor means nothing was read, which is not the same as an empty reply.
  run read_event_without_fd
  [ "${status}" -eq 0 ]
  [[ "${output}" == "rc=1 event=[]" ]]
}

# probe_state - what ws_upgrade_handshake left behind. 127.0.0.1:0 is a port nothing
# can listen on, so the connect is refused by the local kernel at once.
probe_state() {
  local rc=0
  ws_upgrade_handshake "$1" || rc=$?
  printf 'rc=%s status=[%s]\n' "${rc}" "${PROBE_STATUS}"
}

@test "voice-check: ws_upgrade_handshake reports an endpoint nothing answers, and invents no pass" {
  load_lib
  PROBE_TIMEOUT=2
  run probe_state "127.0.0.1:0"
  [ "${status}" -eq 0 ]
  [[ "${output}" == *"error: cannot reach 127.0.0.1:0; nothing answered on the published port"* ]]
  # rc=1 and no status line: a refused connect is reported, never dressed up as a
  # server that answered.
  [[ "${output}" == *"rc=1 status=[]"* ]]
}

@test "voice-check: probe_realtime_endpoint records a finding instead of raising when the endpoint does not upgrade" {
  local dir
  dir="$(make_scratch)"
  load_lib
  PROBE_HOST="127.0.0.1"
  PROBE_PORT=0
  PROBE_TIMEOUT=2
  PROBE_PATH="/v1/realtime"
  # No twin, so the endpoint falls back to the documented port rather than to 0.
  ENV_SAMPLE="${dir}/absent"
  reset_counters
  run probe_run
  [ "${status}" -eq 0 ]
  [[ "${output}" == *"-> probe ws://127.0.0.1:8765/v1/realtime"* ]]
  [[ "${output}" == *"error: the Realtime WebSocket at ws://127.0.0.1:8765/v1/realtime did not upgrade"* ]]
  # The finding is recorded, not raised: a probe that dies takes the summary with it.
  [[ "${output}" == *"counters ok=0 warn=0 fail=1"* ]]
}

# ---------------------------------------------------------------------------
# The CLI, end to end in a fixture checkout
# ---------------------------------------------------------------------------

@test "voice-check: the offline run reads the fixture checkout and opens no socket" {
  local root
  root="$(scratch_checkout)"
  run_voice "${root}"
  [ "${status}" -eq 0 ]
  [[ "${output}" == *"== Compose voice service =="* ]]
  [[ "${output}" == *"== Env twins =="* ]]
  [[ "${output}" == *"ok: docker-compose.yml declares the voice service"* ]]
  assert_match "the run reaches its summary with nothing failed" '^summary: [0-9]+ ok, [0-9]+ warnings, 0 failed$' "${output}"
  # Said out loud, because a clean offline run looks the same as a clean probed one.
  [[ "${output}" == *"note: offline run, no socket opened; --probe is the flag that reaches the network"* ]]
  # And the proof it stayed offline: no probe phase ran.
  [[ "${output}" != *"-> probe "* ]]
}

@test "voice-check: the CLI leaves 1 with a readable error when the compose file has no voice service" {
  local root
  root="$(scratch_checkout no-service)"
  run_voice "${root}"
  [ "${status}" -eq 1 ]
  [[ "${output}" == *"error: docker-compose.yml declares no voice service; the voice profile has nothing to start"* ]]
  assert_match "the failure is counted, and the summary repeats it" '^summary: [0-9]+ ok, [0-9]+ warnings, 1 failed$' "${output}"
  [[ "${output}" == *"  failed: docker-compose.yml declares no voice service"* ]]
}

@test "voice-check: the CLI leaves 1 when both env twins are a key behind" {
  local root
  root="$(scratch_checkout)"
  # Identical AND missing the same key, which is the drift cmp cannot see.
  grep -v '^VOICE_TTS_MODEL=' "${root}/.env.sample" >"${root}/.env.example"
  cp "${root}/.env.example" "${root}/.env.sample"
  run_voice "${root}"
  [ "${status}" -eq 1 ]
  [[ "${output}" == *"error: .env.sample lacks 1 pinned VOICE_* key(s): VOICE_TTS_MODEL"* ]]
  [[ "${output}" == *"error: .env.example lacks 1 pinned VOICE_* key(s): VOICE_TTS_MODEL"* ]]
  [[ "${output}" == *"and .env.example are byte-identical"* ]]
}

@test "voice-check: the CLI leaves 1 when the env twins are not byte-identical" {
  local root
  root="$(scratch_checkout)"
  printf 'VOICE_DEVICE=cuda\n' >>"${root}/.env.example"
  run_voice "${root}"
  [ "${status}" -eq 1 ]
  [[ "${output}" == *"error: .env.sample and .env.example differ; CI runs cmp on the twins and this fails it"* ]]
}

@test "voice-check: the CLI leaves 2 on an argument it cannot parse, which is not the same as a finding" {
  local root
  root="$(scratch_checkout)"
  run_voice "${root}" --nope
  [ "${status}" -eq 2 ]
  [[ "${output}" == *"error: unknown argument: --nope"* ]]
  [[ "${output}" == *"Usage: voice-check.sh"* ]]
  # A bad argument leaves before any check runs, so no section is printed.
  [[ "${output}" != *"== Compose voice service =="* ]]
  run_voice "${root}" --help
  [ "${status}" -eq 0 ]
  [[ "${output}" == *"Usage: voice-check.sh"* ]]
}