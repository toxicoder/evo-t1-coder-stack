#!/usr/bin/env bash
#
# ## bench.sh -- operator check for the EVO-X2 bench boxes and the vLLM turbo box
#
# bench.sh -- READ-ONLY operator check for the two EVO-X2 llama.cpp bench boxes and the
# vLLM turbo box they sit beside. It answers the three questions an operator actually has
# about these boxes, none of which the proxy can answer: is a box up at all, which GGUF is
# loaded on it right now, and does what it answers still agree with what litellm/config.yaml
# declares about it.
#
# Usage:
#   bazelisk run //scripts:bench -- status                 # all three boxes
#   bazelisk run //scripts:bench -- status 1 turbo         # two of them
#   bazelisk run //scripts:bench -- models                 # served GGUF per bench box
#   bazelisk run //scripts:bench -- verify                 # the boxes against litellm/config.yaml
#   bazelisk run //scripts:bench -- -h | --help
#
# status prints, per box: up or down, the model id its /v1/models returns right now, the
# serving window it reports, and the alias to name to reach it (bench-1 and bench-2 for
# the two bench boxes, agent-turbo for the turbo box; both bench boxes also sit behind the
# shared bench group). models prints the served id per bench box only, which is the one
# thing to look at after swapping a GGUF in the llama-server unit and restarting it.
# verify reads the deployment blocks for those aliases out of litellm/config.yaml and
# compares each box against its own: the api_base it is wired to, the window the config
# claims, and whether a bench box still answers 200 for a model name it does not serve.
# An api_base naming an unset <PREFIX>_OPENAI_URL is answered with what docker-compose.yml
# composes for it inside the litellm container -- <PREFIX>_HOST plus the box's port --
# since .env.example leaves those keys commented out on purpose. Compose carries no host
# default, so with neither the key nor the host set the box is failed rather than
# certified: the api_base compose would build has no host in it. And when the value came
# from this box's own host there is nothing independent to compare, so verify notes that
# rather than calling the wiring checked.
#
# WHY that last check is a warning and why it is here at all: both bench boxes IGNORE the
# requested model id -- any name answers 200 from whichever GGUF is loaded, and the reply
# carries the real id. That is what makes swapping a model a zero-config event, and it is
# why no bench alias names a model family. The day a box stops ignoring the name is the
# day a swap starts 404-ing behind an unchanged config, so verify says so plainly rather
# than leaving it to the next conversation to discover. The turbo box validates the id by
# design, so it is asked the opposite question there: the served id must answer 200.
#
# A box that answers nothing is DOWN and fails the run: a bench box with no live
# deployment behind bench-1 leaves the shared bench group with one deployment to route to,
# and only the proxy's health filter pulls a dead one out of rotation. models is a listing,
# so it warns about a down box instead of failing on it.
#
# There is no --json: this CLI prints operator verdicts and nothing parses them. A leftover
# JSON_MODE in the environment is cleared after the source below, so it cannot hide the
# human output. Nothing here writes to a box: every probe is a read against a server that is already running.

set -euo pipefail

SELF_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

# shellcheck source=lib/bench.sh disable=SC1091
source "${SELF_DIR}/lib/bench.sh" # sources scripts/lib/common.sh
unset JSON_MODE

# The .env the URLs come from and the config the verdicts are compared against both live in
# the checkout, so it is resolved before either is read: `bazelisk run` executes the runfiles
# copy of this script, where an untracked .env is simply absent.
ROOT_DIR="$(resolve_checkout "${SELF_DIR}")" || exit 5
cd "${ROOT_DIR}"

ENV_FILE="${BENCH_ENV_FILE:-.env}"
CONFIG_FILE="${LITELLM_CONFIG:-litellm/config.yaml}"

# The verb is read before the loop below, which accepts box tokens only: a subcommand
# handed to that loop is refused as an unknown box, so nothing would dispatch.
COMMAND="${1:-status}"
shift || true

