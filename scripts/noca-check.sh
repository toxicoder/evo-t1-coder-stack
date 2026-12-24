#!/usr/bin/env bash
# shellcheck shell=bash
#
# ## noca-check.sh - prove whether the NOCA integration on this machine is wired.
#
# One read-only sweep of the NVIDIA NOCA install this stack wires in: is the
# `noca` CLI on PATH and answering, is the OpenShell gateway running, are the
# two router routes (noca/planning -> agent, noca/general -> agent-swarm)
# wired to the loopback LiteLLM provider, does LiteLLM answer on
# 127.0.0.1:4000, and what do the MCP and VM registries hold. Every probe is
# a read-only `noca` verb or one unauthenticated HTTP GET; nothing here
# mutates a provider, a route, a gateway, or a VM.
#
# The wiring itself is never run by this script: --print-wiring prints the
# provider and route commands the operator (or a skill) runs by hand, and it
# works with noca absent from PATH.
#
# A missing `noca` binary is a not-measured state, never a failure: the run
# notes it, prints the summary, and exits 0 -- the same contract
# search-check.sh keeps for a missing curl.
#
# Usage (Bazel is the entry point; every example is the whole command):
#   bazelisk run //scripts:noca-check
#   bazelisk run //scripts:noca-check -- --json
#   bazelisk run //scripts:noca-check -- --print-wiring
#   bazelisk run //scripts:noca-check -- --help
#
# Options (accepted anywhere in argv):
#   --json           one flat JSON object on stdout with the three summary
#                    counts; the phase output is not printed in this mode and
#                    every prose line goes to stderr instead, so `2>/dev/null`
#                    silences the commentary and `| jq` still parses. The exit
#                    code does not change.
#   --print-wiring   print the pinned provider and route wiring commands and
#                    exit 0, without requiring noca on PATH.
#   -h, --help       print this usage and exit 0
#
# Exit codes: 0 when every probe answered, when the only findings were
# warnings (gateway not running, LiteLLM down), or when noca is absent and
# nothing could be measured; 1 when a probe found a failure (a missing route,
# a router verb that errored); 2 on a usage error (an unknown flag), always
# before the first probe.

set -euo pipefail

SELF_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

# @function resolve_repo_root
# Print the checkout root this run reads from: the first candidate that holds a
# docker-compose.yml marker. A Bazel sandbox holds a COPY of the tree, so the
# probe is a marker file and never a cwd assumption (project-conventions.md).
# Globals:
#   REPO_ROOT, GITHUB_WORKSPACE, PWD, SELF_DIR
# Arguments:
#   None
# Outputs:
#   The root on stdout, or one complaint line on stderr
# Returns:
#   0 with the root, 5 when no candidate holds the marker
resolve_repo_root() {
  local -a candidates=()
  local candidate
  if [ -n "${REPO_ROOT:-}" ]; then
    candidates+=("${REPO_ROOT}")
  fi
  if [ -n "${GITHUB_WORKSPACE:-}" ]; then
    candidates+=("${GITHUB_WORKSPACE}")
  fi
  # PWD first of the two path probes: under `bazelisk run` the cwd is the
  # checkout, and the two SELF_DIR candidates are what a runfiles copy or a
  # foreign cwd falls back to.
  candidates+=("${PWD}" "${SELF_DIR}" "${SELF_DIR}/..")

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

# @function find_lib
# Print the path one sourced lib is reachable from: the resolved root first,
# then this script's own directory. Under `bazelisk run //scripts:noca-check`
# both exist inside the runfiles copy, and this is the only reason they do:
# the sourced half has to be found by probing, not assumed.
# Globals:
#   SELF_DIR
# Arguments:
#   $1 - lib file name, relative to the lib directory
#   $2 - resolved repo root, possibly empty
# Outputs:
#   The lib path on stdout, or one complaint line on stderr
# Returns:
#   0 when the lib was found, 1 otherwise
find_lib() {
  local name="$1" root="${2:-}" candidate
  local -a candidates=()
  if [ -n "${root}" ]; then
    candidates+=("${root}/scripts/lib/${name}")
  fi
  candidates+=("${SELF_DIR}/lib/${name}")

  for candidate in "${candidates[@]}"; do
    if [ -f "${candidate}" ]; then
      printf '%s\n' "${candidate}"
      return 0
    fi
  done
  printf 'error: %s is not reachable from %s\n' "${name}" "${candidates[*]}" >&2
  return 1
}

REPO_ROOT_RESOLVED="$(resolve_repo_root || true)"
COMMON_LIB="$(find_lib common.sh "${REPO_ROOT_RESOLVED}")" || {
  printf 'error: noca-check cannot run without its helpers: no scripts/lib/common.sh above\n' >&2
  exit 1
}

# shellcheck source=lib/common.sh disable=SC1091
source "${COMMON_LIB}"

NOCA_LIB="$(find_lib noca.sh "${REPO_ROOT_RESOLVED}")" || {
  printf 'error: noca-check cannot run without its probes: no scripts/lib/noca.sh above\n' >&2
  exit 1
}

# shellcheck source=lib/noca.sh disable=SC1091
source "${NOCA_LIB}"

# @function usage
# Print the flag list and the exit-code contract on stdout.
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
usage: bazelisk run //scripts:noca-check -- [--json] [--print-wiring] [--help]

Proves whether the NOCA integration on this machine is wired, with one
read-only phase per surface: install (noca on PATH and answering), gateway
(lifecycle), router (status, the noca/planning and noca/general routes, and
the provider list), litellm (one unauthenticated liveliness GET on
127.0.0.1:4000), mcp, and vm. Nothing is mutated and no credential value is
ever printed: the wiring names LITELLM_MASTER_KEY by name only.

Options: --json (one flat object on stdout; the phases are not printed and
the prose goes to stderr), --print-wiring (print the pinned provider and
route wiring commands and exit 0, without requiring noca on PATH),
-h/--help.

A missing noca binary is not a failure: the run notes it, prints the summary,
and exits 0. Gateway-not-running and LiteLLM-down are warnings too.

Exit codes: 0 = ok, warning-only, or not measured; 1 = a failure was found;
2 = usage error.

Run it as a Bazel target from anywhere:
  bazelisk run //scripts:noca-check
  bazelisk run //scripts:noca-check -- --json
  bazelisk run //scripts:noca-check -- --print-wiring
USAGE
}

