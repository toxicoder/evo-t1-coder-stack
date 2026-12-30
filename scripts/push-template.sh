#!/usr/bin/env bash
#
# ## push-template.sh — push the Coder templates and their routing descriptions
#
# Push each template listed in TEMPLATES_DEFAULT into the running Coder server and
# confirm the pushed version became the active one. bootstrap.sh runs this for you,
# with no arguments, so it pushes them all; it is also the standalone loop for
# "I edited the template, make workspaces see it".
#
# Everything Coder-facing runs INSIDE the coder container, against the server's own
# loopback listener. That is deliberate and it is the reason this script replaced a
# host-side `coder login` + `coder templates push`:
#
#   CODER_ACCESS_URL is the address the *browser* uses. In public mode it is a name
#   fronted by the reverse proxy and Authelia, which gates every route — including
#   the CLI's unauthenticated probes. `coder login https://coder-<host>` therefore
#   dies before it can prompt, on the first-user check, with
#     error: Trace=[Failed to check server "https://…" for first user, is the URL
#     correct and is coder accessible from your browser? Error - has initial user: ]
#     unexpected non-JSON response "text/html; charset=utf-8"
#   because Authelia answers that probe with its HTML sign-in page (a 303 to
#   /api/v2/users/initial-user). No amount of host-side logging in fixes that: the
#   CLI must reach the API before it has a credential, and the only URL it will use
#   is the gated one.
#
#   http://127.0.0.1:3000 inside the container is the same API the server serves
#   (CODER_HTTP_ADDRESS in compose), reached without crossing Traefik, Authelia, or
#   the WAN. It also runs the image's own coder binary, so client and server are the
#   same build and no version skew is possible. The host coder CLI is not required,
#   and a stale `coder login` session on the host cannot aim this push at some other
#   deployment.
#
# Credentials come from the stack's own Postgres, the same way `coder reset-password`
# works: the CLI inside the container has no session file, so a short-lived token is
# inserted into api_keys for an admin user, used for every coder call of the run
# (the whoami probe plus, per template, one push, one versions list and one
# description edit), and deleted
# on the way out (including on failure, via the trap). It is minted once per run and
# shared by all pushes in the loop — minting one per template would leave a
# root-equivalent credential alive for as many times as there are templates. The
# token never appears in this script's output.
#
# Template source travels as a tar on stdin (`--directory -`), so nothing is copied
# into the container or its volumes. Each template gets its own tar stream. Coder
# stores a pushed template as a Filestore row referenced from the template version,
# so copying files into coder-home would be invisible to the server; a push is the
# only thing that registers a template.
#
# Contract: push when it can, otherwise exit 0 with a one-line reason. A running
# stack, docker access, and an admin account are three things a fresh clone does not
# have yet, and bootstrap.sh must not show a red error for states that are simply
# not-true-yet. Only a push that was attempted and failed exits non-zero, and a
# template that fails never stops the others: the run reports how many did not
# reach an active version and exits 1 at the end.
#
# Re-runnable: a push replaces the template's active version, so re-running after
# an unchanged checkout just re-activates equivalent Terraform. Nothing here reads
# or writes .env beyond the reads below.
#
# Usage:
#   bazelisk run //scripts:push-template            # every template in TEMPLATES_DEFAULT
#   bazelisk run //scripts:push-template -- devcontainer
#                                             # name filter args, for retrying one
#   SKIP_TEMPLATE_PUSH=1 bazelisk run //scripts:bootstrap   # bootstrap skips this step
# Names are validated against TEMPLATES_DEFAULT before anything touches docker, and
# an unknown one is a user error: it exits non-zero rather than skipping. Push order
# is always TEMPLATES_DEFAULT order, whatever the argument order.
# Overrides (rare; each exists for a stack that renamed something in compose):
#   CODER_CONTAINER_SERVICE=coder    compose service label (com.docker.compose.
#                                    service) of the container holding the server
#   CODER_DB_SERVICE=db              compose service label of the container
#                                    holding Postgres
#   CODER_CONTAINER_API_URL=…        server API URL reachable from inside the
#                                    coder container (default http://127.0.0.1:3000)
#   CODER_PUSH_USER=<username>       user to mint the push token for
#   CODER_PUSH_TOKEN_MINUTES=10      lifetime of the minted token
# The push plumbing (stack_ps, stack_container, psql_sql, psql_query, coder_exec
# and the per-template push / verify / description helpers) lives in
# scripts/lib/coder_api.sh and scripts/lib/template-push.sh, sourced from
# SELF_DIR below. That file honours PROBE_TIMEOUT and
# VERIFY_TIMEOUT, so the assignments further down still win over its defaults.
set -euo pipefail

SELF_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=lib/template-push.sh disable=SC1091
source "${SELF_DIR}/lib/template-push.sh" # sources common.sh + coder_api.sh itself
# dind_image_ref / ensure_dind_image, the DinD arming helpers the Preflight phase
# below reads the pins through. bootstrap.sh is helpers only, so sourcing it here
# runs nothing.
# shellcheck source=lib/bootstrap.sh disable=SC1091
source "${SELF_DIR}/lib/bootstrap.sh"
# No --json mode: an inherited JSON_MODE would send every line to stderr.
unset JSON_MODE

CODER_SERVICE="${CODER_CONTAINER_SERVICE:-coder}"
DB_SERVICE="${CODER_DB_SERVICE:-db}"
DB_USER="coder"
DB_NAME="coder"
CONTAINER_API_URL="${CODER_CONTAINER_API_URL:-http://127.0.0.1:3000}"
PUSH_USER="${CODER_PUSH_USER:-}"
# Bound tightly: the token is root-equivalent while it lives, it only has to outlast
# this script, and a deleted row is inert (Coder validates on every request).
TOKEN_MINUTES="${CODER_PUSH_TOKEN_MINUTES:-10}"
case "${TOKEN_MINUTES}" in
  '' | *[!0-9]*) TOKEN_MINUTES=10 ;;
esac
TOKEN_NAME="stack-template-push"
# A half-started server leaves the CLI retrying its API call; 20s is long enough
# for a live server to answer and short enough not to stall a scripted run.
PROBE_TIMEOUT=20
# VERIFY_TIMEOUT is the cap the seam puts in front of every coder CLI call
# (coder_exec in scripts/lib/coder_api.sh), and UUID_RE used to be spelled out
# here too — scripts/lib/template-push.sh carries the identical pattern now.
# shellcheck disable=SC2034 # read inside the sourced seam, not in this file
VERIFY_TIMEOUT=60

# @function resolve_repo_root
# Print the repo root this run reads templates and .env from: the first
# candidate that holds docker-compose.yml. `bazelisk run` sets
# BUILD_WORKSPACE_DIRECTORY to the real checkout and cwd to the runfiles
# copy, which has docker-compose.yml and the templates as symlinks into the
# execroot, but not the gitignored live .env. That candidate has to beat
# both the script's own tree and $PWD so the push tars regular files and
# reads the operator's .env. The script tree beats $PWD: `bazelisk test`
# also has docker-compose.yml in cwd (the test runfiles), and whole-script
# tests launch `bash /fake-root/scripts/push-template.sh` from there.
# Globals:
#   REPO_ROOT, BUILD_WORKSPACE_DIRECTORY, GITHUB_WORKSPACE, SELF_DIR
# Arguments:
#   None
# Outputs:
#   The root on stdout, or nothing
# Returns:
#   The root on stdout; prints the complaint and returns 5 when none is proven
resolve_repo_root() {
  local -a candidates=()
  local candidate
  if [ -n "${REPO_ROOT:-}" ]; then
    candidates+=("${REPO_ROOT}")
  fi
  if [ -n "${BUILD_WORKSPACE_DIRECTORY:-}" ]; then
    candidates+=("${BUILD_WORKSPACE_DIRECTORY}")
  fi
  if [ -n "${GITHUB_WORKSPACE:-}" ]; then
    candidates+=("${GITHUB_WORKSPACE}")
  fi
  candidates+=("${SELF_DIR}/..")
  candidates+=("${PWD}")

  for candidate in "${candidates[@]}"; do
    if [ -f "${candidate}/docker-compose.yml" ]; then
      printf '%s\n' "${candidate}"
      return 0
    fi
  done
  printf 'error: unresolvable repo root: no proven checkout in %s (need docker-compose.yml)\n' \
    "${candidates[*]}" >&2
  return 5
}

