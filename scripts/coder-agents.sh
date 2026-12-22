#!/usr/bin/env bash
#
# ## coder-agents.sh — wire the Coder Agents chat provider, models, and pins
#
# Wire the Coder Agents (control-plane chat agent) end to end: the LiteLLM AI
# provider, the tool-capable chat model configs, the subagent/compaction/title
# model pins, and the deployment system prompt. bootstrap.sh runs this after
# push-template.sh, and it is safe to re-run at any time: every step reads
# before it writes and skips what is already configured.
#
# Why this exists instead of "click around the Admin UI once": a Coder chat
# turn resolves through chat_model_configs, and a chat with no (enabled) model
# config — or no model config to fall back to — errors on the very first send.
# A deployment that never gets this script has a visible but dead Agents chat.
#
# What each step does and why (all verified against the v2.36.6 source; re-prove on v2.39.7):
#
#   1. AI provider `litellm`, type `openai-compat`, base_url pointing at the
#      compose-internal LiteLLM URL. The chat agent never dials model
#      providers directly; it dials the in-process AI Gateway (aibridge),
#      which forwards to the provider's base_url + /chat/completions. /v1
#      must be part of base_url, and without an api_key the Gateway rejects
#      the forwarding setup, so the master key rides along. When .env leaves
#      LITELLM_MASTER_KEY empty, compose still boots the proxy with its
#      `change-me-litellm` interpolation default, and that default is what
#      this script sends — the provider key must match the live proxy, not
#      the (empty) .env line.
#
#   2. Chat model configs for the tool-capable aliases in litellm/config.yaml:
#      `agent` (Spark TensorFold lane, 262144-token window, made the default, LiteLLM
#      bakes reasoning_effort xhigh), `agent-low` / `agent-medium` /
#      `agent-xhigh` (same lane with a baked thinking level), `agent-swarm`
#      (same lane with the session pin dropped for that group alone, so a
#      fan-out lands on whichever Spark box is least busy) and `chat` (Arc
#      qwen2.5:7b, 32768, the offline substitute). `coder` and `coder-fast` are
#      deliberately NOT registered: on this stack's IPEX-LLM runtime those
#      weights return tool calls as plain text with no tool_calls, and an agent
#      turn without callable tools cannot browse or edit — registering them
#      would only add a silently broken model to the pickers.
#      `agent-swarm` is the opposite case: tool-capable, so it is registered and
#      offered in the picker, but never pinned (step 3 says why). The two new
#      tiers join the same picker list on the window each box answers with:
#      `agent-turbo` and `deep-chat` at the 262144 of the Turbo vLLM box, the
#      llama.cpp trio -- `bench`, `bench-1` and `bench-2` -- at its 131072 --
#      while `compaction-turbo` and `compaction-spark` are deliberately
#      NOT registered: they are the summarisation targets the LiteLLM compaction
#      router serves for EVO_T1_FAST_COMPACTION_TARGET, never agents someone
#      picks.
#      CHAT_MODEL_ROSTER is the one record of that list: --dry-run prints it and
#      --apply writes it, so a row added there is on both paths at once.
#      context_limit is the agent's own compaction budget, so it is pinned to
#      each alias's serving window (70% default compaction threshold applies).
#
#   3. Model pins for the four auxiliary lanes (general + explore = the two
#      subagent types; compaction + title_generation = the helper calls).
#      Pinned to the same tool-capable models so a subagent or a compaction
#      summary never lands on a text-only model, mirroring the Grok CLI
#      lane's [subagents.models] pinning. A lane that already has any pin
#      set is left alone — an admin's choice beats this script's.
#
#   4. The deployment system prompt, APPENDED to Coder's built-in default
#      (include_default_system_prompt stays true: the default carries the
#      tool-discipline and version-control rules worth keeping). The appended
#      text keeps delegation and secret-hygiene rules that must hold even
#      when a chat has no workspace attached and never reads a template's
#      instruction files.
#
# Before any of that, a health gate asks the LiteLLM proxy which aliases have
# at least one deployment the router is not holding unhealthy. An alias
# reported dead is neither registered nor pinned. That gate exists because the
# Arc deployments go unhealthy the moment their weights are not pulled (Ollama
# answers 404 "model ... not found, try pulling it first"), and a dead `chat`
# used to be registered as a dropdown entry and still take the compaction and
# title_generation pins — every Agents chat lost its titles and died at the
# compaction threshold while this script printed "ok: model pins". The gate
# fails open in every direction: a proxy that will not answer registers
# everything exactly as it did before the gate existed.
#
# Like push-template.sh, everything Coder-facing runs INSIDE the coder
# container against the server's own loopback listener, with a short-lived
# admin token minted in the stack's Postgres (token_name 'stack-coder-agents',
# deleted via the trap, and never printed). Auth JSON bodies travel on stdin;
# the master key and the session token are expanded by the in-container
# shell from the environment, so neither ever lands in a host-visible argv.
#
# Usage:
#   bazelisk run //scripts:coder-agents                  # apply: write what is missing
#   bazelisk run //scripts:coder-agents -- --dry-run     # print the intended end state only
#   bazelisk run //scripts:coder-agents -- --apply       # same as the default
#   bazelisk run //scripts:coder-agents -- --apply --wait  # apply, polling up to 1800s for the first owner
#   bazelisk run //scripts:coder-agents -- --apply --wait=60
#   bazelisk run //scripts:coder-agents -- --help        # flags and overrides
#   SKIP_CODER_AGENTS=1 bazelisk run //scripts:bootstrap # bootstrap skips this step
#   CODER_AGENTS_WAIT_SECS=1800                          # stack `up` forwards this as --wait=
# Overrides (rare; each exists for a stack that renamed something in compose):
#   CODER_CONTAINER_SERVICE=coder    compose service holding the server
#   CODER_DB_SERVICE=db              compose service holding Postgres
#   CODER_CONTAINER_API_URL=…        server API URL reachable from inside the
#                                    coder container (default http://127.0.0.1:3000)
#   CODER_AGENTS_PROVIDER_URL=…      provider base_url as seen from inside the
#                                    coder container (default http://litellm:4000/v1)
#   CODER_AGENTS_USER=<username>     user to mint the token for
#   CODER_AGENTS_TOKEN_MINUTES=10    lifetime of the minted token
#   CODER_AGENTS_LIVE_ALIASES="…"    space-separated alias list that replaces
#                                    the LiteLLM health probe outright (for a
#                                    proxy whose health data is stale, or to
#                                    drive the run from a test)
# The psql one-offs (psql_sql / psql_query) come from scripts/lib/coder_api.sh,
# sourced right after the libs are loaded below. That file honours PROBE_TIMEOUT,
# so the assignments further down still win over its defaults.
set -euo pipefail

SELF_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

# shellcheck source=lib/common.sh disable=SC1091
source "${SELF_DIR}/lib/common.sh"
# No --json mode: an inherited JSON_MODE would send every line to stderr.
unset JSON_MODE

# shellcheck source=lib/coder_api.sh disable=SC1091
source "${SELF_DIR}/lib/coder_api.sh"

# LITELLM_MASTER_KEY comes from the checkout's .env and the model aliases from
# litellm/config.yaml, so the checkout is resolved before either is read. Under
# `bazelisk run` this script runs from the runfiles tree, whose .env is missing
# rather than empty: that would silently provision the compose placeholder key.
ROOT_DIR="$(resolve_checkout "${SELF_DIR}")" || exit 5
cd "${ROOT_DIR}"

# @function usage
# Print the usage block.
#
# The block names the four things this CLI owns and the two states an operator
# actually arrives in — nothing wired yet, or wired but a lane whose models went
# dark — because those are the questions asked of it. The env overrides are
# listed here and not only in the header comment, since `--help` is what an
# operator reaches for from a shell.
# Globals:
#   None
# Arguments:
#   None
# Outputs:
#   The usage block on stdout
# Returns:
#   0
usage() {
  cat <<'USAGE'
usage: bazelisk run //scripts:coder-agents -- [--dry-run|--apply] [--wait[=SECONDS]] [-h|--help]

Wires the Coder Agents chat agent to this stack's own LiteLLM transport: the
`litellm` AI provider, the tool-capable chat model configs, the four auxiliary
model pins (general, explore, compaction, title_generation), and the deployment
system prompt. Reads before every write, so it is safe to re-run at any time;
an admin's own choice is left in place.

Flags:
  --apply            the default: write what is missing
  --dry-run          print the intended end state and write nothing
  --wait[=SECONDS]   with --apply, poll for the first Coder owner before giving
                     up (bare --wait is 1800s); bootstrap and `prod-stack up`
                     start this in the background so registering is enough
  -h, --help         print this block and exit 0

Overrides (each exists for a stack that renamed something in compose):
  CODER_CONTAINER_SERVICE=coder        service holding the Coder server
  CODER_DB_SERVICE=db                  service holding Postgres
  CODER_CONTAINER_API_URL=...          server URL from inside that container
  CODER_AGENTS_PROVIDER_URL=...        provider base_url from inside it
  CODER_AGENTS_USER=<username>         user to mint the token for
  CODER_AGENTS_TOKEN_MINUTES=10        lifetime of the minted token
  CODER_AGENTS_LIVE_ALIASES="..."      replaces the LiteLLM health probe
  CODER_AGENTS_WAIT_SECS=1800          `up` forwards this as --wait=
  SKIP_CODER_AGENTS=1                  bootstrap skips this step entirely

Exit codes: 0 = applied, or skipped because the stack is not up yet; 1 = a step
that must succeed failed, or a usage error.
USAGE
}

