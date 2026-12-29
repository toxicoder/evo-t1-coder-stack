#!/usr/bin/env bats
# shellcheck shell=bash
#
# ## voice-profile.bats - the compose, env, and flag wiring the voice profile rides
#
# The voice option is one service, one env block, and one argv word spread over
# four files no single one of them checks. What this suite pins is the wiring;
# tests/bats/voice-check.bats pins the operator CLI's verdicts over the same files,
# so nothing here drives scripts/voice-check.sh and no CLI claim is repeated.
#
#   - the env twins are the contract's fifteen VOICE_* keys and nothing else. Each
#     twin is graded on its own before the pair is compared, because a key dropped
#     from BOTH compares byte-identical and cmp alone cannot see that;
#   - the compose service is gated three ways at once, and only the render proves
#     two of them. `docker compose config` is the arbiter: with the profile off the
#     service is absent and every other service still resolves, and with it on the
#     service arrives carrying `profiles: ["voice"]` and a published port that
#     follows VOICE_PORT rather than a hardcoded 8765. Comments do not survive the
#     render, so the VOICE_ENABLED gate in the block above the service is the one
#     claim that has to be read out of the file text;
#   - compose_voice_args is the single seam both stack CLIs expand. It is called
#     here, not merely named: //tests:shell_coverage counts a function only when a
#     suite reaches it, so a suite that only mentions the name leaves the 100%
#     function floor unmet while //:test-fast stays green.
#
# The render tests reach the real docker CLI, the one non-stubbed tool here.
# `compose config` resolves the document locally and opens no socket and no daemon,
# so it stays hermetic; the CLI's absence is a skip rather than a failure, since a
# host with neither the CLI nor its compose plugin has nothing to render. The stub
# docker serves the argv tests, where it records the command line a runner built.
#
# Usage: bazelisk test //tests:bats_voice_profile_test   (from any cwd)
# Safety: compose renders are local file resolution. No daemon, no network.

bats_require_minimum_version 1.5.0

# shellcheck source=/dev/null
load 'test_helper'

REPO_ROOT=""
SAMPLE=""
EXAMPLE=""
COMPOSE=""

setup() {
  REPO_ROOT="$(bats_canonical_repo_root)" ||
    skip "cannot locate the repo root (no docker-compose.yml marker)"
  SAMPLE="${REPO_ROOT}/.env.sample"
  EXAMPLE="${REPO_ROOT}/.env.example"
  COMPOSE="${REPO_ROOT}/docker-compose.yml"
  export STUB_LOG="${BATS_TEST_TMPDIR}/stub-logs"
  mkdir -p "${STUB_LOG}"
  use_stubs docker docker-compose
}

# ---------------------------------------------------------------------------
# Helpers
# ---------------------------------------------------------------------------

# The fifteen pinned VOICE_* keys with their contract defaults, spelled out from
# the contract rather than read out of the implementation: a fixture built from
# the code would still agree with it after a default moved, which is the drift
# this suite exists to catch.
VOICE_CONTRACT=(
  "VOICE_ENABLED=false"
  "VOICE_PORT=8765"
  "VOICE_IMAGE=evo-t1-voice"
  "VOICE_DEVICE=cpu"
  "VOICE_STT_MODEL=nvidia/parakeet-tdt-0.6b-v3"
  "VOICE_TTS_MODEL=hexgrad/Kokoro-82M"
  "VOICE_LLM_BACKEND=litellm"
  "VOICE_LLM_MODEL=agent"
  "VOICE_LITELLM_URL=http://litellm:4000/v1"
  "VOICE_HERMES_URL=http://hermes:8642/v1"
  "VOICE_HERMES_MODEL=hermes"
  "VOICE_VAD_THRESHOLD=0.5"
  "VOICE_INTERRUPT_RESPONSE=true"
  "VOICE_ECHO_CANCELLATION=false"
  "VOICE_BLOCK_MIC_DURING_PLAYBACK=false"
)

# load_fn <repo-relative path> <name> - eval one production function into this shell.
load_fn() {
  load_shell_function "${REPO_ROOT}/$1" "$2"
}

# source_common - bring scripts/lib/common.sh into this test's shell. The flag seam
# and everything compose_prefix expands live there.
source_common() {
  # shellcheck source=/dev/null
  source "${REPO_ROOT}/scripts/lib/common.sh"
  unset JSON_MODE
}