root="$(resolve_repo_root)" || exit 5
cd "${root}"

# Ordered: a dependent template pushes last so a partial failure leaves the
# base template usable. Each entry is "<template-name>:<directory>". The
# paths are relative to the resolved checkout, so a bazelisk-run copy sees
# regular files rather than runfiles symlinks.
TEMPLATES_DEFAULT=("workspace:templates/workspace")
[ -f templates/devcontainer/main.tf ] &&
  TEMPLATES_DEFAULT+=("devcontainer:templates/devcontainer")

# Read .env by sed rather than sourcing it: the file is user-editable, and with
# `set -e` a parse error or a stray command substitution there aborts the script.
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

# @function env_get_forwardable
# Read one .env key for a --var that must stay unpushed rather than be pushed blank
# or pushed as the shipped sample value. One seam for the six vault values below,
# and it is the litellm_key / context7_api_key rule written once: empty means the
# template's own default stands, and change-me* means nobody has filled the sample
# in yet, so pushing it would put a public constant into every workspace.
# Globals:
#   env_get
# Arguments:
#   $1 - key name
# Outputs:
#   The value on stdout, or nothing when there is nothing to forward
# Returns:
#   0 when the key holds a real value, 1 when it is absent, blank or a placeholder
env_get_forwardable() {
  local value
  value="$(env_get "${1}")"
  case "${value}" in
    '' | change-me*) return 1 ;;
  esac
  printf '%s' "${value}"
}

# @function github_auth_provider_id
# Print the Coder External Auth provider id the templates should declare.
# coder.env's CODER_EXTERNAL_AUTH_0_ID wins when set (a custom GitHub OAuth
# app suppresses Coder's injected default); otherwise Coder v2.39 injects a
# GitHub App whose id is "github", which is what a default deploy has.
# Globals:
#   die
# Arguments:
#   $1 - optional path to coder.env (default: coder.env)
# Outputs:
#   The provider id on stdout; never prints other coder.env keys
# Returns:
#   0, or die on a value that is not a Coder provider id
github_auth_provider_id() {
  local file="${1:-coder.env}" value=""
  if [ -f "${file}" ]; then
    value="$(sed -n 's|^CODER_EXTERNAL_AUTH_0_ID=||p' "${file}" 2>/dev/null | tail -n 1 |
      sed -E 's|^"(.*)"$|\1|; s|^'\''(.*)'\''$|\1|' || true)"
  fi
  if [ -z "${value}" ]; then
    printf '%s' github
    return 0
  fi
  case "${value}" in
    *[!A-Za-z0-9._-]*)
      die "CODER_EXTERNAL_AUTH_0_ID in ${file} is not a Coder provider id (got ${value})"
      ;;
  esac
  printf '%s' "${value}"
}

# @function known_templates
# Print the selectable template names, comma-separated.
# Globals:
#   TEMPLATES_DEFAULT
# Arguments:
#   None
# Outputs:
#   The names
# Returns:
#   0
known_templates() {
  # The selectable names, comma-separated, for the unknown-name error below.
  local entry names=""
  for entry in "${TEMPLATES_DEFAULT[@]}"; do
    names="${names:+${names}, }${entry%%:*}"
  done
  printf '%s' "${names}"
}

# Arguments are names, never paths, and they are checked against TEMPLATES_DEFAULT
# before anything touches docker: an unknown name is a typo rather than a not-ready
# state, so it exits non-zero instead of skipping.
selected=()
if [ "$#" -eq 0 ]; then
  selected=("${TEMPLATES_DEFAULT[@]}")
else
  for want in "$@"; do
    known=0
    for candidate in "${TEMPLATES_DEFAULT[@]}"; do
      [ "${want}" = "${candidate%%:*}" ] && known=1
    done
    [ "${known}" = 1 ] || die "unknown template '${want}' (known: $(known_templates))"
  done
  # Then filter the ordered list rather than copying the arguments: that is what
  # makes a repeated name one push instead of two, and keeps the push order
  # TEMPLATES_DEFAULT's whatever the argument order is, so naming the dependent
  # template first cannot orphan its dependency.
  for candidate in "${TEMPLATES_DEFAULT[@]}"; do
    for want in "$@"; do
      if [ "${want}" = "${candidate%%:*}" ]; then
        selected+=("${candidate}")
        break
      fi
    done
  done
fi

# The username goes into a quoted SQL literal, so keep it to characters where that
# quoting cannot be broken out of. Coder restricts usernames to this set already;
# anything else is a typo or worse, and a clear message beats a psql syntax error (or
# a stray quote that changes the statement's meaning).
if [ -n "${PUSH_USER}" ] && ! printf '%s' "${PUSH_USER}" | grep -qE '^[A-Za-z0-9._@-]+$'; then
  die "CODER_PUSH_USER='${PUSH_USER}' is not a valid Coder username (letters, digits, dot, underscore, hyphen, @)"
fi

command -v docker >/dev/null 2>&1 ||
  skip "skipped: docker is not on PATH, so neither the coder server nor its database can be reached"
command -v timeout >/dev/null 2>&1 ||
  skip "skipped: timeout(1) is not available, so the probes below cannot be bounded"
# The template travels as a tar on stdin; without it there is nothing to pipe.
command -v tar >/dev/null 2>&1 ||
  skip "skipped: tar is not on PATH, so the template directory cannot be streamed to the server"

# The stack's containers have to be found before anything has a chance of
# working, and they are found on the DAEMON, by container label — never through
# a cwd-resolved compose project (scripts/lib/coder_api.sh: under `bazelisk run`
# the cwd resolves to a project that never had a stack, which read every live
# stack as "not running yet"). A daemon that cannot be asked is "cannot tell"
# rather than a push failure, so it still skips.
if ! running="$(stack_ps)"; then
  skip "skipped: could not query the stack ($(first_line "${running}")) — this script needs docker access; run it with sudo, or add your user to the docker group"
fi
CODER_CONTAINER="$(stack_container "${running}" "${CODER_SERVICE}")"
DB_CONTAINER="$(stack_container "${running}" "${DB_SERVICE}")"
if [ -z "${CODER_CONTAINER}" ]; then
  skip "skipped: the ${CODER_SERVICE} service is not running yet (start the stack with: bazelisk run //scripts:prod-stack -- up)"
fi
if [ -z "${DB_CONTAINER}" ]; then
  skip "skipped: the ${DB_SERVICE} service is not running, so no push token can be minted (start the stack with: bazelisk run //scripts:prod-stack -- up)"
fi

# Prove the in-container API is answering before minting anything. curl is used
# rather than the coder CLI because it needs no credential: a 200 here separates
# "the container is wedged" from "the token was rejected".
section "Preflight"
phase "probe the Coder API inside ${CODER_SERVICE}"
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