# The boxes to process: the arguments when the operator named any, all three otherwise.
BOXES=()
while [ "$#" -gt 0 ]; do
  case "$1" in
    1 | 2 | turbo)
      BOXES+=("$1")
      shift
      ;;
    -*)
      die "bench: '$1' is not an option -- usage: bazelisk run //scripts:bench -- status|models|verify [box ...] (see --help)"
      ;;
    *)
      die "bench: unknown box '$1' -- name 1, 2, or turbo"
      ;;
  esac
done
if [ "${#BOXES[@]}" -eq 0 ]; then
  # shellcheck disable=SC2206 # word splitting over the fixed box list is the point
  BOXES=(${BENCH_BOXES})
fi

# @function bench_usage
# Print this script's own header, which is where the three subcommands, the DOWN rule, and
# the reason the model-name check exists are written. The bound is a sentence, not a line
# count, so the help cannot be cut short by a comment growing above it.
# Globals:
#   None
# Arguments:
#   None
# Outputs:
#   The header comment on stdout
# Returns:
#   0
bench_usage() {
  sed -n '2,/Nothing here writes to a box: every probe is a read against a server that is already running\.$/p' "$0"
}

# @function bench_probe_box
# Ask one box the four read-only questions every subcommand needs, and leave the answers in
# globals for the caller to print, so status, models and verify all describe the same
# measurement. Up is a status 200 on either endpoint or a body on /v1/models: /health
# answers 200 with no body on both tiers, so a status code alone is proof of life there.
# Globals:
#   BENCH_PROBE_CAP
# Arguments:
#   $1 - env file; $2 - box (1, 2, turbo)
# Outputs:
#   Sets BENCH_BOX_URL, BENCH_BOX_HEALTH_URL, BENCH_BOX_STATE (up | down | no-host),
#   BENCH_BOX_ID, BENCH_BOX_CTX, BENCH_BOX_STATUS, BENCH_BOX_HEALTH; prints nothing
# Returns:
#   0, always: a box that is off is an answer, not a failure of this function
bench_probe_box() {
  local file="$1" box="$2" models="" props=""
  BENCH_BOX_URL=""
  BENCH_BOX_HEALTH_URL=""
  BENCH_BOX_STATE=down
  BENCH_BOX_ID=""
  BENCH_BOX_CTX=""
  BENCH_BOX_STATUS=""
  BENCH_BOX_HEALTH=""
  BENCH_BOX_URL="$(bench_openai_url "${file}" "${box}" || true)"
  BENCH_BOX_HEALTH_URL="$(bench_health_url "${file}" "${box}" || true)"
  if [ -z "${BENCH_BOX_URL}" ]; then
    BENCH_BOX_STATE=no-host
    return 0
  fi
  models="$(bench_probe_get "${BENCH_PROBE_CAP}" "${BENCH_BOX_URL}/models")"
  BENCH_BOX_STATUS="$(bench_probe_status "${BENCH_PROBE_CAP}" "${BENCH_BOX_URL}/models")"
  props="$(bench_probe_get "${BENCH_PROBE_CAP}" "${BENCH_BOX_URL}/props")"
  BENCH_BOX_HEALTH="$(bench_probe_status "${BENCH_PROBE_CAP}" "${BENCH_BOX_HEALTH_URL}")"
  BENCH_BOX_ID="$(bench_model_id "${models}")"
  BENCH_BOX_CTX="$(bench_context_size "${models}${props}")"
  if [ "${BENCH_BOX_STATUS}" = 200 ] || [ "${BENCH_BOX_HEALTH}" = 200 ] || [ -n "${models}" ]; then
    BENCH_BOX_STATE=up
  fi
}

