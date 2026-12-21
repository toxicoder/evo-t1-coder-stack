# shellcheck shell=bash
#
# ## bench.sh -- shared helpers for the EVO-X2 bench boxes and the turbo box (sourced; never executed)
#
# The two EVO-X2 boxes run llama.cpp (llama-server) and the turbo box runs vLLM. Both
# tiers are reached the same way here: capped HTTP GETs against the /v1 endpoint
# LiteLLM is handed, and one capped chat-completions POST that asks the box whether it
# still ignores the requested model name. scripts/bench.sh keeps the policy and the
# reporting; this file keeps the plumbing, in the shape scripts/lib/spark.sh uses for
# the Spark fleet: a host/port knob, a URL composer, a probe.
#
# Invariants:
#   - Sourcing this file changes no shell options and runs no probe; it sources
#     common.sh first when common.sh has not been sourced yet, so it never depends
#     on the source order an entry script chose.
#   - An empty probe answer is a RESULT ("did not answer"), never an error: nothing
#     here dies on a box that is switched off, and "never measured" stays
#     distinguishable from "answered and looks right" by being empty rather than 0.
#   - No endpoint is invented from a box that names no host, and an explicit *_URL
#     that is not http(s) is refused rather than dialled.
#   - litellm/config.yaml is read as text with sed, never sourced or parsed as YAML:
#     the deployment list is operator-editable, and a reader that executed it would
#     run whatever a typo put there.
#
# Usage (from an entry script, after `set -euo pipefail` and the repo-root `cd`):
#   # shellcheck source=lib/bench.sh disable=SC1091
#   source "scripts/lib/bench.sh"   # sources scripts/lib/common.sh when needed

if ! declare -f has_tool >/dev/null 2>&1; then
  # shellcheck source=lib/common.sh disable=SC1091
  source "${BASH_SOURCE[0]%/*}/common.sh"
fi

# ── Knobs ────────────────────────────────────────────────────────────────────

# BENCH_BOXES -- the three boxes this CLI knows, in the order it prints them. "1" and
# "2" are the EVO-X2 bench boxes (the EVOX2_1_* / EVOX2_2_* key families) and "turbo" is
# the vLLM box (the TURBO_* family). Every function that takes a box name accepts only
# these three tokens, so no box argument can reach an arbitrary environment key.
export BENCH_BOXES="1 2 turbo"

# The address fallbacks, empty on purpose. The boxes sit on an operator LAN, so no address
# compiled into this library can be right, and a stale one is worse than none: it gets
# dialled and read as a dead box instead of being refused as an unaddressed one. The names
# stay so the composition path has one shape whether the host came from the env file or
# from here, and with all three empty a checkout that names no host has no box to probe --
# bench_endpoint_url answers "cannot be addressed" for each of the three rather than
# composing the http://:<port>/v1 that a blank host would build.
BENCH_DEFAULT_HOST_1=""
BENCH_DEFAULT_HOST_2=""
BENCH_DEFAULT_TURBO_HOST=""

# BENCH_PORT / BENCH_TURBO_PORT -- the llama.cpp and vLLM serving ports. docker-compose.yml
# composes every bench and turbo URL from EVOX2_PORT and TURBO_PORT, so one value covers
# the proxy, the dashboard cards, and these probes; the env file outranks these snapshots
# per call in bench_endpoint_url.
BENCH_PORT="${EVOX2_PORT:-8080}"
BENCH_TURBO_PORT="${TURBO_PORT:-8000}"

# BENCH_PROBE_CAP -- wall-clock seconds one probe may take. A box that drops packets must
# not turn a three-box check into a stall, so every probe goes through capped_run(1).
BENCH_PROBE_CAP="${BENCH_PROBE_CAP:-8}"

# BENCH_PROBE_MODEL -- the model name the model-agnostic probe asks with. It is the
# spelling the boxes were measured with: a bench box answers 200 from whichever GGUF it
# has loaded, whatever this string says, and puts the real id in the reply.
BENCH_PROBE_MODEL="${BENCH_PROBE_MODEL:-any-name-works}"

# ── Value and endpoint derivation ────────────────────────────────────────────

