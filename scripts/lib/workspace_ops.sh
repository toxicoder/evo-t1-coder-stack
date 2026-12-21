# shellcheck shell=bash
#
# ## workspace_ops.sh - the workspace-ops verb implementations (sourced; never executed)
#
# scripts/workspace-ops.sh parses the command line and dispatches; every verb body
# lives here so the seams stay unit-testable in isolation, the same split
# scripts/lib/template-push.sh makes for the push. A verb mints a short-lived
# session token straight from Coder's database, drives the coder CLI inside the
# coder container through scripts/lib/coder_api.sh (psql_sql, coder_exec), and
# deletes the token row on the way out. No static token is read from the
# environment, a file, or this tree, and no HTTP client is added: the mint and
# every state verb reuse the docker seams the rest of the stack already uses.
#
# The mint copies scripts/push-template.sh:433-528 exactly - an openssl rand key
# pair, a hashed api_keys row scoped coder:all with a minutes-long life, the row
# deleted on EXIT - with the identity resolution at :480-484 and AS_USER (the CLI's
# --as) overriding it. create drives the coder CLI the way scripts/new-workspace.sh
# does inside the coder container.
#
# Invariants:
#   - Sourcing this file changes no shell options and no cwd. The functions run
#     with the CALLER's options: under `set -e -o pipefail` a failed psql or a
#     non-zero coder exit surfaces to the caller, which is what the entry script
#     counts and reports.
#   - Every terminal failure is recorded with fail_item (common.sh) so the entry
#     script's closing summary line reflects it; a helper that runs inside a
#     command substitution never counts, so the verbs do.
#
# Usage (from scripts/workspace-ops.sh, after `set -euo pipefail`):
#   # shellcheck source=lib/workspace_ops.sh disable=SC1091
#   source "scripts/lib/workspace_ops.sh"

if ! declare -f log >/dev/null 2>&1; then
  # shellcheck source=lib/common.sh disable=SC1091
  source "${BASH_SOURCE[0]%/*}/common.sh"
fi
if ! declare -f coder_exec >/dev/null 2>&1; then
  # shellcheck source=lib/coder_api.sh disable=SC1091
  source "${BASH_SOURCE[0]%/*}/coder_api.sh"
fi

# --- Knobs -----------------------------------------------------------------

# TOKEN_NAME names this CLI's minted api_keys rows. It is distinct from every other
# CLI's (stack-template-push, stack-coder-agents) and unique per run ($$), so a
# concurrent run's pre-clean cannot delete a live token this run still needs.
TOKEN_NAME="stack-workspace-ops-$$"
# The coder container's own API endpoint; coder_exec dials it inside the container.
CONTAINER_API_URL="${CODER_CONTAINER_API_URL:-http://127.0.0.1:3000}"
# The minted token's lifetime in minutes. Bound tightly: the token is root-equivalent
# while it lives, it only has to outlast one verb, and a deleted row is inert.
TOKEN_MINUTES="${WORKSPACE_OPS_TOKEN_MINUTES:-10}"
case "${TOKEN_MINUTES}" in
  '' | *[!0-9]*) TOKEN_MINUTES=10 ;;
esac
# VERIFY_TIMEOUT is the cap coder_api.sh's coder_exec puts in front of every coder
# CLI call. stop waits for its build to finish, so the cap is longer than the push's.
# shellcheck disable=SC2034 # read inside coder_exec (scripts/lib/coder_api.sh), not here
VERIFY_TIMEOUT="${WORKSPACE_OPS_TIMEOUT:-300}"
# AS_USER is the --as username the CLI parsed; DRY_RUN is the --dry-run flag. The
# CLI sets both before dispatching; the defaults keep this file sourceable on its own.
AS_USER="${AS_USER:-}"
DRY_RUN="${DRY_RUN:-0}"
# WORKSPACE_OPS_ROWS holds the parsed "name<TAB>owner<TAB>template<TAB>status
# <TAB>outdated" rows for the verb that just fetched them.
WORKSPACE_OPS_ROWS=""

# @function workspace_ops_cleanup_token
# Delete this run's minted api_keys row. A database error is ignored: the row is
# minutes-lived and expires on its own, and the run-unique name means no later
# run's pre-clean would match it anyway, so a failed delete must not mask the
# verb's own verdict.
# Globals:
#   TOKEN_NAME, psql_sql
# Arguments:
#   None
# Outputs:
#   None
# Returns:
#   0
workspace_ops_cleanup_token() {
  psql_sql "delete from api_keys where token_name = '${TOKEN_NAME}';" >/dev/null 2>&1 || true
}

