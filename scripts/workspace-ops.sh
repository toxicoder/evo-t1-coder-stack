#!/usr/bin/env bash
# shellcheck shell=bash
#
# ## workspace-ops.sh - manage this stack's Coder workspace lifecycle.
#
# The question this answers is the one an operator asks from a phone or a terminal:
# "what workspaces does this stack hold, and can I start, stop, or create one?" Until
# now the answer lived only in the Coder UI. This CLI brings that door to the shell,
# through the same docker seams the rest of the stack uses, and authenticates with a
# short-lived token minted straight from Coder's database and deleted on the way out.
#
# Why a minted token and not a static one. The Coder API needs a session token, and
# this stack mints one only for the length of a template push (scripts/push-template.sh)
# and deletes it on the way out precisely because it is root-equivalent. So every verb
# here mints its own token for the length of the call and deletes the row on EXIT:
# openssl rand key pair, a hashed api_keys row scoped coder:all with a ~10 min life,
# session_token="<id>-<secret>" passed to the coder CLI as an environment variable
# (never argv, where `ps` would show it), and the row deleted on the way out. No static
# token is read from the environment, a file, or this tree, and no HTTP client is added:
# the mint and every state verb reuse scripts/lib/coder_api.sh (psql_sql, coder_exec).
#
# Why the verbs go through the coder container. A workspace is created and driven by the
# Coder server, which ships the coder CLI in its own container. So create/start/stop/delete
# run `coder ...` inside that container (scripts/lib/coder_api.sh's coder_exec), the way
# scripts/new-workspace.sh drives the create, and list/show read `coder list --output json`
# the same way. The database mint reaches Coder's Postgres through psql_sql, exactly as the
# push does.
#
# The tiers, which bind in chat (hermes/SOUL.md) and in the seed config:
#   - T0 free, read-only: list, show, auth-check.
#   - T1 approval, reversible: create, start, stop.
#   - T2 operator names it: delete, which always requires --yes and shows the exact
#     command and its blast radius before it runs.
#
# Usage (Bazel from a host shell; the second form runs inside the Hermes container, whose
# image ships no bazelisk - see docs/hermes.md):
#   bazelisk run //scripts:workspace-ops -- list
#   bazelisk run //scripts:workspace-ops -- show myrepo
#   bazelisk run //scripts:workspace-ops -- --dry-run create --template devcontainer myrepo
#   bazelisk run //scripts:workspace-ops -- start myrepo
#   bazelisk run //scripts:workspace-ops -- stop myrepo
#   bazelisk run //scripts:workspace-ops -- delete myrepo --yes
#   bazelisk run //scripts:workspace-ops -- auth-check myrepo
#   bazelisk run //scripts:workspace-ops -- --json list
#   bash "$STACK_HOST_PATH/scripts/workspace-ops.sh" list
#
# Subcommands:
#   list                              every workspace the minted identity can see
#   show WORKSPACE                    one workspace: owner, template, status
#   create [--template T] [--param k=v]... NAME
#                                     create a workspace (default template: workspace)
#   start WORKSPACE                   start a stopped workspace
#   stop WORKSPACE                    stop a running workspace (waits for the build)
#   delete WORKSPACE --yes            delete a workspace (irreversible; --yes required)
#   auth-check [WORKSPACE]            verify the minted token, and a workspace if named
#
# Options (these go before the subcommand; every word after it belongs to the verb, which
# is what lets `create --template devcontainer --param k=v NAME` keep its own flags):
#   --json            machine-readable output for the state verbs; prose goes to stderr,
#                     stdout stays a bare JSON document
#   --dry-run         print the command a mutating verb would run, and the mint shape,
#                     and change nothing
#   --as USER         mint the token as this Coder username (default: the site owner)
#   -h, --help        print this usage and exit 0
#
# Exit codes: 0 when the verb did its work or --dry-run printed; 1 when a workspace is
# missing or the token was denied; 2 on a bad subcommand or argument; 5 when the Docker
# daemon does not answer.

set -euo pipefail

SELF_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

# shellcheck source=lib/common.sh disable=SC1091
source "${SELF_DIR}/lib/common.sh"
# The docker reach seams (stack_ps, stack_container, psql_sql, psql_query, coder_exec)
# come from the same library the other Coder-facing CLIs use.
# shellcheck source=lib/coder_api.sh disable=SC1091
source "${SELF_DIR}/lib/coder_api.sh"
# The verb implementations and the token mint live in the lib twin; this script parses
# the command line, dispatches, and prints the summary.
# shellcheck source=lib/workspace_ops.sh disable=SC1091
source "${SELF_DIR}/lib/workspace_ops.sh"

JSON_MODE_WANTED=0
DRY_RUN="${DRY_RUN:-0}"
AS_USER="${AS_USER:-}"
VERB=""
ARGS=()

