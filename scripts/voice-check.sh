#!/usr/bin/env bash
#
# ## voice-check.sh - validate the voice profile's wiring offline, and probe it on request
#
# The voice profile is off by default, and an opt-in profile is the kind of thing
# that rots quietly: the compose service loses its `profiles:` line and starts with
# the core stack, or one env twin falls a key behind the other and the setting takes
# its default without anyone noticing - a pair of twins that are both missing the
# same key compare byte-identical, so `cmp` on them cannot see it. This is the check
# that names those before an operator turns VOICE_ENABLED on and meets them at
# runtime instead.
#
# The predicates live in scripts/lib/voice_check.sh, where a Bats suite can reach
# each one; this file is the ingress that resolves a checkout and runs them.
#
# Offline by default. docker-compose.yml and the two env twins answer the whole
# offline question, so a plain run costs no network and is safe in a gate. --probe is
# the one flag that opens a socket, and it is a flag rather than a default because
# the check has no reason to reach out unless the operator asked what is listening.
# What it probes is the Realtime WebSocket, because the voice server exposes no HTTP
# health endpoint on its port; there is no HTTP 200 to fall back on.
#
# Usage:
#   bazelisk run //scripts:voice-check
#   bazelisk run //scripts:voice-check -- --probe
#   bazelisk run //scripts:voice-check -- --probe --host 10.0.0.5 --port 8765
#
# Exit codes: 0 clean, 1 findings, 2 the check could not run (no checkout, bad argument).

set -euo pipefail

SELF_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

# shellcheck source=lib/common.sh disable=SC1091
source "${SELF_DIR}/lib/common.sh"
# This CLI has no --json mode: a leftover JSON_MODE would route every report
# line to stderr and leave stdout empty.
unset JSON_MODE

# shellcheck source=lib/voice_check.sh disable=SC1091
source "${SELF_DIR}/lib/voice_check.sh"

# resolve_checkout's own marker is docker-compose.yml, which is also the first file
# the offline checks read, so a checkout that resolves is a checkout that can be
# audited. The two files it looks for are read relative to this directory.
CHECKOUT="$(resolve_checkout "${SELF_DIR}")" || {
  err "no checkout: run this inside the clone"
  exit 2
}
cd "${CHECKOUT}" || {
  err "cannot enter ${CHECKOUT}"
  exit 2
}

# @function main
# Run the offline checks, then the probe when the operator asked for it.
# Globals:
#   CHECKOUT, COMPOSE_FILE, DO_PROBE
# Arguments:
#   None (argv is parsed by the caller)
# Outputs:
#   The section report and the closing summary
# Returns:
#   0 clean, 1 findings, 2 the check could not run
main() {
  local voice_section
  voice_section="$(voice_service_section)" || voice_section=""

  section "Compose voice service"
  audit_compose_voice_service "${voice_section}"

  section "Env twins"
  audit_env_twins

  if [ "${DO_PROBE}" -eq 1 ]; then
    section "Realtime endpoint"
    probe_realtime_endpoint
  else
    # Said out loud rather than left to inference: a clean offline run looks the
    # same as a clean probed one, and only one of them contacted anything.
    note "offline run, no socket opened; --probe is the flag that reaches the network"
  fi

  summary "start the voice profile, then re-run with --probe to confirm the Realtime endpoint answers"
  [ "${SUMMARY_FAIL:-0}" -eq 0 ] || exit 1
}

parse_args "$@"
main