# @function workspace_ops_mint_token
# Mint a short-lived session token straight from Coder's database, the same trust
# model as `coder reset-password`: the server hashes the secret with plain SHA-256
# and stores only the hash, so this inserts a row whose secret only this run holds.
# Copies scripts/push-template.sh:433-528 - openssl rand key pair, a hashed api_keys
# row scoped coder:all with a minutes-long life, the row deleted on EXIT - with the
# identity resolution at :480-484 and AS_USER overriding it. Sets session_token
# ("<id>-<secret>") and the EXIT/INT/HUP traps that delete the row.
# Globals:
#   TOKEN_NAME, TOKEN_MINUTES, AS_USER, DB_SERVICE, DB_NAME, fail_item, psql_sql, psql_query
# Arguments:
#   None
# Outputs:
#   session_token on success; "error: ..." on stderr otherwise
# Returns:
#   0 on success; 1 when no token could be minted
workspace_ops_mint_token() {
  local key_id key_secret key_hash admin_where insert_sql inserted insert_rc cleanup_out

  command -v openssl >/dev/null 2>&1 || {
    fail_item "openssl is not on PATH, so no session token can be generated"
    return 1
  }

  key_id="$(openssl rand -hex 5)"
  key_secret="$(openssl rand -hex 11)"
  # Matches what coderd/apikey.Generate produces: a 10-char id and a 22-char secret
  # joined as "<id>-<secret>". openssl computes the digest rather than sha256sum,
  # which the macOS hosts bootstrap.sh supports do not ship.
  key_hash="$(printf '%s' "${key_secret}" | openssl dgst -sha256 -r 2>/dev/null |
    cut -c1-64)"
  if [ "${#key_hash}" != "64" ]; then
    fail_item "could not compute a sha256 digest with openssl - this build lacks the dgst command"
    return 1
  fi

  # A token left behind by a killed run (the trap cannot fire on SIGKILL) persists
  # until it expires: the run-unique name means no later run's pre-clean matches it,
  # and the unique (user_id, token_name) index cannot collide across runs because
  # the names differ. The delete below clears only rows carrying this PID's name.
  cleanup_sql="delete from api_keys where token_name = '${TOKEN_NAME}';"
  if ! cleanup_out="$(psql_sql "${cleanup_sql}")"; then
    fail_item "could not clean up in ${DB_SERVICE}: $(first_line "${cleanup_out}")"
    return 1
  fi

  # Identity: AS_USER wins, otherwise a site owner with a template-admin fallback,
  # most recently seen winning the tie; deleted, dormant and service-account rows are
  # excluded (scripts/push-template.sh:480-484).
  admin_where="(rbac_roles && '{owner,template-admin}'::text[])"
  if [ -n "${AS_USER}" ]; then
    # AS_USER can arrive through the environment, which skips parse_args's check,
    # and it lands in a quoted SQL literal below, so the char class is verified
    # here too (the guard scripts/push-template.sh:289-290 makes).
    case "${AS_USER}" in
      '' | *[!A-Za-z0-9._@-]*)
        fail_item "AS_USER wants a Coder username (letters, digits, '.', '_', '@', '-'), got '${AS_USER}'"
        return 1
        ;;
    esac
    admin_where="username = '${AS_USER}'"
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

  # Set the traps before inserting, so the cleanup has something to delete no matter
  # what happens next. TERM reaches EXIT on its own; INT does not, so Ctrl-C gets an
  # explicit handler. SIGKILL is the one case nothing cleans up, which is why the
  # lifetime is minutes and why the delete above runs before minting.
  trap 'workspace_ops_cleanup_token' EXIT
  trap 'trap - EXIT; workspace_ops_cleanup_token; exit 130' INT HUP

  # RETURNING id proves the insert landed: the same statement matched against zero
  # users prints nothing, so an empty result is the "nobody has registered yet" state.
  insert_rc=0
  inserted="$(psql_query "${insert_sql}")" || insert_rc=$?
  case "${inserted}:${insert_rc}" in
    "${key_id}:0") ;;
    ':0')
      if [ -n "${AS_USER}" ]; then
        fail_item "${AS_USER} is not an active human Coder account, so no session token could be minted"
      else
        fail_item "no active Coder account with the site owner role - register the first account in Coder, then re-run"
      fi
      return 1
      ;;
    *)
      fail_item "could not mint a session token in ${DB_NAME}.api_keys (exit ${insert_rc}) - pass --as <username>"
      return 1
      ;;
  esac

  # shellcheck disable=SC2034 # seam knob: coder_exec (scripts/lib/coder_api.sh) reads it
  session_token="${key_id}-${key_secret}"
  return 0
}

