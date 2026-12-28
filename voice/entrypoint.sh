#!/usr/bin/env bash
#
# ## entrypoint.sh - render the speech-to-speech serve argv from environment
#
# The opt-in `voice` Compose profile's container entrypoint. It reads the
# pinned VOICE_* env keys, builds the `speech-to-speech serve` argv in an
# array, logs the resolved argv to stderr with the bearer key masked, and
# execs it so compose signals reach the server directly.
#
# Stage and model are separate upstream concepts: --stt and --tts take a
# backend id (upstream defaults parakeet-tdt / qwen3), while --stt_model_name
# takes the model within a stage. The contract pins model names, so the stage
# id is derived from the model name by keeping the segments before the first
# version-like (digit-leading) one: parakeet-tdt-0.6b-v3 -> parakeet-tdt,
# kokoro-82m -> kokoro.
#
# The LLM backend is an OpenAI-compatible chat-completions endpoint: litellm
# sends VOICE_LITELLM_URL and VOICE_LLM_MODEL, hermes sends VOICE_HERMES_URL,
# VOICE_HERMES_MODEL and the existing HERMES_API_SERVER_KEY as the bearer key.
# VOICE_HERMES_API_KEY is not a key; the voice path introduces no new secret.
#
# VOICE_INTERRUPT_RESPONSE, VOICE_ECHO_CANCELLATION and
# VOICE_BLOCK_MIC_DURING_PLAYBACK are client-side (talk/local) knobs, not
# server flags: they are validated and reported, never passed to serve. The
# server-side barge-in knobs are --thresh (from VOICE_VAD_THRESHOLD),
# --barge_in_ms and --min_interruption_words; the contract pins no env keys
# for the latter two, so their upstream defaults stand.

set -euo pipefail

# Unconfirmed flag seam: the STT model flag --stt_model_name is confirmed, but
# no TTS model-name flag was confirmed in this session. It lives here so one
# edit fixes the argv once upstream settles the name.
FLAG_TTS_MODEL_NAME="--tts_model_name"

# The bearer-key flag, named once so the argv build and the log mask cannot
# drift apart (a drifted mask would log the key in the clear). Confirmed.
API_KEY_FLAG="--responses_api_api_key"

# Filled by resolve_llm_args with the backend's flags.
LLM_ARGS=()

# @function stage_from_model
# Derive the stage/backend id from a model name: keep the segments before the
# first version-like (digit-leading) one. The contract pins model names; the
# --stt and --tts flags want the backend id.
# Globals:
#   None
# Arguments:
#   $1 the model name
# Outputs:
#   None
# Returns:
#   the derived stage id on stdout
stage_from_model() {
  local model="$1"
  local -a segments
  local segment stage=""
  IFS='-' read -r -a segments <<<"${model}"
  for segment in "${segments[@]}"; do
    if [[ ${segment} == [0-9]* ]]; then
      break
    fi
    stage+="${stage:+-}${segment}"
  done
  if [[ -z ${stage} ]]; then
    stage="${segments[0]}"
  fi
  printf '%s' "${stage}"
}

# @function validate_client_knobs
# Check the three local-audio env values and report that they belong to the
# talk/local clients, not the server: the serve argv never carries them.
# Globals:
#   None
# Arguments:
#   $1 VOICE_INTERRUPT_RESPONSE value, $2 VOICE_ECHO_CANCELLATION value,
#   $3 VOICE_BLOCK_MIC_DURING_PLAYBACK value
# Outputs:
#   warnings and one note on stderr
# Returns:
#   0 always; a bad or conflicting value warns, it does not fail the container
validate_client_knobs() {
  local interrupt_response="$1" echo_cancellation="$2" block_mic="$3"
  local boolean_re='^([Tt][Rr][Uu][Ee]|[Ff][Aa][Ll][Ss][Ee])$'
  local true_re='^[Tt][Rr][Uu][Ee]$'
  local spec
  for spec in \
    "VOICE_INTERRUPT_RESPONSE=${interrupt_response}" \
    "VOICE_ECHO_CANCELLATION=${echo_cancellation}" \
    "VOICE_BLOCK_MIC_DURING_PLAYBACK=${block_mic}"; do
    if [[ ! ${spec#*=} =~ ${boolean_re} ]]; then
      printf 'voice: warning: %s is %s, expected true or false\n' "${spec%%=*}" "${spec#*=}" >&2
    fi
  done
  if [[ ${echo_cancellation} =~ ${true_re} && ${block_mic} =~ ${true_re} ]]; then
    printf 'voice: warning: VOICE_ECHO_CANCELLATION and VOICE_BLOCK_MIC_DURING_PLAYBACK cannot both be true on the client\n' >&2
  fi
  printf 'voice: note: VOICE_INTERRUPT_RESPONSE, VOICE_ECHO_CANCELLATION and VOICE_BLOCK_MIC_DURING_PLAYBACK are client-side knobs; the serve argv does not carry them\n' >&2
}

# @function resolve_llm_args
# Map VOICE_LLM_BACKEND to the LLM flags. Both backends are OpenAI-compatible
# chat-completions endpoints: litellm gets VOICE_LITELLM_URL and VOICE_LLM_MODEL,
# hermes gets VOICE_HERMES_URL, VOICE_HERMES_MODEL and the existing
# HERMES_API_SERVER_KEY as the bearer key. Fills the global LLM_ARGS array.
# Globals:
#   LLM_ARGS, HERMES_API_SERVER_KEY, API_KEY_FLAG
# Arguments:
#   $1 backend, $2 LiteLLM base URL, $3 LiteLLM model, $4 Hermes URL,
#   $5 Hermes model
# Outputs:
#   fills LLM_ARGS; a warning on stderr when the hermes key is unset
# Returns:
#   0 on a supported backend, 1 on an unsupported one
resolve_llm_args() {
  local backend="$1" litellm_url="$2" litellm_model="$3" hermes_url="$4" hermes_model="$5"
  LLM_ARGS=(--llm_backend chat-completions)
  case "${backend}" in
    litellm)
      LLM_ARGS+=(--responses_api_base_url "${litellm_url}" --model_name "${litellm_model}")
      ;;
    hermes)
      LLM_ARGS+=(--responses_api_base_url "${hermes_url}" --model_name "${hermes_model}")
      if [[ -n ${HERMES_API_SERVER_KEY:-} ]]; then
        LLM_ARGS+=("${API_KEY_FLAG}" "${HERMES_API_SERVER_KEY}")
      else
        printf 'voice: warning: HERMES_API_SERVER_KEY is unset; no bearer key passed\n' >&2
      fi
      ;;
    *)
      printf 'voice: error: unsupported VOICE_LLM_BACKEND=%s (expected litellm or hermes)\n' "${backend}" >&2
      return 1
      ;;
  esac
}