# twin_value <twin> <key> - print the value the twin assigns <key>, or nothing.
# The last assignment wins and wrapping quotes come off, matching env_get: the
# twins are prose documents and a key may legitimately appear twice.
twin_value() {
  local path="$1" key="$2" line value
  line="$({ grep -E "^${key}=" "${path}" || true; } | tail -n 1)"
  value="${line#*=}"
  value="${value%\"}"
  value="${value#\"}"
  printf '%s' "${value}"
}

# gate_comment - print the comment block sitting directly above `voice:` in the
# compose file. A blank line or any other key ends the run, so a comment that had
# drifted away from the service it describes prints nothing and the assertion below
# fails rather than reading a stale note from elsewhere in the file.
gate_comment() {
  awk '
    /^[[:space:]]*#/ { block = block $0 "\n"; next }
    /^  voice:/ { printf "%s", block; exit }
    { block = "" }
  ' "${COMPOSE}"
}

# real_compose_cli - print the real docker binary, or return 1 when this host has
# neither the CLI nor its compose plugin. real_bin strips this test's stub bin, so
# the render tests reach the tool an operator would run even though setup put the
# stub on PATH.
real_compose_cli() {
  local bin
  bin="$(real_bin docker)" || return 1
  [ -n "${bin}" ] || return 1
  "${bin}" compose version >/dev/null 2>&1 || return 1
  printf '%s' "${bin}"
}

# render <cli> [profile-word] [VOICE_PORT] - render the checkout's compose
# document to JSON on stdout. The unsets are the point: compose interpolates a
# variable from the process environment in preference to any file, so an operator
# shell that happens to export VOICE_PORT would otherwise decide the rendered port
# and the test below would be grading the machine instead of the compose file.
render() {
  local cli="$1" profile="${2:-}" port="${3:-}"
  local -a cmd=(env -u VOICE_ENABLED -u VOICE_PORT -u VOICE_IMAGE)
  [ -z "${port}" ] || cmd+=("VOICE_PORT=${port}")
  cmd+=("${cli}" compose)
  [ -z "${profile}" ] || cmd+=("--profile" "${profile}")
  cmd+=(-f "${COMPOSE}" config --format json)
  "${cmd[@]}"
}

# render_facts - one `key|value` line per fact a render test asks about, read from
# the JSON document on stdin: every service, the voice service's profile words and
# published port, and the homepage voice token.
render_facts() {
  python3 -c '
import json, sys
doc = json.load(sys.stdin)
services = doc.get("services", {})
for name in sorted(services):
    print("service|%s" % name)
voice = services.get("voice")
if voice is not None:
    print("voice.profiles|%s" % ",".join(voice.get("profiles") or []))
    for port in voice.get("ports") or []:
        print("voice.published|%s" % port.get("published"))
        print("voice.target|%s" % port.get("target"))
home = (services.get("homepage") or {}).get("environment") or {}
print("homepage.voice_url|%s" % home.get("HOMEPAGE_VAR_VOICE_URL", ""))
'
}

# render_to <cli> <dest> [profile-word] [VOICE_PORT] - render into <dest> and keep
# the render's own exit status, which is the claim the core stack resolves.
render_to() {
  local dest="$1"
  shift
  render "$@" >"${dest}"
}

# ---------------------------------------------------------------------------
# The env twins
# ---------------------------------------------------------------------------

@test "voice-profile: the two env twins are byte-identical" {
  assert_file_exists "the sample twin" "${SAMPLE}"
  assert_file_exists "the example twin" "${EXAMPLE}"
  run cmp -s "${SAMPLE}" "${EXAMPLE}"
  [ "${status}" -eq 0 ] ||
    fail ".env.sample and .env.example differ; CI runs cmp on the pair"
}

@test "voice-profile: both env twins carry all fifteen pinned VOICE_* keys with the contract defaults" {
  # Per twin, then compared: a key missing from both survives a cmp and a union, so
  # the loop grades each file against the contract on its own.
  local twin entry key want got
  for twin in "${SAMPLE}" "${EXAMPLE}"; do
    for entry in "${VOICE_CONTRACT[@]}"; do
      key="${entry%%=*}"
      want="${entry#*=}"
      got="$(twin_value "${twin}" "${key}")"
      if [ "${got}" != "${want}" ]; then
        fail "$(basename "${twin}") carries ${key}=${want} in the contract but ${got:-nothing} in the file"
      fi
    done
  done
}

