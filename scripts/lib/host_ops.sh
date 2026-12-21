# shellcheck shell=bash
#
# ## host_ops.sh - host-ops allowlist and container transport (sourced; never executed)
#
# scripts/host-ops.sh runs the stack's allowlisted host commands inside the
# golden dev image, and both the allowlist and the docker argv live here so the
# list, the help text, and the run all read one definition: a stem that is not
# in HOST_OPS_ALLOWLIST runs nowhere.
#
# Invariants:
#   - Sourcing this file changes no shell options and runs no docker command.
#   - The allowlist is the twelve stems the seam names, in that order; each row
#     is "stem|tier|purpose", the built-in purpose being the fallback when the
#     checkout does not resolve or the stem's header cannot be read.
#   - Tier T1 is read or local-only; T2 is mutating. A purpose lifted from a
#     stem's own header comment is ASCII-folded, so the table never carries a
#     Unicode lookalike into a parsed line.
#
# Usage (after the repo-root cd):
#   # shellcheck source=lib/host_ops.sh disable=SC1091
#   source "scripts/lib/host_ops.sh"

# HOST_OPS_IMAGE_TAG - the golden dev image every run enters. No registry host
# and no dot in it, so the daemon reads it as a local name and never turns the
# run into a registry pull; build-dev-image.sh produces it.
HOST_OPS_IMAGE_TAG="evo-t1-dev:latest"

# HOST_OPS_DOCKER_SOCKET - the daemon socket every run mounts. The golden image
# sets no ENV DOCKER_HOST (images/dev/Dockerfile leaves the endpoint to the
# caller), so the container's docker CLI defaults to this path and the mount is
# the whole wiring.
HOST_OPS_DOCKER_SOCKET="/var/run/docker.sock"

# HOST_OPS_ALLOWLIST - "stem|tier|purpose", one row per stem, in the seam's
# order. The purposes are the stems' own header lines with their em dashes
# folded to ASCII; the dynamic read in host_ops_purpose keeps the list honest
# against drift, and these rows are the fallback that keeps `list` working when
# the checkout does not resolve.
HOST_OPS_ALLOWLIST=(
  "update-stack|T2|pull the latest stack code and deploy it, in one step."
  "push-template|T2|push the Coder templates and their routing descriptions"
  "refresh-configs|T2|re-materialize the stack's managed workspace configs."
  "update-configs|T2|bring a checkout's config in line after a git pull (entry point)"
  "pull-models|T2|pull OLLAMA_MODELS into the IPEX-LLM container"
  "storage-clean|T2|sweep stale files and re-sync configs in workspace storage."
  "new-workspace|T2|Create a Coder workspace for one git repository, in one command."
  "new-repo|T2|Create a new GitHub repository from the project template, in one command."
  "github-auth|T1|workspace GitHub credential doctor and one-line auth (entry point)"
  "test-in-image|T1|run the Bazel gates inside the golden dev image (entry point)."
  "subagent-check|T1|prove the subagent width a session actually gets"
  "build-dev-image|T1|build the local golden Coder workspace image"
)

# @function host_ops_stems
# Print the allowlisted stems, one per line, in the table's order.
# Globals:
#   HOST_OPS_ALLOWLIST
# Arguments:
#   None
# Outputs:
#   The stems on stdout
# Returns:
#   0
host_ops_stems() {
  printf '%s\n' "${HOST_OPS_ALLOWLIST[@]}" | cut -d'|' -f1
}

# @function host_ops_field
# Print one field of one stem's allowlist row: its tier or its built-in
# purpose. The built-in purpose, not the header read - host_ops_purpose is the
# function that prefers a header.
# Globals:
#   HOST_OPS_ALLOWLIST
# Arguments:
#   $1 - stem name
#   $2 - field name: tier or purpose
# Outputs:
#   The field's text on stdout, or nothing
# Returns:
#   0 when the stem is on the allowlist and the field is known; 1 otherwise
host_ops_field() {
  local stem="${1:-}" field="${2:-}" s t p
  [ -n "${stem}" ] || return 1
  case "${field}" in
    tier | purpose) ;;
    *) return 1 ;;
  esac
  while IFS='|' read -r s t p; do
    [ "${s}" = "${stem}" ] || continue
    if [ "${field}" = tier ]; then
      printf '%s\n' "${t}"
    else
      printf '%s\n' "${p}"
    fi
    return 0
  done < <(printf '%s\n' "${HOST_OPS_ALLOWLIST[@]}")
  return 1
}