# @function workspace_ops_daemon_check
# Say whether the Docker daemon answers at all, and whether this shell is looking at
# the stack's daemon or a workspace's own DinD sidecar. Inside a Coder workspace
# container DOCKER_HOST points at that sidecar, so an empty answer there is normal
# and not an outage; saying so is the difference between a hand-off and a false alarm.
# Globals:
#   DOCKER_BIN, PROBE_TIMEOUT, fail_item
# Arguments:
#   None
# Outputs:
#   One explanatory line when the box is a workspace or the daemon is silent
# Returns:
#   0 when the daemon answered; 5 when it did not
workspace_ops_daemon_check() {
  if [ -n "${CODER_WORKSPACE_ID:-}" ] || [ -n "${EVO_T1_DEVCONTAINER:-}" ]; then
    note "this shell is inside a workspace/dev container, so docker addresses that container's own DinD sidecar, not the stack daemon; run this on the stack host or in the Hermes container"
  fi
  # shellcheck disable=SC2086 # DOCKER_BIN may legitimately hold "sudo docker"
  if stack_timeout "${PROBE_TIMEOUT}" ${DOCKER_BIN} version >/dev/null 2>&1; then
    return 0
  fi
  fail_item "the Docker daemon does not answer (is ${DOCKER_BIN} usable here? whole-stack commands belong in a host shell)"
  return 5
}

# @function workspace_ops_resolve_containers
# Find the coder and db containers across every compose project the daemon holds, by
# the com.docker.compose.service label (scripts/lib/coder_api.sh's stack_ps and
# stack_container), and set CODER_CONTAINER and DB_CONTAINER for coder_exec and
# psql_sql. Project scoping is deliberately absent: a compose call resolves a project
# from the cwd, and under `bazelisk run` that cwd is a runfiles copy.
# Globals:
#   DB_SERVICE, CODER_SERVICE, stack_ps, stack_container, fail_item, first_line
# Arguments:
#   None
# Outputs:
#   CODER_CONTAINER and DB_CONTAINER on success; "error: ..." on stderr otherwise
# Returns:
#   0 when both are running; 5 when the daemon cannot be queried; 1 when a service
#   is not running
workspace_ops_resolve_containers() {
  local running
  if ! running="$(stack_ps)"; then
    fail_item "could not query the stack ($(first_line "${running}")) - this CLI needs docker access; run it with sudo, or add your user to the docker group"
    return 5
  fi
  CODER_CONTAINER="$(stack_container "${running}" "${CODER_SERVICE}")"
  DB_CONTAINER="$(stack_container "${running}" "${DB_SERVICE}")"
  if [ -z "${CODER_CONTAINER}" ]; then
    fail_item "the ${CODER_SERVICE} service is not running (start the stack with: bazelisk run //scripts:prod-stack -- up)"
    return 1
  fi
  if [ -z "${DB_CONTAINER}" ]; then
    fail_item "the ${DB_SERVICE} service is not running, so no session token can be minted (start the stack with: bazelisk run //scripts:prod-stack -- up)"
    return 1
  fi
  return 0
}