@test "voice-profile: the env twins add no voice secret of their own" {
  # The contract reuses HERMES_API_SERVER_KEY on the Hermes path, so the voice
  # block is configuration only. A credential-bearing key would be the one thing
  # this change is not allowed to introduce.
  local twin secret
  for twin in "${SAMPLE}" "${EXAMPLE}"; do
    secret="$({ grep -E '^VOICE_.*(KEY|TOKEN|SECRET|PASSWORD)=' "${twin}" || true; } | head -n 1)"
    [ -z "${secret}" ] ||
      fail "${twin} carries a credential-bearing VOICE_ key: ${secret}"
  done
}

# ---------------------------------------------------------------------------
# The compose service
# ---------------------------------------------------------------------------

@test "voice-profile: the compose voice block names the gate in a comment above the service" {
  # The render drops comments, so this one claim has to be read from the file. The
  # gate has to be named where the service is declared, not somewhere else in a
  # two-thousand-line document that happens to mention VOICE_ENABLED.
  local block
  block="$(gate_comment)"
  [ -n "${block}" ] ||
    fail "docker-compose.yml has no comment block directly above the voice service"
  assert_match "the block names the gate" 'VOICE_ENABLED' "${block}"
  assert_match "the block names the seam that reads it" 'compose_voice_args' "${block}"
}

@test "voice-profile: with the profile off the compose file resolves and voice is absent" {
  local cli off on
  cli="$(real_compose_cli)" || skip "no real docker compose CLI on PATH"
  off="${BATS_TEST_TMPDIR}/off.json"
  on="${BATS_TEST_TMPDIR}/on.json"
  render_to "${off}" "${cli}" ||
    fail "docker compose config failed with the voice profile off; the core stack does not start clean"
  render_to "${on}" "${cli}" voice ||
    fail "docker compose config failed with --profile voice"

  render_facts <"${off}" >"${BATS_TEST_TMPDIR}/off.facts"
  render_facts <"${on}" >"${BATS_TEST_TMPDIR}/on.facts"
  assert_not_match "voice is not in the render" '^voice\.' "$(cat "${BATS_TEST_TMPDIR}/off.facts")"
  # A render that produced no document would satisfy the line above, so the facts
  # are also shown to describe a real compose file.
  assert_match "the render described a real document" '^homepage\.voice_url\|' \
    "$(cat "${BATS_TEST_TMPDIR}/off.facts")"

  # The claim is about every OTHER service, so the two service sets are compared
  # rather than counted: a core service that silently dropped out is the same
  # defect as voice arriving early, and a hardcoded count would hide it.
  grep '^service|' "${BATS_TEST_TMPDIR}/off.facts" >"${BATS_TEST_TMPDIR}/off.services"
  grep '^service|' "${BATS_TEST_TMPDIR}/on.facts" >"${BATS_TEST_TMPDIR}/on.services"
  run diff "${BATS_TEST_TMPDIR}/off.services" "${BATS_TEST_TMPDIR}/on.services"
  [ "${status}" -eq 1 ] || fail "the profile did not change the service set, so this proved nothing"
  run diff <(grep -v '^service|voice$' "${BATS_TEST_TMPDIR}/on.services") \
    "${BATS_TEST_TMPDIR}/off.services"
  [ "${status}" -eq 0 ] ||
    fail "with the profile off the resolved service set is not the on set minus voice"
}

@test "voice-profile: --profile voice brings in one profiled service publishing VOICE_PORT" {
  local cli facts
  cli="$(real_compose_cli)" || skip "no real docker compose CLI on PATH"
  render "${cli}" voice >"${BATS_TEST_TMPDIR}/on.json" ||
    fail "docker compose config failed with --profile voice"
  render_facts <"${BATS_TEST_TMPDIR}/on.json" >"${BATS_TEST_TMPDIR}/on.facts"
  facts="$(cat "${BATS_TEST_TMPDIR}/on.facts")"
  assert_match "voice is a service in the render" '^service\|voice$' "${facts}"
  assert_match "voice is profiled under the voice word" '^voice\.profiles\|voice$' "${facts}"
  assert_match "the published port is the contract default" '^voice\.published\|8765$' "${facts}"
  # The container end never moves with the knob: the entrypoint passes --port 8765
  # unconditionally, so only the host side of the mapping is the operator's.
  assert_match "the container end stays put" '^voice\.target\|8765$' "${facts}"
}