# @function bench_env_value
# Print one key's value with the process environment outranking the env file, which is
# compose's own interpolation precedence: a run that exports EVOX2_1_HOST checks that
# box, not the one .env names. Quotes are stripped and blanks collapse to empty, so
# "present and blank" reads the same as "absent" and falls to the caller's default.
# Globals:
#   None
# Arguments:
#   $1 - env file; $2 - key name
# Outputs:
#   The value, or nothing
# Returns:
#   0, always
bench_env_value() {
  local file="$1" key="$2" value=""
  value="$(printf '%s' "${!key:-}" | tr -d ' \r' || true)"
  if [ -z "${value}" ]; then
    value="$(env_get "${file}" "${key}" | tr -d ' \r' || true)"
  fi
  printf '%s' "${value}"
}

# @function bench_endpoint_url
# Print one endpoint for one box: an explicit <PREFIX>_OPENAI_URL / <PREFIX>_HEALTH_URL
# when it names an http(s) URL, otherwise the URL docker-compose.yml composes from
# <PREFIX>_HOST plus the box's port. Composing it here is what keeps a probe asking the
# same question the proxy was handed. <kind> is openai or health.
# Globals:
#   BENCH_PORT, BENCH_TURBO_PORT, BENCH_DEFAULT_HOST_1, BENCH_DEFAULT_HOST_2,
#   BENCH_DEFAULT_TURBO_HOST
# Arguments:
#   $1 - env file; $2 - box (1, 2, turbo); $3 - kind (openai | health)
# Outputs:
#   The URL on stdout, or nothing when the box names no host or the URL is not http(s)
# Returns:
#   0 when a URL was printed, 1 when this box cannot be addressed
bench_endpoint_url() {
  local file="$1" box="$2" kind="$3" prefix key url host port port_key port_default path
  case "${box}" in
    turbo)
      prefix="TURBO"
      port_key="TURBO_PORT"
      port_default="${BENCH_TURBO_PORT}"
      ;;
    1 | 2)
      prefix="EVOX2_${box}"
      port_key="EVOX2_PORT"
      port_default="${BENCH_PORT}"
      ;;
    *) return 1 ;;
  esac
  case "${kind}" in
    openai)
      key="${prefix}_OPENAI_URL"
      path="/v1"
      ;;
    health)
      key="${prefix}_HEALTH_URL"
      path="/health"
      ;;
    *) return 1 ;;
  esac
  url="$(bench_env_value "${file}" "${key}")"
  if [ -n "${url}" ]; then
    case "${url}" in
      http://* | https://*) printf '%s' "${url}" ;;
    esac
    return 0
  fi
  host="$(bench_env_value "${file}" "$(bench_host_key "${box}")")"
  if [ -z "${host}" ]; then
    case "${box}" in
      1) host="${BENCH_DEFAULT_HOST_1}" ;;
      2) host="${BENCH_DEFAULT_HOST_2}" ;;
      turbo) host="${BENCH_DEFAULT_TURBO_HOST}" ;;
    esac
  fi
  case "${host}" in
    '' | *[!A-Za-z0-9.-]*) return 1 ;;
  esac
  port="$(bench_env_value "${file}" "${port_key}")"
  case "${port}" in
    '' | *[!0-9]*) port="${port_default}" ;;
  esac
  printf 'http://%s:%s%s' "${host}" "${port}" "${path}"
}

# @function bench_openai_url
# Print the OpenAI-compatible /v1 URL the proxy is handed for one box, which is the base
# every /v1/models, /props and chat-completions probe hangs off.
# Globals:
#   bench_endpoint_url
# Arguments:
#   $1 - env file; $2 - box (1, 2, turbo)
# Outputs:
#   The URL on stdout, or nothing
# Returns:
#   0 when a URL was printed, 1 when this box cannot be addressed
bench_openai_url() {
  bench_endpoint_url "${1:-}" "${2:-}" openai
}

# @function bench_health_url
# Print the /health URL the dashboard cards probe for one box. The two tiers answer it
# differently -- vLLM returns 200 with a zero-byte body, llama.cpp returns 200 with
# {"status":"ok"} -- so the one thing both agree on is the status code, which is what
# bench_probe_status reads and the only thing worth reading.
# Globals:
#   bench_endpoint_url
# Arguments:
#   $1 - env file; $2 - box (1, 2, turbo)
# Outputs:
#   The URL on stdout, or nothing
# Returns:
#   0 when a URL was printed, 1 when this box cannot be addressed
bench_health_url() {
  bench_endpoint_url "${1:-}" "${2:-}" health
}

