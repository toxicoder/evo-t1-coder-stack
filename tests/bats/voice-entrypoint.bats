#!/usr/bin/env bats
# shellcheck shell=bash
#
# ## voice-entrypoint.bats - the argv the voice container actually execs
#
# voice/entrypoint.sh is the only file that decides what `speech-to-speech serve`
# is told, and the wiring suites cannot see inside it: tests/bats/voice-profile.bats
# renders the Compose document and tests/bats/voice-check.bats grades the operator
# CLI, so both stop at the env block. This suite sources the entrypoint and drives
# the argv it builds.
#
# The reason it exists is a measured failure. An earlier version of this change
# passed --tts_model_name, a field no argument class in speech-to-speech 1.1.0
# declares; upstream's parser collects unrecognised args, retries them against the
# inactive backends, and raises ValueError when they match nothing, so the server
# refused to start. Forty-three wiring tests were green over an image that could
# not boot. Every assertion here is one of those facts stated as a test:
#
#   - each stage the two model maps know gets its own upstream flag name, and an
#     unmapped stage stops with one line naming the env key instead of shipping a
#     flag the server rejects;
#   - the bearer key reaches LiteLLM as a flag and never reaches the log line,
#     because the log is what an operator reads from `docker compose logs`;
#   - --port stays 8765 whatever VOICE_PORT says. VOICE_PORT is the host-side
#     mapping only, so a test that let it move the container port would be testing
#     a service that publishes to nothing;
#   - the three client-side audio knobs never enter the serve argv. They belong to
#     talk/local, and a flag the server does not declare is the same ValueError
#     this suite was written for;
#   - an unset key warns and leaves the flag out. A missing credential is an
#     operator's to fix, so the container still starts and says so.
#
# Nothing here runs the real server. A stub named speech-to-speech sits on PATH, so
# the entrypoint's exec lands on the stub and the stub records the argv. No daemon,
# no network, no model download.
#
# Usage: bazelisk test //tests:bats_voice_entrypoint_test   (from any cwd)
# Safety: stub only. The entrypoint is sourced, never executed as a container.

bats_require_minimum_version 1.5.0

# shellcheck source=/dev/null
load 'test_helper'

REPO_ROOT=""
ENTRYPOINT=""
STUB_DIR=""

setup() {
  REPO_ROOT="$(bats_canonical_repo_root)" ||
    skip "cannot locate the repo root (no docker-compose.yml marker)"
  ENTRYPOINT="${REPO_ROOT}/voice/entrypoint.sh"
  [[ -f "${ENTRYPOINT}" ]] || skip "voice/entrypoint.sh is not in the tree"

  STUB_DIR="${BATS_TEST_TMPDIR}/bin"
  mkdir -p "${STUB_DIR}"
  # The stub records the argv it was exec'd with, NUL-delimited so a model name with a
  # space in it cannot be split, and exits 0: the entrypoint's last act is exec, so the
  # stub's status is the whole run's status.
  #
  # $0 goes in first because exec sets it. `exec speech-to-speech serve --host ...`
  # replaces the shell with the stub and hands it "speech-to-speech" as its own name,
  # so "$@" alone is missing the word the assertions most want to see.
  cat >"${STUB_DIR}/speech-to-speech" <<'STUB'
#!/usr/bin/env bash
# $0 goes in first because exec sets it, and basename because exec hands the stub the
# path PATH resolved rather than the name the caller asked for -- the assertions read
# the argv as the operator would write it.
printf '%s\0' "$(basename "$0")" "$@" >"${ARGV_FILE:?}"
exit 0
STUB
  chmod 755 "${STUB_DIR}/speech-to-speech"
  export ARGV_FILE="${BATS_TEST_TMPDIR}/argv"
  export STUB_LOG="${BATS_TEST_TMPDIR}/stub-logs"
  mkdir -p "${STUB_LOG}"
  # The stub has to be what PATH finds: main's last act is exec, and an exec that
  # cannot resolve its command answers 127 -- which reads as a broken harness rather
  # than as the argv being right. use_stubs would do this, but it also redirects
  # STUB_LOG to a directory this suite never reads.
  PATH="${STUB_DIR}:${PATH}"
  export PATH
}