# @function host_ops_is_allowed
# Say whether a stem is on the allowlist. This is the one gate `run` passes
# through: an unlisted stem never reaches the container.
# Globals:
#   HOST_OPS_ALLOWLIST
# Arguments:
#   $1 - stem name
# Outputs:
#   None
# Returns:
#   0 when the stem is listed, 1 otherwise
host_ops_is_allowed() {
  host_ops_field "${1:-}" tier >/dev/null
}

# @function host_ops_tier
# Print the tier a stem rides: T1 for read or local-only entries, T2 for the
# mutating ones.
# Globals:
#   HOST_OPS_ALLOWLIST
# Arguments:
#   $1 - stem name
# Outputs:
#   T1 or T2 on stdout, or nothing for an unlisted stem
# Returns:
#   0 when the stem is listed, 1 otherwise
host_ops_tier() {
  host_ops_field "${1:-}" tier
}

# @function host_ops_ascii_fold
# Fold the Unicode lookalikes a stack header can carry to their ASCII forms, so
# a purpose lifted from a header stays pure ASCII in a parsed line. The measured
# set today is the em dash alone (e2 80 94, in the push-template, pull-models,
# new-workspace and build-dev-image headers); the en dash, the curly quote
# family and the no-break space are folded too because the fold is generic over
# any future header, not because they are present.
# Globals:
#   None
# Arguments:
#   $1 - raw text
# Outputs:
#   The folded text on stdout
# Returns:
#   0
host_ops_ascii_fold() {
  local text="${1:-}" dq='"' sq="'"
  text="${text//$'\xe2\x80\x94'/-}"
  text="${text//$'\xe2\x80\x93'/-}"
  text="${text//$'\xe2\x80\x9c'/${dq}}"
  text="${text//$'\xe2\x80\x9d'/${dq}}"
  text="${text//$'\xe2\x80\x98'/${sq}}"
  text="${text//$'\xe2\x80\x99'/${sq}}"
  text="${text//$'\xc2\xa0'/ }"
  printf '%s\n' "${text}"
}

# @function host_ops_header_purpose
# Print the one-line purpose a stem's own header comment states: the
# "# ## <stem>.sh <separator> <purpose>" line, separator stripped and the text
# ASCII-folded. Every allowlisted script ships that line, so the header is the
# source of record for what a stem does; this function reads it and never
# guesses.
# Globals:
#   None
# Arguments:
#   $1 - stem name
#   $2 - path to the stem's script
# Outputs:
#   The purpose on stdout, or nothing
# Returns:
#   0 when the header line was found; 1 otherwise
host_ops_header_purpose() {
  local stem="${1:-}" file="${2:-}" line=""
  [ -n "${stem}" ] && [ -n "${file}" ] && [ -f "${file}" ] || return 1
  line="$(grep -m1 "^#[[:space:]]*##[[:space:]]*${stem}\.sh" "${file}" 2>/dev/null |
    sed -E "s/^#[[:space:]]*##[[:space:]]*${stem}\.sh[[:space:]]*//")" || line=""
  [ -n "${line}" ] || return 1
  line="$(host_ops_ascii_fold "${line}")"
  # The separator is a dash run ("-", "--", or the folded em dash), so strip it
  # with the spaces around it and keep the purpose text as the header states it.
  line="$(printf '%s\n' "${line}" | sed -E 's/^[[:space:]]*-*[[:space:]]*//')"
  [ -n "${line}" ] || return 1
  printf '%s\n' "${line}"
}

