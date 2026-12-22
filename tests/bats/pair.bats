#!/usr/bin/env bats
# shellcheck shell=bash
#
# ## pair.bats -- hermetic pins for the PAIR source-build payload
#
# pair/Dockerfile, pair/entrypoint.sh and the docker-compose.yml pair: service
# block carry the PAIR contract, and none of it needs a daemon to check:
#
#   - the Dockerfile pins the upstream commit SHA in a comment (the resolved
#     commit of tag v1.1.1) and installs no npm or electron line in any
#     stage -- the desktop UI is an Electron app and stays out of the image;
#   - the builder is the pinned golang image and the runtime stage is the
#     minimal debian:bookworm-slim, wired to /opt/pair/entrypoint.sh;
#   - the entrypoint parses (bash -n), sets -euo pipefail, execs the broker
#     binary in the foreground -- no background plus sleep -- and declares
#     the PAIR_PORT env var with its 1234 default and the /var/lib/pair data
#     dir;
#   - the entrypoint header states the host-networking requirement: upstream
#     answers a plaintext proxy request from a non-loopback address with 403;
#   - the compose pair: block gates on the pair profile, builds evo-t1-pair
#     from the repo-root context, rides the host network with PAIR_PORT
#     defaulting to 1234, mounts pair-data:/var/lib/pair and restarts
#     unless-stopped -- publishing no ports and carrying no healthcheck --
#     and pair-data is declared in the top-level volumes section.
#
# Usage: bash tests/bats_runner.sh pair.bats   (the Bazel target is parent-wired)
# Safety: reads three files and parses one with bash -n; no network, no docker
# build, nothing written outside the checkout.

bats_require_minimum_version 1.5.0

# shellcheck source=/dev/null
load 'test_helper'

REPO_ROOT=""
DOCKERFILE=""
ENTRYPOINT=""
COMPOSE=""

setup() {
  REPO_ROOT="$(bats_canonical_repo_root)" || skip "cannot locate the repo root (no docker-compose.yml marker)"
  DOCKERFILE="${REPO_ROOT}/pair/Dockerfile"
  ENTRYPOINT="${REPO_ROOT}/pair/entrypoint.sh"
  COMPOSE="${REPO_ROOT}/docker-compose.yml"
}

# dockerfile_code -- the Dockerfile with comment lines stripped. The pins
# below grade instructions, while the header comments legitimately name the
# very things the instructions must not install.
dockerfile_code() {
  grep -v '^[[:space:]]*#' "${DOCKERFILE}"
}

# compose_pair_block -- the pair service's body, from the `  pair:` key to the
# next 2-space-indented service key (services: is flat, so that boundary ends
# it). switchyard's healthcheck sits above pair in the file; the absence pins
# below fail if the extraction ever leaks into it.
compose_pair_block() {
  awk '
    $0 == "  pair:" { inside = 1; next }
    inside && /^  [a-z0-9_-]+:$/ { inside = 0 }
    inside { print }
  ' "${COMPOSE}"
}

# compose_volumes_block -- the top-level volumes: section, to the next
# top-level key.
compose_volumes_block() {
  awk '
    $0 == "volumes:" { inside = 1; next }
    inside && /^[A-Za-z]/ { inside = 0 }
    inside { print }
  ' "${COMPOSE}"
}

@test "Dockerfile pins the upstream commit SHA in a comment" {
  # The resolved commit of tag v1.1.1, verified against the GitHub tags API.
  run grep -E '^#.*782f8b95000925a0b7da82457defd475df7af442' "${DOCKERFILE}"
  [ "${status}" -eq 0 ]
}

@test "Dockerfile pins the release tag and re-checks the resolved SHA" {
  run grep -E '^ARG PAIR_TAG=v1\.1\.1$' "${DOCKERFILE}"
  [ "${status}" -eq 0 ]
  run grep -E '^ARG PAIR_COMMIT=782f8b95000925a0b7da82457defd475df7af442$' "${DOCKERFILE}"
  [ "${status}" -eq 0 ]
  # The builder fails when the tag no longer resolves to the pinned commit.
  run grep -E 'rev-parse HEAD.*=.*"\$\{PAIR_COMMIT\}"' "${DOCKERFILE}"
  [ "${status}" -eq 0 ]
}

@test "Dockerfile installs no npm or electron line in any stage" {
  run grep -iE 'npm|yarn|pnpm|electron|nodejs' <<<"$(dockerfile_code)"
  [ "${status}" -ne 0 ]
}

@test "runtime stage is the minimal debian:bookworm-slim image" {
  # The last FROM is the runtime image, and it is the minimal one chosen.
  run awk '/^FROM/ {img = $2} END {print img}' "${DOCKERFILE}"
  [ "${output}" = "debian:bookworm-slim" ]
  # The builder stage is the pinned golang image.
  run grep -E '^FROM[[:space:]]+golang:1\.27' "${DOCKERFILE}"
  [ "${status}" -eq 0 ]
}