# ---------------------------------------------------------------------------
# Helpers
# ---------------------------------------------------------------------------

# The `bash -c` wrapper every helper below runs through, and the one thing it has to
# get right is $0.
#
# The entrypoint ends with `if [[ ${BASH_SOURCE[0]} == "${0}" ]]; then main "$@"; fi`,
# which is what makes sourcing it safe. Under `bash -c`, $0 is the first argument
# after the command string, so passing the entrypoint's own path as that argument
# makes $0 equal BASH_SOURCE[0] and the guard fires: the wrapper would run main and
# exec the server instead of the function the test asked for. A distinct name here is
# therefore load-bearing, and the test that pins the guard is the one that would catch
# it being removed.
ENTRY_SHELL_NAME="voice-entrypoint-under-test"

# entry_shell <body> [positional...] - run <body> in a shell that has sourced the
# entrypoint, with <body>'s own "$@" set to the positionals.
#
# The two argument kinds are kept apart on purpose: env pairs go through env(1) so a
# value with a space in it stays one value, and anything else reaches the body as a
# positional. Folding them together is what makes `run_entry <fn> <arg>` look like an
# env assignment named <arg> and answer "No such file or directory".
entry_shell() {
  local body="$1"
  shift
  local -a envs=() positional=()
  local arg
  for arg in "$@"; do
    case "${arg}" in
      *=*) envs+=("${arg}") ;;
      *) positional+=("${arg}") ;;
    esac
  done
  env "${envs[@]}" bash -c "${body}" "${ENTRY_SHELL_NAME}" "${ENTRYPOINT}" \
    "${positional[@]}" 2>&1
}

# The one body, with the entrypoint sourced and its strict options relaxed.
#
# `set +e` after the source is the load-bearing half: the entrypoint sets
# `set -euo pipefail` when it is sourced, and main() legitimately returns 1 on an
# unsupported backend, so an unrelaxed shell would exit before the test could read the
# line main printed.
SOURCE_ENTRY="
  set +e
  # shellcheck source=/dev/null
  source \"\$1\"
  set +e
"

# run_entry <fn> [args...] - print what one function of the entrypoint produced.
#
# The shift is the whole trick: the wrapper's positional list is the sourced file
# first, so "$@" inside the body still names the entrypoint until it is dropped.
# Without it, `run_entry stage_from_model kokoro` derives its stage from the path of
# the script under test and reports that.
run_entry() {
  local fn="$1"
  shift
  entry_shell "${SOURCE_ENTRY}
  shift
  \"${fn}\" \"\$@\"
" "$@"
}

# main_body - the body that runs main with the wrapper's env applied.
main_body() {
  entry_shell "${SOURCE_ENTRY}
  main
" "$@"
}

# main_argv [KEY=VALUE...] - run main and print the argv the server was exec'd with,
# one element per line. The stub wrote it; main's own output is not what this returns.
main_argv() {
  main_body "$@" >/dev/null 2>&1
  if [ ! -f "${ARGV_FILE}" ]; then
    printf 'NO_ARGV\n'
    return 0
  fi
  tr '\0' '\n' <"${ARGV_FILE}"
}

# main_rc [KEY=VALUE...] - main's output on stdout, warnings and all.
#
# The status is deliberately swallowed. Three tests below drive a main that answers 1
# on purpose - an unsupported backend, an unmapped stage - and a nonzero status from
# the command substitution that captured it would end the test before it read the line
# the test came to assert on. A test that needs main's own verdict asks whether the
# stub ran, which is the fact that decides whether a bad argv reached the server.
main_rc() {
  main_body "$@" || true
}

# Both readers below pass -d '' to mapfile, and that flag is the whole test. The stub
# writes NUL-delimited, and mapfile's default delimiter is a newline: without it the
# file reads as ONE element holding the entire argv, every equality check fails, and a
# test asserting the server was told --host 0.0.0.0 reports that it was not.