# @function usage_error
# Print one usage complaint and exit, so a typo cannot be mistaken for a result.
# Globals:
#   None
# Arguments:
#   $* - the complaint, without the "error: " prefix
# Outputs:
#   The complaint on stderr, plus the usage block on stdout
# Returns:
#   Does not return; exits 2
usage_error() {
  err "$*"
  usage
  exit 2
}

while [ "$#" -gt 0 ]; do
  case "$1" in
    --json)
      JSON_MODE=1
      shift
      ;;
    --print-wiring)
      # Wiring is printed, never run, and needs no binary on PATH: the whole
      # contract is the three pinned commands.
      noca_print_wiring
      exit 0
      ;;
    -h | --help)
      usage
      exit 0
      ;;
    *)
      usage_error "unknown argument '$1' (see --help)"
      ;;
  esac
done

# ── the sweep ────────────────────────────────────────────────────────────────

if ! has_tool noca; then
  # Nothing can be measured, which is a "not yet" state and not a failure: the
  # same contract search-check.sh keeps for a missing curl. Printed through
  # `note` so --json keeps stdout clean, and exit 0 is reserved for "every
  # probe answered or nothing could be measured".
  section "install"
  note "noca is not on PATH, so nothing was measured; wire the router with: bazelisk run //scripts:noca-check -- --print-wiring"
  summary
  # --json still owes the caller one flat object even when nothing was measured:
  # the counts are zero, and stdout stays machine-parseable for `| jq`.
  if [ -n "${JSON_MODE:-}" ]; then
    printf '{"ok":%s,"warnings":%s,"failed":%s}\n' \
      "${SUMMARY_OK:-0}" "${SUMMARY_WARN:-0}" "${SUMMARY_FAIL:-0}"
  fi
  exit 0
fi

noca_probe_install
noca_probe_gateway
noca_probe_router
noca_probe_litellm
noca_probe_mcp
noca_probe_vm

if [ -z "${JSON_MODE:-}" ]; then
  ok "noca-check"
fi

if [ -n "${JSON_MODE:-}" ]; then
  section "report"
  printf '{"ok":%s,"warnings":%s,"failed":%s}\n' \
    "${SUMMARY_OK:-0}" "${SUMMARY_WARN:-0}" "${SUMMARY_FAIL:-0}"
fi

if [ "${SUMMARY_FAIL:-0}" != "0" ]; then
  summary "bazelisk run //scripts:noca-check -- --print-wiring"
  exit 1
fi
summary
exit 0