# @function workspace_ops_fetch_rows
# Fill WORKSPACE_OPS_ROWS with one "name<TAB>owner<TAB>template<TAB>status<TAB>
# outdated" line per workspace the minted identity can see, by running
# `coder list --output json` inside the coder container and parsing the document with
# python3 (the repo's sanctioned JSON reader; there is no jq). Each object is the
# embedded codersdk.Workspace, so status is latest_build.status and outdated is the
# workspace's own boolean.
# Globals:
#   session_token, coder_exec, has_tool, fail_item, WORKSPACE_OPS_ROWS
# Arguments:
#   None
# Outputs:
#   WORKSPACE_OPS_ROWS set on success; "error: ..." on stderr otherwise
# Returns:
#   0 when the call answered (zero rows is a state); 1 when it could not be read
workspace_ops_fetch_rows() {
  local out rc=0 parse_rc=0
  WORKSPACE_OPS_ROWS=""
  has_tool python3 || {
    fail_item "python3 is not on PATH, so the workspace list cannot be parsed"
    return 1
  }
  out="$(coder_exec list --output json)" || rc=$?
  if [ "${rc}" != "0" ]; then
    fail_item "coder list failed (exit ${rc}) - the minted token may belong to another deployment"
    return 1
  fi
  if [ -z "${out}" ]; then
    return 0
  fi
  WORKSPACE_OPS_ROWS="$(
    python3 - "${out}" <<'PY'
import json
import sys

raw = sys.argv[1]
try:
    data = json.loads(raw)
except ValueError:
    sys.exit(1)
if not isinstance(data, list):
    sys.exit(1)


def fold(value):
    return str(value).replace("\t", " ").replace("\n", " ").replace("\r", " ")


for ws in data:
    if not isinstance(ws, dict):
        continue
    build = ws.get("latest_build")
    status = "unknown"
    if isinstance(build, dict) and build.get("status"):
        status = str(build["status"]).lower()
    outdated = "true" if ws.get("outdated") else "false"
    sys.stdout.write(
        "\t".join(
            [
                fold(ws.get("name", "")),
                fold(ws.get("owner_name", "")),
                fold(ws.get("template_name", "")),
                status,
                outdated,
            ]
        )
        + "\n"
    )
PY
  )" || parse_rc=$?
  if [ "${parse_rc}" != "0" ]; then
    fail_item "could not parse the workspace list that coder returned"
    return 1
  fi
  return 0
}

# @function workspace_ops_json_string
# Render one value as a JSON string literal, ready to paste after a colon: a tab,
# newline or carriage return becomes a space so a strict parser never meets a raw
# control byte, then common.sh's json_escape quotes and clips it.
# Globals:
#   json_escape
# Arguments:
#   $1 - the raw value
# Outputs:
#   The quoted, escaped value on stdout
# Returns:
#   0
workspace_ops_json_string() {
  local folded
  folded="$(printf '%s' "${1:-}" | tr '\t\n\r' '   ')"
  printf '"%s"' "$(json_escape "${folded}")"
}

# @function workspace_ops_row_json
# Render one "name<TAB>owner<TAB>template<TAB>status<TAB>outdated" row as a JSON
# object, printing the braces and no trailing newline so a caller can comma-separate
# several into an array. urls is always an empty list: a workspace's access URL is
# composed by scripts/lib/domain.sh from the host .env, which this CLI does not read.
# Globals:
#   workspace_ops_json_string
# Arguments:
#   $1 - one tab-separated row
# Outputs:
#   The JSON object on stdout, no trailing newline
# Returns:
#   0
workspace_ops_row_json() {
  local line="${1:-}" name owner template status outdated
  IFS=$'\t' read -r name owner template status outdated <<<"${line}"
  case "${outdated}" in
    true | false) ;;
    *) outdated="false" ;;
  esac
  printf '{"name":%s,"owner":%s,"template":%s,"status":%s,"outdated":%s,"urls":[]}' \
    "$(workspace_ops_json_string "${name}")" \
    "$(workspace_ops_json_string "${owner}")" \
    "$(workspace_ops_json_string "${template}")" \
    "$(workspace_ops_json_string "${status}")" \
    "${outdated}"
}

# @function workspace_ops_find_row
# Print the row whose workspace name equals $1, or whose owner/name pair equals it
# when $1 carries a slash, so `show coder/myrepo` and `show myrepo` both resolve.
# Matching is whole-field and case-sensitive: a workspace named "api" cannot be
# answered by "api-2".
# Globals:
#   WORKSPACE_OPS_ROWS
# Arguments:
#   $1 - workspace name, or owner/name
# Outputs:
#   The matching tab-separated row on stdout
# Returns:
#   0 when one matched; 1 when no row did
workspace_ops_find_row() {
  local want="${1:-}" want_name="${1:-}" want_owner="" line name owner
  case "${want}" in
    */*)
      want_owner="${want%%/*}"
      want_name="${want##*/}"
      ;;
  esac
  while IFS= read -r line; do
    [ -n "${line}" ] || continue
    IFS=$'\t' read -r name owner _template _status _outdated <<<"${line}"
    if [ -n "${want_owner}" ]; then
      if [ "${owner}" = "${want_owner}" ] && [ "${name}" = "${want_name}" ]; then
        printf '%s\n' "${line}"
        return 0
      fi
    elif [ "${name}" = "${want_name}" ]; then
      printf '%s\n' "${line}"
      return 0
    fi
  done <<<"${WORKSPACE_OPS_ROWS}"
  return 1
}