# @function bench_box_alias
# Print the LiteLLM alias an operator names to reach one box. Each bench box has its own
# single-deployment alias so it can be pinned for a test, and both also sit behind the
# shared `bench` group; the turbo box is reached as agent-turbo (compaction-turbo is its
# other group). The bench aliases name no model family on purpose: a box answers with
# whatever GGUF it has loaded, so a family-named alias could silently answer with a
# different model after a swap.
# Globals:
#   None
# Arguments:
#   $1 - box (1, 2, turbo)
# Outputs:
#   The alias on stdout, or nothing
# Returns:
#   0 for a known box, 1 for anything else
bench_box_alias() {
  case "${1:-}" in
    1) printf 'bench-1' ;;
    2) printf 'bench-2' ;;
    turbo) printf 'agent-turbo' ;;
    *) return 1 ;;
  esac
}

# @function bench_key_box
# Print the box a declared api_base key belongs to: the inverse of the prefix
# bench_endpoint_url puts on _OPENAI_URL for that box, kept whole so no key reaches an
# arbitrary environment name. verify composes an unset key through this rather than
# through the box under test, so a copy-paste that wires bench-1 to EVOX2_2_OPENAI_URL
# still answers with box 2's address and reads as the wrong box.
# Globals:
#   None
# Arguments:
#   $1 - key name, whole, as an api_base os.environ/<KEY> spells it
# Outputs:
#   The box token (1, 2, or turbo) on stdout, or nothing
# Returns:
#   0 for a key this CLI knows the family of, 1 for anything else
bench_key_box() {
  case "${1:-}" in
    EVOX2_1_OPENAI_URL) printf '1' ;;
    EVOX2_2_OPENAI_URL) printf '2' ;;
    TURBO_OPENAI_URL) printf 'turbo' ;;
    *) return 1 ;;
  esac
}

# @function bench_host_key
# Print the env-file key that names one box's address, the forward direction of the
# prefix bench_endpoint_url composes. The box token is not the key: box 1 reads
# EVOX2_1_HOST and the serving box reads TURBO_HOST, so a message that interpolates the
# token names a key no operator has and the fix it points at does not exist.
# Globals:
#   None
# Arguments:
#   $1 - box token, one of 1, 2, turbo
# Outputs:
#   The env-file key on stdout, or nothing
# Returns:
#   0 for a box this CLI knows, 1 for anything else
bench_host_key() {
  case "${1:-}" in
    1) printf 'EVOX2_1_HOST' ;;
    2) printf 'EVOX2_2_HOST' ;;
    turbo) printf 'TURBO_HOST' ;;
    *) return 1 ;;
  esac
}

# ── Probe plumbing ───────────────────────────────────────────────────────────

# @function bench_probe_get
# One capped HTTP GET, printing the body or nothing at all. An empty body means "did not
# answer" and is a result, not an error, so this never dies and never forwards a tool's
# own error text.
# Globals:
#   None
# Arguments:
#   $1 - cap seconds; $2 - URL
# Outputs:
#   The body, or nothing
# Returns:
#   0
bench_probe_get() {
  local out=""
  out="$(capped_run "${1}" curl -fsS -m 5 "${2}" 2>/dev/null || true)"
  printf '%s' "${out}"
}

# @function bench_probe_status
# Print the HTTP status code one request answers with, or nothing when it never reached
# an answer. With a model named it POSTs one chat completion for that model to <url>,
# which is how a caller learns whether a box still ignores the requested model name;
# without one it is a plain GET. The body goes to /dev/null because the two tiers answer
# it in different shapes and only the status code is common to both.
# Globals:
#   None
# Arguments:
#   $1 - cap seconds; $2 - URL; $3 - model name, optional
# Outputs:
#   The three-digit status, or nothing
# Returns:
#   0
bench_probe_status() {
  local cap="$1" url="$2" model="${3:-}" out=""
  if [ -n "${model}" ]; then
    out="$(printf '{"model":"%s","messages":[{"role":"user","content":"ping"}],"max_tokens":1}' \
      "$(json_escape "${model}" 64)" |
      capped_run "${cap}" curl -sS -m 5 -o /dev/null -w '%{http_code}' \
        -H 'content-type: application/json' --data-binary @- "${url}" 2>/dev/null || true)"
  else
    out="$(capped_run "${cap}" curl -sS -m 5 -o /dev/null -w '%{http_code}' \
      "${url}" 2>/dev/null || true)"
  fi
  case "${out}" in
    '' | *[!0-9]*) printf '' ;;
    *) printf '%s' "${out}" ;;
  esac
}

