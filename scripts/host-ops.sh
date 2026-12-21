#!/usr/bin/env bash
# shellcheck shell=bash
#
# ## host-ops.sh - run the allowlisted stack-host commands inside the golden dev container.
#
# Why this exists: the stack host's CLIs (update-stack, push-template,
# refresh-configs, and the rest of the twelve below) assume the host shell has
# the stack's tools and a proven checkout. An operator or an assistant
# container that holds the host's docker socket and this checkout, but not that
# shell, still has to run them. This CLI puts them inside the golden dev image
# (images/dev/Dockerfile, evo-t1-dev:latest) - the same image Coder workspaces
# boot and GitHub Actions builds - with the checkout bind-mounted at its
# identical host path and the host's docker socket mounted, so a stem sees the
# daemon and the tree it would see on the host. The container shape copies
# scripts/test-in-image.sh: same image, same uid:gid user, same host-gateway
# mapping, the workdir the checkout root.
#
# Why the allowlist is closed: the container runs with the host's docker
# socket, which is root-equivalent on the daemon, so the command is never
# arbitrary. `run` accepts the twelve stems scripts/lib/host_ops.sh lists and
# nothing else; a stem outside the set exits 2 naming the set.
#
# Why check and --dry-run exist: the three things a run needs - an answering
# daemon, the golden tag, a proven checkout - are the three things a failed run
# discovers late and expensively. check probes all three read-only and exits 0
# only when all three hold; --dry-run prints the exact docker run line without
# starting anything. The dry-run output carries no secret because the container
# receives HOME and USER only: no credential-bearing variable is forwarded, and
# the argv is the whole contract.
#
# Usage (Bazel from a host shell; the second form is for a container that holds
# bash and the checkout but no bazelisk):
#   bazelisk run //scripts:host-ops -- check
#   bazelisk run //scripts:host-ops -- list
#   bazelisk run //scripts:host-ops -- run update-stack -- --dry-run
#   bash "$STACK_HOST_PATH/scripts/host-ops.sh" --dry-run run push-template
#
# Verbs:
#   check                    daemon up/down, golden image present/missing,
#                            checkout resolves/absent; exit 0 only when all
#                            three hold
#   list                     the allowlist as "stem - purpose" lines
#   run STEM [-- ARGS...]    run an allowlisted stem in the container; every
#                            word after the stem belongs to the stem, and the
#                            first -- is this CLI's separator
#
# Options (every one of these goes before the verb; every word after it belongs
# to the verb, which is what lets `run github-auth -- check --source=env` keep
# the flags that belong to github-auth):
#   --dry-run                print the exact docker run line and change nothing
#   --json                   machine-readable check and list; report lines go
#                            to stderr so stdout stays parseable
#   -h, --help               print this usage and exit 0
#
# The mutating entries are tier T2 and the help names the tier per stem, so the
# operator sees the tier before the run.
#
# Exit codes: 0 when the verb ran or the dry run printed; 1 when check found a
# failure or the run's command failed; 2 on a bad verb, stem, or option; 5 when
# run has no proven checkout (no docker-compose.yml marker).

set -euo pipefail

SELF_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

# shellcheck source=lib/common.sh disable=SC1091
source "${SELF_DIR}/lib/common.sh"
# The allowlist, the tiers, the purposes, and the docker argv live in the lib,
# so `list`, the help text, and `run` all read one definition of what is
# allowed.
# shellcheck source=lib/host_ops.sh disable=SC1091
source "${SELF_DIR}/lib/host_ops.sh"

JSON_MODE_WANTED=0
DRY_RUN=0
VERB=""
ARGS=()

# @function usage
# Print the verb list, the allowlist with its per-stem tier and purpose, the
# flag list and the exit-code contract on stdout. The allowlist rows are built
# from the lib at print time, so the help cannot drift from what `run` accepts.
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
usage: bazelisk run //scripts:host-ops [--dry-run] [--json] [-h|--help]
       VERB [ARGS...]