# @function workspace_ops_coder_run
# Run the coder CLI inside the coder container for a mutating verb. Under --json the
# CLI's own progress goes to stderr so stdout stays a bare document; otherwise it
# streams to the terminal the way the operator expects.
# Globals:
#   JSON_MODE, coder_exec
# Arguments:
#   $@ - coder arguments
# Outputs:
#   The CLI's output on stdout, or on stderr under --json
# Returns:
#   The CLI's status
workspace_ops_coder_run() {
  if [ -n "${JSON_MODE:-}" ]; then
    coder_exec "$@" >&2
  else
    coder_exec "$@"
  fi
}

# @function workspace_ops_verb_list
# Print every workspace the minted identity can see, with its owner, template, status
# and whether its template is outdated. Under --json this is a JSON array; the prose
# stays on stderr so stdout is a bare document.
# Globals:
#   JSON_MODE, WORKSPACE_OPS_ROWS, ok, fail_item
# Arguments:
#   None
# Outputs:
#   The report on stdout (or stderr under --json), a JSON array under --json
# Returns:
#   0 on success (zero workspaces is a state); 1 when the list could not be read
workspace_ops_verb_list() {
  local line name owner template status outdated suffix first=1
  section "Workspaces"
  workspace_ops_daemon_check || return $?
  workspace_ops_resolve_containers || return $?
  workspace_ops_mint_token || return 1
  phase "read the workspace list"
  workspace_ops_fetch_rows || return 1
  if [ -n "${JSON_MODE:-}" ]; then
    printf '['
    while IFS= read -r line; do
      [ -n "${line}" ] || continue
      if [ "${first}" = 1 ]; then
        first=0
      else
        printf ','
      fi
      workspace_ops_row_json "${line}"
    done <<<"${WORKSPACE_OPS_ROWS}"
    printf ']\n'
    ok "workspace list"
    return 0
  fi
  if [ -z "${WORKSPACE_OPS_ROWS}" ]; then
    note "no workspaces are visible to the minted identity"
    note "create one with: create <name>"
    ok "0 workspaces"
    return 0
  fi
  while IFS= read -r line; do
    [ -n "${line}" ] || continue
    IFS=$'\t' read -r name owner template status outdated <<<"${line}"
    suffix=""
    if [ "${outdated}" = "true" ]; then
      suffix="  (outdated)"
    fi
    log "${name}  [${owner}]  ${template}  ${status}${suffix}"
  done <<<"${WORKSPACE_OPS_ROWS}"
  note "the access URL for a workspace lives in the host .env, which this CLI does not read"
  ok "workspace list"
  return 0
}

# @function workspace_ops_verb_show
# Print one workspace's owner, template, status and whether it is outdated, so the
# operator can read a single workspace without opening the editor. Under --json this
# is one JSON object; the prose stays on stderr.
# Globals:
#   JSON_MODE, ok, fail_item
# Arguments:
#   $1 - workspace name, or owner/name
# Outputs:
#   The report on stdout (or stderr under --json), one JSON object under --json
# Returns:
#   0 on success; 1 when the workspace is missing; 2 on a missing argument
workspace_ops_verb_show() {
  local want="${1:-}" row name owner template status outdated
  [ -n "${want}" ] || {
    fail_item "show needs a workspace name"
    return 2
  }
  section "Workspace ${want}"
  workspace_ops_daemon_check || return $?
  workspace_ops_resolve_containers || return $?
  workspace_ops_mint_token || return 1
  phase "read the workspace list"
  workspace_ops_fetch_rows || return 1
  if ! row="$(workspace_ops_find_row "${want}")"; then
    fail_item "no workspace named '${want}' is visible to the minted identity"
    note "run 'list' for what is visible"
    return 1
  fi
  IFS=$'\t' read -r name owner template status outdated <<<"${row}"
  if [ -n "${JSON_MODE:-}" ]; then
    workspace_ops_row_json "${row}"
    printf '\n'
    ok "show ${want}"
    return 0
  fi
  log "name:     ${name}"
  log "owner:    ${owner}"
  log "template: ${template}"
  log "status:   ${status}"
  log "outdated: ${outdated}"
  log "urls:     (the access URL lives in the host .env, which this CLI does not read)"
  ok "show ${want}"
  return 0
}

