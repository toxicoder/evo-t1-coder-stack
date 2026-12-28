# shellcheck shell=bash
#
# ## voice_check.sh - the voice-wiring predicates behind scripts/voice-check.sh (sourced; never executed)
#
# The voice profile is opt-in, so the wiring that makes it work is spread over three
# files that no single one of them checks: docker-compose.yml has to declare the
# service behind its profile, both env twins have to carry the fifteen pinned VOICE_*
# keys and stay byte-identical, and the server has to answer on the published port.
# A profile can ship with the service missing its `profiles:` line - which starts it
# with the core stack, the one thing the profile exists to prevent - or with one twin
# a key behind the other, which `cmp` on the twins cannot see because a key absent
# from both compares equal.
#
# Everything here is offline. The single exception is --probe, a separate flag that
# is never the default, because an offline check that quietly reached the network
# would be a check the operator did not ask for.
#
# Usage (from an entry script, after `set -euo pipefail` and the common.sh source):
#   # shellcheck source=lib/voice_check.sh disable=SC1091
#   source "scripts/lib/voice_check.sh"

# The fifteen pinned VOICE_* keys, verbatim from the contract. A key listed here is
# one the voice path reads; a key missing from a twin is a setting that silently
# takes its default instead, which is why presence is checked per twin rather than
# once for the pair. VOICE_HERMES_API_KEY is deliberately absent: the Hermes path
# reuses HERMES_API_SERVER_KEY, so the voice path introduces no new secret, and
# audit_env_twins fails on a twin that invents one.
declare -ga VOICE_KEYS=(
  VOICE_ENABLED VOICE_PORT VOICE_IMAGE VOICE_DEVICE
  VOICE_STT_MODEL VOICE_TTS_MODEL VOICE_LLM_BACKEND VOICE_LLM_MODEL
  VOICE_LITELLM_URL VOICE_HERMES_URL VOICE_HERMES_MODEL
  VOICE_VAD_THRESHOLD VOICE_INTERRUPT_RESPONSE VOICE_ECHO_CANCELLATION
  VOICE_BLOCK_MIC_DURING_PLAYBACK
)

# Where the offline checks read. Relative to the checkout the CLI resolved.
COMPOSE_FILE="docker-compose.yml"
ENV_SAMPLE=".env.sample"
ENV_EXAMPLE=".env.example"
# The host env file, which is what compose itself reads and therefore what the
# probe's default port has to come from. Empty means no host file, and the sample
# stands in.
ENV_FILE=".env"

# What --probe was told to reach. PROBE_PORT stays 0 until either the flag, the
# host .env, or .env.sample supplies one, so "not given" and "given 0" never
# collapse.
PROBE_HOST=""
PROBE_PORT=0
PROBE_TIMEOUT=5
PROBE_PATH="/v1/realtime"
DO_PROBE=0

# Written by ws_upgrade_handshake and read by read_realtime_event.
PROBE_FD=""
PROBE_STATUS=""
PROBE_EVENT=""

# shellcheck disable=SC2034 # VOICE_KEYS is read by env_missing_keys in this file;
# PROBE_HOST, PROBE_PATH and PROBE_STATUS are read by the probe functions below.

# @function usage
# Print the invocation summary and the flag list.
# Globals:
#   none
# Arguments:
#   None
# Outputs:
#   The usage block on stdout
# Returns:
#   0
usage() {
  cat <<'EOF'
Usage: voice-check.sh [--probe] [--host HOST] [--port PORT] [--timeout SECS]

  --probe         reach the network: open the Realtime WebSocket and read the
                  server's first event. The default run is offline and opens
                  no socket at all.
  --host HOST     where to probe; default 127.0.0.1, the published port's owner
  --port PORT     the published port; default is VOICE_PORT from .env.sample,
                  falling back to 8765
  --timeout SECS  seconds to wait for the server's reply; default 5
EOF
}