# The devcontainer template's dind data source only inspects the host store and
# never pulls, so a dind_image bump no bootstrap has run since leaves every push
# dying at Terraform plan time with "did not find docker image". Arm the refs the
# selected templates pin, host-side, before a root-equivalent token is minted. A
# ref that cannot be pulled is a warning and not a refusal: the push runs and the
# summary counts the warning like any other.
phase "ensure the DinD sidecar image is in the host store"
dind_refs=()
for dind_entry in "${selected[@]}"; do
  dind_ref="$(dind_image_ref "${dind_entry#*:}/main.tf")"
  dind_known=0
  for dind_seen in ${dind_refs[@]+"${dind_refs[@]}"}; do
    if [ "${dind_seen}" = "${dind_ref}" ]; then
      dind_known=1
    fi
  done
  if [ "${dind_known}" = 0 ]; then
    dind_refs+=("${dind_ref}")
  fi
done
for dind_ref in ${dind_refs[@]+"${dind_refs[@]}"}; do
  # Every selected template whose main.tf pins this ref, so one ref two templates
  # share is one pull and one warning that names both.
  dind_pinners=""
  for dind_entry in "${selected[@]}"; do
    if [ "$(dind_image_ref "${dind_entry#*:}/main.tf")" = "${dind_ref}" ]; then
      dind_pinners="${dind_pinners:+${dind_pinners}, }${dind_entry%%:*}"
    fi
  done
  if docker image inspect "${dind_ref}" >/dev/null 2>&1; then
    log "${dind_ref} is in the host store (present)"
  elif ensure_dind_image "${dind_ref}"; then
    log "${dind_ref} is in the host store (pulled)"
  else
    # "can die", not "dies": a template whose lookup is count-gated on a toggle
    # only reaches that plan when the toggle is on, and this line names every
    # template pinning the ref without knowing which of them gate it.
    warn "${dind_ref} is not in the host store and could not be pulled - the push of ${dind_pinners} can die at Terraform plan time with: Error: did not find docker image '${dind_ref}'. Retry with: docker pull ${dind_ref}"
  fi
done

# -- Push freshness -----------------------------------------------------------
# A push deploys the bytes this checkout holds, and nothing on the server records
# which commit they came from: a checkout that never pulled pushes template bytes
# main has already moved past, and every workspace rendered from them keeps the old
# values - a stuck subagent width surviving a push, an upgrade and a restart is what
# that looks like from the inside. So the checkout is measured against origin/main
# once here, before a root-equivalent token is minted, and one that is behind
# refuses. Every way of not knowing - no git, not a checkout, no origin, a fetch
# that fails, an origin/main that does not resolve - is a note and a pass: the
# guard only refuses a state it measured.
# @function template_freshness_guard
# Refuse a push from a checkout behind origin/main, and record what it is otherwise.
# Globals:
#   ALLOW_STALE_TEMPLATE_PUSH, PROBE_TIMEOUT, note, warn, die, stack_timeout, first_line
# Arguments:
#   $1 - the resolved repo root to measure
# Outputs:
#   A provenance note, a best-effort note when the checkout cannot be measured, a
#   warning for an ahead or explicitly escaped push, or a refusal via die
# Returns:
#   0 when the push may proceed; does not return when it refuses
template_freshness_guard() {
  local target="$1"
  local escape="${ALLOW_STALE_TEMPLATE_PUSH:-}"
  local behind="" ahead="" sha="" branch="" fetch_out="" fetch_rc=0

  command -v git >/dev/null 2>&1 || {
    note "git is not on PATH, so this checkout cannot be measured against origin/main - pushing without a freshness verdict"
    return 0
  }
  if ! git -C "${target}" rev-parse --is-inside-work-tree >/dev/null 2>&1; then
    note "${target} is not a git checkout, so there is no origin/main to measure it against - pushing without a freshness verdict"
    return 0
  fi
  if ! git -C "${target}" remote get-url origin >/dev/null 2>&1; then
    note "${target} has no origin remote - pushing without a freshness verdict"
    return 0
  fi
  # Bounded the same way the probe above is: a fetch that never answers must not
  # hang the push it was meant to guard.
  fetch_out="$(stack_timeout "${PROBE_TIMEOUT}" \
    git -C "${target}" fetch origin 2>&1)" || fetch_rc=$?
  if [ "${fetch_rc}" != "0" ]; then
    if [ "${fetch_rc}" = "124" ]; then
      note "git fetch origin did not answer within ${PROBE_TIMEOUT}s - pushing without a freshness verdict"
    else
      note "git fetch origin failed ($(first_line "${fetch_out}")) - pushing without a freshness verdict"
    fi
    return 0
  fi
  if ! git -C "${target}" rev-parse --verify --quiet origin/main >/dev/null 2>&1; then
    note "origin/main does not resolve in ${target} - pushing without a freshness verdict"
    return 0
  fi

  sha="$(git -C "${target}" rev-parse --short HEAD 2>/dev/null || true)"
  branch="$(git -C "${target}" rev-parse --abbrev-ref HEAD 2>/dev/null || true)"
  behind="$(git -C "${target}" rev-list --count HEAD..origin/main 2>/dev/null || true)"
  ahead="$(git -C "${target}" rev-list --count origin/main..HEAD 2>/dev/null || true)"
  # A git that answers with something other than a count leaves an unreadable
  # figure, and an unreadable figure is a zero rather than a refusal.
  behind="${behind//[!0-9]/}"
  ahead="${ahead//[!0-9]/}"
  behind="${behind:-0}"
  ahead="${ahead:-0}"
  note "template push provenance: ${sha} on ${branch}, ${behind} behind and ${ahead} ahead of origin/main"

  if [ "${behind}" -gt 0 ]; then
    if [ "${escape}" != "1" ]; then
      die "template push refused - this checkout is ${behind} commits behind origin/main, so the push would deploy stale template bytes (a stuck subagent width in a workspace is what that looks like from the inside). Pull first (git pull --ff-only) or run bazelisk run //scripts:update-stack, which pulls before it pushes; ALLOW_STALE_TEMPLATE_PUSH=1 pushes these bytes anyway."
    fi
    warn "ALLOW_STALE_TEMPLATE_PUSH=1 - pushing ${behind} commits behind origin/main"
  fi
  if [ "${ahead}" -gt 0 ]; then
    warn "this checkout is ${ahead} commits ahead of origin/main - the push deploys commits main does not have yet"
  fi
}

phase "measure this checkout against origin/main"
template_freshness_guard "${root}"

dev_image="$(env_get DEV_IMAGE)"
dev_image="${dev_image:-evo-t1-dev:latest}"

# ── Mint a short-lived token ────────────────────────────────────────────────
# Coder hashes an API key secret with plain SHA-256 (coderd/apikey HashSecret) and
# stores the hash, so minting one means inserting a row whose secret only we hold.
# That is the same trust model as `coder reset-password`, which also bypasses the
# API and talks to the database directly.
#
# Scope has to be coder:all: a token narrowed to the template scopes still fails the
# CLI's opening organization lookups ("get organizations: You are signed out"), so a
# least-privilege push is not available on v2.39. The compensating controls are the
# minutes-long lifetime and the delete in the trap.
command -v openssl >/dev/null 2>&1 ||
  skip "skipped: openssl is not on PATH, so no push token can be generated"

key_id="$(openssl rand -hex 5)"
key_secret="$(openssl rand -hex 11)"
# Matches what coderd/apikey.Generate produces: a 10-char id and a 22-char secret,
# joined as "<id>-<secret>". Hex from openssl satisfies both (alphanumeric, no
# padding), and the server compares sha256(secret) against hashed_secret. openssl
# computes the digest rather than sha256sum, which the macOS hosts bootstrap.sh
# supports do not ship.
key_hash="$(printf '%s' "${key_secret}" | openssl dgst -sha256 -r 2>/dev/null |
  cut -c1-64)"
if [ "${#key_hash}" != "64" ]; then
  die "could not compute a sha256 digest with openssl — this openssl build lacks the dgst command"
fi

# psql_sql and psql_query come from scripts/lib/coder_api.sh (sourced above):
# ON_ERROR_STOP makes a failed statement non-zero instead of a quiet warning, and
# -q -tA prints only the RETURNING value, whitespace-trimmed.

# A token left behind by a killed run (the trap cannot fire on SIGKILL) is replaced
# rather than colliding with the unique (user_id, token_name) index.
cleanup_sql="delete from api_keys where token_name = '${TOKEN_NAME}';"
if ! cleanup_out="$(psql_sql "${cleanup_sql}")"; then
  die "could not clean up in ${DB_SERVICE}: $(first_line "${cleanup_out}")"
fi
# Insert first, so the cleanup below has something to delete no matter what happens
# next. TERM reaches the EXIT trap on its own; INT does not — bash dies from the
# default disposition without running it — so Ctrl-C gets an explicit handler that
# deletes the token and then exits with the conventional 130. HUP is a covered case
# rather than a guess: this is the script bootstrap calls, and a closed terminal is
# how a run gets interrupted here. SIGKILL remains the one case nothing can clean
# up, which is why the token's lifetime is minutes and why the delete above runs
# before minting.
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

# Admin selection: an explicit CODER_PUSH_USER wins, otherwise a site owner, with a
# template-admin as the fallback and the most recently seen of those winning the tie.
# Deleted, dormant and service-account rows are excluded — the first two fail the
# api_keys insert trigger, and the last is not an interactive account.
admin_where="(rbac_roles && '{owner,template-admin}'::text[])"
if [ -n "${PUSH_USER}" ]; then
  admin_where="username = '${PUSH_USER}'"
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
# RETURNING id is what proves the insert landed: the same statement matched against
# zero users prints nothing, so an empty result is the "nobody has registered yet"
# state rather than a separate count query that could race with the delete above.
# The `|| insert_rc` capture is required: a failed assignment carries the command's
# status, so under `set -e` a psql error would abort here without printing anything.
insert_rc=0
inserted="$(psql_query "${insert_sql}")" || insert_rc=$?
case "${inserted}:${insert_rc}" in
  "${key_id}:0") ;;
  ':0')
    access_url_hint="$(env_get CODER_ACCESS_URL)"
    case "${access_url_hint}" in
      '' | *YOUR_LAN_IP*) access_url_hint="https://<host>:3001" ;;
    esac
    if [ -n "${PUSH_USER}" ]; then
      skip "skipped: ${PUSH_USER} is not an active human Coder account, so no push token could be minted — check it with: docker exec ${DB_CONTAINER} psql -U ${DB_USER} -d ${DB_NAME} -c 'select username, status from users'"
    fi
    skip "skipped: no active Coder account with the site owner role — open ${access_url_hint} and register the first account, it becomes the site admin, then re-run: bazelisk run //scripts:push-template"
    ;;
  *)
    printf '%s\n' "${inserted}" >&2
    die "could not mint a push token in ${DB_NAME}.api_keys (exit ${insert_rc}) — pass an explicit admin with CODER_PUSH_USER=<username>"
    ;;