Runs the allowlisted stack-host commands inside the golden dev container
(images/dev/Dockerfile, evo-t1-dev:latest) with this checkout bind-mounted at
its identical host path and the host's docker socket mounted, so a stack-host
command sees the daemon and the operator's tree from inside the image.

Verbs:
  check               probe the three things a run needs - the docker daemon
                      (up/down), the golden image (present/missing), and the
                      checkout (resolves/absent); exit 0 only when all three
                      hold
  list                the allowlist, one "stem - purpose" line per stem
  run STEM [-- ARGS...]
                      run an allowlisted stem inside the container; every word
                      after the stem belongs to the stem, and the first -- is
                      this CLI's separator

Allowlist (T1 = read or local-only, T2 = mutating):
USAGE
  local stem
  while IFS= read -r stem; do
    [ -n "${stem}" ] || continue
    printf '  %-16s %-3s %s\n' "${stem}" "$(host_ops_tier "${stem}")" \
      "$(host_ops_purpose "${stem}")"
  done < <(host_ops_stems)
  cat <<'USAGE'

Options (every one of these goes before the verb): --dry-run prints the exact
docker run line and changes nothing; --json makes check and list
machine-readable; -h/--help prints this usage. The dry-run output carries no
secret: the container receives HOME and USER only, never a credential-bearing
variable.

Exit codes: 0 = the verb ran or the dry run printed; 1 = check found a failure,
or the run's command failed; 2 = a bad verb, stem, or option; 5 = run has no
proven checkout.
USAGE
}

# @function verb_check
# Answer "can a run start" with one line per thing it needs: the docker daemon
# (up/down), the golden image (present/missing), and the checkout (resolves/
# absent). Every probe is read-only; nothing is built and nothing is started.
# A shell inside a workspace is told its docker addresses that container's own
# daemon, which is the normal state there and not an outage - the same caveat
# scripts/coder-sessions.sh prints.
# Globals:
#   CODER_WORKSPACE_ID, EVO_T1_DEVCONTAINER, SELF_DIR, HOST_OPS_IMAGE_TAG
# Arguments:
#   None
# Outputs:
#   The readiness report on stdout, or one JSON object under --json
# Returns:
#   0 when all three hold; 1 when any of them fails
verb_check() {
  local root="" daemon="down" image="missing" checkout="absent"
  section "host-ops readiness"
  if [ -n "${CODER_WORKSPACE_ID:-}" ] || [ -n "${EVO_T1_DEVCONTAINER:-}" ]; then
    note "this shell is inside a workspace/dev container, so docker addresses that container's own daemon or none at all, not the stack host's; run this on the stack host"
  fi

  phase "docker daemon"
  if ! has_tool docker; then
    fail_item "docker daemon down: the docker CLI is not on PATH"
  elif capped_run 30 docker info >/dev/null 2>&1; then
    daemon="up"
    ok "docker daemon up"
  else
    fail_item "docker daemon down: docker info does not answer"
  fi

  phase "golden image ${HOST_OPS_IMAGE_TAG}"
  if [ "${daemon}" = up ]; then
    if docker image inspect "${HOST_OPS_IMAGE_TAG}" --format '{{.Id}}' >/dev/null 2>&1; then
      image="present"
      ok "golden image ${HOST_OPS_IMAGE_TAG} present"
    else
      fail_item "golden image ${HOST_OPS_IMAGE_TAG} missing: build it with build-dev-image, or let test-in-image build it once"
    fi
  else
    fail_item "golden image ${HOST_OPS_IMAGE_TAG} missing: the daemon does not answer, so the tag cannot be inspected"
  fi

  phase "checkout"
  # resolve_checkout's own error line would double this one, so its stderr is
  # dropped and the fail_item below states the same fact in the report's voice.
  root="$(resolve_checkout "${SELF_DIR}" 2>/dev/null)" || root=""
  if [ -n "${root}" ]; then
    checkout="${root}"
    ok "checkout resolves at ${root}"
  else
    fail_item "checkout absent: no proven checkout holds docker-compose.yml"
  fi

  if [ -n "${JSON_MODE:-}" ]; then
    printf '{"daemon":%s,"image":%s,"checkout":%s,"ok":%s}\n' \
      "$(json_value "${daemon}")" "$(json_value "${image}")" \
      "$(json_value "${checkout}")" \
      "$([ "${SUMMARY_FAIL:-0}" = 0 ] && printf 'true' || printf 'false')"
  fi
  summary
  [ "${SUMMARY_FAIL:-0}" = 0 ]
}

