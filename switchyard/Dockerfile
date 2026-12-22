# C1: the Switchyard LiteLLM plugin-proxy image.
#
# Copies the upstream example build (examples/litellm/deployment/Dockerfile at
# the pinned commit below): stage 1 builds the switchyard wheel with maturin
# from a checkout-only library (no pip package), stage 2 lays the wheel into
# the LiteLLM 1.114.2 image -- the exact version the plugin asserts -- with
# the plugin source on PYTHONPATH. The compose service (parent-owned) mounts
# ./switchyard/profiles/<profile> read-only at /app/deployment; the default
# CMD loads /app/deployment/litellm.yaml from that mount and serves :4000.
#
# Upstream ground truth: https://github.com/NVIDIA-NeMo/Switchyard
# pinned at commit d8e4f54385c205a47426a0a40e72fd3c7f30007f.

FROM rust:1.100.1-slim-bookworm AS switchyard-builder

RUN apt-get update \
    && apt-get install --yes --no-install-recommends ca-certificates git patchelf python3 python3-pip python3-venv \
    && rm -rf /var/lib/apt/lists/*
# Fetch the pinned commit only; the upstream build otherwise COPYs a checkout.
RUN git init /src \
    && git -C /src remote add origin https://github.com/NVIDIA-NeMo/Switchyard \
    && git -C /src fetch --depth 1 origin d8e4f54385c205a47426a0a40e72fd3c7f30007f \
    && git -C /src checkout --detach FETCH_HEAD
RUN python3 -m venv /opt/maturin \
    && /opt/maturin/bin/pip install --no-cache-dir "maturin==1.16.0"
WORKDIR /src
RUN /opt/maturin/bin/maturin build \
    --release \
    --locked \
    --compatibility manylinux_2_34 \
    --out /wheels \
    --interpreter /usr/bin/python3

FROM ghcr.io/astral-sh/uv:0.14.0 AS uv

FROM ghcr.io/berriai/litellm:v1.114.2

COPY --from=uv /uv /usr/local/bin/uv
RUN --mount=type=bind,from=switchyard-builder,source=/wheels,target=/wheels \
    uv pip install --python /app/.venv/bin/python --no-deps /wheels/*.whl

COPY --from=switchyard-builder /src/examples/litellm/src /app/switchyard-plugin/src
ENV PYTHONPATH=/app/switchyard-plugin/src
# The plugin loader reads its routing TOML from this variable at import time;
# the default matches the profile mount the compose service declares.
ENV SWITCHYARD_LITELLM_CONFIG=/app/deployment/switchyard.toml
EXPOSE 4000

RUN python -c "from importlib.metadata import version; \
from switchyard.libsy import algorithms; \
from switchyard_litellm import SwitchyardRoutingPlugin; \
assert version('litellm') == '1.114.2'; \
SwitchyardRoutingPlugin(algorithms.random())"

RUN addgroup -S -g 10001 litellm \
    && adduser -S -D -u 10001 -G litellm -h /home/litellm litellm
USER litellm

CMD ["--config", "/app/deployment/litellm.yaml"]