MODE=apply
WAIT_SECS=0
USAGE="usage: bazelisk run //scripts:coder-agents -- [--dry-run|--apply] [--wait[=SECONDS]] (default: --apply)"
for arg in "$@"; do
  case "${arg}" in
    --dry-run) MODE=dry-run ;;
    --apply) MODE=apply ;;
    --wait) WAIT_SECS=1800 ;;
    --wait=*)
      WAIT_SECS="${arg#--wait=}"
      case "${WAIT_SECS}" in
        '' | *[!0-9]*) die "${USAGE}" ;;
      esac
      ;;
    -h | --help | help)
      usage
      exit 0
      ;;
    *) die "${USAGE}" ;;
  esac
done

CODER_SERVICE="${CODER_CONTAINER_SERVICE:-coder}"
DB_SERVICE="${CODER_DB_SERVICE:-db}"
DB_USER="coder"
DB_NAME="coder"
CONTAINER_API_URL="${CODER_CONTAINER_API_URL:-http://127.0.0.1:3000}"
PROVIDER_NAME="litellm"
PROVIDER_URL="${CODER_AGENTS_PROVIDER_URL:-http://litellm:4000/v1}"
AGENTS_USER="${CODER_AGENTS_USER:-}"
TOKEN_MINUTES="${CODER_AGENTS_TOKEN_MINUTES:-10}"
case "${TOKEN_MINUTES}" in
  '' | *[!0-9]*) TOKEN_MINUTES=10 ;;
esac
TOKEN_NAME="stack-coder-agents"
PROBE_TIMEOUT=20
API_TIMEOUT=20
UUID_RE='[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}'

# Read .env by sed rather than sourcing it (same reason as push-template.sh).
# @function env_get
# Read the last assignment of one key from .env without sourcing the file.
# Globals:
#   None
# Arguments:
#   $1 - key name
# Outputs:
#   The value with one layer of wrapping quotes removed, or nothing
# Returns:
#   0
env_get() {
  [ -f .env ] || return 0
  sed -n "s|^${1}=||p" .env 2>/dev/null | tail -n 1 | sed -E 's|^"(.*)"$|\1|; s|^'\''(.*)'\''$|\1|' || true
}

# ── Guards ──────────────────────────────────────────────────────────────────
command -v docker >/dev/null 2>&1 ||
  skip "skipped: docker is not on PATH, so neither the coder server nor its database can be reached"
command -v timeout >/dev/null 2>&1 ||
  skip "skipped: timeout(1) is not available, so the API probes below cannot be bounded"

# Find the stack's containers on the daemon, by label, and resolve them to
# container names — a cwd-resolved compose project would name a different
# project (or none) under `bazelisk run`; scripts/lib/coder_api.sh keeps the
# reason and the helper.
if ! running="$(stack_ps)"; then
  skip "skipped: could not query the stack ($(first_line "${running}")) — this script needs docker access; run it with sudo, or add your user to the docker group"
fi
CODER_CONTAINER="$(stack_container "${running}" "${CODER_SERVICE}")"
DB_CONTAINER="$(stack_container "${running}" "${DB_SERVICE}")"
if [ -z "${CODER_CONTAINER}" ]; then
  skip "skipped: the ${CODER_SERVICE} service is not running yet (start the stack with: bazelisk run //scripts:prod-stack -- up)"
fi
if [ -z "${DB_CONTAINER}" ]; then
  skip "skipped: the ${DB_SERVICE} service is not running, so no admin token can be minted (start the stack with: bazelisk run //scripts:prod-stack -- up)"
fi

# curl is used rather than the coder CLI because it needs no session file;
# the coder image ships it (push-template.sh relies on the same probe).
log "probing the Coder API at ${CONTAINER_API_URL} inside ${CODER_SERVICE} (up to ${PROBE_TIMEOUT}s) ..."
buildinfo="$(stack_timeout "${PROBE_TIMEOUT}" \
  docker exec -i "${CODER_CONTAINER}" \
  curl -fsS -m 5 "${CONTAINER_API_URL}/api/v2/buildinfo" </dev/null 2>&1)" || probe_rc=$?
probe_rc="${probe_rc:-0}"
if [ "${probe_rc}" != "0" ]; then
  if [ "${probe_rc}" = "124" ]; then
    skip "skipped: no answer within ${PROBE_TIMEOUT}s from ${CONTAINER_API_URL} inside ${CODER_SERVICE} — the server may still be starting: bazelisk run //scripts:prod-stack -- logs --tail 100 ${CODER_SERVICE}"
  fi
  die "the Coder API at ${CONTAINER_API_URL} is not answering inside the ${CODER_SERVICE} container ($(first_line "${buildinfo}")) — check: bazelisk run //scripts:prod-stack -- logs --tail 100 ${CODER_SERVICE}"
fi

# ── The intended end state ──────────────────────────────────────────────────
# Model aliases match litellm/config.yaml: `agent` = the tool-capable Spark
# lane (qwen4-35b-a3b-nvfp4, 262144-token window, LiteLLM bakes reasoning_effort
# xhigh and degrades to the text-only `coder` when every Spark box is dark),
# `agent-low` / `agent-medium` / `agent-xhigh` = the same lane with a baked
# thinking level, `agent-swarm` = that lane with the session pin lifted for its
# group alone so the fleet spreads it across every reachable Spark box, and
# `chat` = the Arc qwen2.5:7b, tool-capable and always on the compose network.
# context_limit is the agent's compaction budget and is set to each alias's
# serving window; the compression threshold keeps its default.
MODEL_AGENT_DISPLAY="Coder Agents — tool-calling (Spark TensorFold qwen4-35b-a3b-nvfp4)"
MODEL_AGENT_LOW_DISPLAY="Coder Agents — tool-calling (Spark, thinking low)"
MODEL_AGENT_MEDIUM_DISPLAY="Coder Agents — tool-calling (Spark, thinking medium)"
MODEL_AGENT_XHIGH_DISPLAY="Coder Agents — tool-calling (Spark, thinking extra high)"
# Coder's model-config surface has no description field, only display_name, so
# this lane's pinned picker text ("Spark agent lane; every request placed on the
# least-busy Spark") has no column to ride in here and lives in the grok-config
# twins instead.
MODEL_AGENT_SWARM_DISPLAY="agent-swarm (Spark, spread across all boxes)"
# Four of the five new aliases are something a person might pick to chat with:
# the turbo box, the bench pool, and the two bench boxes named one by one.
# compaction-turbo is deliberately not registered - it only exists as the
# target of EVO_T1_FAST_COMPACTION_TARGET, a helper call the CLI makes, so a
# picker row for it would be a chat nobody asks for. The bench rows name no
# model: a llama.cpp box answers with whatever GGUF is loaded, so a
# family-named row could advertise a model that is not there today.
MODEL_AGENT_TURBO_DISPLAY="Coder Agents - tool-calling (Turbo vLLM Qwen4-35B-A3B-NVFP4)"
# deep-chat is the same Turbo vLLM box the row above names, under its own alias.
MODEL_DEEP_CHAT_DISPLAY="Coder Agents - tool-calling (Turbo vLLM deep chat, Qwen4-35B-A3B-NVFP4)"
MODEL_BENCH_DISPLAY="Coder Agents - tool-calling (EVO-X2 llama.cpp pool, model varies)"
MODEL_BENCH_1_DISPLAY="Coder Agents - tool-calling (EVO-X2 llama.cpp, bench box 1)"
MODEL_BENCH_2_DISPLAY="Coder Agents - tool-calling (EVO-X2 llama.cpp, bench box 2)"
MODEL_CHAT_DISPLAY="Coder Agents — tool-calling (Arc IPEX-LLM qwen2.5:7b)"