# @function usage
# Print the verb list, the option list and the exit-code contract on stdout.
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
usage: bazelisk run //scripts:workspace-ops [--json] [--dry-run] [--as USER]
                    [-h|--help] VERB [ARGS...]

Manages this stack's Coder workspace lifecycle through the stack's own docker seams.
Every verb authenticates with a short-lived session token minted straight from Coder's
database and deleted on the way out; no static token is read from the environment, a
file, or this tree.

Verbs:
  list                              every workspace the minted identity can see
  show WORKSPACE                    one workspace: owner, template, status
  create [--template T] [--param k=v]... NAME
                                    create a workspace (default template: workspace)
  start WORKSPACE                   start a stopped workspace
  stop WORKSPACE                    stop a running workspace (waits for the build)
  delete WORKSPACE --yes            delete a workspace (irreversible; --yes required)
  auth-check [WORKSPACE]            verify the minted token, and a workspace if named

Tiers: list, show and auth-check are read-only and free. create, start and stop are
reversible. delete is irreversible and always names --yes.

Options (these go before the verb):
  --json            machine-readable output; prose goes to stderr, stdout stays bare
  --dry-run         print the command a mutating verb would run, and change nothing
  --as USER         mint the token as this Coder username (default: the site owner)
  -h, --help        print this usage and exit 0

Inside the Hermes container, whose image has no bazelisk:
  bash "$STACK_HOST_PATH/scripts/workspace-ops.sh" list

Exit codes: 0 = verb ran or dry run; 1 = a workspace is missing or the token was denied;
2 = bad subcommand or argument; 5 = the Docker daemon does not answer.
USAGE
}

# @function parse_args
# Split argv into the global options, the verb, and the verb's own words. Options are
# read only before the subcommand, which is what lets every word after it reach the verb
# verbatim - `create --template devcontainer --param k=v NAME` must not have its own
# flags eaten here.
# Globals:
#   JSON_MODE_WANTED, DRY_RUN, AS_USER, VERB, ARGS
# Arguments:
#   $@ - the command line
# Outputs:
#   Nothing; sets the globals above
# Returns:
#   0; 2 on an unknown option, an unknown verb, or a bad --as username
parse_args() {
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --json) JSON_MODE_WANTED=1 ;;
      --dry-run) DRY_RUN=1 ;;
      --as)
        [ "$#" -ge 2 ] || {
          err "--as needs a username"
          return 2
        }
        case "$2" in
          '' | *[!A-Za-z0-9._@-]*)
            err "--as wants a Coder username (letters, digits, '.', '_', '@', '-'), got '$2'"
            return 2
            ;;
        esac
        AS_USER="$2"
        shift
        ;;
      -h | --help)
        usage
        exit 0
        ;;
      --) break ;;
      -*)
        err "unknown option '$1'"
        usage >&2
        return 2
        ;;
      *) break ;;
    esac
    shift
  done

  [ "$#" -gt 0 ] || {
    err "a verb is required (see --help)"
    usage >&2
    return 2
  }
  VERB="$1"
  shift
  case "${VERB}" in
    list | show | create | start | stop | delete | auth-check) ;;
    *)
      err "unknown subcommand '${VERB}' (see --help)"
      usage >&2
      return 2
      ;;
  esac
  ARGS=("$@")
  return 0
}

# @function main
# Parse the command line, route --json, dispatch one verb, and print the summary.
# Globals:
#   VERB, ARGS, JSON_MODE_WANTED
# Arguments:
#   $@ - the command line
# Outputs:
#   Whatever the verb prints, then the summary line
# Returns:
#   The verb's status; 2 when argv was unusable
main() {
  parse_args "$@" || return $?
  # A machine-readable verb must keep stdout to JSON alone, which is what common.sh's
  # log helpers do when JSON_MODE is set, so the prose falls to stderr.
  if [ "${JSON_MODE_WANTED}" = 1 ]; then
    # shellcheck disable=SC2034 # log() in scripts/lib/common.sh and the verbs are the readers
    JSON_MODE=1
  else
    unset JSON_MODE
  fi
  local rc=0
  case "${VERB}" in
    list) workspace_ops_verb_list ;;
    show) workspace_ops_verb_show "${ARGS[0]:-}" ;;
    create) workspace_ops_verb_create ${ARGS[@]+"${ARGS[@]}"} ;;
    start) workspace_ops_verb_start "${ARGS[0]:-}" ;;
    stop) workspace_ops_verb_stop "${ARGS[0]:-}" ;;
    delete) workspace_ops_verb_delete ${ARGS[@]+"${ARGS[@]}"} ;;
    auth-check) workspace_ops_verb_auth_check "${ARGS[0]:-}" ;;
  esac || rc=$?
  summary
  return "${rc}"
}

if [ "${BASH_SOURCE[0]}" = "${0}" ]; then
  main "$@"
fi