# @function workspace_ops_verb_create
# Create a workspace from a template, driving `coder create` inside the coder container
# the way scripts/new-workspace.sh does: --parameter per --param, --use-parameter-defaults,
# --yes and --no-wait so the build runs in the background. The name is validated the way
# new-workspace.sh validates it (a letter first, at most 40 characters, letters, digits
# and '-' only). Under --dry-run the mint shape and the exact command are printed and
# nothing runs.
# Globals:
#   TOKEN_NAME, TOKEN_MINUTES, AS_USER, DRY_RUN, JSON_MODE, ok, fail_item
# Arguments:
#   $@ - [--template T] [--param k=v]... NAME
# Outputs:
#   The create output on stdout (or stderr under --json), one JSON object under --json
# Returns:
#   0 on success; 1 when the create failed; 2 on a bad argument
workspace_ops_verb_create() {
  local template="workspace" name="" arg key
  local -a params=()
  local create_line params_display rc=0
  while [ "$#" -gt 0 ]; do
    arg="$1"
    case "${arg}" in
      --template)
        [ "$#" -ge 2 ] || {
          fail_item "--template needs a template name"
          return 2
        }
        template="$2"
        shift
        ;;
      --param)
        [ "$#" -ge 2 ] || {
          fail_item "--param needs k=v"
          return 2
        }
        case "$2" in
          *=*)
            key="${2%%=*}"
            case "${key}" in
              '' | *[!A-Za-z0-9_.-]*)
                fail_item "--param key must be letters, digits, '_', '.' or '-': '$2'"
                return 2
                ;;
            esac
            ;;
          *)
            fail_item "--param wants k=v, got '$2'"
            return 2
            ;;
        esac
        params+=(--parameter "$2")
        shift
        ;;
      -*)
        fail_item "create does not take '${arg}'"
        return 2
        ;;
      *)
        if [ -n "${name}" ]; then
          fail_item "create takes one workspace name, got '${name}' and '${arg}'"
          return 2
        fi
        name="${arg}"
        ;;
    esac
    shift
  done
  [ -n "${name}" ] || {
    fail_item "create needs a workspace name"
    return 2
  }
  case "${name}" in
    [A-Za-z]*) ;;
    *)
      fail_item "workspace name '${name}' must start with a letter (Coder wants letters, digits and hyphens)"
      return 2
      ;;
  esac
  if [ "${#name}" -gt 40 ]; then
    fail_item "workspace name '${name}' is ${#name} characters; keep it to 40"
    return 2
  fi
  if printf '%s' "${name}" | grep -qE '[^A-Za-z0-9-]'; then
    fail_item "workspace name '${name}' carries a character outside letters, digits and '-'"
    return 2
  fi

  section "Create ${name}"
  workspace_ops_daemon_check || return $?
  workspace_ops_resolve_containers || return $?

  create_line="coder create -t ${template}"
  if [ "${#params[@]}" -gt 0 ]; then
    params_display="${params[*]}"
    create_line="${create_line} ${params_display}"
  fi
  create_line="${create_line} --use-parameter-defaults --yes --no-wait ${name}"
  if [ "${DRY_RUN}" = 1 ]; then
    log "dry run: would mint a ${TOKEN_NAME} session token (${TOKEN_MINUTES} min, identity ${AS_USER:-<site owner>}) and run:"
    log "  ${create_line}"
    ok "dry run: nothing created"
    return 0
  fi

  workspace_ops_mint_token || return 1
  phase "create workspace ${name} on template ${template} (build runs in the background)"
  # shellcheck disable=SC2068 # params is expanded as separate argv words on purpose
  workspace_ops_coder_run create -t "${template}" ${params[@]+"${params[@]}"} --use-parameter-defaults --yes --no-wait "${name}" || rc=$?
  if [ "${rc}" != 0 ]; then
    fail_item "coder create failed (exit ${rc})"
    return 1
  fi
  if [ -n "${JSON_MODE:-}" ]; then
    printf '{"verb":"create","name":%s,"ok":true}\n' "$(workspace_ops_json_string "${name}")"
  fi
  ok "created ${name}"
  return 0
}