# @function log_argv
# Print the resolved argv to stderr as one line, replacing the bearer-key
# value after API_KEY_FLAG with ***, so an operator can read the container's
# decision from docker compose logs and the key never reaches the log.
# Globals:
#   API_KEY_FLAG
# Arguments:
#   the resolved argv elements
# Outputs:
#   one "voice: argv: ..." line on stderr
# Returns:
#   0
log_argv() {
  local -a argv=("$@") masked=()
  local arg
  local i=0
  while ((i < ${#argv[@]})); do
    if [[ ${argv[i]} == "${API_KEY_FLAG}" ]]; then
      masked+=("${argv[i]}" "***")
      i=$((i + 2))
    else
      masked+=("${argv[i]}")
      i=$((i + 1))
    fi
  done
  printf 'voice: argv:' >&2
  for arg in "${masked[@]}"; do
    printf ' %s' "${arg}" >&2
  done
  printf '\n' >&2
}

# @function main
# Read the pinned VOICE_* env keys (defaults below), derive the stage ids,
# resolve the LLM backend flags, validate the client-side knobs, log the
# resolved argv to stderr with the bearer key masked, and exec the server so
# compose signals reach it directly.
# Globals:
#   LLM_ARGS, API_KEY_FLAG, FLAG_TTS_MODEL_NAME, HERMES_API_SERVER_KEY,
#   the VOICE_* env keys
# Arguments:
#   None
# Outputs:
#   the warnings, the note and the argv line on stderr, then the server's output
# Returns:
#   never returns; exec replaces the shell
main() {
  local device="${VOICE_DEVICE:-cpu}"
  local stt_model="${VOICE_STT_MODEL:-parakeet-tdt-0.6b-v3}"
  local tts_model="${VOICE_TTS_MODEL:-kokoro-82m}"
  local vad_threshold="${VOICE_VAD_THRESHOLD:-0.5}"
  local interrupt_response="${VOICE_INTERRUPT_RESPONSE:-true}"
  local echo_cancellation="${VOICE_ECHO_CANCELLATION:-false}"
  local block_mic_during_playback="${VOICE_BLOCK_MIC_DURING_PLAYBACK:-false}"
  local litellm_url="${VOICE_LITELLM_URL:-http://litellm:4000/v1}"
  local litellm_model="${VOICE_LLM_MODEL:-agent}"
  local hermes_url="${VOICE_HERMES_URL:-http://hermes:8642/v1}"
  local hermes_model="${VOICE_HERMES_MODEL:-hermes}"
  local backend="${VOICE_LLM_BACKEND:-litellm}"
  local stt_stage tts_stage
  stt_stage="$(stage_from_model "${stt_model}")"
  tts_stage="$(stage_from_model "${tts_model}")"

  validate_client_knobs "${interrupt_response}" "${echo_cancellation}" "${block_mic_during_playback}"
  resolve_llm_args "${backend}" "${litellm_url}" "${litellm_model}" "${hermes_url}" "${hermes_model}"

  # --host 0.0.0.0: the server defaults to 127.0.0.1, and the container must
  # listen on every interface for the compose network. --port 8765 is the
  # pinned container listen port (VOICE_PORT is the host-side mapping); the
  # upstream default matches.
  local -a argv=(
    speech-to-speech serve
    --host 0.0.0.0
    --port 8765
    --device "${device}"
    --stt "${stt_stage}"
    --stt_model_name "${stt_model}"
    --tts "${tts_stage}"
    "${FLAG_TTS_MODEL_NAME}" "${tts_model}"
    --thresh "${vad_threshold}"
  )
  argv+=("${LLM_ARGS[@]}")

  log_argv "${argv[@]}"
  exec "${argv[@]}"
}

if [[ ${BASH_SOURCE[0]} == "${0}" ]]; then
  main "$@"
fi