# The one roster of chat model configs. --dry-run walks it to print the plan and
# --apply walks it to write the rows, so the plan an operator reads is the end
# state the script writes and an alias that joins here is on both paths at once.
# Each row is
#   alias|context_limit|display_name|id variable|failure message[|note]
# The display name is expanded from the MODEL_*_DISPLAY definitions above, so the
# picker text keeps its single definition and the row still states what --apply
# sends in the create body. The id variable is filled for the six aliases the
# model pins can aim at, because pick_live_config, stack_config_ids and
# dead_config_ids each resolve an alias through it; a picker-only row leaves it
# empty and keeps no uuid, so a bench box going dark can never move a pin. The
# note is what the plan line says about a row beyond its window, and it is the
# one optional column, so a row without one ends at the failure message rather
# than trailing a separator an editor cannot count.
# compaction-turbo and compaction-spark stay OUT of this roster deliberately:
# they are summarisation targets the LiteLLM compaction router serves for
# EVO_T1_FAST_COMPACTION_TARGET, not an agent a person selects in the Coder
# dropdown, so a picker row for either would advertise a chat nobody asks for.
# Do not add them back to complete the list.
CHAT_MODEL_ROSTER=(
  "agent|262144|${MODEL_AGENT_DISPLAY}|agent_id|the agent model config could not be created — Agents chats will error until one exists|made the deployment default unless one already carries it or the health gate rules the Spark alias out"
  "agent-low|262144|${MODEL_AGENT_LOW_DISPLAY}|agent_low_id|the agent-low model config could not be created — re-run after the server is healthy"
  "agent-medium|262144|${MODEL_AGENT_MEDIUM_DISPLAY}|agent_medium_id|the agent-medium model config could not be created — re-run after the server is healthy"
  "agent-xhigh|262144|${MODEL_AGENT_XHIGH_DISPLAY}|agent_xhigh_id|the agent-xhigh model config could not be created — re-run after the server is healthy"
  "agent-swarm|262144|${MODEL_AGENT_SWARM_DISPLAY}|agent_swarm_id|the agent-swarm model config could not be created; re-run after the server is healthy|registered for the picker only, no auxiliary lane is pinned to it"
  "agent-turbo|262144|${MODEL_AGENT_TURBO_DISPLAY}||the agent-turbo model config could not be created; re-run after the server is healthy|registered for the picker only, no auxiliary lane is pinned to it"
  "deep-chat|262144|${MODEL_DEEP_CHAT_DISPLAY}||the deep-chat model config could not be created; re-run after the server is healthy|registered for the picker only, no auxiliary lane is pinned to it"
  "bench|131072|${MODEL_BENCH_DISPLAY}||the bench model config could not be created; re-run after the server is healthy|registered for the picker only, no auxiliary lane is pinned to it"
  "bench-1|131072|${MODEL_BENCH_1_DISPLAY}||the bench-1 model config could not be created; re-run after the server is healthy|registered for the picker only, no auxiliary lane is pinned to it"
  "bench-2|131072|${MODEL_BENCH_2_DISPLAY}||the bench-2 model config could not be created; re-run after the server is healthy|registered for the picker only, no auxiliary lane is pinned to it"
  "chat|32768|${MODEL_CHAT_DISPLAY}|chat_id|the chat model config could not be created — re-run after the server is healthy|takes the default when the Spark alias is unhealthy and nothing else carries one"
)

# Both paths below split a row on the pipe, so a row that grew one stray
# separator would slide every later column into its neighbour's place: the dry
# run would print a failure message where the note belongs and --apply would die
# on an empty one. The separator count is weighed here, once, rather than trusted
# in two loops; no column here carries a pipe, the picker text included, so the
# count is the column count less one.
for roster_row in "${CHAT_MODEL_ROSTER[@]}"; do
  roster_separators="${roster_row//[^|]/}"
  if [ "${#roster_separators}" -gt 5 ]; then
    die "CHAT_MODEL_ROSTER row '${roster_row}' carries more than the six documented columns"
  fi
done

# ── Dry-run prints the plan and stops before any write (no token minted) ──
if [ "${MODE}" = "dry-run" ]; then
  log "dry run (no changes; apply with: bazelisk run //scripts:coder-agents -- --apply):"
  log "  ensure AI provider ${PROVIDER_NAME} (type openai-compat, enabled, base_url ${PROVIDER_URL}, api_keys: [LITELLM_MASTER_KEY from .env, or the compose placeholder — hidden])"
  log "  read LiteLLM /health and /v1/model/info, and treat only the aliases with a healthy deployment as registerable (fail open when the proxy will not answer)"
  for roster_row in "${CHAT_MODEL_ROSTER[@]}"; do
    IFS='|' read -r cfg_alias cfg_ctx cfg_display _ _ cfg_note <<<"${roster_row}"
    plan_line="  ensure chat model config ${cfg_alias} (context_limit ${cfg_ctx}"
    if [ -n "${cfg_note}" ]; then
      plan_line+="; ${cfg_note}"
    fi
    plan_line+="; display_name \"${cfg_display}\")"
    log "${plan_line}"
  done
  log "  pin model overrides general+explore -> agent and compaction+title_generation -> chat, each walked down its preference list to the first alias the health gate left live; a lane the admin pinned elsewhere is left alone"
  log "  ensure deployment system prompt (custom text appended to Coder's default)"
  exit 0
fi

# ── Mint a short-lived token (same trust model as push-template.sh) ────────
section "Token"
phase "mint a short-lived API token in ${DB_SERVICE}"
log "minting a short-lived API token in ${DB_SERVICE} (up to ${PROBE_TIMEOUT}s) ..."
command -v openssl >/dev/null 2>&1 ||
  skip "skipped: openssl is not on PATH, so no API token can be generated"

if [ -n "${AGENTS_USER}" ] && ! printf '%s' "${AGENTS_USER}" | grep -qE '^[A-Za-z0-9._@-]+$'; then
  die "CODER_AGENTS_USER='${AGENTS_USER}' is not a valid Coder username (letters, digits, dot, underscore, hyphen, @)"
fi

key_id="$(openssl rand -hex 5)"
key_secret="$(openssl rand -hex 11)"
key_hash="$(printf '%s' "${key_secret}" | openssl dgst -sha256 -r 2>/dev/null |
  cut -c1-64)"
if [ "${#key_hash}" != "64" ]; then
  die "could not compute a sha256 digest with openssl — this openssl build lacks the dgst command"
fi

# psql_sql and psql_query come from scripts/lib/coder_api.sh (sourced above).

# Replace, do not collide with, a token left behind by a killed run.
cleanup_sql="delete from api_keys where token_name = '${TOKEN_NAME}';"
if ! cleanup_out="$(psql_sql "${cleanup_sql}")"; then
  die "could not clean up in ${DB_SERVICE}: $(first_line "${cleanup_out}")"
fi
# @function cleanup_token
# Delete this run's minted api_keys row. A database error is ignored.
# Globals:
#   TOKEN_NAME, psql_sql
# Arguments:
#   None
# Outputs:
#   None
# Returns:
#   0
cleanup_token() {
  psql_sql "delete from api_keys where token_name = '${TOKEN_NAME}';" >/dev/null 2>&1 || true
}
trap 'cleanup_token' EXIT
trap 'trap - EXIT; cleanup_token; exit 130' INT HUP

# A token narrowed to fewer scopes fails the /api/experimental and /ai/*
# middleware before any handler runs, so the minted token keeps coder:all —
# the compensating controls are the minutes-long lifetime and the delete trap.
admin_where="(rbac_roles && '{owner,template-admin}'::text[])"
if [ -n "${AGENTS_USER}" ]; then
  admin_where="username = '${AGENTS_USER}'"
fi
insert_sql="
insert into api_keys
  (id, hashed_secret, user_id, last_used, expires_at, created_at, updated_at,
   login_type, lifetime_seconds, ip_address, token_name, scopes, allow_list)
select '${key_id}', decode('${key_hash}','hex'), u.id, now(),
       now() + interval '${TOKEN_MINUTES} minute', now(), now(),
       'token', $((TOKEN_MINUTES * 60)), '0.0.0.0'::inet, '${TOKEN_NAME}',
       '{coder:all}'::api_key_scope[], '{*:*}'::text[]
from users u
where u.status = 'active' and not u.deleted and not u.is_service_account
  and ${admin_where}