# @function bench_cmd_status
# Report all three boxes: up or down, the id served right now, the window reported, and the
# alias that reaches the box. A box that answered nothing is a DOWN that fails the run --
# bench-1 with no deployment behind it, or agent-turbo with none, is traffic failing over
# around a box this run is printing over.
# Globals:
#   BOXES, ENV_FILE
# Arguments:
#   None
# Outputs:
#   One section per box via the common.sh printers, then the summary
# Returns:
#   0
bench_cmd_status() {
  local box alias
  for box in "${BOXES[@]}"; do
    alias="$(bench_box_alias "${box}" || true)"
    bench_probe_box "${ENV_FILE}" "${box}"
    section "box ${box} (${alias:-no alias})"
    phase "probing ${BENCH_BOX_URL:-no url for this box}"
    if [ "${BENCH_BOX_STATE}" = up ]; then
      ok "box ${box} UP -- alias ${alias:-none}, model ${BENCH_BOX_ID:-no id answered}, ctx ${BENCH_BOX_CTX:-unmeasured}, /v1/models ${BENCH_BOX_STATUS:-no answer}, /health ${BENCH_BOX_HEALTH:-no answer}"
    elif [ "${BENCH_BOX_STATE}" = no-host ]; then
      fail_item "box ${box} has no address -- set $(bench_host_key "${box}") in .env (or name the box in the environment), so the alias ${alias:-none} points somewhere"
    else
      fail_item "box ${box} DOWN -- nothing answered at ${BENCH_BOX_URL}, so the alias ${alias:-none} has no live deployment behind it (on the box: systemctl status llama-server)"
    fi
  done
  summary
}

# @function bench_cmd_models
# List the served model id per bench box, which is what an operator checks after changing
# MODEL_FILE or CONTEXT in the llama-server unit and restarting it: the id here is the
# file the box loaded, not the name a caller asked for. A box that answers nothing is a
# warning here, not a failure -- this is a listing, and status is where a down box counts.
# Globals:
#   BOXES, ENV_FILE
# Arguments:
#   None
# Outputs:
#   One section for the bench boxes, then the summary
# Returns:
#   0
bench_cmd_models() {
  local box alias asked_bench=""
  for box in "${BOXES[@]}"; do
    [ "${box}" = turbo ] && continue
    asked_bench=1
    alias="$(bench_box_alias "${box}" || true)"
    bench_probe_box "${ENV_FILE}" "${box}"
    section "box ${box} (${alias:-no alias})"
    phase "probing ${BENCH_BOX_URL:-no url for this box}"
    if [ -n "${BENCH_BOX_ID}" ]; then
      ok "box ${box} serves ${BENCH_BOX_ID}"
    elif [ "${BENCH_BOX_STATE}" = up ]; then
      warn "box ${box} answered /v1/models with no id in the body -- read it yourself with: curl -s ${BENCH_BOX_URL}/models"
    else
      warn "box ${box} answered nothing at ${BENCH_BOX_URL:-no address} -- it is down, or a model swap is mid-restart (on the box: systemctl status llama-server)"
    fi
  done
  if [ -z "${asked_bench}" ]; then
    warn "models lists the two bench boxes only, and this run named none of them -- use 'bench status turbo' for the vLLM box"
  fi
  summary
}