# ── Answers read out of a body ───────────────────────────────────────────────

# @function bench_model_id
# Print the served model id out of a /v1/models body: the first "id" string in it, which
# is the id the box actually loaded, not the name the caller asked for.
# Globals:
#   None
# Arguments:
#   $1 - the /v1/models body
# Outputs:
#   The id, or nothing
# Returns:
#   0
bench_model_id() {
  printf '%s' "${1:-}" | grep -o '"id" *: *"[^"]*"' | head -n 1 | cut -d'"' -f4 || true
}

# @function bench_context_size
# Print the serving window a box reports, or nothing when it reports none. The two tiers
# name it differently, so every body the caller holds is searched in this order:
# max_context_window and max_context_length (an OpenAI model card), then n_ctx (the
# llama.cpp /props answer for the -c the server was launched with), then vLLM's
# max_model_len (its /v1/models answer), then context_length.
# An empty answer means "not reported here" and is not a measurement of zero.
# Globals:
#   None
# Arguments:
#   $1 - the bodies concatenated
# Outputs:
#   The figure, or nothing
# Returns:
#   0
bench_context_size() {
  local blob="${1:-}" key value=""
  for key in max_context_window max_context_length n_ctx max_model_len context_length; do
    value="$(printf '%s' "${blob}" | sed -n "s|.*\"${key}\": *\([0-9][0-9]*\).*|\1|p" |
      head -n 1)" || value=""
    [ -n "${value}" ] || continue
    printf '%s' "${value}"
    return 0
  done
  printf ''
}

# ── What litellm/config.yaml declares ────────────────────────────────────────

# @function bench_deployment_block
# Print the deployment block one model_name declares in the LiteLLM config: from its
# "- model_name: <name>" line up to the next one. A name is matched whole and only in
# ASCII that cannot bend a regex, so "bench" cannot be answered by the "bench-1" block
# and a stray argument cannot match anything. The block ends at the next "- model_name:"
# line, so a group with more than one deployment (the shared `bench` group has two) is
# answered from its FIRST deployment: the grep takes head -n 1 and the awk stops at the
# sibling, so the second deployment is never printed.
# Globals:
#   None
# Arguments:
#   $1 - config file; $2 - model_name, whole
# Outputs:
#   The block on stdout, or nothing
# Returns:
#   0 when the group is declared, 1 when it is not or the file cannot be read
bench_deployment_block() {
  local file="$1" name="$2" start=""
  [ -f "${file}" ] || return 1
  [ -n "${name}" ] || return 1
  case "${name}" in
    *[!A-Za-z0-9._-]*) return 1 ;;
  esac
  start="$(grep -nE "^[[:space:]]*-[[:space:]]+model_name:[[:space:]]*${name}[[:space:]]*$" \
    "${file}" 2>/dev/null | head -n 1 | cut -d: -f1)" || start=""
  [ -n "${start}" ] || return 1
  awk -v from="${start}" '
    NR >= from {
      if (NR > from && $0 ~ /^[[:space:]]*-[[:space:]]+model_name:/) exit
      print
    }
  ' "${file}"
}

# @function bench_declared_field
# Print one key out of one group's deployment block -- api_base, max_input_tokens, id --
# as the operator wrote it. Within that block the LAST answer wins (the pipeline ends in
# tail -n 1), so a key a deployment repeats reads back from its last line. The block is
# one deployment, so a group with two (the shared `bench` group) is answered from its
# FIRST deployment and the sibling's value is never seen: name the single-deployment
# alias to mean one box, which is what bench_cmd_verify does.
# Globals:
#   bench_deployment_block
# Arguments:
#   $1 - config file; $2 - model_name; $3 - key, whole
# Outputs:
#   The value on stdout, or nothing
# Returns:
#   0 when the group is declared (whether or not the key sits in it), 1 when it is not
bench_declared_field() {
  local block="" key="$3"
  [ -n "${key}" ] || return 1
  case "${key}" in
    *[!A-Za-z0-9._-]*) return 1 ;;
  esac
  block="$(bench_deployment_block "$1" "$2")" || return 1
  printf '%s\n' "${block}" |
    sed -nE "s/^[[:space:]]*${key}:[[:space:]]*(.*)/\1/p" |
    tail -n 1 |
    sed -E 's/[[:space:]]+$//; s/^"(.*)"$/\1/; s/^'\''(.*)'\''$/\1/' || true
}