order by (u.rbac_roles && '{owner}'::text[]) desc, u.last_seen_at desc
limit 1
returning id;"
wait_until=0
waited_note=0
while true; do
  insert_rc=0
  inserted="$(psql_query "${insert_sql}")" || insert_rc=$?
  case "${inserted}:${insert_rc}" in
    "${key_id}:0") break ;;
    ':0')
      # The budget is the operator's registration window, so it starts the moment
      # the db first answers "no owner": the buildinfo probe and this very query
      # cannot spend it, and an operator who asked to wait always sees the note.
      # One clock read per answer, the budget derived from that read: two reads
      # would let a second boundary spend the whole window before the first poll.
      now="$(date +%s)"
      if [ "${WAIT_SECS}" -gt 0 ] && [ "${waited_note}" = "0" ]; then
        wait_until=$((now + WAIT_SECS))
        log "waiting up to ${WAIT_SECS}s for the first Coder owner — register at the access URL, then this seeder continues"
        waited_note=1
      fi
      if [ "${WAIT_SECS}" -gt 0 ] && [ "${now}" -lt "${wait_until}" ]; then
        sleep 2
        continue
      fi
      access_url_hint="$(env_get CODER_ACCESS_URL)"
      case "${access_url_hint}" in
        '' | *YOUR_LAN_IP*) access_url_hint="https://<host>:3001" ;;
      esac
      if [ -n "${AGENTS_USER}" ]; then
        skip "skipped: ${AGENTS_USER} is not an active human Coder account, so no token could be minted — check: docker exec ${DB_CONTAINER} psql -U ${DB_USER} -d ${DB_NAME} -c 'select username, status from users'"
      fi
      skip "skipped: no active Coder account with the site owner role — open ${access_url_hint} and register the first account, it becomes the site admin, then re-run: bazelisk run //scripts:coder-agents -- --apply"
      ;;
    *)
      printf '%s\n' "${inserted}" >&2
      die "could not mint an API token in ${DB_NAME}.api_keys (exit ${insert_rc}) — pass an explicit admin with CODER_AGENTS_USER=<username>"
      ;;
  esac
done

session_token="${key_id}-${key_secret}"

# ── API helpers ─────────────────────────────────────────────────────────────
# -i keeps stdin open and no -t means no TTY, so the output stays parseable
# (the pair a compose `exec -T` used to give). The Authorization header is
# assembled by the IN-CONTAINER shell from CODER_SESSION_TOKEN (passed as
# -e NAME, value via the env, never argv).
# @function api_read
# GET one Coder API path with the session token in the environment, not argv.
# Globals:
#   session_token, API_TIMEOUT, CODER_CONTAINER, CONTAINER_API_URL
# Arguments:
#   $1 - API path beginning with /
# Outputs:
#   The response body
# Returns:
#   0 on a 2xx body; curl's status otherwise
api_read() {
  # $1 = path. Prints the body; a non-2xx exits non-zero (curl -f).
  # stdin is closed: bazelisk run keeps a pipe open, and `docker exec -i`
  # waits for EOF on that pipe even though curl does not read stdin.
  CODER_SESSION_TOKEN="${session_token}" \
    stack_timeout "${API_TIMEOUT}" docker exec -i \
    -e CODER_SESSION_TOKEN "${CODER_CONTAINER}" \
    sh -c 'curl -fsS -m 15 -H "Authorization: Bearer $CODER_SESSION_TOKEN" "$1"' \
    sh "${CONTAINER_API_URL}${1}" </dev/null
}

# @function api_write
# Send one JSON body to a Coder API path. The token stays in the environment.
# Globals:
#   session_token, API_TIMEOUT, CODER_CONTAINER, CONTAINER_API_URL
# Arguments:
#   $1 - HTTP method; $2 - API path; $3 - JSON body
# Outputs:
#   The response body
# Returns:
#   0 on success; curl's status otherwise
api_write() {
  # $1 = method, $2 = path, $3 = JSON body.
  printf '%s' "$3" | CODER_SESSION_TOKEN="${session_token}" \
    stack_timeout "${API_TIMEOUT}" docker exec -i \
    -e CODER_SESSION_TOKEN "${CODER_CONTAINER}" \
    sh -c 'curl -fsS -m 15 -H "Authorization: Bearer $CODER_SESSION_TOKEN" -H "Content-Type: application/json" -X "$1" --data-binary @- "$2"' \
    sh "$1" "${CONTAINER_API_URL}${2}"
}

# Escape a string for JSON embedding: backslash, then double quote, then
# real newlines to the two-character sequence \n (a raw newline inside a
# JSON string is malformed; the system prompt body is multiline).
# @function json_escape
# Escape text so it can sit inside one JSON string.
# Globals:
#   JSON_ESCAPE_SED when this copy clips remote replies
# Arguments:
#   $1 - raw text
# Outputs:
#   Escaped text. The coder-agents copy also turns newlines into \\n.
# Returns:
#   0
json_escape() {
  printf '%s' "$1" | sed -e 's/\\/\\\\/g' -e 's/"/\\"/g' |
    awk 'NR > 1 { printf "\\n" } { printf "%s", $0 }'
}

# mask_secret renders a key the way the server masks stored keys (aibridge's
# MaskSecret): the API shows the first and last N characters, N being 4 for
# keys of 20+ characters, 2 for 10+, 1 for 5+, and "..." alone below 5.
# Comparing masks is how the script notices a rotated LITELLM_MASTER_KEY: the
# patch fires when the current key's mask is missing from the stored set, and
# a re-run then re-patches the provider key set. A key an admin added by hand
# in the Admin UI survives every run in which our key is present too. (A key
# under 5 characters masks to "..." and could hide a change; that is a
# placeholder, not a key.)
# @function mask_secret
# Mask a key the way Coder's aibridge MaskSecret does, by length.
# Globals:
#   None
# Arguments:
#   $1 - secret
# Outputs:
#   The masked form, or ... when the secret is too short to reveal
# Returns:
#   0
mask_secret() {
  local s="$1" n reveal
  n="${#s}"
  if [ "${n}" -ge 20 ]; then
    reveal=4
  elif [ "${n}" -ge 10 ]; then
    reveal=2
  elif [ "${n}" -ge 5 ]; then
    reveal=1
  else
    reveal=0
  fi
  if [ "${n}" -le $((reveal * 2)) ]; then
    printf '...'
    return
  fi
  printf '%s...%s' "${s:0:reveal}" "${s:$((n - reveal)):reveal}"
}

# ── 1. AI provider ──────────────────────────────────────────────────────────
# Empty in .env is not "keyless": docker-compose.yml interpolates
# ${LITELLM_MASTER_KEY:-change-me-litellm}, so the proxy that is running
# right now was booted demanding that placeholder key. Sending the empty
# string would configure a provider the live proxy rejects on every request.
section "AI provider"
litellm_key="$(env_get LITELLM_MASTER_KEY)"
if [ -z "${litellm_key}" ]; then
  litellm_key="change-me-litellm"
  note "LITELLM_MASTER_KEY is empty in .env — using the compose interpolation default (rotate it in .env + this script's env override if you rotate the proxy's key)"
fi

phase "list AI providers at ${CONTAINER_API_URL}"
log "listing AI providers at ${CONTAINER_API_URL} (up to ${API_TIMEOUT}s) ..."
provider_list_rc=0
provider_list="$(api_read "/api/v2/ai/providers")" || provider_list_rc=$?
if [ "${provider_list_rc}" != "0" ]; then
  printf '%s\n' "${provider_list}" >&2
  die "could not list AI providers — the minted token was rejected or the API failed (check: bazelisk run //scripts:prod-stack -- logs --tail 100 ${CODER_SERVICE})"
fi

provider_body=""
provider_exists=0
if printf '%s' "${provider_list}" | grep -q "\"name\":\"${PROVIDER_NAME}\""; then
  provider_exists=1
  provider_body="$(printf '%s' "${provider_list}" |
    tr '{' '\n' | grep "\"name\":\"${PROVIDER_NAME}\"" | head -1)"
fi