@test "voice-profile: the published port follows VOICE_PORT, not a hardcoded 8765" {
  local cli facts
  cli="$(real_compose_cli)" || skip "no real docker compose CLI on PATH"
  render "${cli}" voice 9911 >"${BATS_TEST_TMPDIR}/ported.json" ||
    fail "docker compose config failed with VOICE_PORT set"
  render_facts <"${BATS_TEST_TMPDIR}/ported.json" >"${BATS_TEST_TMPDIR}/ported.facts"
  facts="$(cat "${BATS_TEST_TMPDIR}/ported.facts")"
  assert_match "the host side moved" '^voice\.published\|9911$' "${facts}"
  assert_match "the container side did not" '^voice\.target\|8765$' "${facts}"
  # The dashboard card points at the same port, so it has to move with it or the
  # card links a face nothing publishes.
  assert_match "the dashboard token moved with it" '^homepage\.voice_url\|http://localhost:9911$' "${facts}"
}

@test "voice-profile: homepage declares HOMEPAGE_VAR_VOICE_URL whether or not the profile is up" {
  # The token is filled even when the profile is off: an off option showing a dead
  # card is the honest state, and the homepage config check errors in both
  # directions on a token that is not declared.
  local cli off on
  cli="$(real_compose_cli)" || skip "no real docker compose CLI on PATH"
  render "${cli}" >"${BATS_TEST_TMPDIR}/off.json" ||
    fail "docker compose config failed with the voice profile off"
  render "${cli}" voice >"${BATS_TEST_TMPDIR}/on.json" ||
    fail "docker compose config failed with --profile voice"
  assert_match "declared with the profile off" '^homepage\.voice_url\|http://localhost:8765$' \
    "$(render_facts <"${BATS_TEST_TMPDIR}/off.json")"
  assert_match "declared with the profile on" '^homepage\.voice_url\|http://localhost:8765$' \
    "$(render_facts <"${BATS_TEST_TMPDIR}/on.json")"
}

# ---------------------------------------------------------------------------
# The flag seam
# ---------------------------------------------------------------------------

@test "voice-profile: compose_voice_args prints the profile word only when VOICE_ENABLED is truthy" {
  source_common
  local envf="${BATS_TEST_TMPDIR}/voice.env" spelling
  unset VOICE_ENABLED
  for spelling in true TRUE True on ON 1 yes Yes; do
    printf 'VOICE_ENABLED=%s\n' "${spelling}" >"${envf}"
    assert_eq "accepted-on for ${spelling}" "--profile voice" "$(compose_voice_args "${envf}")"
  done
  for spelling in false FALSE False off OFF 0 no No maybe; do
    printf 'VOICE_ENABLED=%s\n' "${spelling}" >"${envf}"
    [ -z "$(compose_voice_args "${envf}")" ] ||
      fail "the off or junk spelling ${spelling} still printed a profile"
  done
  # A key present but blank is an operator writing "off", not an absent key.
  printf 'VOICE_ENABLED=\n' >"${envf}"
  [ -z "$(compose_voice_args "${envf}")" ] || fail "a blank value still printed a profile"
  # Absent is off here, the shipped default: no file at all, a file that never
  # mentions the key, and an empty argv word all keep the profile out of every
  # invocation.
  [ -z "$(compose_voice_args "${BATS_TEST_TMPDIR}/absent.env")" ] ||
    fail "a missing file turned the profile on"
  printf 'CODER_HTTP_PORT=13001\n' >"${envf}"
  [ -z "$(compose_voice_args "${envf}")" ] || fail "a file without the key turned the profile on"
}

@test "voice-profile: compose_voice_args prefers an exported flag and defaults to ENV_FILE" {
  source_common
  local envf="${BATS_TEST_TMPDIR}/voice.env"
  # An exported flag wins over the file, which is the precedence the other three
  # compose helpers take: compose interpolates ${VAR} from the environment in
  # preference to --env-file, so the profile has to follow it.
  printf 'VOICE_ENABLED=false\n' >"${envf}"
  unset VOICE_ENABLED
  assert_eq "an exported true beat the file" "--profile voice" \
    "$(VOICE_ENABLED=true compose_voice_args "${envf}")"
  printf 'VOICE_ENABLED=true\n' >"${envf}"
  [ -z "$(VOICE_ENABLED=false compose_voice_args "${envf}")" ] ||
    fail "an exported false still printed a profile"
  [ -z "$(VOICE_ENABLED= compose_voice_args "${envf}")" ] ||
    fail "an exported blank still printed a profile"
  # With no argument the seam reads ENV_FILE, then the .env beside COMPOSE_FILE --
  # the file compose itself will read -- so a run cannot decide the profile from
  # another deployment's values.
  local tree="${BATS_TEST_TMPDIR}/compose-tree"
  mkdir -p "${tree}"
  printf 'services: {}\n' >"${tree}/docker-compose.yml"
  printf 'VOICE_ENABLED=true\n' >"${tree}/.env"
  COMPOSE_FILE="${tree}/docker-compose.yml"
  ENV_FILE=""
  unset VOICE_ENABLED
  assert_eq "the .env beside COMPOSE_FILE decided it" "--profile voice" "$(compose_voice_args)"
  rm -f "${tree}/.env"
  [ -z "$(compose_voice_args)" ] || fail "no .env beside COMPOSE_FILE should mean off"
}