# argv_has <element...> - 0 when every named element appears in the argv.
argv_has() {
  local -a argv
  local want
  mapfile -d '' -t argv <"${ARGV_FILE}"
  for want in "$@"; do
    local found=0 item
    for item in "${argv[@]}"; do
      [ "${item}" = "${want}" ] && found=1 && break
    done
    [ "${found}" -eq 1 ] || return 1
  done
  return 0
}

# argv_lacks <element> - 0 when the element appears nowhere in the argv.
argv_lacks() {
  local -a argv
  local item
  mapfile -d '' -t argv <"${ARGV_FILE}"
  for item in "${argv[@]}"; do
    [ "${item}" = "$1" ] && return 1
  done
  return 0
}

# argv_line - the argv as one space-separated line, for the assertions that read it as
# prose. The stub writes NUL-delimited so a model name with a space survives; reading
# that file as newline-delimited instead silently concatenates every element into one
# word, which is how a test here would pass on an argv that had none of its parts.
argv_line() {
  tr '\0' ' ' <"${ARGV_FILE}"
}

# ---------------------------------------------------------------------------
# The two model maps
# ---------------------------------------------------------------------------

@test "each STT stage the service can select gets its own upstream flag" {
  local -a rows=(
    "parakeet-tdt|--parakeet_tdt_model_name"
    "parakeet-unified|--parakeet_unified_model_name"
    "faster-whisper|--faster_whisper_stt_model_name"
    "whisper|--stt_model_name"
  )
  local row stage want got
  for row in "${rows[@]}"; do
    stage="${row%%|*}"
    want="${row##*|}"
    got="$(run_entry stt_model_flag "${stage}")"
    assert_eq "the ${stage} stage maps to its flag" "${want}" "${got}"
  done
}

@test "each TTS stage the service can select gets its own upstream flag" {
  local -a rows=(
    "kokoro|--kokoro_model_name"
    "kitten|--kitten_model_name"
    "pocket|--pocket_tts_model_name"
    "qwen3|--qwen3_tts_model_name"
  )
  local row stage want got
  for row in "${rows[@]}"; do
    stage="${row%%|*}"
    want="${row##*|}"
    got="$(run_entry tts_model_flag "${stage}")"
    assert_eq "the ${stage} stage maps to its flag" "${want}" "${got}"
  done
}

@test "the two maps never claim a flag the other side would send" {
  # The defect this suite exists for is a generic --stt_model_name / --tts_model_name
  # pair: one name for both directions, which no argument class declares. Asserting the
  # two maps are disjoint is the cheap form of that check, and it also catches a
  # careless copy-paste that gives both stages the same flag.
  local -a stt_stages=("parakeet-tdt" "parakeet-unified" "faster-whisper" "whisper")
  local -a tts_stages=("kokoro" "kitten" "pocket" "qwen3")
  local stage flag other
  for stage in "${stt_stages[@]}"; do
    flag="$(run_entry stt_model_flag "${stage}")"
    for other in "${tts_stages[@]}"; do
      assert_not_match \
        "the ${stage} flag is not the ${other} flag" \
        "^$(run_entry tts_model_flag "${other}")\$" \
        "${flag}"
    done
  done
}

@test "an unmapped stage answers with nothing rather than a guess" {
  run run_entry stt_model_flag "deepfast"
  assert_eq "an unknown STT stage prints nothing" "" "${output}"
  assert_eq "and still returns 0 so one caller reports it" 0 "${status}"

  run run_entry tts_model_flag "elevenlabs"
  assert_eq "an unknown TTS stage prints nothing" "" "${output}"
  assert_eq "and still returns 0" 0 "${status}"
}

# ---------------------------------------------------------------------------
# The stage derived from the model name
# ---------------------------------------------------------------------------

@test "the stage is the model name with its version segments dropped" {
  # Upstream takes a backend id where this service has a model name, so the id is
  # derived: everything before the first digit-leading segment.
  run run_entry stage_from_model "parakeet-tdt-0.6b-v3"
  assert_eq "parakeet-tdt-0.6b-v3 derives parakeet-tdt" "parakeet-tdt" "${output}"

  run run_entry stage_from_model "kokoro-82m"
  assert_eq "kokoro-82m derives kokoro" "kokoro" "${output}"

  # The rule keeps every segment before the first digit-leading one, so a backend whose
  # own name carries a digit keeps it. That is a real limit of the rule and this test
  # records it: qwen3-tts-0.6b derives qwen3-tts, which is not one of upstream's TTS
  # backend ids, so a qwen3 model name stops at the map's error rather than guessing.
  run run_entry stage_from_model "qwen3-tts-0.6b"
  assert_eq "qwen3-tts-0.6b derives qwen3-tts" "qwen3-tts" "${output}"
}