# @function verb_list
# Print the allowlist as one "stem - purpose" line per stem, the purpose read
# from each stem's own header comment when the checkout resolves and from the
# lib's built-in row otherwise. The tier stays in the help text, where the
# operator reads it before the run.
# Globals:
#   SELF_DIR, JSON_MODE
# Arguments:
#   None
# Outputs:
#   The allowlist on stdout, or one JSON array under --json
# Returns:
#   0 always: the allowlist is fixed data, so there is nothing to fail
verb_list() {
  local root="" scripts_dir="" stem purpose count=0 first=1
  root="$(resolve_checkout "${SELF_DIR}" 2>/dev/null)" || root=""
  [ -n "${root}" ] && scripts_dir="${root}/scripts"
  section "host-ops allowlist"
  if [ -z "${root}" ]; then
    note "checkout unresolved: purposes are the built-in rows"
  fi
  if [ -n "${JSON_MODE:-}" ]; then
    printf '['
    while IFS= read -r stem; do
      [ -n "${stem}" ] || continue
      [ "${first}" = 1 ] || printf ','
      first=0
      printf '{"stem":"%s","tier":"%s","purpose":"%s"}' \
        "$(json_escape "${stem}")" "$(json_escape "$(host_ops_tier "${stem}")")" \
        "$(json_escape "$(host_ops_purpose "${stem}" "${scripts_dir}")")"
    done < <(host_ops_stems)
    printf ']\n'
    return 0
  fi
  while IFS= read -r stem; do
    [ -n "${stem}" ] || continue
    purpose="$(host_ops_purpose "${stem}" "${scripts_dir}")"
    log "${stem} - ${purpose}"
    count=$((count + 1))
  done < <(host_ops_stems)
  ok "${count} allowlisted stems"
  summary
}

# @function verb_run
# Run one allowlisted stem inside the golden container. The stem must be on the
# allowlist - anything else exits 2 naming the set - and every word after the
# stem passes through to it verbatim. With --dry-run the exact docker run line
# prints and nothing starts; the line carries no secret because the argv is the
# whole contract (see host_ops_build_run_argv). A failed command's status is
# reported and the CLI exits 1, so the exit-code contract stays 0/1/2/5.
# Globals:
#   DRY_RUN, SELF_DIR, HOST_OPS_IMAGE_TAG, HOST_OPS_DOCKER_ARGV
# Arguments:
#   $1 - stem name; $2... - the stem's own argv
# Outputs:
#   The command's own output, or the dry-run line under --dry-run
# Returns:
#   0 on success or a printed dry run; 1 when the command failed; 2 on a missing
#   or unlisted stem; 5 when no checkout can be proven
verb_run() {
  local stem="${1:-}" tier="" root="" rc=0
  shift || true
  if [ -z "${stem}" ]; then
    err "run needs a stem (see 'list')"
    return 2
  fi
  if ! host_ops_is_allowed "${stem}"; then
    err "unknown stem '${stem}': it is not on the allowlist"
    local stems
    stems="$(host_ops_stems | tr '\n' ' ')"
    note "allowlist: ${stems% }"
    note "run 'list' for the table with tiers and purposes"
    return 2
  fi
  root="$(resolve_checkout "${SELF_DIR}")" || exit 5
  tier="$(host_ops_tier "${stem}")"
  if [ "${tier}" = T2 ]; then
    note "${stem} is tier T2 (mutating): it changes the running stack, the Coder server, GitHub, or persistent storage"
  fi
  host_ops_build_run_argv "${root}" "${stem}" "$@"
  if [ "${DRY_RUN}" = 1 ]; then
    if [ -n "${JSON_MODE:-}" ]; then
      printf '{"dry_run":true,"command":"%s"}\n' \
        "$(json_escape "$(host_ops_dry_run_line)" 0)"
    else
      log "dry run: $(host_ops_dry_run_line)"
      ok "dry run: nothing started"
      summary
    fi
    return 0
  fi
  phase "run ${stem} in ${HOST_OPS_IMAGE_TAG}"
  "${HOST_OPS_DOCKER_ARGV[@]}" || rc=$?
  if [ "${rc}" != 0 ]; then
    err "${stem} exited ${rc} inside ${HOST_OPS_IMAGE_TAG}"
    return 1
  fi
  ok "${stem} completed in ${HOST_OPS_IMAGE_TAG}"
  summary
}

