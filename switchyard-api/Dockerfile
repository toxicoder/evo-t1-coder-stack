# C2: the embedded Switchyard API shim image.
#
# Expected build context is the repository root:
#   docker build -f switchyard-api/Dockerfile .
# Stage 1 is the same wheel build C1 uses (pinned upstream commit below, the
# wheel is abi3 so it installs on this python:3.12 base). Stage 2 runs the
# thin FastAPI shim: each /v1/chat/completions request is decided by the
# llm_classifier classifier -- a chat-completions POST at
# <LITELLM_BASE_URL>/decisions/chat/completions, under the LiteLLM front
# door's /v1/decisions pass-through -- and forwarded to
# <LITELLM_BASE_URL>/chat/completions.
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

FROM python:3.12-slim

WORKDIR /app
COPY switchyard-api/requirements.txt /app/requirements.txt
COPY --from=switchyard-builder /wheels /tmp/wheels
RUN pip install --no-cache-dir -r /app/requirements.txt /tmp/wheels/*.whl \
    && rm -rf /tmp/wheels
COPY switchyard-api/app.py switchyard-api/switchyard.toml /app/

EXPOSE 4002

CMD ["sh", "-c", "exec uvicorn app:app --host 0.0.0.0 --port ${PORT:-4002}"]
