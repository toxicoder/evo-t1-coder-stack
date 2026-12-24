# shellcheck shell=bash
#
# ## noca.sh - NOCA probe and wiring helpers for scripts/noca-check.sh (sourced; never executed)
#
# Invariants:
#   - Sourcing this file never changes shell options, cwd, or variables with side
#     effects; it deliberately omits `set -euo pipefail` and inherits the
#     caller's options, like every other file under scripts/lib/.
#   - Every probe is a read-only `noca` verb or one unauthenticated HTTP GET:
#     nothing here mutates a provider, a route, a gateway, or a VM.
#   - Credential values are never printed: the wiring names LITELLM_MASTER_KEY
#     by NAME only, and the provider list is reported as names and credential
#     status, never as key material.
#   - The helper output idioms (log/section/phase/ok/warn/note/fail_item) come
#     from scripts/lib/common.sh, which the caller sources first.
#
# Usage (from an entry script, after `set -euo pipefail` and sourcing common.sh):
#   # shellcheck source=lib/noca.sh disable=SC1091
#   source "scripts/lib/noca.sh"

# Per-command cap in seconds, applied through capped_run so a wedged noca
# verb cannot hold an operator's terminal past the sweep.
NOCA_CAP=20

# @function noca_print_wiring
# Print the pinned provider and route wiring commands, verbatim from the
# integration contract, one command per line. These are printed, never run:
# wiring the router is an operator (or skill) act, and --print-wiring must
# work with noca absent from PATH, so no probe happens here.
# Globals:
#   None
# Arguments:
#   None
# Outputs:
#   The provider create command and the two route add commands on stdout
# Returns:
#   0
noca_print_wiring() {
  printf '%s\n' \
    'noca router provider create --name litellm --type openai --base-url http://127.0.0.1:4000/v1 --api-key-env LITELLM_MASTER_KEY' \
    'noca router route add --alias noca/planning --provider litellm --model agent --timeout 120' \
    'noca router route add --alias noca/general --provider litellm --model agent-swarm --timeout 60'
}

# @function noca_probe_install
# Report the install phase: is noca on PATH, and does `noca version` answer.
# A missing binary is a not-measured state (a note, never a failure); the CLI
# guards the whole sweep for that case, and this check is the per-phase copy
# of it so the phase stays honest when read alone.
# Globals:
#   NOCA_CAP
# Arguments:
#   None
# Outputs:
#   The == install == section with the version line, or the not-measured note
# Returns:
#   0, always: a missing binary is a state, not a fault
noca_probe_install() {
  section "install"
  if ! has_tool noca; then
    note "noca is not on PATH: nothing could be measured"
    return 0
  fi
  phase "noca version"
  local out="" rc=0
  out="$(capped_run "${NOCA_CAP}" noca version 2>&1)" || rc=$?
  if [ "${rc}" != "0" ]; then
    fail_item "noca version did not run (status ${rc})"
  else
    log "${out}"
    ok "noca on PATH: $(printf '%s\n' "${out}" | head -n1)"
  fi
  return 0
}

# @function noca_probe_gateway
# Report the gateway phase: `noca gateway status`, with a lifecycle reading.
# Not running is a warning, never a failure: the router and the stack itself
# can be healthy while the OpenShell gateway waits to be started.
# Globals:
#   NOCA_CAP
# Arguments:
#   None
# Outputs:
#   The == gateway == section with the status output and a lifecycle verdict
# Returns:
#   0, always
noca_probe_gateway() {
  section "gateway"
  phase "noca gateway status"
  local out="" rc=0
  out="$(capped_run "${NOCA_CAP}" noca gateway status 2>&1)" || rc=$?
  log "${out}"
  if [ "${rc}" != "0" ]; then
    warn "noca gateway status exited ${rc}: the OpenShell gateway is not running or not answering"
  elif printf '%s\n' "${out}" | grep -qiE 'not running|stopped|inactive'; then
    warn "the gateway reports it is not running"
  else
    ok "gateway status read"
  fi
  return 0
}