esac

# shellcheck disable=SC2034 # seam knob: coder_exec and template_push_one (scripts/lib/*) read it
session_token="${key_id}-${key_secret}"

# The two CODER_* names above are the only credentials the CLI reads from the
# environment, and neither is referenced by docker-compose.yml, so prefixing them to
# `docker compose` cannot perturb compose's own ${CODER_*} interpolation. Passing
# them this way (rather than as -e NAME=VALUE, and with -e NAME on the compose exec
# line) keeps the token out of the argv that `ps` shows while the command runs.
# coder_exec — with the capped `stack_timeout "${VERIFY_TIMEOUT}"` in front of it, the -T
# that keeps progress output parseable, and the </dev/null that frees stdin — comes
# from scripts/lib/coder_api.sh, sourced above.

# Authenticated before attempting a Terraform run, so a rejected token reads as an
# auth problem and not as a failed build.
phase "authenticate the minted token"
whoami_out="$(coder_exec whoami 2>&1)" || whoami_rc=$?
whoami_rc="${whoami_rc:-0}"
if [ "${whoami_rc}" != "0" ]; then
  printf '%s\n' "${whoami_out}" >&2
  die "the minted token was rejected by ${CONTAINER_API_URL} — check that ${CODER_SERVICE} and ${DB_SERVICE} belong to the same deployment (CODER_PG_CONNECTION_URL in docker-compose.yml)"
fi

# Built once and passed unchanged to every push: both templates declare image,
# litellm_key and coder_agent_url, so one array serves the whole run.
section "Variables"
vars=(--var "image=${dev_image}")
# The daemon has this image from build-dev-image.sh, never from a registry; if it is
# gone, workspaces created from either template fail with an opaque pull error. Say
# so and still push — the image can be built afterwards and re-pushing is cheap.
if ! docker image inspect "${dev_image}" >/dev/null 2>&1; then
  note "${dev_image} is not in the local image store — build it first: bazelisk run //scripts:build-dev-image"
fi

# litellm_key is sensitive with an empty default, so an unset LITELLM_MASTER_KEY has
# to stay unset rather than be pushed as a blank key. A value still carrying the
# .env.sample placeholder would leave every workspace holding a public constant.
# The value is never printed; it reaches the CLI as an argument and so is visible in
# that process's argv inside the container for the length of the push, which is why
# it is passed only when it is a real secret generated by bootstrap.sh.
litellm_key="$(env_get LITELLM_MASTER_KEY)"
case "${litellm_key}" in
  '' | change-me*)
    log "litellm_key not passed (LITELLM_MASTER_KEY in .env is empty or still the sample placeholder) — workspaces get an empty LITELLM_API_KEY"
    ;;
  *)
    vars+=(--var "litellm_key=${litellm_key}")
    log "litellm_key passed from LITELLM_MASTER_KEY (value not shown)"
    ;;
esac

# coder_agent_url is passed only when .env carries the key at all: the template's own
# default (http://host.docker.internal:3002) is what keeps agents dialing the local
# plain listener when CODER_ACCESS_URL is a public name, and pushing an empty value
# would override that with the provider-rendered access URL.
if grep -q '^CODER_AGENT_URL=' .env 2>/dev/null; then
  vars+=(--var "coder_agent_url=$(env_get CODER_AGENT_URL)")
  log "coder_agent_url passed from .env"
fi

# grok_profile_mode is passed only when .env carries a non-empty value for it, like
# coder_agent_url above: both templates default the variable to "shared" (one
# per-user profile volume), so an untouched .env keeps that. "private" mounts
# nothing, so each workspace gets a private ~/.grok on its own home volume.
# GROK_PROFILE_SHARE is the retired spelling of the same knob — true meant shared,
# false meant private — and still maps, so an .env written before the rename works
# unchanged. Only those two legacy values map; anything else passes nothing.
grok_profile_mode="$(env_get GROK_PROFILE_MODE)"
legacy_profile_share="$(env_get GROK_PROFILE_SHARE)"
profile_mode_key=GROK_PROFILE_MODE
if [ -z "${grok_profile_mode}" ]; then
  case "${legacy_profile_share}" in
    true)
      grok_profile_mode=shared
      profile_mode_key=GROK_PROFILE_SHARE
      ;;
    false)
      grok_profile_mode=private
      profile_mode_key=GROK_PROFILE_SHARE
      ;;
  esac
fi
if [ -n "${grok_profile_mode}" ]; then
  vars+=(--var "grok_profile_mode=${grok_profile_mode}")
  log "grok_profile_mode=${grok_profile_mode} passed from ${profile_mode_key} in .env"
fi

# github_auth_id is the External Auth provider the templates declare. It is an
# id, not a credential. Coder CE v2.39 injects a GitHub App whose id is
# "github" when coder.env is absent; a custom OAuth app in coder.env names its
# own CODER_EXTERNAL_AUTH_0_ID (commonly primary-github) and that value is
# forwarded so existing account links keep working. Always passed so the
# pushed template is explicit. Never source coder.env: empty
# CODER_EXTERNAL_AUTH_* keys crash-loop the server, and the rest of that file
# is secrets.
github_auth_id="$(github_auth_provider_id coder.env)"
vars+=(--var "github_auth_id=${github_auth_id}")
log "github_auth_id=${github_auth_id} (Coder External Auth provider the templates declare)"

# github_mcp is a boolean toggle, not a credential: it decides whether the
# rendered ~/.grok/config.toml declares the github MCP HTTP server at all. Both
# templates declare it with a "true" default, so only an explicit GITHUB_MCP=false
# has to say anything; unset, empty or "true" passes nothing and the template
# default stands. The token that server authenticates with is never passed here —
# there is no GitHub-token template variable. A workspace's GitHub credential comes
# from the External Auth provider named by github_auth_id, which the agent resolves
# per start (see the coder_script in each template's main.tf), so nothing in
# this script, in .env, or in a rendered config.toml ever holds a personal
# access token.
if [ "$(env_get GITHUB_MCP)" = "false" ]; then
  vars+=(--var "github_mcp=false")
  log "github_mcp=false passed from GITHUB_MCP (github MCP server off for every workspace)"
fi

# context7_mcp is a boolean toggle, not a credential: it decides whether the
# rendered ~/.grok/config.toml declares the cached context7 MCP stdio server.
# Same polarity as github_mcp - both templates declare it "true" by default, so
# only an explicit CONTEXT7_MCP=false is passed. The API key that server
# authenticates with is never part of this decision -
# it travels separately as context7_api_key when CONTEXT7_API_KEY is set.
if [ "$(env_get CONTEXT7_MCP)" = "false" ]; then
  vars+=(--var "context7_mcp=false")
  log "context7_mcp=false passed from CONTEXT7_MCP (cached context7 MCP server off for every workspace)"
fi

# context7_api_key is sensitive with an empty default. Pass it only when .env
# carries a non-empty CONTEXT7_API_KEY so a blank line does not override the
# template default. The value is never printed.
context7_api_key="$(env_get CONTEXT7_API_KEY)"
if [ -n "${context7_api_key}" ]; then
  vars+=(--var "context7_api_key=${context7_api_key}")
  log "context7_api_key passed from CONTEXT7_API_KEY (value not shown)"