# @function require_value
# Refuse a long option that arrived without its value.
# `shift 2` with one argument left fails, and under `set -e` that ends the run
# before anything is printed: exit 1, which in this CLI means "the checks ran and
# found something", with no output saying so. A missing value is a bad argument
# and has to leave on 2 with the reason.
# Globals:
#   VALUE - set to the value the operator gave, when there was one
# Arguments:
#   $1 - the flag as typed; $2 - the value the operator may or may not have given
# Outputs:
#   error: ... plus the usage block on stderr, then exits 2
# Returns:
#   0 when there is a usable value
require_value() {
  local flag="$1" value="${2:-}"
  if [ -z "${value}" ] || [[ ${value} == -* ]]; then
    err "${flag} needs a value"
    usage >&2
    exit 2
  fi
  VALUE="${value}"
}

# @function parse_args
# Fill the run's options from argv, refusing anything unrecognized.
# Offline is the default: DO_PROBE stays 0 unless --probe is spelled, which is the
# whole reason the network access is a flag and not a behaviour of the check.
# Globals:
#   DO_PROBE, PROBE_HOST, PROBE_PORT, PROBE_TIMEOUT, VALUE
# Arguments:
#   $@ - the CLI arguments
# Outputs:
#   One "error: ..." line on stderr for a bad argument
# Returns:
#   0 on success; 2 on a bad argument (handled by the caller's exit)
# shellcheck disable=SC2034 # DO_PROBE and the PROBE_* options are written here and
# read by probe_realtime_endpoint in scripts/voice-check.sh's caller chain.
parse_args() {
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --probe)
        DO_PROBE=1
        shift
        ;;
      --host)
        require_value --host "${2:-}"
        PROBE_HOST="${VALUE}"
        shift 2
        ;;
      --host=*)
        PROBE_HOST="${1#*=}"
        shift
        ;;
      --port)
        require_value --port "${2:-}"
        PROBE_PORT="${VALUE}"
        shift 2
        ;;
      --port=*)
        PROBE_PORT="${1#*=}"
        shift
        ;;
      --timeout)
        require_value --timeout "${2:-}"
        PROBE_TIMEOUT="${VALUE}"
        shift 2
        ;;
      --timeout=*)
        PROBE_TIMEOUT="${1#*=}"
        shift
        ;;
      -h | --help)
        usage
        exit 0
        ;;
      *)
        err "unknown argument: $1"
        usage >&2
        exit 2
        ;;
    esac
  done
  [[ ${PROBE_PORT} =~ ^[0-9]+$ ]] || {
    err "--port wants a whole number, got: ${PROBE_PORT}"
    exit 2
  }
  [[ ${PROBE_TIMEOUT} =~ ^[0-9]+$ ]] || {
    err "--timeout wants a whole number of seconds, got: ${PROBE_TIMEOUT}"
    exit 2
  }
  [ "${PROBE_TIMEOUT}" -gt 0 ] || {
    err "--timeout wants at least one second"
    exit 2
  }
}

# @function voice_service_section
# Print the voice service's block from the compose file, with the comment run that
# sits immediately above it.
# The comment run is part of the answer, not decoration: the compose opt-in shape
# names the gating flag in the comment above the service, so a block that declares
# profiles: ["voice"] but never mentions VOICE_ENABLED is a service whose gate
# nobody can find. Stopping at the next two-column line keeps the block to one
# service; a blank line or a top-level key ends it just the same.
# Globals:
#   COMPOSE_FILE
# Arguments:
#   None
# Outputs:
#   The comment run plus the service block on stdout; nothing when the file has no
#   voice service or no such file
# Returns:
#   0 when the file was read, 1 when it is not there
voice_service_section() {
  local file="${COMPOSE_FILE}"
  [ -f "${file}" ] || return 1
  awk -v name="voice" '
    /^[[:space:]]*#/ { pre[++n] = $0; next }
    /^[[:space:]]*$/ { n = 0; next }
    $0 ~ "^  " name ":$" {
      for (i = 1; i <= n; i++) print pre[i]
      inh = 1
      print
      next
    }
    { n = 0 }
    inh && ($0 ~ /^  [^ ]/ || $0 ~ /^[^[:space:]]/) { inh = 0 }
    inh
  ' "${file}"
}