provider_drift=""
if [ "${provider_exists}" = "1" ]; then
  # Drift = base_url moved (the Gateway would dial the wrong place) or the
  # stored key set no longer matching the key the live proxy demands.
  if ! printf '%s' "${provider_body}" | grep -qF "\"base_url\":\"${PROVIDER_URL}\""; then
    provider_drift="base_url"
  fi
  # Key drift: the providers API returns each stored key masked (see
  # mask_secret), so a rotated LITELLM_MASTER_KEY is detectable by mask
  # alone. Drift fires when the key the live proxy demands is not among the
  # stored keys at all — which includes a provider with no keys, an empty one
  # that would reject every forwarded request — and the patch below then
  # replaces the whole set, since a masked key cannot be read back to be kept.
  # It deliberately does NOT fire just because some *other* key is stored:
  # keys an admin added by hand in the Admin UI survive a re-run as long as
  # ours is in the set too, which is the whole point of comparing masks.
  # Masks are pulled from the full provider_list: the provider_body chunk
  # (split on '{') ends before that provider's api_keys array.
  provider_masks="$(printf '%s' "${provider_list}" |
    awk -v RS="\"name\":\"" -v n="${PROVIDER_NAME}\"" 'index($0, n) == 1' |
    tr '{' '\n' | grep -o '"masked":"[^"]*"' |
    sed -e 's/^"masked":"//' -e 's/"$//' || true)"
  want_mask="$(mask_secret "${litellm_key}")"
  if ! printf '%s\n' "${provider_masks}" | grep -qxF -- "${want_mask}"; then
    provider_drift="${provider_drift:+${provider_drift}+}api_keys"
  fi
  if [ -z "${provider_drift}" ]; then
    log "provider ${PROVIDER_NAME}: already configured (left untouched)"
  else
    patch_body="{\"base_url\":\"$(json_escape "${PROVIDER_URL}")\""
    if printf '%s' "${provider_drift}" | grep -q api_keys; then
      patch_body="${patch_body},\"api_keys\":[{\"api_key\":\"$(json_escape "${litellm_key}")\"}]"
    fi
    patch_body="${patch_body}}"
    log "provider ${PROVIDER_NAME}: drift in ${provider_drift}, patching"
    if ! api_write PATCH "/api/v2/ai/providers/${PROVIDER_NAME}" "${patch_body}" >/dev/null; then
      die "provider ${PROVIDER_NAME} exists but its ${provider_drift} drifted, and patching it failed — edit in the UI (Admin -> AI Providers) or delete and re-run bazelisk run //scripts:coder-agents -- --apply"
    fi
  fi
else
  # One explicit JSON body; the master key is never empty by this point
  # (compose interpolation default above), so it always rides along.
  create_body="{\"type\":\"openai-compat\",\"name\":\"${PROVIDER_NAME}\",\"display_name\":\"LiteLLM (local cluster)\",\"enabled\":true,\"base_url\":\"$(json_escape "${PROVIDER_URL}")\",\"api_keys\":[\"$(json_escape "${litellm_key}")\"]}"
  log "creating AI provider ${PROVIDER_NAME} (base_url ${PROVIDER_URL})"
  if ! api_write POST "/api/v2/ai/providers" "${create_body}" >/dev/null; then
    die "could not create provider ${PROVIDER_NAME} — re-run against a healthy server, or wire it by hand (Admin -> AI Providers)"
  fi
fi
ok "AI provider ${PROVIDER_NAME}"

# ── Health gate: which aliases can actually serve ───────────────────────────
# An alias the proxy still lists is not an alias that can answer. GET /health
# is the cached view the router itself routes on, kept warm by
# background_health_checks (litellm/config.yaml) — measured 4 ms against this
# stack's proxy. It is asked WITHOUT ?check_deployments=true on purpose: that
# form fires one live completion per deployment, which is the prompt-cache
# eviction the health-check notes in litellm/config.yaml spend a paragraph
# warning about.
#
# /health names deployments by model_id and never says which alias they serve,
# so /v1/model/info supplies the alias -> model_id map and the two are joined
# below. Every failure mode here fails OPEN (see litellm_live_aliases), because
# a proxy that will not answer must never blank a dropdown that a healthy
# stack already filled.
LITELLM_BASE_URL="${PROVIDER_URL%/}"
LITELLM_BASE_URL="${LITELLM_BASE_URL%/v1}"
ALIASES_PROBED=0
LIVE_ALIASES=""

# @function litellm_get
# GET one LiteLLM path from inside the coder container (same compose network as
# the proxy). The master key travels on stdin as a curl --config file: an
# -H "Authorization: Bearer $KEY" argument would be expanded by the in-container
# shell and land in that container's process list and in this script's own argv,
# which is the leak the api_write body already avoids by riding on stdin.
# Globals:
#   LITELLM_BASE_URL, litellm_key, API_TIMEOUT, CODER_CONTAINER
# Arguments:
#   $1 - LiteLLM path beginning with /
# Outputs:
#   The response body
# Returns:
#   0 on a 2xx body; curl's status otherwise
litellm_get() {
  printf 'header = "Authorization: Bearer %s"\n' "${litellm_key}" |
    stack_timeout "${API_TIMEOUT}" docker exec -i "${CODER_CONTAINER}" \
      sh -c 'curl -fsS -m 15 --config - "$1"' sh "${LITELLM_BASE_URL}${1}"
}

# @function litellm_live_aliases
# Join one /v1/model/info body with one /health body and print the aliases that
# still have at least one deployment the proxy does not report unhealthy.
# Aliases the health body says nothing about count as live: an unprobed
# deployment is not a dead one.
# Globals:
#   None
# Arguments:
#   $1 - the /v1/model/info body
#   $2 - the /health body
# Outputs:
#   One alias per line, sorted
# Returns:
#   0 when the info body yielded at least one alias -> model_id pair, so the
#   answer is real data; 1 when it yielded none, which means the proxy did not
#   answer usefully and the caller must fall back to registering everything
litellm_live_aliases() {
  local info="$1" health="$2" dead pairs
  # Only the ids under "unhealthy_endpoints" are held dead; the healthy half of
  # the body is never consulted, so a stale healthy list cannot resurrect a
  # deployment the router has already pulled.
  dead="$(printf '%s' "${health}" |
    awk '{ i = index($0, "\"unhealthy_endpoints\""); if (i > 0) { print substr($0, i); exit } }' |
    grep -o '"model_id":"[^"]*"' |
    sed -e 's/^"model_id":"//' -e 's/"$//' | sort -u || true)"
  # One entry is {"model_name":<alias>,"litellm_params":{...},"model_info":{"id":…}},
  # so the first "id" after a "model_name" is that deployment's model_id.
  pairs="$(printf '%s' "${info}" | awk '
    {
      s = $0
      while (match(s, /"model_name":"[^"]*"/)) {
        name = substr(s, RSTART + 14, RLENGTH - 15)
        s = substr(s, RSTART + RLENGTH)
        if (match(s, /"id":"[^"]*"/)) {
          print name " " substr(s, RSTART + 6, RLENGTH - 7)
          s = substr(s, RSTART + RLENGTH)
        }
      }
    }')"
  if [ -z "${pairs}" ]; then
    return 1
  fi
  printf '%s\n' "${pairs}" |
    awk -v dead="${dead}" '
      BEGIN { n = split(dead, d, "\n"); for (i = 1; i <= n; i++) if (d[i] != "") bad[d[i]] = 1 }
      NF == 2 && !($2 in bad) { live[$1] = 1 }
      END { for (a in live) print a }' |
    sort
}

# @function alias_is_live
# Say whether one LiteLLM alias may be registered and pinned.
# Globals:
#   ALIASES_PROBED, LIVE_ALIASES
# Arguments:
#   $1 - alias name
# Outputs:
#   Nothing
# Returns:
#   0 when the alias is live or the health gate has no answer (fail open);
#   1 when the proxy reported every one of its deployments unhealthy
alias_is_live() {
  [ "${ALIASES_PROBED}" = "1" ] || return 0
  printf '%s\n' "${LIVE_ALIASES}" | grep -qxF -- "$1"
}

section "Model health"
phase "ask LiteLLM which aliases have a healthy deployment"
if [ -n "${CODER_AGENTS_LIVE_ALIASES:-}" ]; then
  LIVE_ALIASES="$(
    for want_alias in ${CODER_AGENTS_LIVE_ALIASES}; do
      printf '%s\n' "${want_alias}"
    done | sort -u
  )"
  ALIASES_PROBED=1
  note "model health taken from CODER_AGENTS_LIVE_ALIASES (the LiteLLM probe was skipped)"
else
  model_info_body="$(litellm_get "/v1/model/info" 2>/dev/null)" || model_info_body=""
  health_body="$(litellm_get "/health" 2>/dev/null)" || health_body=""
  if live_alias_body="$(litellm_live_aliases "${model_info_body}" "${health_body}")" &&
    [ -n "${live_alias_body}" ]; then
    LIVE_ALIASES="${live_alias_body}"
    ALIASES_PROBED=1
  else
    LIVE_ALIASES=""
    ALIASES_PROBED=0
    warn "LiteLLM at ${LITELLM_BASE_URL} did not answer /v1/model/info, so no alias could be ruled out — every alias is registered as if healthy (check: bazelisk run //scripts:prod-stack -- logs --tail 100 litellm)"
  fi
