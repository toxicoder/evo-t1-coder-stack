#!/usr/bin/env bats
# shellcheck shell=bash
#
# ## pair.bats -- hermetic pins for the PAIR source-build payload
#
# pair/Dockerfile and pair/entrypoint.sh carry the contract the parent's
# compose wiring depends on, and none of it needs a daemon to check:
#
#   - the Dockerfile pins the upstream commit SHA in a comment (the resolved
#     commit of tag v1.1.1) and installs no npm or electron line in any
#     stage -- the desktop UI is an Electron app and stays out of the image;
#   - the builder is the pinned golang image and the runtime stage is the
#     minimal debian:bookworm-slim, wired to /opt/pair/entrypoint.sh;
#   - the entrypoint parses (bash -n), sets -euo pipefail, execs the broker
#     binary in the foreground -- no background plus sleep -- and declares
#     the PAIR_PORT env var with its 4004 default and the /var/lib/pair data
#     dir;
#   - the entrypoint header states the host-networking requirement: upstream
#     answers a plaintext proxy request from a non-loopback address with 403.
#
# Usage: bash tests/bats_runner.sh pair.bats   (the Bazel target is parent-wired)
# Safety: reads two files and parses one with bash -n; no network, no docker
# build, nothing written outside the checkout.

bats_require_minimum_version 1.5.0

# shellcheck source=/dev/null
load 'test_helper'

REPO_ROOT=""
DOCKERFILE=""
ENTRYPOINT=""

setup() {
  REPO_ROOT="$(bats_canonical_repo_root)" || skip "cannot locate the repo root (no docker-compose.yml marker)"
  DOCKERFILE="${REPO_ROOT}/pair/Dockerfile"
  ENTRYPOINT="${REPO_ROOT}/pair/entrypoint.sh"
}

# dockerfile_code -- the Dockerfile with comment lines stripped. The pins
# below grade instructions, while the header comments legitimately name the
# very things the instructions must not install.
dockerfile_code() {
  grep -v '^[[:space:]]*#' "${DOCKERFILE}"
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
  run grep -E '^FROM[[:space:]]+golang:1\.25' "${DOCKERFILE}"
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

@test "entrypoint declares the port env var with its 4004 default" {
  # SC2016: the pattern is a literal, the exact line the entrypoint must hold.
  # shellcheck disable=SC2016
  run grep -F 'PAIR_PORT="${PAIR_PORT:-4004}"' "${ENTRYPOINT}"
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