# @function audit_compose_voice_service
# Check that the compose file declares the voice service, gates it, and does not
# healthcheck a path the server does not serve.
# All three are findings rather than exits: the run has to reach its summary and
# name every defect at once, which is what fail_item is for.
# Globals:
#   COMPOSE_FILE
# Arguments:
#   $1 - the block voice_service_section printed; empty means no voice service
# Outputs:
#   ok: lines for what holds, and fail_item/warn lines for what does not
# Returns:
#   0; findings are recorded, not returned
audit_compose_voice_service() {
  local section="${1:-}"
  if [ -z "${section}" ]; then
    fail_item "${COMPOSE_FILE} declares no voice service; the voice profile has nothing to start"
    return 0
  fi
  ok "${COMPOSE_FILE} declares the voice service"

  if grep -qE '^[[:space:]]*profiles:[[:space:]]*\[[[:space:]]*"voice"[[:space:]]*\]' <<<"${section}"; then
    ok 'the voice service sits behind a one-element profiles: ["voice"] line'
  else
    fail_item 'the voice service carries no profiles: ["voice"] line, so it would start with the core stack'
  fi

  if grep -q 'VOICE_ENABLED' <<<"${section}"; then
    ok "the voice service block names the VOICE_ENABLED gate"
  else
    fail_item "the voice service block never names VOICE_ENABLED; the profile gate is undocumented"
  fi

  # The server has no HTTP health endpoint on its port, so a healthcheck that
  # fetches one can never pass and would leave the operator watching a container
  # that is up and reporting unhealthy. This is a warning, not a failure: the
  # verdict belongs to the file's owner, and the rule is named so they can act.
  if grep -qE '^[[:space:]]*healthcheck:' <<<"${section}" &&
    grep -qE '(curl|wget)[[:space:]]' <<<"${section}"; then
    warn "the voice service healthcheck fetches an HTTP path; the server exposes no HTTP health endpoint on its port, only the /v1/realtime WebSocket, so it can never pass"
  fi
  return 0
}

# @function env_missing_keys
# Print, space-separated, the pinned VOICE_* keys an env twin does not declare.
# The match allows a leading indent and an `export`, because a twin may carry either
# and both are the same setting; the value is never looked at, only the name.
# Globals:
#   VOICE_KEYS
# Arguments:
#   $1 - the env twin to read
# Outputs:
#   The missing key names on stdout, in VOICE_KEYS order, or nothing when all are there
# Returns:
#   0
env_missing_keys() {
  local file="$1" key missing=""
  for key in "${VOICE_KEYS[@]}"; do
    if ! grep -qE "^[[:space:]]*(export[[:space:]]+)?${key}=" "${file}"; then
      missing="${missing:+${missing} }${key}"
    fi
  done
  printf '%s' "${missing}"
}

# @function audit_env_twins
# Check that both env twins carry every pinned key, stay byte-identical, and invent
# no secret of their own.
# The pair is checked twice on purpose. `cmp` proves the twins agree, which is the
# rule CI enforces; it says nothing about whether the key they agree on is missing
# from both, and a key absent from both is exactly the drift that survives a diff.
# Globals:
#   ENV_SAMPLE, ENV_EXAMPLE, VOICE_KEYS
# Arguments:
#   None
# Outputs:
#   ok: lines for what holds, and fail_item/warn lines for what does not
# Returns:
#   0; findings are recorded, not returned
audit_env_twins() {
  local twin missing
  local -a missing_keys=()
  for twin in "${ENV_SAMPLE}" "${ENV_EXAMPLE}"; do
    if [ ! -f "${twin}" ]; then
      fail_item "${twin} is not in the checkout"
      continue
    fi
    missing="$(env_missing_keys "${twin}")"
    missing_keys=()
    read -r -a missing_keys <<<"${missing}"
    if [ -n "${missing}" ]; then
      fail_item "${twin} lacks ${#missing_keys[@]} pinned VOICE_* key(s): ${missing}"
    else
      ok "${twin} carries all ${#VOICE_KEYS[@]} pinned VOICE_* keys"
    fi
    # The voice path introduces no new secret: the Hermes backend reuses
    # HERMES_API_SERVER_KEY, which the twins already carry.
    if grep -qE '^[[:space:]]*(export[[:space:]]+)?VOICE_HERMES_API_KEY=' "${twin}"; then
      fail_item "${twin} declares VOICE_HERMES_API_KEY; the voice path introduces no secret, it reuses HERMES_API_SERVER_KEY"
    fi
  done

  if [ ! -f "${ENV_SAMPLE}" ] || [ ! -f "${ENV_EXAMPLE}" ]; then
    return 0
  fi
  if cmp -s "${ENV_SAMPLE}" "${ENV_EXAMPLE}"; then
    ok "${ENV_SAMPLE} and ${ENV_EXAMPLE} are byte-identical"
  else
    fail_item "${ENV_SAMPLE} and ${ENV_EXAMPLE} differ; CI runs cmp on the twins and this fails it"
  fi
  return 0
}