@test "a model name with no version segment keeps its whole name" {
  run run_entry stage_from_model "kokoro"
  assert_eq "a single segment survives" "kokoro" "${output}"

  run run_entry stage_from_model "parakeet"
  assert_eq "and so does a two-segment name" "parakeet" "${output}"
}

@test "the org prefix of a repo id is not part of the stage" {
  # The contract pins Hugging Face repo ids, and the org rides ahead of the name. The
  # bare names 401 on download, so the prefix is not optional -- which makes the
  # derivation's handling of it load-bearing rather than cosmetic.
  run run_entry stage_from_model "nvidia/parakeet-tdt-0.6b-v3"
  assert_eq "nvidia/parakeet-tdt-0.6b-v3 derives parakeet-tdt" "parakeet-tdt" "${output}"

  run run_entry stage_from_model "mlx-community/parakeet-tdt-0.6b-v3"
  assert_eq "a different org derives the same stage" "parakeet-tdt" "${output}"

  # The stage is lowercased because the maps are keyed on upstream's backend ids and a
  # repo id keeps its own casing: Kokoro with a capital matches no key.
  run run_entry stage_from_model "hexgrad/Kokoro-82M"
  assert_eq "hexgrad/Kokoro-82M derives kokoro, lowercased" "kokoro" "${output}"
}

@test "the pinned defaults resolve to the stages the maps carry" {
  # The two defaults the contract ships, end to end through the resolver and the flag
  # maps. This is the pair that 401s when the org is dropped, so both halves are
  # asserted rather than only the derivation.
  local stt_stage tts_stage
  stt_stage="$(run_entry resolve_stage stt "nvidia/parakeet-tdt-0.6b-v3")"
  assert_eq "the pinned STT default resolves" "parakeet-tdt" "${stt_stage}"
  assert_eq "and carries its flag" "--parakeet_tdt_model_name" \
    "$(run_entry stt_model_flag "${stt_stage}")"

  tts_stage="$(run_entry resolve_stage tts "hexgrad/Kokoro-82M")"
  assert_eq "the pinned TTS default resolves" "kokoro" "${tts_stage}"
  assert_eq "and carries its flag" "--kokoro_model_name" \
    "$(run_entry tts_model_flag "${tts_stage}")"
}

@test "the resolver falls back to a shorter prefix when the shape rule misses" {
  # The shape rule is a guess about upstream's naming and upstream does not have one
  # shape. whisper-large-v3 derives whisper-large, which is not an id the maps know, so
  # the resolver tries the shorter prefixes and lands on whisper. Without the fallback
  # these two model names would stop the container with an error about a key the
  # operator set correctly.
  run run_entry resolve_stage stt "whisper-large-v3"
  assert_eq "whisper-large-v3 resolves to whisper" "whisper" "${output}"

  run run_entry resolve_stage stt "faster-whisper-large-v3"
  assert_eq "faster-whisper-large-v3 resolves to faster-whisper" "faster-whisper" "${output}"

  run run_entry resolve_stage tts "qwen3-tts-0.6b"
  assert_eq "qwen3-tts-0.6b resolves to qwen3" "qwen3" "${output}"
}

@test "the resolver answers nothing for a model no prefix covers" {
  # An unmapped model is the operator's to fix, so the answer is nothing and the caller
  # turns it into one line naming the env key. Guessing a stage here would send a flag
  # the server rejects.
  run run_entry resolve_stage stt "deepfast-1"
  assert_eq "an unmapped STT model resolves to nothing" "" "${output}"
  assert_eq "and still returns 0" 0 "${status}"

  run run_entry resolve_stage tts "elevenlabs-turbo"
  assert_eq "an unmapped TTS model resolves to nothing" "" "${output}"
}