# @function host_ops_purpose
# Print the one-line purpose of one stem: its header comment when the checkout
# resolves and the file is there, the built-in row otherwise. The fallback is
# what keeps `list` and the help text working from a bare runfiles copy.
# Globals:
#   HOST_OPS_ALLOWLIST
# Arguments:
#   $1 - stem name
#   $2 - the scripts directory to read the header from; optional, empty means
#        the built-in row
# Outputs:
#   The purpose on stdout, or nothing for an unlisted stem
# Returns:
#   0 when a purpose was found; 1 otherwise
host_ops_purpose() {
  local stem="${1:-}" dir="${2:-}" file="" purpose=""
  if [ -n "${stem}" ] && [ -n "${dir}" ] && [ -f "${dir}/${stem}.sh" ]; then
    file="${dir}/${stem}.sh"
    purpose="$(host_ops_header_purpose "${stem}" "${file}")" || purpose=""
  fi
  if [ -z "${purpose}" ]; then
    purpose="$(host_ops_field "${stem}" purpose)"
  fi
  [ -n "${purpose}" ] || return 1
  printf '%s\n' "${purpose}"
}

# @function host_ops_build_run_argv
# Fill HOST_OPS_DOCKER_ARGV with the exact docker run argv for one stem: the
# golden image, this checkout bind-mounted at its IDENTICAL host path (not a
# rewrite like test-in-image's /work, so the stem's own path arithmetic - its
# images/, its .env lookups, bazel's workspace - sees the tree where it expects
# it), the host's docker socket at the image's default endpoint, the checkout
# root as the workdir, and the stem's own words after bazelisk run. HOME=/tmp
# and USER give bazelisk a writable home and a name for a uid the image passwd
# file does not list, the way test-in-image does it. DOCKER_HOST is deliberately
# NOT forwarded: the image sets none, so a workspace's DOCKER_HOST=tcp://dind
# cannot shadow the mounted socket, and no credential-bearing variable travels
# either - the argv is the whole contract, which is what makes printing it a
# dry run that carries no secret.
# Globals:
#   HOST_OPS_IMAGE_TAG, HOST_OPS_DOCKER_SOCKET
# Arguments:
#   $1 - proven checkout root (the source of both bind mounts' host side)
#   $2 - allowlisted stem name
#   $3... - the stem's own argv, passed through verbatim
# Outputs:
#   Nothing on stdout; fills HOST_OPS_DOCKER_ARGV
# Returns:
#   0; 1 when the root or the stem is empty
host_ops_build_run_argv() {
  local root="${1:-}" stem="${2:-}" user="" user_name=""
  [ -n "${root}" ] && [ -n "${stem}" ] || return 1
  shift 2
  user="$(id -u):$(id -g)"
  # USER gives bazelisk a name for the runner uid, which the golden image passwd
  # file does not list. Resolve it so the lookup can never fail the call: a uid
  # with no passwd name (a CI runner uid such as 1001) makes `id -un` exit
  # non-zero, and a failing command substitution inside this array assignment
  # aborts the whole call under `set -e`. Fall back to the numeric uid, which
  # `id -u` always answers.
  user_name="${USER:-$(id -un 2>/dev/null || true)}"
  [ -n "${user_name}" ] || user_name="$(id -u)"
  HOST_OPS_DOCKER_ARGV=(
    docker run --rm
    --user "${user}"
    -v "${root}:${root}"
    -v "${HOST_OPS_DOCKER_SOCKET}:/var/run/docker.sock"
    -w "${root}"
    -e "HOME=/tmp"
    -e "USER=${user_name}"
    --add-host=host.docker.internal:host-gateway
    "${HOST_OPS_IMAGE_TAG}"
    bazelisk run "//scripts:${stem}"
  )
  if [ "$#" -gt 0 ]; then
    HOST_OPS_DOCKER_ARGV+=(-- "$@")
  fi
  return 0
}

# @function host_ops_dry_run_line
# Print the argv HOST_OPS_DOCKER_ARGV holds as one shell-quoted line, so the
# dry run prints the exact docker run line and nothing else. Every word goes
# through %q, so the line is re-runnable verbatim whatever the paths hold.
# Globals:
#   HOST_OPS_DOCKER_ARGV
# Arguments:
#   None
# Outputs:
#   The docker run line on stdout
# Returns:
#   0
host_ops_dry_run_line() {
  local word line=""
  for word in "${HOST_OPS_DOCKER_ARGV[@]}"; do
    line+=" $(printf '%q' "${word}")"
  done
  printf '%s\n' "${line# }"
}