# @function workspace_ops_verb_start
# Start a stopped workspace with `coder start <ws> --yes --no-wait` inside the coder
# container, so the build runs in the background. Under --dry-run the mint shape and the
# exact command are printed and nothing runs.
# Globals:
#   TOKEN_NAME, TOKEN_MINUTES, AS_USER, DRY_RUN, JSON_MODE, ok, fail_item
# Arguments:
#   $1 - workspace name
# Outputs:
#   The start output on stdout (or stderr under --json), one JSON object under --json
# Returns:
#   0 on success; 1 when the start failed; 2 on a missing argument
workspace_ops_verb_start() {
  local ws="${1:-}" rc=0
  [ -n "${ws}" ] || {
    fail_item "start needs a workspace name"
    return 2
  }
  section "Start ${ws}"
  workspace_ops_daemon_check || return $?
  workspace_ops_resolve_containers || return $?
  if [ "${DRY_RUN}" = 1 ]; then
    log "dry run: would mint a ${TOKEN_NAME} session token (${TOKEN_MINUTES} min, identity ${AS_USER:-<site owner>}) and run:"
    log "  coder start ${ws} --yes --no-wait"
    ok "dry run: nothing started"
    return 0
  fi
  workspace_ops_mint_token || return 1
  phase "start ${ws}"
  workspace_ops_coder_run start "${ws}" --yes --no-wait || rc=$?
  if [ "${rc}" != 0 ]; then
    fail_item "coder start failed (exit ${rc})"
    return 1
  fi
  if [ -n "${JSON_MODE:-}" ]; then
    printf '{"verb":"start","name":%s,"ok":true}\n' "$(workspace_ops_json_string "${ws}")"
  fi
  ok "started ${ws}"
  return 0
}

# @function workspace_ops_verb_stop
# Stop a running workspace with `coder stop <ws> --yes` inside the coder container. The
# coder CLI always waits for the build to finish, so this verb blocks until the workspace
# is stopped. Under --dry-run the mint shape and the exact command are printed and nothing
# runs.
# Globals:
#   TOKEN_NAME, TOKEN_MINUTES, AS_USER, DRY_RUN, JSON_MODE, ok, fail_item
# Arguments:
#   $1 - workspace name
# Outputs:
#   The stop output on stdout (or stderr under --json), one JSON object under --json
# Returns:
#   0 on success; 1 when the stop failed; 2 on a missing argument
workspace_ops_verb_stop() {
  local ws="${1:-}" rc=0
  [ -n "${ws}" ] || {
    fail_item "stop needs a workspace name"
    return 2
  }
  section "Stop ${ws}"
  workspace_ops_daemon_check || return $?
  workspace_ops_resolve_containers || return $?
  if [ "${DRY_RUN}" = 1 ]; then
    log "dry run: would mint a ${TOKEN_NAME} session token (${TOKEN_MINUTES} min, identity ${AS_USER:-<site owner>}) and run:"
    log "  coder stop ${ws} --yes"
    ok "dry run: nothing stopped"
    return 0
  fi
  workspace_ops_mint_token || return 1
  phase "stop ${ws} (waits for the build to finish)"
  workspace_ops_coder_run stop "${ws}" --yes || rc=$?
  if [ "${rc}" != 0 ]; then
    fail_item "coder stop failed (exit ${rc})"
    return 1
  fi
  if [ -n "${JSON_MODE:-}" ]; then
    printf '{"verb":"stop","name":%s,"ok":true}\n' "$(workspace_ops_json_string "${ws}")"
  fi
  ok "stopped ${ws}"
  return 0
}