@test "Dockerfile wires the entrypoint as the image entrypoint" {
  run grep -E '^COPY pair/entrypoint\.sh /opt/pair/entrypoint\.sh$' "${DOCKERFILE}"
  [ "${status}" -eq 0 ]
  run grep -E '^ENTRYPOINT \["/opt/pair/entrypoint\.sh"\]$' "${DOCKERFILE}"
  [ "${status}" -eq 0 ]
}

@test "entrypoint passes bash -n" {
  bash -n "${ENTRYPOINT}"
}

@test "entrypoint sets -euo pipefail" {
  run grep -E '^set -euo pipefail$' "${ENTRYPOINT}"
  [ "${status}" -eq 0 ]
}

@test "entrypoint execs the broker binary in the foreground" {
  run grep -E 'exec "\$\{PAIR_BIN_DIR\}/nvpair-ui-broker"' "${ENTRYPOINT}"
  [ "${status}" -eq 0 ]
  # No background plus sleep: nothing sleeps and nothing is backgrounded.
  run grep -E '\bsleep\b|&[[:space:]]*$' "${ENTRYPOINT}"
  [ "${status}" -ne 0 ]
}

@test "entrypoint declares the port env var with its 1234 default" {
  # SC2016: the pattern is a literal, the exact line the entrypoint must hold.
  # shellcheck disable=SC2016
  run grep -F 'PAIR_PORT="${PAIR_PORT:-1234}"' "${ENTRYPOINT}"
  [ "${status}" -eq 0 ]
}

@test "entrypoint creates and points at the /var/lib/pair data dir" {
  run grep -F 'PAIR_DATA_DIR="/var/lib/pair"' "${ENTRYPOINT}"
  [ "${status}" -eq 0 ]
  run grep -E 'mkdir -p "\$\{PAIR_DATA_DIR\}"' "${ENTRYPOINT}"
  [ "${status}" -eq 0 ]
}

@test "entrypoint header states the host-networking requirement" {
  # The header is the leading comment block before the first command.
  run awk '/^[^#!]/ {exit} {print}' "${ENTRYPOINT}"
  [[ ${output} == *"network_mode"* ]]
  [[ ${output} == *"403"* ]]
}

# --- the compose pair: service block ----------------------------------------

@test "pair service is gated behind the pair profile" {
  block="$(compose_pair_block)"
  run grep -F '    profiles: ["pair"]' <<<"${block}"
  [ "${status}" -eq 0 ]
}

@test "pair service builds evo-t1-pair from the repo-root context" {
  block="$(compose_pair_block)"
  run grep -F '    image: evo-t1-pair' <<<"${block}"
  [ "${status}" -eq 0 ]
  # The context is the repo root, not ./pair: the Dockerfile COPYs
  # pair/entrypoint.sh by its repo path.
  run grep -F '      context: .' <<<"${block}"
  [ "${status}" -eq 0 ]
  run grep -F '      dockerfile: pair/Dockerfile' <<<"${block}"
  [ "${status}" -eq 0 ]
}

@test "pair service rides the host network" {
  block="$(compose_pair_block)"
  run grep -F '    network_mode: host' <<<"${block}"
  [ "${status}" -eq 0 ]
}

@test "pair service declares PAIR_PORT with its 1234 default" {
  block="$(compose_pair_block)"
  # SC2016: the pattern is a literal, the exact line compose must hold.
  # shellcheck disable=SC2016
  run grep -F '      PAIR_PORT: ${PAIR_PORT:-1234}' <<<"${block}"
  [ "${status}" -eq 0 ]
}

@test "pair service mounts the pair-data named volume and restarts unless-stopped" {
  block="$(compose_pair_block)"
  run grep -F '      - pair-data:/var/lib/pair' <<<"${block}"
  [ "${status}" -eq 0 ]
  run grep -F '    restart: unless-stopped' <<<"${block}"
  [ "${status}" -eq 0 ]
}

@test "pair block carries no ports: and no healthcheck: key" {
  block="$(compose_pair_block)"
  # Service-level keys sit at 4 spaces, so the anchor grades the block's keys
  # and a comment line cannot match it.
  run grep -E '^    ports:' <<<"${block}"
  [ "${status}" -ne 0 ]
  run grep -E '^    healthcheck:' <<<"${block}"
  [ "${status}" -ne 0 ]
  # Boundary guard: switchyard's healthcheck dials 127.0.0.1:4000/health/liveliness
  # and sits above pair in the file; a leak into it is this string.
  run grep -F '4000/health/liveliness' <<<"${block}"
  [ "${status}" -ne 0 ]
}

@test "pair-data is declared in the top-level volumes section" {
  volumes="$(compose_volumes_block)"
  run grep -F '  pair-data:' <<<"${volumes}"
  [ "${status}" -eq 0 ]
}