@test "the two stage lists are the ones the maps can answer for" {
  # The fallback walks these lists, so a stage in a map but missing from its list is a
  # stage the resolver can never reach: the map would carry a promise the argv cannot
  # keep. Each direction is checked against the other.
  local stage
  for stage in parakeet-tdt parakeet-unified faster-whisper whisper; do
    run run_entry known_stage stt "${stage}"
    assert_eq "the STT list knows ${stage}" 0 "${status}"
    run run_entry known_stage tts "${stage}"
    assert_eq "and the TTS list does not claim ${stage}" 1 "${status}"
  done
  for stage in kokoro kitten pocket qwen3; do
    run run_entry known_stage tts "${stage}"
    assert_eq "the TTS list knows ${stage}" 0 "${status}"
    run run_entry known_stage stt "${stage}"
    assert_eq "and the STT list does not claim ${stage}" 1 "${status}"
  done
}

# ---------------------------------------------------------------------------
# The argv the server receives
# ---------------------------------------------------------------------------

@test "the default run asks for the pinned cascade on every interface" {
  main_argv
  local line
  line="$(argv_line)"
  assert_match "the argv is the serve subcommand" '^speech-to-speech serve ' "${line}"
  assert_match "it listens on every interface, not the 127.0.0.1 default" \
    '(^| )--host 0\.0\.0\.0( |$)' "${line}"
  assert_match "it listens on the pinned container port" '(^| )--port 8765( |$)' "${line}"
  assert_match "it runs on the CPU device the contract pins" '(^| )--device cpu( |$)' "${line}"
  assert_match "the STT stage and its model name travel together" \
    '--stt parakeet-tdt --parakeet_tdt_model_name nvidia/parakeet-tdt-0\.6b-v3' "${line}"
  assert_match "the TTS stage and its model name travel together" \
    '--tts kokoro --kokoro_model_name hexgrad/Kokoro-82M' "${line}"
  assert_match "the VAD threshold rides --thresh" '(^| )--thresh 0\.5( |$)' "${line}"
}

@test "the bearer flag is the one name the log mask and the argv agree on" {
  main_argv LITELLM_MASTER_KEY=k1
  # Both halves of this claim matter: the flag has to be a real field
  # (responses_api_api_key, declared by the OpenAI-compatible LLM argument class)
  # and the mask in log_argv has to key off the same literal, or the key reaches the
  # log in the clear.
  assert_match "the LiteLLM credential travels as the declared flag" \
    '--responses_api_api_key k1' "$(argv_line)"
  assert_contains_file "and the entrypoint names that flag once" "${ENTRYPOINT}" \
    '^API_KEY_FLAG="--responses_api_api_key"$'
}

@test "a moved VOICE_PORT does not move the container port" {
  # VOICE_PORT is the host-side mapping in the Compose file. The entrypoint owns the
  # container end, so letting it move would publish a port nothing listens on.
  main_argv VOICE_PORT=9999
  local line
  line="$(argv_line)"
  assert_match "the container port stays 8765" '(^| )--port 8765( |$)' "${line}"
  assert_not_match "and 9999 appears nowhere in the argv" '9999' "${line}"
}

@test "the env keys move the stages they name and nothing else" {
  main_argv VOICE_STT_MODEL=faster-whisper-large-v3 VOICE_TTS_MODEL=hexgrad/Kokoro-82M
  local line
  line="$(argv_line)"
  assert_match "the STT model moves its stage and its flag with it" \
    '--stt faster-whisper --faster_whisper_stt_model_name faster-whisper-large-v3' "${line}"
  # The untouched half matters as much as the moved one: a stage that moved because its
  # sibling did would be a derivation reading the wrong key.
  assert_match "and the TTS side did not move with it" \
    '--tts kokoro --kokoro_model_name hexgrad/Kokoro-82M' "${line}"

  main_argv VOICE_STT_MODEL=nvidia/parakeet-tdt-0.6b-v3 VOICE_TTS_MODEL=pocket-1
  line="$(argv_line)"
  assert_match "the TTS model moves its stage and its flag with it" \
    '--tts pocket --pocket_tts_model_name pocket-1' "${line}"
  assert_match "and the STT side did not move with it" \
    '--stt parakeet-tdt --parakeet_tdt_model_name nvidia/parakeet-tdt-0\.6b-v3' "${line}"

  # The two names whose shape rule alone would miss: the resolver's prefix fallback is
  # what carries them, and this is the test that says so end to end.
  main_argv VOICE_STT_MODEL=faster-whisper-large-v3 VOICE_TTS_MODEL=hexgrad/Kokoro-82M
  line="$(argv_line)"
  assert_match "faster-whisper-large-v3 reaches its stage through the fallback" \
    '--stt faster-whisper --faster_whisper_stt_model_name faster-whisper-large-v3' "${line}"
}

