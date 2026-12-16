#!/usr/bin/env bash
#
# ## pair/entrypoint.sh -- foreground entrypoint for the PAIR source-build image
#
# RUN THIS SERVICE WITH network_mode: host IN COMPOSE: upstream's inference
# proxies bind all interfaces but answer a plaintext request from any
# non-loopback address with 403 (docs/architecture.mdx, "Two Personalities on
# One Port"), so a bridge-networked container would 403 every request that
# arrives over the compose network. The parent wires the host networking.
#
# The main process is nvpair-ui-broker, upstream's backend entry point: it
# supervises the worker binaries in /opt/pair and shuts down on SIGTERM. Its
# logs go to stderr, so 2>&1 routes them to stdout.

set -euo pipefail

PAIR_BIN_DIR="/opt/pair"
PAIR_DATA_DIR="/var/lib/pair"
# Upstream has no environment knob for its ports (fixed defaults, editable
# only through the desktop UI; peer ports fixed 14318-14323). The default
# below is the broker's own OpenAI-compatible port, the surface a front door
# reaches, so the declared port and the port that answer are one; the
# Ollama-compatible twin answers on 11434.
PAIR_PORT="${PAIR_PORT:-1234}"
export PAIR_PORT

# @function main
# Create the data dir, point upstream's data-dir resolution at it, and exec
# the broker with explicit worker paths; the broker replaces this shell.
# Globals:
#   PAIR_BIN_DIR, PAIR_DATA_DIR, PAIR_PORT
# Arguments:
#   None
# Outputs:
#   the broker's own output on stdout
# Returns:
#   the broker's exit status
main() {
  # The broker resolves its data dir through XDG_CONFIG_HOME (upstream
  # services/shared/appdir), keeping every file PAIR writes under the mount.
  mkdir -p "${PAIR_DATA_DIR}"
  export XDG_CONFIG_HOME="${PAIR_DATA_DIR}"

  printf 'pair: declared port %s (compose wiring)\n' "${PAIR_PORT}"
  printf 'pair: data dir %s\n' "${PAIR_DATA_DIR}"

  exec "${PAIR_BIN_DIR}/nvpair-ui-broker" \
    --scanner-path "${PAIR_BIN_DIR}/nvpair-node-scanner" \
    --node-info-path "${PAIR_BIN_DIR}/nvpair-node-info" \
    --proxy-path "${PAIR_BIN_DIR}/nvpair-proxy" \
    --workload-manager-path "${PAIR_BIN_DIR}/nvpair-workload-manager" \
    --errors-path "${PAIR_BIN_DIR}/nvpair-errors" \
    --engine-manager-path "${PAIR_BIN_DIR}/nvpair-engine-manager" \
    --manual-nodes-path "${PAIR_BIN_DIR}/nvpair-manual-nodes" \
    --settings-path "${PAIR_BIN_DIR}/nvpair-node-settings" \
    --cluster-manager-path "${PAIR_BIN_DIR}/nvpair-cluster-manager" \
    --scheduler-path "${PAIR_BIN_DIR}/nvpair-job-scheduler" \
    2>&1
}

main