# @function noca_probe_router
# Report the router phase: status, the two expected routes, and the provider
# list. The two aliases noca/planning (agent) and noca/general (agent-swarm)
# are the pinned contract, so a missing one is a failure; the provider list
# reports names and credential status only, never credential values.
# Globals:
#   NOCA_CAP
# Arguments:
#   None
# Outputs:
#   The == router == section with status, per-route verdicts, and the list
# Returns:
#   0, always: failures are recorded through fail_item, not returned
noca_probe_router() {
  section "router"
  local out="" rc=0 alias
  phase "noca router status"
  out="$(capped_run "${NOCA_CAP}" noca router status 2>&1)" || rc=$?
  log "${out}"
  if [ "${rc}" != "0" ]; then
    fail_item "noca router status exited ${rc}"
  fi

  phase "noca router route list"
  rc=0
  out="$(capped_run "${NOCA_CAP}" noca router route list 2>&1)" || rc=$?
  log "${out}"
  if [ "${rc}" != "0" ]; then
    fail_item "noca router route list exited ${rc}"
  else
    for alias in noca/planning noca/general; do
      if printf '%s\n' "${out}" | grep -q -- "${alias}"; then
        ok "route ${alias} is wired"
      else
        fail_item "route ${alias} is missing: wire it with --print-wiring"
      fi
    done
  fi

  phase "noca router provider list"
  rc=0
  out="$(capped_run "${NOCA_CAP}" noca router provider list 2>&1)" || rc=$?
  log "${out}"
  if [ "${rc}" != "0" ]; then
    fail_item "noca router provider list exited ${rc}"
  fi
  return 0
}

# @function noca_probe_litellm
# Report the LiteLLM phase: one unauthenticated liveliness GET on the loopback
# port the stack publishes. Down is a warning, never a failure: the router can
# be wired while the stack it points at is still coming up.
# Globals:
#   NOCA_CAP
# Arguments:
#   None
# Outputs:
#   The == litellm == section with the probe verdict
# Returns:
#   0, always
noca_probe_litellm() {
  section "litellm"
  phase "curl http://127.0.0.1:4000/health/liveliness"
  if ! has_tool curl; then
    note "curl is not on PATH: the LiteLLM liveliness probe was not measured"
    return 0
  fi
  if capped_run "${NOCA_CAP}" curl -fsS --noproxy '*' --max-time "${NOCA_CAP}" \
    http://127.0.0.1:4000/health/liveliness >/dev/null 2>&1; then
    ok "LiteLLM answers liveliness on 127.0.0.1:4000"
  else
    warn "LiteLLM does not answer http://127.0.0.1:4000/health/liveliness (down is a warning, never a failure)"
  fi
  return 0
}

# @function noca_probe_mcp
# Report the MCP phase: `noca mcp list`, with a note when the registry is
# empty rather than a failure -- an unwired sandbox has no MCP servers yet.
# Globals:
#   NOCA_CAP
# Arguments:
#   None
# Outputs:
#   The == mcp == section with the list output and an empty-registry note
# Returns:
#   0, always
noca_probe_mcp() {
  section "mcp"
  phase "noca mcp list"
  local out="" rc=0
  out="$(capped_run "${NOCA_CAP}" noca mcp list 2>&1)" || rc=$?
  log "${out}"
  if [ "${rc}" != "0" ]; then
    fail_item "noca mcp list exited ${rc}"
  elif [ -z "${out//[[:space:]]/}" ]; then
    note "the MCP registry is empty"
  else
    ok "MCP registry read"
  fi
  return 0
}

# @function noca_probe_vm
# Report the VM phase: `noca vm list`, with a note when no targets are
# registered rather than a failure -- BYOVM and Multipass targets are wired
# per deployment, and none is the state a fresh install legitimately holds.
# Globals:
#   NOCA_CAP
# Arguments:
#   None
# Outputs:
#   The == vm == section with the list output and a no-targets note
# Returns:
#   0, always
noca_probe_vm() {
  section "vm"
  phase "noca vm list"
  local out="" rc=0
  out="$(capped_run "${NOCA_CAP}" noca vm list 2>&1)" || rc=$?
  log "${out}"
  if [ "${rc}" != "0" ]; then
    fail_item "noca vm list exited ${rc}"
  elif [ -z "${out//[[:space:]]/}" ]; then
    note "no targets are registered"
  else
    ok "VM list read"
  fi
  return 0
}