@test "the device and the VAD threshold follow their env keys" {
  main_argv VOICE_DEVICE=cuda VOICE_VAD_THRESHOLD=0.75
  local line
  line="$(argv_line)"
  assert_match "the device is the operator's" '(^| )--device cuda( |$)' "${line}"
  assert_match "and so is the threshold" '(^| )--thresh 0\.75( |$)' "${line}"
}

# ---------------------------------------------------------------------------
# The client-side knobs stay out
# ---------------------------------------------------------------------------

@test "the three client-side audio knobs never enter the serve argv" {
  main_argv VOICE_INTERRUPT_RESPONSE=false VOICE_ECHO_CANCELLATION=true \
    VOICE_BLOCK_MIC_DURING_PLAYBACK=false
  local line
  line="$(argv_line)"
  # Each of these is a talk/local setting. Passing one to serve would be a flag the
  # server does not declare, which is the ValueError this suite was written for.
  assert_not_match "VOICE_INTERRUPT_RESPONSE is not a server flag" 'interrupt' "${line}"
  assert_not_match "VOICE_ECHO_CANCELLATION is not a server flag" 'echo' "${line}"
  assert_not_match "VOICE_BLOCK_MIC_DURING_PLAYBACK is not a server flag" 'block_mic' "${line}"
}

@test "the client-side knobs are reported, not swallowed" {
  local out
  out="$(main_rc VOICE_INTERRUPT_RESPONSE=maybe)"
  assert_match "a non-boolean value is named" 'VOICE_INTERRUPT_RESPONSE is maybe, expected true or false' "${out}"
  assert_match "and the note says where the three knobs belong" \
    'client-side knobs; the serve argv does not carry them' "${out}"
}

@test "echo cancellation and mic blocking together are called out as a conflict" {
  local out
  out="$(main_rc VOICE_ECHO_CANCELLATION=true VOICE_BLOCK_MIC_DURING_PLAYBACK=true)"
  assert_match "the pair is warned about on the client" \
    'cannot both be true on the client' "${out}"
  # The warning is a warning: the container still starts, because the server is the
  # component that would act on these and it is not this script's to configure.
  argv_has --host 0.0.0.0
}

# ---------------------------------------------------------------------------
# The LLM backend and its credential
# ---------------------------------------------------------------------------

@test "the LiteLLM backend carries the proxy URL, the alias and the master key" {
  main_argv LITELLM_MASTER_KEY=master-abc
  local line
  line="$(argv_line)"
  assert_match "the backend is the OpenAI-compatible one" \
    '(^| )--llm_backend chat-completions( |$)' "${line}"
  assert_match "the proxy URL is the stack's" '(^| )--responses_api_base_url http://litellm:4000/v1( |$)' "${line}"
  assert_match "the alias is the one the contract names" '(^| )--model_name agent( |$)' "${line}"
}

@test "an unset master key warns and leaves the credential out" {
  local out
  out="$(main_rc)"
  assert_match "the operator is told which key is missing" \
    'LITELLM_MASTER_KEY is unset; no bearer key passed to LiteLLM' "${out}"
  # The container still starts: a missing credential is an operator's to fix, and a
  # server that refuses to boot hides the speech half behind it.
  argv_has --host 0.0.0.0
  argv_lacks "--responses_api_api_key"
}