fi
if [ "${ALIASES_PROBED}" = "1" ]; then
  if [ -n "${LIVE_ALIASES}" ]; then
    log "healthy aliases: $(printf '%s' "${LIVE_ALIASES}" | tr '\n' ' ')"
  else
    warn "LiteLLM reports no healthy deployment for any alias — the Agents chat will have no model it can actually reach (pull the Arc weights with: bazelisk run //scripts:pull-models)"
  fi
fi
ok "model health"

# ── 2. Chat model configs ───────────────────────────────────────────────────
# Both reads and writes below go through /api/experimental; on v2.39.7 the
# chat-model surface lives ONLY there (no guarantee of API stability, by
# design). `is_default` matters twice: the default config is what a
# chat without an explicit model pick resolves to, and its absence makes
# every chat turn error before the first tool call.

# Fresh api_read per call: after a create, the reread below must see the new
# row (a stale pre-create list would leave step 3 without pin targets).
# First uuid inside the object for a given model = that config's id (id is
# the first field serialized; the object is isolated by splitting on braces).
# @function model_config_chunk
# Print the fields of one chat model config (the text between its braces), or
# nothing when the list cannot be read or has no row for that alias. A fresh
# api_read per call: after a create, the reread must see the new row (a stale
# pre-create list would leave step 3 without pin targets).
# Globals:
#   api_read
# Arguments:
#   $1 - model alias (agent, agent-low, agent-medium, agent-xhigh, agent-swarm,
#        or chat)
# Outputs:
#   The config's fields, or nothing when there is no such config
# Returns:
#   0
model_config_chunk() {
  local body
  if ! body="$(api_read "/api/experimental/chats/model-configs")"; then
    return 0
  fi
  printf '%s' "${body}" |
    tr '{}' '\n\n' |
    grep -F "\"model\":\"${1}\"" |
    head -1 || true
}

# @function model_config_id
# Print the chat model-config uuid for one model alias, or nothing. Anchored on
# the "id" key rather than "the first uuid anywhere in the row": the row also
# carries ai_provider_id, and a response that serialised that field first used to
# hand every create the provider's uuid as a model config. The anchor is "the
# character before id is no identifier character", which rules out
# ai_provider_id (underscore) and matches both a raw JSON brace and the comma
# left in the chunk. It is written as a class rather than [{,] because
# tests/extract_fn.py counts braces naively to find where a function ends, and a
# literal brace in the body leaves it unbalanced.
# Globals:
#   UUID_RE, model_config_chunk
# Arguments:
#   $1 - model alias (agent, agent-low, agent-medium, agent-xhigh, agent-swarm,
#        or chat)
# Outputs:
#   The uuid, or nothing when the list cannot be read or has no row
# Returns:
#   0
model_config_id() {
  model_config_chunk "$1" |
    grep -oE '(^|[^_[:alnum:]])"id":"'"${UUID_RE}"'"' | head -1 |
    grep -oE "${UUID_RE}" || true
}

# @function check_model_config_drift
# Report a stored chat model config that the old "a row exists for that alias"
# check called configured while the chat stayed broken: disabled, not the
# deployment default, or compacting against the wrong window. Read-only on
# purpose — the experimental surface this script uses has no PATCH for model
# configs, so the repair is named for the operator rather than guessed at.
# Globals:
#   model_config_chunk, warn
# Arguments:
#   $1 - model alias; $2 - expected context_limit; $3 - expected default (true|false)
# Outputs:
#   One warning line per drift it can prove from the stored row
# Returns:
#   0
check_model_config_drift() {
  local alias_name="$1" want_ctx="$2" want_default="$3" chunk have_ctx
  chunk="$(model_config_chunk "${alias_name}")"
  if [ -z "${chunk}" ]; then
    return 0
  fi
  if printf '%s' "${chunk}" | grep -qF '"enabled":false'; then
    warn "model config ${alias_name}: present but disabled, so it is missing from the picker and cannot route a turn (enable it in Admin -> Experiments -> Agent Chat)"
  fi
  if [ "${want_default}" = "true" ] &&
    printf '%s' "${chunk}" | grep -qF '"is_default":false'; then
    warn "model config ${alias_name}: not the deployment default, so a chat opened without an explicit model pick has nothing to resolve to (make it the default in Admin -> Experiments -> Agent Chat)"
  fi
  have_ctx="$(printf '%s' "${chunk}" |
    grep -o '"context_limit":[0-9]*' | head -1 | sed 's/^"context_limit"://')"
  if [ -n "${have_ctx}" ] && [ "${have_ctx}" != "${want_ctx}" ]; then
    warn "model config ${alias_name}: context_limit is ${have_ctx} while this stack serves ${want_ctx} on that alias, so the agent compacts against the smaller number (correct it in Admin -> Experiments -> Agent Chat)"
  fi
}

# @function create_model_config
# POST one chat model config. The display name is JSON-escaped.
# Globals:
#   provider_id, api_write, json_escape
# Arguments:
#   $1 - model; $2 - display name; $3 - context_limit; $4 - is_default
# Outputs:
#   An error line on stderr when the POST fails
# Returns:
#   0 on success; 1 when the POST fails
create_model_config() {
  # $1 = model, $2 = display name, $3 = context_limit, $4 = is_default(true|false)
  if ! api_write POST "/api/experimental/chats/model-configs" \
    "{\"ai_provider_id\":\"${provider_id}\",\"model\":\"${1}\",\"display_name\":\"$(json_escape "${2}")\",\"enabled\":true,\"is_default\":${4},\"context_limit\":${3}}" >/dev/null; then
    printf 'error: creating model config %s failed; if the provider was just patched it may need a server restart to pick up the new base_url\n' "${1}" >&2
    return 1
  fi
}

# @function ensure_model_config
# Register one chat model config, or leave the row that is already there, or
# refuse to register one whose alias LiteLLM reports dead. On return the config
# uuid (created or pre-existing, empty when neither) is in MODEL_CONFIG_ID.
# Globals:
#   MODEL_CONFIG_ID, model_config_id, alias_is_live, create_model_config,
#   check_model_config_drift, log, warn
# Arguments:
#   $1 - model; $2 - display name; $3 - context_limit; $4 - is_default (true|false)
# Outputs:
#   One log line for what it did, and any drift warnings
# Returns:
#   0 when the config exists or was skipped as unhealthy; 1 when the POST failed
ensure_model_config() {
  local alias_name="$1" display="$2" want_ctx="$3" want_default="$4" suffix=""
  MODEL_CONFIG_ID="$(model_config_id "${alias_name}")"
  if [ -n "${MODEL_CONFIG_ID}" ]; then
    log "model config ${alias_name}: already present (left untouched)"
    check_model_config_drift "${alias_name}" "${want_ctx}" "${want_default}"
    return 0
  fi
  if ! alias_is_live "${alias_name}"; then
    warn "model config ${alias_name}: skipped — LiteLLM reports every deployment behind that alias unhealthy, so registering it would only add a picker entry that errors on the first send (re-run this script once the lane answers; the Arc weights come back with: bazelisk run //scripts:pull-models)"
    return 0
  fi
  if [ "${want_default}" = "true" ]; then
    suffix=", default"
    # Only now, and only once: the note promises a write, so it belongs on the
    # create path, not next to the decision that may turn out to change nothing
    # (the config can already exist, and this surface has no PATCH).
    if [ -n "${DEFAULT_NOTE}" ]; then
      note "${DEFAULT_NOTE}"
      DEFAULT_NOTE=""
    fi
  fi
  log "creating model config ${alias_name} (context_limit ${want_ctx}${suffix})"
  if ! create_model_config "${alias_name}" "${display}" "${want_ctx}" "${want_default}"; then
    return 1
  fi
  # A created config is only proof for the NEXT step if it reads back; the uuid
  # is reread rather than trusted from the POST body (same shape, one extra
  # call, no assumption about partial success).
  MODEL_CONFIG_ID="$(model_config_id "${alias_name}")"
}

# @function first_live_alias
# Print the first alias in a preference list the health gate has not ruled out,
# ignoring whether a config for it exists yet. The deployment-default decision
# has to be made before the sweep that creates the configs, so it cannot go
# through pick_live_config, which only considers registered ones.
# Globals:
#   alias_is_live
# Arguments:
#   $1 - space-separated aliases, most preferred first
# Outputs:
#   The alias, or nothing when the gate ruled out every one of them
# Returns:
#   0
first_live_alias() {
  local try_alias
  # shellcheck disable=SC2086 # $1 is deliberately a word list of aliases
  for try_alias in $1; do
    if alias_is_live "${try_alias}"; then
      printf '%s' "${try_alias}"
      return 0
    fi
  done
  return 0
}