fi

# xai_api_key is sensitive with an empty default. Pass it only when .env
# carries a non-empty XAI_API_KEY so a blank line does not override the
# template default. The value is never printed.
xai_api_key="$(env_get XAI_API_KEY)"
if [ -n "${xai_api_key}" ]; then
  vars+=(--var "xai_api_key=${xai_api_key}")
  log "xai_api_key passed from XAI_API_KEY (value not shown)"
fi

# search_mcp is the SearXNG lane's toggle, with the same polarity as github_mcp,
# context7_mcp and drawio_mcp: both templates declare all four with a "true" default, so only an
# explicit SEARCH_MCP=false has to say anything. Unset, empty or "true" passes nothing and the
# template default stands. Neither name carries a credential: the SearXNG this lane
# dials is an unauthenticated LAN service.
if [ "$(env_get SEARCH_MCP)" = "false" ]; then
  vars+=(--var "search_mcp=false")
  log "search_mcp=false passed from SEARCH_MCP (search MCP server off for every workspace)"
fi

# searxng_url is always passed. A workspace's search lane dials the host through its
# own Docker gateway (host.docker.internal), where the compose network does not help,
# so this URL has to name the port the stack actually publishes: docker-compose.yml
# maps "${STACK_SEARCH_PORT:-8181}:8181" for the searxng service. A dev stack that
# remapped that port therefore needs its own template push -- a pushed :8181 would
# send every workspace's search calls to a port nothing listens on. A blank or
# non-numeric value falls back to 8181 instead of being pushed verbatim, so a typo
# in .env degrades to the default lane rather than to an unusable one.
search_port="$(env_get STACK_SEARCH_PORT)"
search_port_from="STACK_SEARCH_PORT in .env"
case "${search_port}" in
  '' | *[!0-9]*)
    search_port=8181
    search_port_from="the default (STACK_SEARCH_PORT in .env is unset, empty or not a port)"
    ;;
esac
vars+=(--var "searxng_url=http://host.docker.internal:${search_port}")
log "searxng_url=http://host.docker.internal:${search_port} passed from ${search_port_from} (the search lane dials the host gateway, so the port must match the one the stack publishes)"

# drawio_mcp is the drawio lane's toggle, with the same polarity as github_mcp,
# context7_mcp and search_mcp: both templates declare it "true" by default, so only
# an explicit DRAWIO_MCP=false has to say anything. Unset, empty or "true" passes
# nothing and the template default stands. The name carries no credential: the
# drawio service compose runs is unauthenticated and plain HTTP.
if [ "$(env_get DRAWIO_MCP)" = "false" ]; then
  vars+=(--var "drawio_mcp=false")
  log "drawio_mcp=false passed from DRAWIO_MCP (drawio MCP server off for every workspace)"
fi

# drawio_url is always passed, composed the same way searxng_url is above. The
# drawio package never asks its server for a base URL: it concatenates
# DRAWIO_BASE_URL into a link and hands that link to a browser, so the compiled-in
# default is app.diagrams.net and a workspace handed nothing would open its
# diagrams off the stack. docker-compose.yml maps "${DRAWIO_PORT:-8185}:8080" for
# the drawio service, so this URL has to name the port the stack actually
# publishes. A blank or non-numeric value falls back to 8185 instead of being
# pushed verbatim, so a typo in .env degrades to the default port rather than to a
# link nothing answers.
drawio_port="$(env_get DRAWIO_PORT)"
drawio_port_from="DRAWIO_PORT in .env"
case "${drawio_port}" in
  '' | *[!0-9]*)
    drawio_port=8185
    drawio_port_from="the default (DRAWIO_PORT in .env is unset, empty or not a port)"
    ;;
esac
vars+=(--var "drawio_url=http://host.docker.internal:${drawio_port}")
log "drawio_url=http://host.docker.internal:${drawio_port} passed from ${drawio_port_from} (the drawio lane builds its links from this URL, so the port must match the one the stack publishes)"

# repo_url is passed only when .env carries a NON-EMPTY REPO_URL, gated the same
# way as coder_agent_url above: both templates' create forms now carry an
# optional Git repository field, and this variable prefills it. `workspace`
# defaults to no clone at all and `devcontainer` defaults to the coder/coder
# demo repo, so pushing an empty value would either change nothing (workspace)
# or replace the demo default with "clone nothing" (devcontainer) — which
# is why a blank REPO_URL= line stays unpassed.
if grep -q '^REPO_URL=' .env 2>/dev/null; then
  repo_default_url="$(env_get REPO_URL)"
  if [ -n "${repo_default_url}" ]; then
    vars+=(--var "repo_url=${repo_default_url}")
    log "repo_url passed from .env (prefills the Git repository field on both create forms)"
  fi
fi

# tz is passed only when .env carries a NON-EMPTY TZ, gated the same way as
# REPO_URL above: both twins declare the variable with `default = ""`, and an
# empty value is the meaningful one rather than a missing one -- it tells the
# provisioner to follow the host, because the coder server mounts the host's
# /etc/timezone read-only and the provisioner reads that. So a blank line
# pushes nothing and the template's own default stands; a real IANA zone pins
# every workspace started from this template to it, which is why a blank
# TZ= line stays unpassed.
if grep -q '^TZ=' .env 2>/dev/null; then
  tz_pin="$(env_get TZ)"
  if [ -n "${tz_pin}" ]; then
    vars+=(--var "tz=${tz_pin}")
    log "tz=${tz_pin} passed from TZ in .env (pins the agent zone for every workspace from this template; an empty TZ follows the host's mounted /etc/timezone instead)"
  fi
fi

# The fleet's own width rides the push as a derived pair -- grok_swarm_width and
# grok_fleet_note -- and only when both of its factors are measured rather than
# remembered: the deployment count comes off this checkout's litellm/config.yaml
# and the per-box PARALLEL off the recipe that decides it, through
# fleet_stream_count and recipe_parallel in scripts/lib/spark_recipe.sh, the one
# reader of both that scripts/subagent-check.sh and scripts/seed-dev-env.sh price
# their own verdicts on. A fallback PARALLEL is an assumption, not a measurement,
# so a run that cannot reach the recipe forwards neither var and says so; the
# templates' typed defaults stand. The session's own width knob (max_concurrent)
# is never forwarded by this script under any circumstance -- the operator
# override stays an explicit push-time --var choice, not something .env can set.

# @function fleet_width_vars
# Forward the derived fleet width as a --var pair, or note why it cannot be derived.
# Both factors are asked of the one reader that owns them (fleet_stream_count and
# recipe_parallel in scripts/lib/spark_recipe.sh, sourced by the caller): the
# deployment count off litellm/config.yaml and the per-box PARALLEL off the recipe
# that decides it. A PARALLEL the recipe cannot state comes back as the caller's
# DEFAULT_PARALLEL, which is an assumption and not a measurement, so it is detected
# by asking recipe_parallel with a fallback no recipe line can carry (the pattern
# scripts/spark-configure.sh's parallel_drift_note uses); a deployment count that
# cannot be read answers empty for the same reason. Either way nothing is appended
# and one note line says so, leaving the templates' typed defaults standing.
# Globals:
#   vars, DEFAULT_PARALLEL, SPARK_RECIPE, REPO_ROOT_RESOLVED, note, log,
#   recipe_parallel, fleet_stream_count
# Arguments:
#   None
# Outputs:
#   Two --var pairs appended to vars (grok_swarm_width then grok_fleet_note) and a
#   log line when the figure is fully derived; one note line and nothing appended
#   when it is not
# Returns:
#   0, always
fleet_width_vars() {
  local probe="" saved="${DEFAULT_PARALLEL:-}" width="" boxes=""
  # A measured PARALLEL and a fallback one are told apart by asking with a
  # fallback figure no recipe line can carry: the recipe's sed only ever yields
  # [1-9][0-9]*, so anything that comes back as 0 was assumed, not read.
  DEFAULT_PARALLEL=0
  probe="$(recipe_parallel)"
  DEFAULT_PARALLEL="${saved}"
  if [ "${probe}" = "0" ]; then
    note "fleet width not forwarded - the box recipe at ${SPARK_RECIPE:-scripts/spark-configure.sh} cannot be read, so the per-box PARALLEL would be assumed rather than measured; the templates' typed defaults stand"
    return 0
  fi
  width="$(fleet_stream_count)"
  if ! [[ ${width} =~ ^[1-9][0-9]*$ ]]; then
    note "fleet width not forwarded - litellm/config.yaml holds no countable agent-swarm-spark- deployment, so the fleet width has no measured value; the templates' typed defaults stand"
    return 0
  fi
  boxes=$((width / probe))
  vars+=(--var "grok_swarm_width=${width}")
  vars+=(--var "grok_fleet_note=${boxes} boxes x PARALLEL ${probe}")
  log "grok_swarm_width=${width} and grok_fleet_note passed from the fleet derivation (${boxes} boxes x PARALLEL ${probe}, measured off litellm/config.yaml and the box recipe)"
  return 0
}