# @function bench_cmd_verify
# Compare each box against the deployment block litellm/config.yaml declares for its alias:
# the group must exist, the api_base must name the endpoint this run probed, the window the
# config claims must be the window the box reports, and a bench box must still ignore the
# requested model name. A config that no longer matches the box is a failure; a box that
# stopped ignoring the model name is a warning, because it still serves today and breaks
# the next swap.
# Globals:
#   BOXES, ENV_FILE, CONFIG_FILE, BENCH_PROBE_MODEL
# Arguments:
#   None
# Outputs:
#   One section per box, then the summary
# Returns:
#   0
bench_cmd_verify() {
  local box alias declared_base declared_key declared_url declared_tokens want_got seen_auth
  local declared_from key_prefix key_box key_host wiring
  local probe_status=""
  if [ ! -f "${CONFIG_FILE}" ]; then
    die "bench: no ${CONFIG_FILE} to compare against (set LITELLM_CONFIG to the deployment list)"
  fi
  for box in "${BOXES[@]}"; do
    alias="$(bench_box_alias "${box}" || true)"
    bench_probe_box "${ENV_FILE}" "${box}"
    section "box ${box} vs ${alias:-no alias}"
    phase "probing ${BENCH_BOX_URL:-no url for this box}"
    if ! bench_deployment_block "${CONFIG_FILE}" "${alias}" >/dev/null 2>&1; then
      fail_item "box ${box}: ${CONFIG_FILE} declares no model_name '${alias}', so nothing routes to this box"
      continue
    fi
    declared_base="$(bench_declared_field "${CONFIG_FILE}" "${alias}" api_base || true)"
    declared_key="${declared_base#os.environ/}"
    key_prefix=""
    case "${declared_key}" in
      *_OPENAI_URL) key_prefix="${declared_key%_OPENAI_URL}" ;;
    esac
    declared_url="$(bench_env_value "${ENV_FILE}" "${declared_key}")"
    key_box=""
    key_host=""
    declared_from="key"
    if [ -z "${declared_url}" ]; then
      # docker-compose.yml gives every <PREFIX>_OPENAI_URL its value inside the litellm
      # container, as ${KEY:-http://${<PREFIX>_HOST:-}:<port>/v1}, and .env.example leaves
      # the key commented out on purpose -- an unset key is the shipped state, not a
      # broken one, and the answer is that same host-plus-port composition. Compose holds
      # no host default though: an unset _HOST builds http://:<port>/v1, which no proxy
      # can reach. So the host is read here through bench_env_value rather than taken
      # from bench_endpoint_url, whose shipped-address snapshot may probe a box but can
      # never certify one.
      key_box="$(bench_key_box "${declared_key}" || true)"
      if [ -z "${key_prefix}" ] || [ -z "${key_box}" ]; then
        declared_from="nofamily"
      else
        key_host="$(bench_env_value "${ENV_FILE}" "${key_prefix}_HOST")"
        if [ -z "${key_host}" ]; then
          declared_from="nohost"
        else
          declared_url="$(bench_endpoint_url "${ENV_FILE}" "${key_box}" openai || true)"
          # With the key empty, the only way that composition answers nothing is a host
          # the address gate refuses -- bench_endpoint_url's own url and port gates both
          # fall back rather than fail.
          if [ -n "${declared_url}" ]; then
            declared_from="composed"
          else
            declared_from="badhost"
          fi
        fi
      fi
    fi
    if [ -z "${declared_base}" ]; then
      fail_item "box ${box}: the '${alias}' deployment declares no api_base, so LiteLLM would post to its default host"
    elif [ "${declared_from}" = nofamily ]; then
      fail_item "box ${box}: ${alias} declares api_base ${declared_base}, and nothing sets ${declared_key}, while ${key_prefix:-${declared_key}} has no host family this CLI knows, so this box has no host configured and the deployment cannot be built"
    elif [ "${declared_from}" = nohost ]; then
      fail_item "box ${box}: ${alias} declares api_base ${declared_base}, and nothing sets ${declared_key} or ${key_prefix}_HOST, so docker-compose.yml would build the api_base with no host at all and the deployment cannot be built"
    elif [ "${declared_from}" = badhost ]; then
      fail_item "box ${box}: ${alias} declares api_base ${declared_base}, and ${key_prefix}_HOST IS set -- to '${key_host}', which is not an address -- so the api_base docker-compose.yml composes points nowhere and the deployment cannot be built"
    else
      want_got="$(printf '%s' "${declared_url}" | sed -E 's|^https?://||; s|/.*$||')"
      seen_auth="$(printf '%s' "${BENCH_BOX_URL}" | sed -E 's|^https?://||; s|/.*$||')"
      if [ "${declared_from}" = composed ] && [ "${key_box}" = "${box}" ]; then
        # Both sides of the comparison come from this box's own _HOST and port, so there
        # is nothing independent to disagree -- say it ran nothing rather than call it ok.
        note "box ${box}: ${alias} sets no ${declared_key}, so the endpoint was composed from this box's own ${key_prefix}_HOST and the port (${want_got}) -- the same two values the probe used, so the wiring is unverified here, not checked; set ${declared_key} and this compares"
      else
        wiring="through ${declared_key}"
        if [ "${declared_from}" = composed ]; then
          wiring="through ${key_prefix}_HOST and the port (${declared_key} unset)"
        fi
        if [ "${want_got}" != "${seen_auth}" ]; then
          fail_item "box ${box}: ${alias} is wired to ${want_got} ${wiring} but this box answers at ${seen_auth} -- one of the two is pointing at the wrong box"
        else
          ok "box ${box}: ${alias} is wired to ${seen_auth} ${wiring}"
        fi
      fi
    fi
    declared_tokens="$(bench_declared_field "${CONFIG_FILE}" "${alias}" max_input_tokens || true)"
    if [ -n "${declared_tokens}" ] && [ -n "${BENCH_BOX_CTX}" ]; then
      if [ "${declared_tokens}" != "${BENCH_BOX_CTX}" ]; then
        fail_item "box ${box}: ${alias} declares max_input_tokens ${declared_tokens} and the box reports a window of ${BENCH_BOX_CTX} -- a prompt between the two routes here and comes back truncated rather than refused"
      else
        ok "box ${box}: ${alias} declares ${declared_tokens} tokens and the box reports the same window"
      fi
    else
      note "box ${box}: no window to compare (config declares '${declared_tokens:-nothing}', the box reports '${BENCH_BOX_CTX:-nothing}')"
    fi
    if [ "${box}" = turbo ]; then
      probe_status="$(bench_probe_status "${BENCH_PROBE_CAP}" "${BENCH_BOX_URL}/chat/completions" "${BENCH_BOX_ID}")"
      if [ "${probe_status}" = 200 ]; then
        ok "box ${box}: the served id answers 200, which is what a validating box must do"
      else
        fail_item "box ${box}: ${BENCH_BOX_ID:-the served id} did not answer 200 for a chat completion (it answered '${probe_status:-nothing}') -- agent-turbo validates the id, so every request to it is failing"
      fi
      continue
    fi
    probe_status="$(bench_probe_status "${BENCH_PROBE_CAP}" "${BENCH_BOX_URL}/chat/completions" "${BENCH_PROBE_MODEL}")"
    if [ "${probe_status}" = 200 ]; then
      ok "box ${box}: answers 200 for model '${BENCH_PROBE_MODEL}', so a model swap stays config-free"
    else
      warn "box ${box}: answered '${probe_status:-nothing}', not 200, for model '${BENCH_PROBE_MODEL}' -- this box no longer ignores the requested model name. Today it still serves, but the swap that stops being zero-config is the one this behaviour was counting on: the bench aliases name no model family because a box used to answer with whatever GGUF it loaded, so a llama-server that starts validating the id 404s behind a config nobody edits. Check the unit and the runtime: systemctl status llama-server on the box, and the id it serves with 'bench models'."
    fi
  done
  summary
}

case "${COMMAND}" in
  status) bench_cmd_status ;;
  models) bench_cmd_models ;;
  verify) bench_cmd_verify ;;
  -h | --help)
    bench_usage
    exit 0
    ;;
  --json)
    die "bench: --json is not offered -- this CLI prints operator verdicts: status, models, verify"
    ;;
  *)
    die "bench: unknown subcommand '${COMMAND}' -- usage: bazelisk run //scripts:bench -- status|models|verify [box ...] (see --help)"
    ;;
esac

if [ "${SUMMARY_FAIL:-0}" -gt 0 ]; then
  exit 1
fi
exit 0