# @function workspace_ops_verb_delete
# Delete a workspace. This is the irreversible tier: without --yes it exits 2 with the
# reason and touches nothing, and with --yes it shows the exact command and the blast
# radius before running `coder delete <ws> --yes` inside the coder container. The minted
# token row is deleted on EXIT either way.
# Globals:
#   TOKEN_NAME, TOKEN_MINUTES, AS_USER, DRY_RUN, JSON_MODE, ok, fail_item
# Arguments:
#   $@ - NAME [--yes|-y]
# Outputs:
#   The delete output on stdout (or stderr under --json), one JSON object under --json
# Returns:
#   0 on success; 1 when the delete failed; 2 when --yes is missing or an argument is bad
workspace_ops_verb_delete() {
  local ws="" arg yes=0 rc=0
  for arg in "$@"; do
    case "${arg}" in
      --yes | -y) yes=1 ;;
      -*)
        fail_item "delete does not take '${arg}'"
        return 2
        ;;
      *)
        if [ -n "${ws}" ]; then
          fail_item "delete takes one workspace name, got '${ws}' and '${arg}'"
          return 2
        fi
        ws="${arg}"
        ;;
    esac
  done
  [ -n "${ws}" ] || {
    fail_item "delete needs a workspace name"
    return 2
  }
  if [ "${yes}" != 1 ]; then
    fail_item "delete needs --yes to confirm: deleting '${ws}' stops it, removes its build history and tears down its container, and cannot be undone"
    return 2
  fi

  section "Delete ${ws}"
  log "this will run:"
  log "  coder delete ${ws} --yes"
  log "blast radius: the workspace '${ws}' is stopped, its build history is removed, and"
  log "  any container it created is torn down. This cannot be undone."
  workspace_ops_daemon_check || return $?
  workspace_ops_resolve_containers || return $?
  if [ "${DRY_RUN}" = 1 ]; then
    log "dry run: would mint a ${TOKEN_NAME} session token (${TOKEN_MINUTES} min, identity ${AS_USER:-<site owner>})"
    ok "dry run: nothing deleted"
    return 0
  fi
  workspace_ops_mint_token || return 1
  phase "delete ${ws}"
  workspace_ops_coder_run delete "${ws}" --yes || rc=$?
  if [ "${rc}" != 0 ]; then
    fail_item "coder delete failed (exit ${rc})"
    return 1
  fi
  if [ -n "${JSON_MODE:-}" ]; then
    printf '{"verb":"delete","name":%s,"ok":true}\n' "$(workspace_ops_json_string "${ws}")"
  fi
  ok "deleted ${ws}"
  return 0
}

# @function workspace_ops_verb_auth_check
# Prove the minted token is accepted by running `coder whoami` inside the coder
# container, and when a workspace is named, that the token can also see it. This is the
# read-only way to answer "does this CLI have working auth" without changing anything.
# Globals:
#   CONTAINER_API_URL, CODER_SERVICE, DB_SERVICE, JSON_MODE, ok, fail_item
# Arguments:
#   $1 - optional workspace name
# Outputs:
#   The whoami output on stdout (or stderr under --json), one JSON object under --json
# Returns:
#   0 when the token is accepted (and the workspace is visible when named); 1 otherwise
workspace_ops_verb_auth_check() {
  local want="${1:-}" whoami_out rc=0 identity row name owner template status outdated ws_json="null"
  section "Auth check"
  workspace_ops_daemon_check || return $?
  workspace_ops_resolve_containers || return $?
  workspace_ops_mint_token || return 1
  phase "verify the minted token with whoami"
  whoami_out="$(coder_exec whoami 2>&1)" || rc=$?
  if [ "${rc}" != 0 ]; then
    fail_item "the minted token was rejected by ${CONTAINER_API_URL}: $(first_line "${whoami_out}")"
    note "check that ${CODER_SERVICE} and ${DB_SERVICE} belong to the same deployment"
    return 1
  fi
  identity="$(printf '%s' "${whoami_out}" | tr '\n\r\t' '   ')"
  if [ -n "${want}" ]; then
    phase "check the token can see ${want}"
    workspace_ops_fetch_rows || return 1
    if ! row="$(workspace_ops_find_row "${want}")"; then
      fail_item "the token is accepted but no workspace named '${want}' is visible to it"
      return 1
    fi
  fi
  if [ -n "${JSON_MODE:-}" ]; then
    if [ -n "${want}" ]; then
      ws_json="$(workspace_ops_row_json "${row}")"
    fi
    printf '{"ok":true,"identity":%s,"workspace":%s}\n' \
      "$(workspace_ops_json_string "${identity}")" "${ws_json}"
    ok "auth-check"
    return 0
  fi
  log "the minted token is accepted; identity:"
  printf '%s\n' "${whoami_out}"
  if [ -n "${want}" ]; then
    IFS=$'\t' read -r name owner template status outdated <<<"${row}"
    log "workspace ${want} is visible: ${owner}/${name} on ${template}, status ${status}"
  fi
  ok "auth-check"
  return 0
}