# The recipe lib answers both factors off this checkout, and shellcheck's unused
# pass does not read across the source line below, so the reader the assignment
# exists for is named where the assignment stands.
# shellcheck disable=SC2034 # recipe_parallel and fleet_stream_count read it there
REPO_ROOT_RESOLVED="${root}"
SPARK_RECIPE="${SPARK_RECIPE:-${root}/scripts/spark-configure.sh}"
DEFAULT_PARALLEL=8
# shellcheck source=lib/spark_recipe.sh disable=SC1091
source "${SELF_DIR}/lib/spark_recipe.sh"
fleet_width_vars

# infisical_enabled is the vault's switch and it is the deliberate inverse of
# OBSERVABILITY_ENABLED: off is the shipped state, so an absent, blank or non-truthy
# INFISICAL_ENABLED must pass no --var at all and let each template's own
# `default = false` stand. That is context7_mcp's asymmetry with the polarity
# flipped - there, only an explicit false is worth saying; here, only an explicit
# truthy value is. Truthiness is common.sh's truthy(), the same acceptance test the
# flag has everywhere else (on|1|true|yes), and what travels is the literal "true"
# so Terraform is handed a bool rather than one of four spellings of it.
#
# Read with this file's own env_get rather than with infisical_enabled in
# scripts/lib/infisical.sh: this script does not source that lib, and no push
# variable here reads the process environment - .env is the only source, which is
# what keeps a stray exported INFISICAL_ENABLED from changing what gets pushed.
if truthy "$(env_get INFISICAL_ENABLED)"; then
  vars+=(--var "infisical_enabled=true")
  log "infisical_enabled=true passed from INFISICAL_ENABLED in .env (workspaces fetch their credentials from the vault)"

  # The address a workspace dials is not the address the host dials, so this one
  # value is composed rather than forwarded. INFISICAL_URL in .env is the operator
  # CLI's origin: 127.0.0.1:8182 reaches the published port from the stack host, and
  # the same spelling inside a workspace container reaches that container's own
  # loopback, where nothing listens - every login would fail against a dead address.
  # The workspace gets the host gateway composed from the published port instead,
  # exactly as the search lane above composes its URL from STACK_SEARCH_PORT rather
  # than forwarding SEARXNG_URL. The port is the one docker-compose.yml publishes
  # (INFISICAL_PORT, default 8182); a missing or non-numeric value falls back to that
  # same default rather than shipping a URL that cannot resolve. It rides the flag
  # gate below rather than travelling with the other six: a stack that never opted in
  # pushes no vault word of any kind.
  infisical_port="$(env_get INFISICAL_PORT)"
  case "${infisical_port}" in
    '' | *[!0-9]*)
      infisical_port=8182
      infisical_port_from="the default (INFISICAL_PORT in .env is unset, empty or not a port)"
      ;;
    *) infisical_port_from="INFISICAL_PORT in .env" ;;
  esac
  vars+=(--var "infisical_url=http://host.docker.internal:${infisical_port}")
  log "infisical_url=http://host.docker.internal:${infisical_port} passed from ${infisical_port_from} (a workspace dials the host gateway, so the port has to match the one the stack publishes)"

  # The second gate, and it is read only under the first: a stack that never adopted
  # the vault has no reason to carry a word about when to pull from it. Forwarded the
  # same one-way way - an absent or non-truthy INFISICAL_PULL_ON_START passes nothing
  # and leaves each template's own `default = false` standing, so the shipped state is
  # a boot that never waits on the vault. Off is also what .env.example ships.
  if truthy "$(env_get INFISICAL_PULL_ON_START)"; then
    vars+=(--var "infisical_pull_on_start=true")
    log "infisical_pull_on_start=true passed from INFISICAL_PULL_ON_START in .env (each workspace start also runs the vault fetch, in no promised order with the startup script)"
  fi
fi

# The five values the workspace boot fetch reads the vault with. Each is forwarded
# only when .env carries something real, exactly as litellm_key and context7_api_key
# are: a blank line must not override a template default, and a value still carrying
# its .env.example placeholder would push a public constant into every workspace.
# They travel whether or not the flag is on, so turning the vault on later is a
# re-push of one word rather than a re-config of five, and a stack that never adopted
# Infisical pushes none of them.
#
# None of the five is echoed: a project id and a machine identity id both end up
# transcribed into whoever's CI log this output lands in, and printing only the key a
# value came from is what this file's credential-bearing forwards already do.
#
# The Terraform name and the .env key differ for the Universal Auth pair on purpose:
# the templates name the variables after what they are, .env names them after how the
# Infisical CLI reads them, and scripts/infisical.sh check is the reader that keeps
# the .env spelling honest. infisical_url is the exception, and the one a workspace
# cannot do without: the Infisical CLI dials Infisical Cloud when it is handed no
# domain, so a self-hosted instance that is never named is a wrong-server bug rather
# than a no-op. It is composed inside the flag gate above rather than read from
# INFISICAL_URL here, because that key is the host's own origin and a workspace must
# dial the host gateway instead.

infisical_project_id="$(env_get_forwardable INFISICAL_PROJECT_ID)" || infisical_project_id=""
if [ -n "${infisical_project_id}" ]; then
  vars+=(--var "infisical_project_id=${infisical_project_id}")
  log "infisical_project_id passed from INFISICAL_PROJECT_ID in .env (value not shown)"
fi

infisical_machine_identity_id="$(env_get_forwardable INFISICAL_MACHINE_IDENTITY_ID)" ||
  infisical_machine_identity_id=""
if [ -n "${infisical_machine_identity_id}" ]; then
  vars+=(--var "infisical_machine_identity_id=${infisical_machine_identity_id}")
  log "infisical_machine_identity_id passed from INFISICAL_MACHINE_IDENTITY_ID in .env (value not shown)"
fi

infisical_client_id="$(env_get_forwardable INFISICAL_UNIVERSAL_AUTH_CLIENT_ID)" ||
  infisical_client_id=""
if [ -n "${infisical_client_id}" ]; then
  vars+=(--var "infisical_client_id=${infisical_client_id}")
  log "infisical_client_id passed from INFISICAL_UNIVERSAL_AUTH_CLIENT_ID in .env (value not shown)"
fi

infisical_environment="$(env_get_forwardable INFISICAL_ENVIRONMENT)" || infisical_environment=""
if [ -n "${infisical_environment}" ]; then
  vars+=(--var "infisical_environment=${infisical_environment}")
  log "infisical_environment passed from INFISICAL_ENVIRONMENT in .env (value not shown)"
fi

# infisical_client_secret is the credential of that pair, so it is handled exactly as
# context7_api_key is: the value reaches the CLI as an argument and is never printed
# anywhere, including in the log line that says it was passed.
infisical_client_secret="$(env_get_forwardable INFISICAL_UNIVERSAL_AUTH_CLIENT_SECRET)" ||
  infisical_client_secret=""
if [ -n "${infisical_client_secret}" ]; then
  vars+=(--var "infisical_client_secret=${infisical_client_secret}")
  log "infisical_client_secret passed from INFISICAL_UNIVERSAL_AUTH_CLIENT_SECRET in .env (value not shown)"
fi

# ── Per-template work ───────────────────────────────────────────────────────
# Everything below runs once per selected template. The token minted above is
# reused for every push in the run and deleted after the loop, because one
# root-equivalent credential for the whole run is strictly better than one per
# template, and because a token per template would have to be minted and dropped
# inside the loop, where a failure between the two leaves it alive.