@test "voice-profile: compose_voice_args never aborts a strict-mode caller" {
  # Both runners expand this inside a command substitution while building argv
  # under `set -euo pipefail`; a non-zero answer there would abort the runner
  # before it ever addressed compose, on a tree with no .env yet.
  local driver="${BATS_TEST_TMPDIR}/driver.sh"
  {
    printf '%s\n' '#!/usr/bin/env bash' 'set -euo pipefail'
    printf "source '%s'\n" "${REPO_ROOT}/scripts/lib/common.sh"
    printf 'unset VOICE_ENABLED\nCOMPOSE_FILE=""\nENV_FILE=""\n'
    # The driver line is an argument, never a format string: a bare
    # `printf 'printf "[%s]" ...'` lets printf swallow its own %s and emits
    # `printf "[]"`, so the driver would call the function with no arguments
    # and the test would pass on a function that was never reached.
    printf '%s\n' 'printf "[%s]" "$(compose_voice_args)"'
  } >"${driver}"
  run bash "${driver}"
  [ "${status}" -eq 0 ]
  assert_eq "no profile and no abort" "[]" "${output}"
}

# ---------------------------------------------------------------------------
# The two stack CLIs
# ---------------------------------------------------------------------------

@test "voice-profile: dev-stack's compose argv carries the voice word on and off" {
  source_common
  load_fn scripts/dev-stack.sh compose_cli
  load_fn scripts/dev-stack.sh compose_prefix
  PROJECT="evo-t1-voice-test"
  COMPOSE_FILE="${COMPOSE}"
  ENV_FILE=""
  unset VOICE_ENABLED SWITCHYARD_ENABLED SWITCHYARD_API_ENABLED PAIR_ENABLED

  printf 'VOICE_ENABLED=false\n' >"${BATS_TEST_TMPDIR}/off.env"
  ENV_FILE="${BATS_TEST_TMPDIR}/off.env"
  unset VOICE_ENABLED
  assert_not_match "off: no voice word" 'profile voice' "$(compose_prefix)"

  printf 'VOICE_ENABLED=true\n' >"${BATS_TEST_TMPDIR}/on.env"
  ENV_FILE="${BATS_TEST_TMPDIR}/on.env"
  unset VOICE_ENABLED
  assert_match "on: the voice word is in the argv" 'profile voice' "$(compose_prefix)"
  # The word travels as two arguments between the project selector and -f, so the
  # printed prefix stays the shape an operator can paste.
  assert_match "on: the word sits before -f" \
    "docker compose -p evo-t1-voice-test .*--profile voice -f ${COMPOSE}$" "$(compose_prefix)"
}

@test "voice-profile: prod-stack's compose argv carries the voice word on and off" {
  source_common
  load_fn scripts/prod-stack.sh compose_cli
  load_fn scripts/prod-stack.sh compose_prefix
  PROJECT="evo-t1-voice-prod"
  COMPOSE_FILE="${COMPOSE}"
  ENV_FILE=""
  unset VOICE_ENABLED SWITCHYARD_ENABLED SWITCHYARD_API_ENABLED PAIR_ENABLED

  printf 'VOICE_ENABLED=false\n' >"${BATS_TEST_TMPDIR}/off.env"
  ENV_FILE="${BATS_TEST_TMPDIR}/off.env"
  unset VOICE_ENABLED
  assert_not_match "off: no voice word" 'profile voice' "$(compose_prefix)"

  printf 'VOICE_ENABLED=true\n' >"${BATS_TEST_TMPDIR}/on.env"
  ENV_FILE="${BATS_TEST_TMPDIR}/on.env"
  unset VOICE_ENABLED
  assert_match "on: the voice word is in the argv" 'profile voice' "$(compose_prefix)"
  assert_match "on: the word sits before -f" \
    "docker compose -p evo-t1-voice-prod .*--profile voice -f ${COMPOSE}$" "$(compose_prefix)"
}