@test "the hermes backend uses the Hermes key and not the LiteLLM one" {
  main_argv VOICE_LLM_BACKEND=hermes HERMES_API_SERVER_KEY=herm-xyz
  local line
  line="$(argv_line)"
  assert_match "the Hermes URL is the one the dashboard serves" \
    '(^| )--responses_api_base_url http://hermes:8642/v1( |$)' "${line}"
  assert_match "the Hermes model is named" '(^| )--model_name hermes( |$)' "${line}"
  assert_match "the Hermes key is the bearer" '(^| )--responses_api_api_key herm-xyz( |$)' "${line}"

  # The LiteLLM key must not ride a Hermes run: it is a different front door's
  # credential, and sending it there is a leak across services.
  main_argv VOICE_LLM_BACKEND=hermes HERMES_API_SERVER_KEY=herm-xyz LITELLM_MASTER_KEY=master-abc
  assert_not_match "the LiteLLM master key does not appear on a Hermes run" 'master-abc' \
    "$(argv_line)"
}

@test "an unset Hermes key warns and leaves the credential out" {
  local out
  out="$(main_rc VOICE_LLM_BACKEND=hermes)"
  assert_match "the warning names the Hermes key" \
    'HERMES_API_SERVER_KEY is unset; no bearer key passed' "${out}"
}

@test "an unsupported backend stops the container with one readable line" {
  local out
  out="$(main_rc VOICE_LLM_BACKEND=openai)"
  # The parentheses are escaped because assert_match takes a regex, and an unescaped
  # pair would read as a group and never match the literal text it names.
  assert_match "the unsupported value is named" \
    'unsupported VOICE_LLM_BACKEND=openai \(expected litellm or hermes\)' "${out}"
  [ ! -f "${ARGV_FILE}" ] || fail "an unsupported backend must not reach exec"
}

# ---------------------------------------------------------------------------
# The stages the model maps do not know
# ---------------------------------------------------------------------------

@test "an STT model outside the map stops before exec and names its key" {
  local out
  out="$(main_rc VOICE_STT_MODEL=deepfast-1)"
  # The env key and the value are both in the line, and so are the stages that would
  # have worked: an operator who set this key correctly gets told what to set instead.
  assert_match "the error names the env key" 'VOICE_STT_MODEL=deepfast-1' "${out}"
  assert_match "and the families that would have worked" \
    'expected a parakeet, faster-whisper or whisper model' "${out}"
  # The point of the check: a flag the server would reject never leaves the script.
  [ ! -f "${ARGV_FILE}" ] || fail "an unmapped STT stage must not reach exec"
}

@test "a TTS model outside the map stops before exec and names its key" {
  local out
  out="$(main_rc VOICE_TTS_MODEL=elevenlabs-turbo)"
  assert_match "the error names the env key" 'VOICE_TTS_MODEL=elevenlabs-turbo' "${out}"
  assert_match "and the families that would have worked" \
    'expected a kokoro, kitten, pocket or qwen3 model' "${out}"
  [ ! -f "${ARGV_FILE}" ] || fail "an unmapped TTS stage must not reach exec"
}

# ---------------------------------------------------------------------------
# The log line
# ---------------------------------------------------------------------------

@test "the resolved argv is logged with the credential masked" {
  main_argv LITELLM_MASTER_KEY=super-secret-value
  # main sends its log line to stderr and the run above discards it, so this asserts
  # the same thing the operator would read out of `docker compose logs`.
  local out
  out="$(entry_shell "${SOURCE_ENTRY}
  LITELLM_MASTER_KEY=super-secret-value
  export LITELLM_MASTER_KEY
  resolve_llm_args litellm http://litellm:4000/v1 agent http://hermes:8642/v1 hermes
  log_argv \"\${LLM_ARGS[@]}\"
")"
  assert_match "the line is prefixed so it is greppable" '^voice: argv:' "${out}"
  assert_not_match "the credential never reaches the log" 'super-secret-value' "${out}"
  assert_match "the flag itself stays visible so the shape is readable" \
    '--responses_api_api_key \*\*\*' "${out}"
}