# Coder v2.39 stores workspace_apps.icon as varchar(256). Both templates inline
# templates/common/vscode-alt.svg as a data:image/svg+xml;base64 URL into
# coder_app.code_server (and the matching coder_script). Terraform's filebase64()
# emits unwrapped standard base64, whose length is 4*ceil(n/3); the prefix is 26
# characters. A 5 KB SVG produced a ~7 k character URL and failed the push with
# pq: value too long for type character varying(256) at insert agent app. Catch
# that here, on the common copy both templates stage, before the CLI runs.
# A missing file is template_push_one's job, so this returns 0 when the path
# is absent and only dies on a file that would overflow the column.
# @function icon_data_url_guard
# Reject a vscode-alt.svg whose inlined data URL would exceed 256 characters.
# Globals:
#   die
# Arguments:
#   $1 - path to vscode-alt.svg
# Outputs:
#   An error via die when the data URL would not fit
# Returns:
#   0 when the file is missing or the data URL fits; does not return when it does not
icon_data_url_guard() {
  local svg="$1" bytes url_len
  [ -f "${svg}" ] || return 0
  bytes="$(wc -c <"${svg}")"
  bytes="${bytes//[!0-9]/}"
  url_len=$((4 * ((bytes + 2) / 3) + 26))
  if [ "${url_len}" -gt 256 ]; then
    die "${svg}: inlined data URL is ${url_len} characters (Coder's workspace_apps.icon column is varchar(256))"
  fi
}

