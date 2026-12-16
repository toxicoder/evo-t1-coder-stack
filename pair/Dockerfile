# syntax=docker/dockerfile:1
#
# ## pair/Dockerfile -- source-build payload for NVIDIA Personal-AI-Router (PAIR)
#
# PAIR (Apache-2.0, github.com/NVIDIA/Personal-AI-Router) is a local-inference
# router: a Go service bundle plus an Electron desktop UI. It ships no official
# container image, so this file builds the headless parts from source.
#
# Upstream findings, from a clone of tag v1.1.1 (inspected 2026-12-15):
#   - There is no cmd/ tree. Every service is its own Go module under
#     services/ (twelve of them, plus services/shared), and services/build.sh
#     names nvpair-ui-broker "the backend entry point": the broker speaks
#     stdio JSON-RPC and supervises the worker binaries. The broker is
#     therefore a separate module, built here beside the workers it spawns.
#   - The desktop UI is an Electron app (desktop/) and is deliberately
#     excluded: no npm, no node, no desktop assets in any stage.
#   - Upstream's build.sh stamps -X main.Version=<component> out of
#     services/versions.json with jq; this build leaves Version unset --
#     only the excluded TUI's update check consumes it.
#
# Pin: tag v1.1.1 resolved to commit
# 782f8b95000925a0b7da82457defd475df7af442, verified against the GitHub tags
# API. The builder re-checks the resolved SHA below and fails the build if
# the tag ever moves under the pin.
#
# Build with the repo root as the context -- the only repo file consumed is
# the entrypoint:
#   docker build -f pair/Dockerfile -t pair .
# The parent compose file wires the service; it must run with
# network_mode: host (the entrypoint header states why).

# Go 1.25: upstream's documented minimum is 1.25 (Makefile MIN_GO; every
# go.mod says go 1.25.0). The patch is pinned rather than the floating
# 1.25 tag; bookworm matches the runtime stage.
FROM golang:1.25.14-bookworm AS builder

ARG PAIR_TAG=v1.1.1
ARG PAIR_COMMIT=782f8b95000925a0b7da82457defd475df7af442

# The clone is shallow, and the test below fails the build when the tag no
# longer resolves to the pinned commit.
RUN git clone --depth 1 --branch "${PAIR_TAG}" \
      https://github.com/NVIDIA/Personal-AI-Router /src && \
    test "$(git -C /src rev-parse HEAD)" = "${PAIR_COMMIT}"

# The broker plus every worker it supervises; nvpair-tui is the one excluded
# module (an interactive terminal UI, not headless). CGO_ENABLED=0: no module
# imports "C", so the binaries are static and need no libc at runtime.
RUN set -eu; \
    mkdir -p /opt/stage; \
    for mod in nvpair-ui-broker nvpair-node-scanner nvpair-proxy \
               nvpair-node-info nvpair-node-settings nvpair-errors \
               nvpair-workload-manager nvpair-engine-manager \
               nvpair-manual-nodes nvpair-cluster-manager nvpair-job-scheduler; do \
      (cd "/src/services/${mod}" && CGO_ENABLED=0 go build -o "/opt/stage/${mod}" .); \
    done

# debian:bookworm-slim: the static binaries need nothing from the base image
# except ca-certificates for the TLS surfaces, and bash is already present
# (essential priority in Debian) for the entrypoint.
FROM debian:bookworm-slim

LABEL org.opencontainers.image.source="https://github.com/NVIDIA/Personal-AI-Router" \
      org.opencontainers.image.licenses="Apache-2.0" \
      org.opencontainers.image.title="NVIDIA Personal-AI-Router (headless)"

RUN apt-get update && \
    apt-get install -y --no-install-recommends ca-certificates && \
    rm -rf /var/lib/apt/lists/*

COPY --from=builder /opt/stage/ /opt/pair/
COPY pair/entrypoint.sh /opt/pair/entrypoint.sh
RUN chmod 0755 /opt/pair/entrypoint.sh

ENTRYPOINT ["/opt/pair/entrypoint.sh"]