# @function resolve_probe_endpoint
# Print the host:port --probe should reach.
# The port defaults to the operator's own VOICE_PORT rather than to a literal, so
# moving the published port does not require repeating it on the flag. Compose
# reads the host .env, not the sample, so .env is consulted first and the sample
# only stands in when there is no host file -- reading the sample alone would aim
# the probe at the shipped default for an operator who moved the port. An
# unreadable or non-numeric value falls back to the upstream default of 8765.
# Globals:
#   PROBE_HOST, PROBE_PORT, ENV_FILE, ENV_SAMPLE
# Arguments:
#   None
# Outputs:
#   "host:port" on stdout
# Returns:
#   0
resolve_probe_endpoint() {
  local host="${PROBE_HOST}" port="${PROBE_PORT}" twin
  if [ -z "${host}" ]; then
    host="127.0.0.1"
  fi
  if [ "${port}" -eq 0 ]; then
    for twin in "${ENV_FILE:-}" "${ENV_SAMPLE}"; do
      [ -n "${twin}" ] && [ -f "${twin}" ] || continue
      port="$(sed -n 's/^[[:space:]]*VOICE_PORT=//p' "${twin}" 2>/dev/null |
        head -n 1)"
      [ -n "${port}" ] && break
    done
  fi
  if ! [[ ${port} =~ ^[0-9]+$ ]] || [ "${port}" -eq 0 ]; then
    port="8765"
  fi
  printf '%s:%s' "${host}" "${port}"
}