# Coder's API caps a workspace-preset description at 128 bytes, and the provider
# only reports that during the plan, which is the slowest place to learn it.
# Measured here instead. Only coder_workspace_preset blocks are checked:
# coder_parameter descriptions legitimately run past 450 characters and are not
# capped at all, so scanning every description would fail on text that is legal.
# @function preset_desc_guard
# Reject a coder_workspace_preset description longer than 128 bytes.
# Globals:
#   SELF_DIR, log, die
# Arguments:
#   $1 - template directory
# Outputs:
#   A note for a description that cannot be measured (heredoc or interpolation);
#   an error via die when a measured one is too long
# Returns:
#   0 when every measured description fits; does not return when one does not
preset_desc_guard() {
  # $1 = template directory. Silence means every preset description it found fits.
  local f kind label name value len
  local awk_prog="${SELF_DIR:-}/lib/preset_desc.awk"
  for f in "${1}"/*.tf; do
    [ -e "${f}" ] || continue
    # An awk it cannot find reads no records, which would read as "every preset fits".
    [ -f "${awk_prog}" ] ||
      die "${f}: cannot measure anything: ${awk_prog} is missing (SELF_DIR='${SELF_DIR:-}' is this script's own tree, which is where the parser is staged)"
    # awk reports one tab-separated record per preset block: DESC with the quoted
    # description, SKIP for a heredoc, or INTERP for a description Terraform builds
    # from ${...}. Neither of the last two can be weighed here -- a heredoc is not
    # one line and an interpolation is not a string yet -- so each is reported
    # unchecked rather than counted as fitting. The length is counted here, in bytes,
    # because awk's length() counts characters and Coder counts bytes.
    while IFS=$'\t' read -r kind label name value; do
      case "${kind}" in
        SKIP) log "note: ${f}: preset ${label} writes its description as a heredoc — not length-checked" ;;
        INTERP)
          log "note: ${f}: preset ${label} builds its description from an interpolated value (${value}) - Coder measures the string Terraform evaluates, not this source text, so it is not length-checked"
          ;;
        DESC)
          len="$(printf '%s' "${value}" | wc -c)"
          len="${len//[!0-9]/}"
          if [ "${len}" -gt 128 ]; then
            die "${1}: ${f} preset ${name:-${label}} has a ${len}-byte description (Coder's API limit is 128): ${value}"
          fi
          ;;
      esac
    done < <(awk -f "${awk_prog}" "${f}")
  done
}

# The Coder agent runs coder_agent.startup_script, and every coder_script.script, as
# `bash -c <body>`, so each of those bodies travels as one argument to execve(2).
# Linux caps a single argument at MAX_ARG_STRLEN, 32 pages = 131072 bytes, and past it
# the fork fails outright: the agent logs `fork/exec /bin/bash: argument list too long`
# with exit_code=255 within milliseconds, the home directory never seeds, and the
# workspace banner reads "A startup script has failed". Nothing in Coder bounds it and
# the plan reports no error, so the only place to learn it was a broken recreate.
#
# Each body is composed by main.tf from one .tftpl plus the payloads it inlines, so the
# number that decides whether a workspace boots is a composed total, and it moves with
# any edit to the rulebook, the skills, the tmux config, the notes seeder, or the Grok
# config. Every coder_script body is its own execve, so each gets its own ceiling:
# splitting a body across two scripts relocates the wall, it does not remove it.
#
# The bound sits 4 KiB under the kernel's own limit, which is about one
# documentation-sized commit of room, so this gate goes red in review instead of on
# someone's workspace. tests/bats/startup-script-size.bats measures the ceiling, pins
# this bound to its own, and re-derives these totals with an independent parser.
# @function startup_size_guard
# Refuse to push a template whose exec'd bodies compose past the single-argument budget.
# Globals:
#   root, SELF_DIR, log, warn, die
# Arguments:
#   $1 - template directory holding main.tf
#   STARTUP_SIZE_BOUND / STARTUP_ARG_LIMIT / STARTUP_SIZE_WARN - override the budget,
#   the kernel cap it quotes, and the headroom that trips the warning, for tests only
# Outputs:
#   A note per body this cannot measure; a warning when a body is within
#   STARTUP_SIZE_WARN of the bound; an error via die when a body is too big
# Returns:
#   0 when every measured body fits; does not return when one does not
startup_size_guard() {
  # $1 = template directory. Silence means every body the parser could measure fits.
  local dir="$1"
  local bound="${STARTUP_SIZE_BOUND:-126976}"
  local arg_limit="${STARTUP_ARG_LIMIT:-131072}"
  local warn_floor="${STARTUP_SIZE_WARN:-4096}"
  local main="${dir}/main.tf"
  local awk_prog="${SELF_DIR:-}/lib/startup_size.awk"
  # The canonical seed payloads sit under the checkout this run resolved, which the
  # script body put in `root` before cd'ing into it. Nothing in scripts/ ever sets an
  # ambient REPO_ROOT, so reading one here aborted the whole push under `set -u`. A
  # suite that evals this function alone has no `root` and arranges its own cwd.
  local common_dir="${root:-${PWD}}/templates/common"
  [ -f "${main}" ] || return 0
  # An awk it cannot find reads no records, which would read as "every body fits".
  [ -f "${awk_prog}" ] ||
    die "${main}: cannot measure anything: ${awk_prog} is missing (SELF_DIR='${SELF_DIR:-}' is this script's own tree, which is where the parser is staged)"

  # Parallel arrays indexed 0..n-1: bodies stay few (one startup script plus a handful
  # of coder_script bodies), and counting them here keeps the summation in the same
  # place as the path resolution that decides each file's byte count.
  local -a bodies=() totals=() notes=()
  local n=0 nn=0 i body name file bytes found

  while IFS=$'\t' read -r body name; do
    [ -n "${body}" ] || continue
    case "${name}" in
      CLASH)
        die "${main}: two exec'd bodies render a template named ${body}, so their bytes cannot be told apart and neither can be bounded. Rename one .tftpl so each argument has its own name."
        ;;
      HEREDOC)
        notes[nn]="the ${body} body is a heredoc, so its length is unchecked here"
        nn=$((nn + 1))
        continue
        ;;
      OTHER)
        notes[nn]="the ${body} body is not a templatefile(), so its length is unchecked here"
        nn=$((nn + 1))
        continue
        ;;
    esac
    # A payload the twin keeps beside its main.tf wins over the canonical copy, which
    # is how a twin that ships its own version is measured on the bytes it pushes.
    if [ -f "${dir}/${name}" ]; then
      file="${dir}/${name}"
    elif [ -f "${common_dir}/${name}" ]; then
      file="${common_dir}/${name}"
    else
      die "${main}: ${body} inlines ${name}, which exists in neither ${dir} nor ${common_dir}/"
    fi
    bytes="$(wc -c <"${file}")"
    bytes="${bytes//[!0-9]/}"
    found=0
    for ((i = 0; i < n; i++)); do
      if [ "${bodies[i]}" = "${body}" ]; then
        totals[i]=$((totals[i] + bytes))
        found=1
        break
      fi
    done
    if [ "${found}" -eq 0 ]; then
      bodies[n]="${body}"
      totals[n]="${bytes}"
      n=$((n + 1))
    fi
  done < <(awk -f "${awk_prog}" "${main}")

  for ((i = 0; i < nn; i++)); do
    log "note: ${main}: ${notes[i]}"
  done

  for ((i = 0; i < n; i++)); do
    if [ "${totals[i]}" -gt "${bound}" ]; then
      die "${main}: the ${bodies[i]} body composes to ${totals[i]} bytes and the agent execs it as one argument (bash -c <body>). Linux caps one argument at ${arg_limit} bytes, so past that the fork dies with E2BIG, the home directory never seeds, and the workspace reports \"A startup script has failed\". The budget is ${bound}: move the rationale prose to docs/coder-templates.md, or move a payload out of the argument (see that file)."
    elif [ "$((bound - totals[i]))" -lt "${warn_floor}" ]; then
      # The bound is the number nobody looks at until a push dies on it, and the number
      # that matters is the distance to it. Say it while it is still a warning: this is
      # the room the next documentation-sized commit spends.
      warn "${main}: the ${bodies[i]} body composes to ${totals[i]} of ${bound} bytes, leaving $((bound - totals[i])) of the single-argument budget. Move rationale comments out of the template into docs/coder-templates.md, or move a payload out of the argument, before the next edit crosses it."
    fi
  done
}

# Per-template plumbing (scripts/lib/template-push.sh, sourced above):
# template_push_one streams the directory as a tar on stdin — .terraform/ excluded,
# because it is gitignored provider cache and pushing it would put the plan's
# provider binaries into the version's Filestore row, and symlinks dereferenced,
# because a bazelisk-run runfiles tree is links that Coder cannot follow after
# unpack — with no timeout cap, since a
# server-side Terraform plan+apply legitimately takes minutes and the buildinfo
# probe above already proved the server answers. template_verify_active then reads
# the active version back: a push can exit 0 while leaving the template inactive (a
# failing Terraform run produces a version that is present but never activated) and
# an inactive template offers no workspace dropdown. It prints the active version's
# id on success; on failure it prints the CLI dump plus one error line on stderr
# and returns non-zero, which is what the loop below counts as a failure. Table
# output, not -o json: the JSON form nests the whole TemplateVersion, so finding
# the active version's id would need a JSON parser this repo does not depend on.

# What the Coder Agents chat reads to route work: the agent lists the user's
# templates, reads each one's description and parameters, and provisions a
# workspace from the template it picks. `templates push` carries no description
# (push has no --description flag), so the description travels on the template
# row via `templates edit --description` — the same write the UI's template
# editor makes, and a re-send is one cheap idempotent PUT with no Terraform
# run behind it. Both texts stay under the same 128-byte ceiling as the
# workspace presets, so the chat agent and the presets speak the same shape.
# One text per template, matched by `case` rather than an associative array: the
# host shell is bash 3.2, where `declare -A` is not an option and a string
# subscript would parse as arithmetic and die under `set -u`.

# template_set_description (scripts/lib/template-push.sh) sends those texts: it is
# silent, returns non-zero on failure, and skips an empty text — so the log
# wording below stays this script's business, and silence on success keeps the
# per-template output one line.

# Autostop is the other metadata write, and it decides what a new workspace is created
# with. Coder reads the template's default TTL ("Default autostop" in the UI, 24 h by
# default — `coder templates create --default-ttl` carries that default) when it seeds a
# workspace: a non-nil one schedules a stop, and it is what pre-ticks the create form's
# "Enable Autostop" checkbox. This stack wants a workspace to stay up until its owner
# stops it, so every push pins the default TTL and the activity bump that would extend it
# to 0, and new-workspace.sh names no --stop-after. `templates push` has no TTL flag, so
# the pair rides on `templates edit` beside the description; a re-push of a template that
# already carries a default TTL is a repair, not a no-op.

# template_set_autostop_off (scripts/lib/template-push.sh) sends that pair: silent on
# success, non-zero on failure, and the note below stays this script's wording.

section "Templates"
failed=0
for entry in "${selected[@]}"; do
  name="${entry%%:*}"
  dir="${entry#*:}"

  [ -f "${dir}/main.tf" ] ||
    die "${dir}/main.tf not found (run this from the repo root)"
  # Coder pushes without a lockfile but warns, and the README's fix is one command;
  # say it here rather than make the operator decode the CLI's warning.
  if [ ! -f "${dir}/.terraform.lock.hcl" ]; then
    note "${dir}/.terraform.lock.hcl is missing — regenerate it with:"
    log "      terraform -chdir=${dir} init -backend=false"
  fi
  preset_desc_guard "${dir}"
  icon_data_url_guard "$(dirname "${dir}")/common/vscode-alt.svg"
  startup_size_guard "${dir}"

  phase "push ${name} from ${dir}"
  log "pushing ${dir} as template ${name} (image ${dev_image}) to ${CONTAINER_API_URL} in ${CODER_SERVICE} ..."
  push_rc=0
  template_push_one "${name}" "${dir}" ${vars[@]+"${vars[@]}"} || push_rc=$?
  if [ "${push_rc}" != "0" ]; then
    # The CLI's own plan/apply output already went to the terminal above.
    fail_item "the push of ${name} failed (exit ${push_rc}) — check the server with: bazelisk run //scripts:prod-stack -- logs --tail 100 ${CODER_SERVICE}"
    failed=$((failed + 1))
    continue
  fi

  # Prints the active version's id on success, so the capture below keeps the
  # one-line-per-template output; the failure text stays in template-push.sh.
  if ! active_id="$(template_verify_active "${name}")"; then
    fail_item "template ${name} did not reach an active version"
    failed=$((failed + 1))
    continue
  fi

  # Advisory by design: a failed edit prints a note and still counts the template
  # as delivered, and a template with no description text prints nothing at all.
  template_description=""
  case "${name}" in
    workspace)
      template_description="General dev workspace: polyglot toolchain + Grok Build agent + optional DinD sidecar. For Python/Go/JS/infra work."
      ;;
    devcontainer)
      template_description="Dev Container workspace: builds the repo's devcontainer.json on a private DinD sidecar. For repos that ship that file."
      ;;
  esac
  if [ -n "${template_description}" ]; then
    if template_set_description "${name}" "${template_description}"; then
      log "template ${name}: description set (chat-agent routing hint)"
    else
      note "${name}: the description could not be set — the template still works; the chat agent just picks it blind. Retry from the host: docker exec ${CODER_CONTAINER} coder templates edit ${name} --description '...'"
    fi
  fi

  # Second metadata write, and the one that decides what a workspace is created *with*:
  # autostop stays disabled until a template says otherwise, so pin it here on every
  # push rather than leave the 24 h default for someone to trip over.
  if template_set_autostop_off "${name}"; then
    log "template ${name}: autostop default set to disabled (workspaces start with a nil TTL)"
  else
    note "${name}: autostop could not be switched off — until it is, a new workspace from this template starts with an autostop deadline. Retry from the host: docker exec ${CODER_CONTAINER} coder templates edit ${name} --default-ttl 0 --activity-bump 0"
  fi
  log "template ${name} pushed; active version ${active_id}"
  ok "template ${name}"
done

# One broken template never blocks the others, so the count is the only thing that
# still has to be reported once the loop is done — and it is reported after the
# token is gone, because the run is over either way.
#
# Disarm before the delete so the delete runs once, deliberately.
trap - EXIT
psql_sql "${cleanup_sql}" >/dev/null 2>&1 ||
  note "the push token '${TOKEN_NAME}' could not be deleted from ${DB_NAME}.api_keys — remove it with: docker exec ${DB_CONTAINER} psql -U ${DB_USER} -d ${DB_NAME} -c \"delete from api_keys where token_name = '${TOKEN_NAME}';\""

if [ "${failed}" != "0" ]; then
  summary
  printf '%s of %s template(s) did not reach an active version\n' "${failed}" "${#selected[@]}" >&2
  exit 1
fi
summary "bazelisk run //scripts:coder-agents"