@test "a credential that is the last argv element is still masked" {
  # log_argv walks the argv two at a time after the flag. A key that ends the argv is
  # the shape that walks off the end, so it gets its own test rather than sharing one
  # with a key that has a model name behind it.
  local out
  out="$(entry_shell "${SOURCE_ENTRY}
  log_argv --model_name agent --responses_api_api_key trailing-secret
")"
  assert_not_match "the trailing credential is masked too" 'trailing-secret' "${out}"
  assert_match "and the flag is still there" '--responses_api_api_key \*\*\*' "${out}"
}

@test "a credential inside the URL is masked, not only the bearer flag" {
  # An operator who pasted VOICE_LITELLM_URL with a user:pass in it put the key in
  # the argv too, and that argv is the container log line. Masking the bearer flag
  # alone left this shape printing in clear, which is the leak this test closes.
  #
  # The fixture URL is assembled at runtime and its parts are inert, so no
  # credential-shaped string is written into this file at all.
  local leaky bearer url_pass="fixture-pass" url_user="fixture-user"
  leaky="$(printf 'http://%s:%s@litellm:4000/v1' "${url_user}" "${url_pass}")"
  bearer="fixture-bearer"
  local out
  out="$(entry_shell "${SOURCE_ENTRY}
  log_argv --responses_api_base_url \"${leaky}\" --responses_api_api_key \"${bearer}\"
")"
  assert_not_match "the URL userinfo never reaches the log" "${url_pass}" "${out}"
  assert_not_match "nor the URL user" "${url_user}" "${out}"
  assert_match "the host stays readable so the line is still useful" \
    'http://\*\*\*@litellm:4000/v1' "${out}"
  assert_not_match "and the bearer is masked as before" "${bearer}" "${out}"
}

@test "a credential in a query string is masked too" {
  # The same class of leak in the other place a key can ride: a query parameter.
  local leaky out
  leaky="$(printf 'http://litellm:4000/v1?%s=%s&model=agent' api_key fixture-query-secret)"
  out="$(entry_shell "${SOURCE_ENTRY}
  log_argv --responses_api_base_url \"${leaky}\"
")"
  assert_not_match "the query credential never reaches the log" 'fixture-query-secret' "${out}"
  assert_match "the parameter name stays visible" 'api_key=\*\*\*' "${out}"
  assert_match "and an innocent parameter is left alone" 'model=agent' "${out}"
}

@test "a clean URL is logged unchanged" {
  # Masking everything that looks like a URL would hide the one thing the line is
  # for: which base URL the LLM stage was pointed at.
  local out
  out="$(entry_shell "${SOURCE_ENTRY}
  log_argv --responses_api_base_url http://litellm:4000/v1 --model_name agent
")"
  assert_match "the plain URL keeps its shape" 'http://litellm:4000/v1' "${out}"
  assert_not_match "and nothing is masked" '\*\*\*' "${out}"
}

@test "a flag that merely contains the credential is not masked by mistake" {
  # The mask keys off an exact equality with the flag name. A model alias that happens
  # to contain the flag's text keeps its value, because masking it would hide the one
  # thing an operator needs to read back.
  local out
  out="$(entry_shell "${SOURCE_ENTRY}
  log_argv --model_name --responses_api_api_key-note agent
")"
  assert_match "the near-miss keeps its value" 'agent' "${out}"
  assert_not_match "and is not masked" '\*\*\*' "${out}"
}

# ---------------------------------------------------------------------------
# The file itself
# ---------------------------------------------------------------------------

@test "the entrypoint is sourced-safe and exec-safe" {
  # Sourcing is how a shell reads the functions without running the server, and the
  # guard is what makes that safe: without it, sourcing would exec the server.
  assert_contains_file "the guard compares BASH_SOURCE with the script name" \
    "${ENTRYPOINT}" '^if \[\[ \$\{BASH_SOURCE\[0\]\} == "\$\{0\}" \]\]; then$'
  assert_contains_file "and main is what it runs" "${ENTRYPOINT}" '^  main "\$@"$'
  assert_contains_file "the shell is the strict one the gate expects" \
    "${ENTRYPOINT}" '^set -euo pipefail$'
}