@test "voice-profile: dev-stack puts the voice word on the command line it hands docker" {
  # compose_prefix prints an argv; this is the argv that reaches the CLI. The stub
  # records every word, so the assertion is on what compose was actually asked to
  # run rather than on a string a print function built.
  source_common
  load_fn scripts/dev-stack.sh compose_cli
  load_fn scripts/dev-stack.sh run_compose
  PROJECT="evo-t1-voice-run"
  COMPOSE_FILE="${COMPOSE}"
  ENV_FILE=""
  # The observability bundle defaults ON, which would put another profile word in
  # the argv and make "no voice word" unreadable.
  OBSERVABILITY_ENABLED=false
  unset JSON_MODE VOICE_ENABLED SWITCHYARD_ENABLED SWITCHYARD_API_ENABLED PAIR_ENABLED

  printf 'VOICE_ENABLED=true\n' >"${BATS_TEST_TMPDIR}/on.env"
  ENV_FILE="${BATS_TEST_TMPDIR}/on.env"
  : >"${STUB_LOG}/docker.log"
  run run_compose ps --services
  [ "${status}" -eq 0 ]
  assert_match "the voice word reached docker" \
    " -p evo-t1-voice-run .*--profile voice -f ${COMPOSE} ps --services$" "$(stub_log docker)"

  # Off adds no word and no empty argument: an off flag that left a blank behind
  # would address compose with an argument nobody wrote.
  printf 'VOICE_ENABLED=false\n' >"${BATS_TEST_TMPDIR}/off.env"
  ENV_FILE="${BATS_TEST_TMPDIR}/off.env"
  : >"${STUB_LOG}/docker.log"
  run run_compose ps --services
  [ "${status}" -eq 0 ]
  assert_not_match "off: docker got no profile word" '\-\-profile' "$(stub_log docker)"
  assert_match "off: the argv is otherwise intact" \
    " -p evo-t1-voice-run .*-f ${COMPOSE} ps --services$" "$(stub_log docker)"
}

@test "voice-profile: prod-stack puts the voice word on the command line it hands docker" {
  # The dev-stack case above pins dev-stack. prod-stack builds its own argv in its
  # own run_compose, so the same word can be missing here while dev-stack passes:
  # deleting prod-stack's wiring leaves both suites green, which is the gap this
  # test closes.
  source_common
  load_fn scripts/prod-stack.sh compose_cli
  load_fn scripts/prod-stack.sh run_compose
  load_fn scripts/lib/common.sh compose_observability_args
  load_fn scripts/lib/infisical.sh compose_infisical_args
  PROJECT="evo-t1-voice-prod"
  COMPOSE_FILE="${COMPOSE}"
  ENV_FILE=""
  # Both default bundles put their own profile word in the argv, and an extra word
  # would make "no voice word" unreadable in the off case.
  OBSERVABILITY_ENABLED=false
  INFISICAL_ENABLED=false
  unset JSON_MODE VOICE_ENABLED SWITCHYARD_ENABLED SWITCHYARD_API_ENABLED PAIR_ENABLED

  printf 'VOICE_ENABLED=true\n' >"${BATS_TEST_TMPDIR}/on.env"
  ENV_FILE="${BATS_TEST_TMPDIR}/on.env"
  : >"${STUB_LOG}/docker.log"
  run run_compose ps --services
  [ "${status}" -eq 0 ]
  assert_match "the voice word reached docker" \
    " -p evo-t1-voice-prod .*--profile voice -f ${COMPOSE} ps --services$" "$(stub_log docker)"

  printf 'VOICE_ENABLED=false\n' >"${BATS_TEST_TMPDIR}/off.env"
  ENV_FILE="${BATS_TEST_TMPDIR}/off.env"
  : >"${STUB_LOG}/docker.log"
  run run_compose ps --services
  [ "${status}" -eq 0 ]
  assert_not_match "off: docker got no profile word" '\-\-profile' "$(stub_log docker)"
  assert_match "off: the argv is otherwise intact" \
    " -p evo-t1-voice-prod .*-f ${COMPOSE} ps --services$" "$(stub_log docker)"
}
