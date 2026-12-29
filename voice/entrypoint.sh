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
# server's one barge-in knob here is --thresh, from VOICE_VAD_THRESHOLD.
#
# Upstream has no --barge_in_ms and no --min_interruption_words in 1.1.0: grep
# over the whole package finds neither name. What actually cancels an in-flight
# response is the client's own interrupt request -- the server's
# on_speech_started handler finishes the active response with status=cancelled
# and reason=turn_detected when the session's turn_detection.interrupt_response
# is on, which defaults to on. So barge-in works, and its tuning lives on the
# connecting client plus --thresh, not in two server flags this script could
# pass.

set -euo pipefail

# The model-name flag is per-backend, not generic: upstream gives every handler
# its own field (`kokoro_model_name`, `parakeet_tdt_model_name`, ...), and there
# is no `tts_model_name` or `stt_model_name` on the classes this service selects.
# A flag that matches no field is not ignored -- upstream's parser collects the
# unrecognised args, retries them against the inactive backends, and raises
# ValueError when they match nothing, so a wrong name stops the server. Hence
# the map: one entry per stage this service can select, and an unknown stage is
# an error rather than a guess. The lookup is a case rather than an associative
# array because the gate's shfmt pass rewrites an unquoted subscript with
# hyphens into arithmetic spacing, which turns the key into something else.
#
# @function stt_model_flag
# Print the STT model-name flag for a stage id, or nothing for a stage this
# service has no mapping for.
# Globals:
#   None
# Arguments:
#   $1 - the STT stage id, as --stt takes it
# Outputs:
#   the flag on stdout; nothing when the stage is unmapped
# Returns:
#   0, always: the caller turns "nothing" into the error, so an unmapped stage
#   is reported once rather than by two callers each inventing a message
stt_model_flag() {
  case "$1" in
    parakeet-tdt) printf '%s\n' "--parakeet_tdt_model_name" ;;
    parakeet-unified) printf '%s\n' "--parakeet_unified_model_name" ;;
    faster-whisper) printf '%s\n' "--faster_whisper_stt_model_name" ;;
    whisper) printf '%s\n' "--stt_model_name" ;;
    *) printf '%s\n' "" ;;
  esac
  return 0
}

# @function tts_model_flag
# Print the TTS model-name flag for a stage id, or nothing for a stage this
# service has no mapping for.
# Globals:
#   None
# Arguments:
#   $1 - the TTS stage id, as --tts takes it
# Outputs:
#   the flag on stdout; nothing when the stage is unmapped
# Returns:
#   0, always: as stt_model_flag
tts_model_flag() {
  case "$1" in
    kokoro) printf '%s\n' "--kokoro_model_name" ;;
    kitten) printf '%s\n' "--kitten_model_name" ;;
    pocket) printf '%s\n' "--pocket_tts_model_name" ;;
    qwen3) printf '%s\n' "--qwen3_tts_model_name" ;;
    *) printf '%s\n' "" ;;
  esac
  return 0
}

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
  # The org prefix is not part of the stage: the contract pins Hugging Face repo ids,
  # and nvidia/parakeet-tdt-0.6b-v3 carries nvidia/ ahead of the name. Splitting on the
  # hyphen alone would derive "nvidia/parakeet-tdt", which is no backend id, so the
  # prefix comes off first and the rule below sees the model name alone.
  model="${model##*/}"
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
  # Lowercased because the maps are keyed on upstream's backend ids and every id they
  # carry is lowercase, while a repo id keeps its own casing: hexgrad/Kokoro-82M names
  # the kokoro stage, and Kokoro with a capital matches no key. Upstream does carry two
  # mixed-case ids (chatTTS, facebookMMS) and this service maps neither, so a future
  # map entry for one of those has to stop lowercasing here.
  printf '%s' "${stage,,}"
}

# The stage ids the two maps above can answer for. Upstream has more, but this service
# ships none of the others and a map entry nothing can reach is a promise the argv
# cannot keep.
STT_STAGES=(parakeet-tdt parakeet-unified faster-whisper whisper)
TTS_STAGES=(kokoro kitten pocket qwen3)

# @function known_stage
# Report whether a stage id is one the maps can answer for.
# Globals:
#   STT_STAGES, TTS_STAGES
# Arguments:
#   $1 - the kind, stt or tts
#   $2 - the candidate stage id
# Outputs:
#   nothing
# Returns:
#   0 when the maps know the stage, 1 when they do not
known_stage() {
  local kind="$1" candidate="$2" known
  local -a stages
  case "${kind}" in
    stt) stages=("${STT_STAGES[@]}") ;;
    tts) stages=("${TTS_STAGES[@]}") ;;
    *) return 1 ;;
  esac
  for known in "${stages[@]}"; do
    [[ ${known} == "${candidate}" ]] && return 0
  done
  return 1
}