# @function default_flag_for
# Print the is_default value one alias should be created with: true only for the
# alias chosen as the deployment default, false for every other one and for all
# of them when a default already exists. Named to stay clear of the
# want_default local that check_model_config_drift and ensure_model_config
# carry.
# Globals:
#   DEFAULT_ALIAS
# Arguments:
#   $1 - model alias
# Outputs:
#   true or false
# Returns:
#   0
default_flag_for() {
  if [ -n "${DEFAULT_ALIAS}" ] && [ "${DEFAULT_ALIAS}" = "$1" ]; then
    printf 'true'
  else
    printf 'false'
  fi
}

# The provider uuid is needed for the model-config body. Anchored on the "id"
# key: "the first uuid in the reply" silently became the wrong uuid the day the
# response grew any other uuid-typed field ahead of it, and every model config
# would then have been created against some other provider.
provider_get="$(api_read "/api/v2/ai/providers/${PROVIDER_NAME}")" ||
  die "could not read back provider ${PROVIDER_NAME} (its name may differ in case or the create failed)"
provider_id="$(printf '%s' "${provider_get}" |
  grep -oE '(^|[^_[:alnum:]])"id":"'"${UUID_RE}"'"' | head -1 |
  grep -oE "${UUID_RE}" || true)"
if [ -z "${provider_id}" ]; then
  die "provider ${PROVIDER_NAME} exists but no provider uuid could be read from the API reply"
fi

section "Chat model configs"
MODEL_CONFIG_ID=""

# Which alias gets is_default is decided here, once, from the health gate. It
# used to be hardcoded to `agent`, which is fine while the Spark lane serves and
# fatal when it does not: with every Spark deployment dark, `agent` was skipped,
# `chat` came in as a non-default, and the deployment was left with no default at
# all — the exact visible-but-dead chat this script exists to prevent, now
# reachable on a box that only needs its Arc weights pulled. Coder has no PATCH
# for model configs, so the default can only be set on the create path, which is
# why an existing default is respected rather than competed with.
DEFAULT_ALIAS=""
DEFAULT_NOTE=""
existing_configs="$(api_read "/api/experimental/chats/model-configs" 2>/dev/null)" ||
  existing_configs=""
if ! printf '%s' "${existing_configs}" | grep -qF '"is_default":true'; then
  DEFAULT_ALIAS="$(first_live_alias "agent chat")"
  if [ "${DEFAULT_ALIAS}" = "chat" ]; then
    DEFAULT_NOTE="the deployment default is the Arc chat alias: LiteLLM reports no healthy deployment behind the Spark 'agent' alias, and a chat opened without an explicit model pick has only the default to resolve to"
  fi
fi

# Both paths read the one roster: the dry-run plan above prints these rows and
# this loop writes them, in roster order. default_flag_for is asked per alias, so
# whichever alias the health gate chose as the deployment default is created with
# is_default and every other row comes in false. agent-swarm is registered so the
# Agents picker can offer the fan-out lane, and the Model pins section says why no
# auxiliary lane is pinned to it. The two new tiers are registered the same way:
# the turbo box at the 262144 it answers with, the llama.cpp pool that keeps
# whichever bench box is up, and each bench box pinned one by one for when the
# other is down or the pool keeps landing on the slow one -- the bench trio at
# the 131072 those boxes actually answer with -- and the roster leaves their id
# variable empty, so a box going dark can never move the compaction or
# title_generation pin.
for roster_row in "${CHAT_MODEL_ROSTER[@]}"; do
  IFS='|' read -r cfg_alias cfg_ctx cfg_display cfg_id_var cfg_die _ <<<"${roster_row}"
  ensure_model_config "${cfg_alias}" "${cfg_display}" "${cfg_ctx}" \
    "$(default_flag_for "${cfg_alias}")" ||
    die "${cfg_die}"
  if [ -n "${cfg_id_var}" ]; then
    printf -v "${cfg_id_var}" '%s' "${MODEL_CONFIG_ID}"
  fi
done

# A chat with no enabled model config to fall back to errors on its very first
# send, and is_default is only ever written by the create path above. Warn when
# the stored rows prove the field exists and none of them carries it, so the
# operator is told where to click instead of being left with a dead chat that
# this script just called ok. The "field exists" test is what keeps a response
# shape that omits is_default for non-defaults from raising this on every run.
configs_body="$(api_read "/api/experimental/chats/model-configs" 2>/dev/null)" || configs_body=""
if [ -n "${configs_body}" ] &&
  printf '%s' "${configs_body}" | grep -qF '"is_default":false' &&
  ! printf '%s' "${configs_body}" | grep -qF '"is_default":true'; then
  warn "no chat model config is the deployment default, so a chat opened without an explicit model pick has nothing to resolve to (pick a default in Admin -> Experiments -> Agent Chat)"
fi
ok "chat model configs"

# ── 3. Model pins for the four auxiliary lanes ──────────────────────────────
# general/explore name the subagent types; compaction/title_generation name
# the helper calls. A pin may only aim at a config whose alias the health gate
# let through: the pre-gate rule was "agent if it exists, else chat", and that
# is how a dark Arc lane ended up owning compaction and title_generation, which
# costs every conversation its titles and kills the run at the compaction
# threshold. A lane the admin pinned to one of the stack's healthy configs is
# left alone, and so is a pin aimed at a config this script never created.

# The roster loop writes these six id globals through printf -v, which ShellCheck
# cannot follow, so it reads every one of them below as never assigned. The
# suppression is scoped to this function because set -euo pipefail still aborts
# on an unset id rather than letting a lane be pinned to an empty uuid.
# shellcheck disable=SC2154
# @function pick_live_config
# Walk an alias preference list and set PICK_ALIAS and PICK_ID to the first
# alias that has both a registered config and a live alias behind it. The two
# are separate globals on purpose: an earlier shape returned "alias uuid" as one
# string and split it back apart at the call site, and the split silently kept
# the alias on the front of the uuid, so every model-override PUT carried
# "agent 11111111-…" as its model_config_id and the server rejected all four
# lanes. A caller that cannot get the split wrong cannot ship that bug again.
# Globals:
#   PICK_ALIAS, PICK_ID, agent_id, agent_low_id, agent_medium_id,
#   agent_xhigh_id, agent_swarm_id, chat_id, alias_is_live
# Arguments:
#   $1 - space-separated aliases, most preferred first
# Outputs:
#   None
# Returns:
#   0
pick_live_config() {
  local try_alias try_id
  PICK_ALIAS=""
  PICK_ID=""
  # shellcheck disable=SC2086 # $1 is deliberately a word list of aliases
  for try_alias in $1; do
    try_id=""
    case "${try_alias}" in
      agent) try_id="${agent_id}" ;;
      agent-low) try_id="${agent_low_id}" ;;
      agent-medium) try_id="${agent_medium_id}" ;;
      agent-xhigh) try_id="${agent_xhigh_id}" ;;
      # No preference list names the fan-out lane today (the Model pins section
      # says why); the arm is here so one that does resolves like the others.
      agent-swarm) try_id="${agent_swarm_id}" ;;
      chat) try_id="${chat_id}" ;;
    esac
    if [ -n "${try_id}" ] && alias_is_live "${try_alias}"; then
      PICK_ALIAS="${try_alias}"
      PICK_ID="${try_id}"
      return 0
    fi
  done
  return 0
}

# @function stack_config_ids
# Print every model-config uuid this script knows about, one per line.
# Globals:
#   agent_id, agent_low_id, agent_medium_id, agent_xhigh_id, agent_swarm_id,
#   chat_id
# Arguments:
#   None
# Outputs:
#   Zero or more uuids
# Returns:
#   0
stack_config_ids() {
  local candidate
  for candidate in "${agent_id}" "${agent_low_id}" "${agent_medium_id}" \
    "${agent_xhigh_id}" "${agent_swarm_id}" "${chat_id}"; do
    if [ -n "${candidate}" ]; then
      printf '%s\n' "${candidate}"
    fi
  done
}

# @function dead_config_ids
# Print the model-config uuids whose alias the health gate ruled out, so
# pin_lane can notice a lane aimed at one and move it. Without this a bad pin
# was permanent: the old check kept any pin it could see, so a re-run after the
# Arc weights came back still left compaction on a model that could not answer.
# Globals:
#   agent_id, agent_low_id, agent_medium_id, agent_xhigh_id, agent_swarm_id,
#   chat_id, alias_is_live
# Arguments:
#   None
# Outputs:
#   Zero or more uuids
# Returns:
#   0
dead_config_ids() {
  local pair alias id
  for pair in "agent:${agent_id}" "agent-low:${agent_low_id}" \
    "agent-medium:${agent_medium_id}" "agent-xhigh:${agent_xhigh_id}" \
    "agent-swarm:${agent_swarm_id}" "chat:${chat_id}"; do
    alias="${pair%%:*}"
    id="${pair#*:}"
    if [ -n "${id}" ] && ! alias_is_live "${alias}"; then
      printf '%s\n' "${id}"
    fi
  done
}