# @function ws_upgrade_handshake
# Open the Realtime WebSocket at the endpoint and report the server's status line.
#
# This implements the WebSocket upgrade handshake, not a bare TCP connect, and the
# difference is the whole point. The server has no HTTP health endpoint on its port,
# so an HTTP 200 - or the absence of one - is not evidence of anything; what the
# upstream docs document as the smoke check is a WebSocket connect to /v1/realtime
# expecting a session.created event. A TCP connect alone would only say a socket is
# open, which a wrong service on that port also satisfies, so it is reported as the
# weaker claim it is and never as a pass.
#
# The handshake is written over bash's own /dev/tcp: no client library, no python,
# and nothing outside the shell this file is sourced into. The descriptor is left
# open on success so read_realtime_event can read the first frame from it; the CLI
# exits moments later and the process reclaims it. Closing it here would need eval
# or a literal descriptor number, and neither is worth the socket.
# Globals:
#   PROBE_PATH, PROBE_TIMEOUT, PROBE_FD, PROBE_STATUS
# Arguments:
#   $1 - "host:port" to reach
# Outputs:
#   error: ... on stderr when the endpoint cannot be reached or does not upgrade;
#   PROBE_STATUS set to the status line either way
# Returns:
#   0 when the server answered 101 Switching Protocols, 1 otherwise
ws_upgrade_handshake() {
  local endpoint="$1" host port status
  host="${endpoint%%:*}"
  port="${endpoint##*:}"

  if ! exec {PROBE_FD}<>/dev/tcp/"${host}"/"${port}" 2>/dev/null; then
    err "cannot reach ${host}:${port}; nothing answered on the published port"
    return 1
  fi

  # The RFC 6455 example nonce: a fixed, valid 16-byte base64 key. The server's
  # Sec-WebSocket-Accept is not verified here, so the nonce only has to be shaped
  # right for the server to accept the upgrade at all.
  printf 'GET %s HTTP/1.1\r\nHost: %s:%s\r\nUpgrade: websocket\r\nConnection: Upgrade\r\nSec-WebSocket-Key: dGhlIHNhbXBsZSBub25jZQ==\r\nSec-WebSocket-Version: 13\r\n\r\n' \
    "${PROBE_PATH}" "${host}" "${port}" >&"${PROBE_FD}"

  if ! IFS= read -r -u "${PROBE_FD}" -t "${PROBE_TIMEOUT}" status; then
    err "${host}:${port} opened but sent no HTTP status line within ${PROBE_TIMEOUT}s"
    PROBE_STATUS=""
    return 1
  fi
  PROBE_STATUS="${status}"

  # Drain the rest of the HTTP header block. The blank line that ends it is still
  # sitting in the socket buffer, and leaving it there puts two CRLF bytes at the
  # front of the frame read that follows - which read_realtime_event would then
  # report as a frame the server sent, when the server in fact sent nothing.
  local header
  while IFS= read -r -u "${PROBE_FD}" -t "${PROBE_TIMEOUT}" header; do
    # HTTP ends every line with CRLF, so the blank line that ends the block reads
    # back as a lone carriage return, not as empty. Testing the raw line would keep
    # the loop alive past the header block and into the first frame.
    header="${header%$'\r'}"
    [ -n "${header}" ] || break
  done

  case "${status}" in
    HTTP/*101*) return 0 ;;
  esac

  # A plain TCP connect already happened, so the socket is open and something is
  # listening. That is the weaker claim, and it is reported as such rather than as
  # a pass: this endpoint has no HTTP health path to fall back on.
  if [[ ${status} == HTTP/* ]]; then
    err "${host}:${port} answered \"${status}\" to a WebSocket upgrade; there is no HTTP health endpoint on this port to retry, so the Realtime endpoint is not answering"
  else
    err "${host}:${port} did not speak HTTP to a WebSocket upgrade (first line: ${status})"
  fi
  return 1
}

# @function read_realtime_event
# Read the server's first frame off the upgraded socket and look for session.created.
#
# The frame is not decoded: the payload is matched as raw bytes, because a WebSocket
# text frame's header is two bytes and the JSON event follows it, and a length
# decode would have to count characters rather than bytes under a UTF-8 locale.
# A frame that never arrives is not a failure - the server loads its stages before
# the first event, which can outlast any honest timeout - so the caller weighs it.
# Globals:
#   PROBE_FD, PROBE_TIMEOUT, PROBE_EVENT
# Arguments:
#   None
# Outputs:
#   PROBE_EVENT set to the bytes read, which may be empty
# Returns:
#   0 when the bytes read contain session.created, 1 otherwise
read_realtime_event() {
  local raw=""
  PROBE_EVENT=""
  if [ -z "${PROBE_FD}" ]; then
    return 1
  fi
  IFS= read -r -u "${PROBE_FD}" -t "${PROBE_TIMEOUT}" -N 512 raw || true
  PROBE_EVENT="${raw}"
  [[ ${raw} == *"session.created"* ]]
}

# @function probe_realtime_endpoint
# Run the --probe check: upgrade to the Realtime WebSocket and read its first event.
#
# This is the only function in the file that touches the network, and it runs only
# because the operator passed --probe. The connect itself is not capped - bash's
# /dev/tcp has no connect timeout - so an unroutable host can hold the run until the
# kernel gives up; the two reads after it are capped at --timeout.
# Globals:
#   PROBE_TIMEOUT, PROBE_FD, PROBE_STATUS, PROBE_EVENT
# Arguments:
#   None
# Outputs:
#   A "-> probe ..." phase line, then ok:/fail_item lines for the verdict
# Returns:
#   0; findings are recorded, not returned
probe_realtime_endpoint() {
  local endpoint
  endpoint="$(resolve_probe_endpoint)"
  phase "probe ws://${endpoint}${PROBE_PATH}"

  if ! ws_upgrade_handshake "${endpoint}"; then
    fail_item "the Realtime WebSocket at ws://${endpoint}${PROBE_PATH} did not upgrade"
    return 0
  fi
  ok "ws://${endpoint}${PROBE_PATH} upgraded (${PROBE_STATUS})"

  if read_realtime_event; then
    ok "the server sent session.created"
  elif [ -n "${PROBE_EVENT}" ]; then
    # The socket answered with something that is not the event the docs promise.
    # Naming it beats a bare "no event", because the operator can see what came.
    warn "the server sent a first frame with no session.created in it"
  else
    warn "no session.created within ${PROBE_TIMEOUT}s of the upgrade; the server loads its STT and TTS stages before its first event"
  fi
  return 0
}