# @function resolve_stage
# Print the stage id for a model name, falling back to shorter prefixes.
#
# The rule above is a shape guess and upstream's ids are not one shape. parakeet's
# names fit it and kokoro's do, but `whisper-large-v3` derives whisper-large and
# `faster-whisper-large-v3` derives faster-whisper-large, and neither is an id upstream
# accepts. So the derived value is tried first and, when no map covers it, the
# progressively shorter prefixes of the model name are: whisper-large-v3 -> whisper.
# A name nothing covers yields nothing, and the caller turns that into the one error
# line that names the env key, which is the honest answer for a model this service has
# never mapped.
# Globals:
#   STT_STAGES, TTS_STAGES
# Arguments:
#   $1 - the kind, stt or tts
#   $2 - the model name
# Outputs:
#   the stage id on stdout; nothing when no prefix is mapped
# Returns:
#   0, always: an empty result is the signal, so the caller reports it once
resolve_stage() {
  local kind="$1" model="$2" candidate prefix
  candidate="$(stage_from_model "${model}")"
  if known_stage "${kind}" "${candidate}"; then
    printf '%s' "${candidate}"
    return 0
  fi
  local -a segments
  IFS='-' read -r -a segments <<<"${model}"
  local -i i
  for ((i = ${#segments[@]} - 1; i >= 1; i--)); do
    prefix="${segments[0]}"
    for ((j = 1; j < i; j++)); do
      prefix+="-${segments[j]}"
    done
    if known_stage "${kind}" "${prefix}"; then
      printf '%s' "${prefix}"
      return 0
    fi
  done
  printf ''
  return 0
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
# chat-completions endpoints: litellm gets VOICE_LITELLM_URL and VOICE_LLM_MODEL
# plus LITELLM_MASTER_KEY as the bearer, hermes gets VOICE_HERMES_URL,
# VOICE_HERMES_MODEL and the existing HERMES_API_SERVER_KEY as the bearer key.
# Both keys already exist in the repo's env twins; the voice path introduces no
# secret of its own. Fills the global LLM_ARGS array.
# Globals:
#   LLM_ARGS, HERMES_API_SERVER_KEY, LITELLM_MASTER_KEY, API_KEY_FLAG
# Arguments:
#   $1 backend, $2 LiteLLM base URL, $3 LiteLLM model, $4 Hermes URL,
#   $5 Hermes model
# Outputs:
#   fills LLM_ARGS; a warning on stderr when that backend's key is unset
# Returns:
#   0 on a supported backend, 1 on an unsupported one
resolve_llm_args() {
  local backend="$1" litellm_url="$2" litellm_model="$3" hermes_url="$4" hermes_model="$5"
  LLM_ARGS=(--llm_backend chat-completions)
  case "${backend}" in
    litellm)
      LLM_ARGS+=(--responses_api_base_url "${litellm_url}" --model_name "${litellm_model}")
      # LiteLLM sets a master_key, so every other consumer of that front door
      # carries the credential and an unauthenticated call is refused. Without
      # this the LLM stage answers 401 on every turn while the speech half looks
      # healthy.
      if [[ -n ${LITELLM_MASTER_KEY:-} ]]; then
        LLM_ARGS+=("${API_KEY_FLAG}" "${LITELLM_MASTER_KEY}")
      else
        printf 'voice: warning: LITELLM_MASTER_KEY is unset; no bearer key passed to LiteLLM\n' >&2
      fi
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

# @function mask_url_credentials
# Replace a credential riding inside a URL with ***, keeping the host readable.
#
# The bearer flag is not the only place a credential can sit. An operator who
# pastes VOICE_LITELLM_URL or VOICE_HERMES_URL as `scheme://user:pass@host/v1`
# has put the key in the argv too, and that argv is the container's log line,
# which the compose logging tag ships to Loki. Masking only the flag left that
# shape printing in clear (measured), so the userinfo goes as well.
#
# The boundary is the authority section -- the part between `://` and the next
# `/` -- because userinfo is the only thing that lives there, which keeps a
# `@` anywhere later in the URL from being mistaken for a separator. A credential
# in a query string is masked by the same rule's second half.
# Globals:
#   none
# Arguments:
#   $1 - the value to mask
# Outputs:
#   the masked value on stdout
# Returns:
#   0
mask_url_credentials() {
  local value="$1" scheme rest authority pair
  if [[ ${value} != *"://"* ]]; then
    printf '%s' "${value}"
    return 0
  fi
  scheme="${value%%://*}"
  rest="${value#*://}"
  authority="${rest%%/*}"
  if [[ ${authority} == *"@"* ]]; then
    value="${scheme}://***@${rest#*@}"
  fi
  # A query pair whose name says credential carries a value that says it too.
  if [[ ${value} == *"?"* ]]; then
    local base="${value%%\?*}" query="${value#*\?}"
    local -a pairs=()
    local IFS='&'
    read -r -a pairs <<<"${query}"
    local -a masked_pairs=()
    for pair in "${pairs[@]}"; do
      if [[ ${pair} == *=* ]]; then
        local name="${pair%%=*}"
        case "${name,,}" in
          *key* | *token* | *secret* | *password*)
            pair="${name}=***"
            ;;
        esac
      fi
      masked_pairs+=("${pair}")
    done
    value="${base}?$(
      local IFS='&'
      printf '%s' "${masked_pairs[*]}"
    )"
  fi
  printf '%s' "${value}"
}

# @function log_argv
# Print the resolved argv to stderr as one line, replacing every credential with
# ***, so an operator can read the container's decision from docker compose logs
# and no key reaches the log. Two shapes are masked: the bearer value after
# API_KEY_FLAG, and a credential inside any URL argument.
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
    elif [[ ${argv[i]} == *"://"* ]]; then
      masked+=("$(mask_url_credentials "${argv[i]}")")
      i=$((i + 1))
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
#   LLM_ARGS, API_KEY_FLAG, HERMES_API_SERVER_KEY, the VOICE_* env keys
# Arguments:
#   None
# Outputs:
#   the warnings, the note and the argv line on stderr, then the server's output
# Returns:
#   never returns; exec replaces the shell
main() {
  local device="${VOICE_DEVICE:-cpu}"
  # Full Hugging Face repo ids, org included: the bare names 401 on download, because
  # the repos are nvidia/parakeet-tdt-0.6b-v3 and hexgrad/Kokoro-82M.
  local stt_model="${VOICE_STT_MODEL:-nvidia/parakeet-tdt-0.6b-v3}"
  local tts_model="${VOICE_TTS_MODEL:-hexgrad/Kokoro-82M}"
  local vad_threshold="${VOICE_VAD_THRESHOLD:-0.5}"
  local interrupt_response="${VOICE_INTERRUPT_RESPONSE:-true}"
  local echo_cancellation="${VOICE_ECHO_CANCELLATION:-false}"
  local block_mic_during_playback="${VOICE_BLOCK_MIC_DURING_PLAYBACK:-false}"
  local litellm_url="${VOICE_LITELLM_URL:-http://litellm:4000/v1}"
  local litellm_model="${VOICE_LLM_MODEL:-agent}"
  local hermes_url="${VOICE_HERMES_URL:-http://hermes:8642/v1}"
  local hermes_model="${VOICE_HERMES_MODEL:-hermes}"
  local backend="${VOICE_LLM_BACKEND:-litellm}"
  local stt_stage tts_stage stt_flag tts_flag
  stt_stage="$(resolve_stage stt "${stt_model}")"
  tts_stage="$(resolve_stage tts "${tts_model}")"
  # An unmapped stage stops here rather than sending a flag the server rejects:
  # VOICE_STT_MODEL and VOICE_TTS_MODEL decide the stage, so an operator who
  # names a model outside these two maps gets one line naming the key instead of
  # a ValueError from inside the image.
  stt_flag="$(stt_model_flag "${stt_stage}")"
  tts_flag="$(tts_model_flag "${tts_stage}")"
  # The model name is the whole message when the stage came back empty: an unmapped
  # model has no stage to name, and "stage " with a blank where it should be reads as a
  # bug in the script rather than as the answer to a question the operator asked.
  if [[ -z ${stt_flag} ]]; then
    printf 'voice: error: no STT model-name flag for VOICE_STT_MODEL=%s; expected a parakeet, faster-whisper or whisper model\n' \
      "${stt_model}" >&2
    return 1
  fi
  if [[ -z ${tts_flag} ]]; then
    printf 'voice: error: no TTS model-name flag for VOICE_TTS_MODEL=%s; expected a kokoro, kitten, pocket or qwen3 model\n' \
      "${tts_model}" >&2
    return 1
  fi

  validate_client_knobs "${interrupt_response}" "${echo_cancellation}" "${block_mic_during_playback}"
  # The status is checked because resolve_llm_args answers 1 for an unsupported
  # backend, and main runs under `set -e` in the container but not in a shell that
  # sourced it: without this the argv goes out missing --responses_api_base_url and
  # --model_name, and the server fails somewhere far from the env key that caused it.
  resolve_llm_args "${backend}" "${litellm_url}" "${litellm_model}" "${hermes_url}" "${hermes_model}" ||
    return 1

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
    "${stt_flag}" "${stt_model}"
    --tts "${tts_stage}"
    "${tts_flag}" "${tts_model}"
    --thresh "${vad_threshold}"
  )
  argv+=("${LLM_ARGS[@]}")

  log_argv "${argv[@]}"
  exec "${argv[@]}"
}

if [[ ${BASH_SOURCE[0]} == "${0}" ]]; then
  main "$@"
fi