# @function pin_lane
# PUT a model-config pin on one auxiliary lane when that lane is unset, or when
# it is pinned to one of this script's configs whose alias has since gone
# unhealthy. Counts every outcome into LANES_PINNED / LANES_UNPINNED so the
# closing summary can say how many of the four lanes actually carry a pin —
# the header's whole reason for existing is that this script once printed
# "ok: model pins" over a run that had pinned nothing.
# Globals:
#   api_read, api_write, log, warn, note, die, stack_config_ids, dead_config_ids,
#   LANES_PINNED, LANES_UNPINNED, UUID_RE
# Arguments:
#   $1 - lane; $2 - label for the log; $3 - model-config uuid
# Outputs:
#   One log line describing what happened
# Returns:
#   0 when pinned, skipped, or left alone; exits 1 when the PUT fails
pin_lane() {
  # $1 = lane, $2 = model label (for the log line), $3 = model-config uuid.
  local lane="$1" label="$2" target="$3" current pinned_id dead ours
  if [ -z "${target}" ]; then
    warn "lane ${lane}: left unpinned — no live model config was available to pin it to, so this lane falls back to whatever Coder picks (title generation and compaction are the lanes that fail first)"
    LANES_UNPINNED=$((LANES_UNPINNED + 1))
    return 0
  fi
  # A model_config_id that is not a bare uuid is a caller bug, not a server
  # state: the PUT would come back 400 with a message that names neither the
  # lane nor the field. Refuse locally, with the offending value.
  if ! printf '%s' "${target}" | grep -qxE -- "${UUID_RE}"; then
    die "lane ${lane} was handed model_config_id '${target}', which is not a uuid — this is a bug in scripts/coder-agents.sh, not a server problem"
  fi
  if ! current="$(api_read "/api/experimental/chats/config/model-override/${lane}")"; then
    warn "lane ${lane}: the current pin could not be read, so it was left alone rather than overwritten — confirm it in Admin -> Experiments -> Agent Chat"
    LANES_UNPINNED=$((LANES_UNPINNED + 1))
    return 0
  fi
  # The old test was grep for the literal "model_config_id":"" — an unset lane
  # answered any other way (field absent, null) read as pinned and was never
  # written. Extract the value and treat empty as unset.
  pinned_id="$(printf '%s' "${current}" |
    grep -o '"model_config_id":"[^"]*"' | head -1 |
    sed -e 's/^"model_config_id":"//' -e 's/"$//')"
  if [ -z "${pinned_id}" ]; then
    log "lane ${lane}: unset, pinning"
  else
    dead="$(dead_config_ids)"
    ours="$(stack_config_ids)"
    if [ -n "${dead}" ] && printf '%s\n' "${dead}" | grep -qxF -- "${pinned_id}"; then
      warn "lane ${lane}: was pinned to a model config whose alias LiteLLM reports unhealthy — re-pinning it to ${label}"
    elif [ -n "${ours}" ] && printf '%s\n' "${ours}" | grep -qxF -- "${pinned_id}"; then
      log "lane ${lane}: already pinned to a healthy stack model config, leaving the admin's choice in place"
      LANES_PINNED=$((LANES_PINNED + 1))
      return 0
    else
      note "lane ${lane}: already pinned to a model config this script did not create, leaving the admin's choice in place"
      LANES_PINNED=$((LANES_PINNED + 1))
      return 0
    fi
  fi
  if api_write PUT "/api/experimental/chats/config/model-override/${lane}" \
    "{\"model_config_id\":\"${target}\"}" >/dev/null; then
    log "lane ${lane}: pinned to model config ${label}"
    LANES_PINNED=$((LANES_PINNED + 1))
  else
    die "lane ${lane} could not be pinned to ${label}"
  fi
}

# Neither preference list names `agent-swarm`, for the same kind of reason that
# keeps `coder` and `coder-fast` out of the picker (header, step 2): a pin is a
# standing choice and the control-plane chat agent is one conversation, so the
# fleet spread buys this lane nothing. It would only move that single
# conversation off the box its Spark lane is pinned to, and it fans out nothing
# the way a swarm of subagents does. The parallel requests that do want the
# spread are Grok's subagents, and they reach the alias through
# [subagents.models] in the grok-config twins, not through these four pins.
pick_live_config "agent chat"
primary="${PICK_ID}"
primary_alias="${PICK_ALIAS}"
pick_live_config "chat agent"
secondary="${PICK_ID}"
secondary_alias="${PICK_ALIAS}"
if [ -z "${primary}" ]; then
  # Neither a pre-existing config nor a fresh create survived the reread
  # (e.g. a server that restarted mid-run), or every candidate alias was
  # unhealthy. Stop loudly instead of leaving the model pins without a target.
  die "no chat model config could be registered or found; Agents chat needs one — check the LiteLLM aliases against ${PROVIDER_URL}/v1/models"
fi
primary_label="${primary_alias} (live tool-capable alias)"
secondary_label="${secondary_alias} (live alias for the helper calls)"
if [ "${ALIASES_PROBED}" = "1" ] && [ "${secondary_alias}" != "chat" ]; then
  note "compaction and title_generation go to ${secondary_label}: LiteLLM reports no healthy deployment behind the Arc chat alias"
fi
section "Model pins"
phase "pin the four auxiliary lanes"
LANES_PINNED=0
LANES_UNPINNED=0
pin_lane general "${primary_label}" "${primary}"
pin_lane explore "${primary_label}" "${primary}"
pin_lane compaction "${secondary_label}" "${secondary}"
pin_lane title_generation "${secondary_label}" "${secondary}"
if [ "${LANES_UNPINNED}" -gt 0 ]; then
  warn "model pins: ${LANES_PINNED} of 4 auxiliary lanes carry a pin and ${LANES_UNPINNED} do not — a lane with no pin falls back to Coder's own pick, which is how chats lose their titles and stop at the compaction threshold"
else
  ok "model pins (${LANES_PINNED} of 4 lanes carry a pin)"
fi

# ── 4. Deployment system prompt ─────────────────────────────────────────────
# Exact-match compare (server sanitizes, our text is plain printable ASCII).
want_prompt='Coder Agents on this stack run against locally served models over the LAN (LiteLLM to Spark TensorFold or Arc IPEX-LLM). Keep tool use deliberate; local GPUs are a shared budget.
For multi-file or whole-module work, delegate to the Grok Build CLI (binary `grok`, also on PATH as `agent`) via a background process using the grok-build-delegation skill, then review its diff and run the project tests yourself; answer small asks directly without delegating.
Never echo, quote, or write into files the values of $LITELLM_API_KEY, $GH_TOKEN, or $GITHUB_TOKEN found inside a workspace.'

section "System prompt"
phase "read the deployment system prompt"
current_prompt="$(api_read "/api/experimental/chats/config/system-prompt")" ||
  die "could not read the deployment system prompt"
if printf '%s' "${current_prompt}" | grep -qF 'grok-build-delegation skill, then review its diff'; then
  log "system prompt: already carries the stack addendum (left untouched)"
else
  log "appending the stack addendum to the deployment system prompt"
  escaped_prompt="$(json_escape "${want_prompt}")"
  if ! api_write PUT "/api/experimental/chats/config/system-prompt" \
    "{\"system_prompt\":\"${escaped_prompt}\",\"include_default_system_prompt\":true}" >/dev/null; then
    die "the system prompt could not be written — re-run, or paste the same text in the UI (Admin -> Experiments -> Agent Chat)"
  fi
fi
ok "system prompt"

# ── Wrap-up ────────────────────────────────────────────────────────────────
# Disarm before the delete so the delete runs once, deliberately.
trap - EXIT
psql_sql "${cleanup_sql}" >/dev/null 2>&1 ||
  note "the token '${TOKEN_NAME}' could not be deleted from ${DB_NAME}.api_keys — remove it with: docker exec ${DB_CONTAINER} psql -U ${DB_USER} -d ${DB_NAME} -c \"delete from api_keys where token_name = '${TOKEN_NAME}';\""

log "Coder Agents wiring complete: provider ${PROVIDER_NAME}, model configs (agent default + thinking aliases + chat fallback), four model pins, system prompt."
log "Spot-check in the UI: start an Agents chat, pick a workspace, and ask it to list files — a tool call in the reply means the loop is live."
summary "start an Agents chat and ask it to list files"