# @function parse_args
# Split argv into the option set, the verb, and the verb's own words. Options
# are read only before the verb, which is what lets every word after it reach
# the verb verbatim - `run github-auth -- check --source=env` must not have its
# own flags eaten here.
# Globals:
#   JSON_MODE_WANTED, DRY_RUN, VERB, ARGS
# Arguments:
#   $@ - the command line
# Outputs:
#   Nothing; sets the globals above
# Returns:
#   0; 2 on an unknown option, a missing verb, or an unusable verb
parse_args() {
  local -a pre=()
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --json) JSON_MODE_WANTED=1 ;;
      --dry-run) DRY_RUN=1 ;;
      -h | --help)
        usage
        exit 0
        ;;
      --*)
        err "unknown option '$1'"
        usage >&2
        return 2
        ;;
      *) break ;;
    esac
    shift
  done

  while [ "$#" -gt 0 ] && [ "$1" != "--" ]; do
    pre+=("$1")
    shift
  done
  [ "${#pre[@]}" -gt 0 ] || {
    err "host-ops needs a verb: check, list or run <stem>"
    usage >&2
    return 2
  }
  VERB="${pre[0]}"
  case "${VERB}" in
    check | list | run) ;;
    *)
      err "unknown verb '${VERB}' (see --help)"
      usage >&2
      return 2
      ;;
  esac
  local i=1
  while [ "${i}" -lt "${#pre[@]}" ]; do
    ARGS+=("${pre[${i}]}")
    i=$((i + 1))
  done
  if [ "$#" -gt 0 ] && [ "$1" = "--" ]; then
    shift
    while [ "$#" -gt 0 ]; do
      ARGS+=("$1")
      shift
    done
  fi
  return 0
}

# @function main
# Dispatch one verb.
# Globals:
#   VERB, ARGS, JSON_MODE_WANTED
# Arguments:
#   $@ - the command line
# Outputs:
#   Whatever the verb prints
# Returns:
#   The verb's status; 2 when argv was unusable
main() {
  parse_args "$@" || return $?
  # A machine-readable verb must keep stdout to JSON alone, which is what
  # common.sh's report helpers do when JSON_MODE is set.
  if [ "${JSON_MODE_WANTED}" = 1 ]; then
    JSON_MODE=1
  else
    unset JSON_MODE
  fi
  case "${VERB}" in
    check) verb_check ;;
    list) verb_list ;;
    run) verb_run "${ARGS[@]+"${ARGS[@]}"}" ;;
  esac
  # Read back rather than trust the wanted-flag: --json is only machine-readable
  # for the verbs that emit a document, and saying so belongs after the verb ran.
  if [ -n "${JSON_MODE:-}" ] && [ "${VERB}" != check ] && [ "${VERB}" != list ]; then
    warn "--json is machine-readable for check and list only; run printed the command's own output"
  fi
}

if [ "${BASH_SOURCE[0]}" = "${0}" ]; then
  main "$@"
fi
