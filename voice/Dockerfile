# syntax=docker/dockerfile:1
#
# ## voice/Dockerfile -- Hugging Face speech-to-speech server image
#
# Runs the opt-in `voice` Compose profile: the speech-to-speech cascade
# (Silero VAD -> Parakeet STT -> an OpenAI-compatible LLM -> Kokoro TTS), served
# as an OpenAI-Realtime WebSocket on :8765. The Compose service (parent-owned)
# builds this file with `context: ./voice`, so every COPY below is relative to
# that directory and the image it tags is evo-t1-voice.
#
# No model weights are baked in. The server fetches its models on first start
# into a named volume the Compose service mounts, so a rebuild does not re-pull
# gigabytes. The non-root user below owns /home/s2s and HOME points at it, so
# huggingface_hub's default cache -- /home/s2s/.cache/huggingface -- is the path
# a volume belongs on.
#
# Upstream ground truth: https://github.com/huggingface/speech-to-speech and its
# PyPI metadata (https://pypi.org/project/speech-to-speech/), both read
# 2026-12-28: requires-python >=3.11 with classifiers through 3.14, and version
# 1.1.0 the latest release. Kokoro is the CPU-viable TTS stage and ships as the
# `[kokoro]` extra, not in the bare package, so the extra is what gets installed.

# python:3.11-slim-trixie: 3.11 is the version upstream recommends and stays
# inside the supported 3.11-3.14 range. The suite is named rather than left to
# float, matching switchyard/Dockerfile:14, so the two audio packages below keep
# resolving under the same names.
#
# Debian 13, not 12, and that is load-bearing rather than a preference.
# speech-to-speech hard-depends on faster-qwen3-tts[ggml] on Linux (its
# requires_dist row carries no extra marker), which pulls qwentts-cpp-python,
# and that project ships no sdist and only manylinux_2_39 wheels. Bookworm's
# glibc is 2.36, so pip finds no compatible file and the install fails; trixie
# carries 2.41 and the same pinned install resolves. Measured both ways.
FROM python:3.11-slim-trixie

ARG SPEECH_TO_SPEECH_VERSION=1.1.0

# libportaudio2 is what sounddevice dlopen()s and libsndfile1 what soundfile
# links; the contract names these two and nothing else.
RUN apt-get update && \
    apt-get install -y --no-install-recommends libportaudio2 libsndfile1 && \
    rm -rf /var/lib/apt/lists/*

# torch is bounded below 2.16 in the SAME resolver pass, and that bound is what keeps
# the server from dying seconds after it starts.
#
# The VAD stage is the one that breaks: upstream loads silero through torch.hub, and
# silero-vad's master hubconf calls torch.jit.load on its bundled script. torch 2.16
# removed that call, so an unpinned install lands on 2.16 and the server raises
# AttributeError inside the VAD constructor -- after the CLI parsed its arguments and
# the speech plumbing looked correct, which is what makes it an expensive failure to
# read.
#
# One install rather than a second one: a later pip pass can undo an earlier pin, and
# a bound in the same resolution cannot. Verified in this image, torch 2.15.0 with
# torchaudio 2.11.1 imports the kaldi extension, imports the package, and loads the
# VAD; torch 2.16 loads none of them.
#
# This is upstream's own workaround for huggingface/speech-to-speech issue 1012, the
# same traceback. Upstream fixed it on main in commit f9d0bbe43 (2026-12-20), which
# loads silero through ONNX when torch.jit.load is unavailable; no release carries that
# commit yet, so a version bump resolves nothing today. When one does, DELETE the bound
# and its comment together -- the bound then pins an older torch for no reason.
# The spaCy model rides the same pass, from the spaCy models release rather than
# PyPI: the TTS stage builds its grapheme-to-phoneme table through misaki, which
# asks spaCy for en_core_web_sm by name, and that model is published nowhere pip
# can resolve (measured: "No matching distribution found"). Without it the server
# loads VAD and STT, reaches Kokoro, and dies with OSError E050 -- so the failure
# looks like a TTS problem and is a missing data package. The version tracks the
# spaCy 3.8.x line the main install brings in.
RUN pip install --no-cache-dir \
    "speech-to-speech[kokoro]==${SPEECH_TO_SPEECH_VERSION}" \
    "torch<2.16" \
    "https://github.com/explosion/spacy-models/releases/download/en_core_web_sm-3.8.0/en_core_web_sm-3.8.0-py3-none-any.whl"

# The entrypoint renders the `serve` argv from env alone and execs it, so signals
# reach the server; the build context is ./voice, hence the bare source path.
COPY entrypoint.sh /opt/voice/entrypoint.sh
RUN chmod 0755 /opt/voice/entrypoint.sh

# uid/gid 10001, the service uid switchyard's image uses. The names are s2s, not
# voice: this base already carries a `voice` group at GID 22, so groupadd and a
# bare useradd --user-group both fail on the collision (measured).
RUN groupadd --gid 10001 s2s && \
    useradd --uid 10001 --gid s2s --create-home --home-dir /home/s2s s2s

# The model cache path, created and chowned here rather than in the container.
# A fresh named volume takes the owner of the image directory it mounts over, so
# this is what makes the Compose `voice-model-cache` volume writable by s2s;
# without it the volume arrives root:root and every download fails with
# "Permission denied" (measured). Only a volume created before this line existed
# keeps the old owner -- `docker volume rm <project>_voice-model-cache` is the
# fix for one of those.
RUN mkdir -p /home/s2s/.cache/huggingface && chown -R s2s:s2s /home/s2s/.cache

# Upstream's own inductor cache directory, created and chowned for the same reason.
# speech_to_speech/s2s_pipeline.py sets TORCHINDUCTOR_CACHE_DIR to
# <site-packages>/speech_to_speech/tmp at import time, unconditionally, so an
# environment override cannot win and torch's first compile dies with
# "Permission denied" on a root-owned path (measured). Creating the directory here
# is the only lever this image has, and it has to run before USER s2s because the
# site-packages tree belongs to root.
RUN mkdir -p /usr/local/lib/python3.11/site-packages/speech_to_speech/tmp && \
    chown -R s2s:s2s /usr/local/lib/python3.11/site-packages/speech_to_speech/tmp

# The base sets no HOME of its own and a non-root uid resolves HOME to /
# (measured), which is not writable, so the model cache would land outside the
# home this user owns. Point HOME at it.
ENV HOME=/home/s2s
USER s2s

EXPOSE 8765

# No HEALTHCHECK here on purpose: the server exposes no HTTP path that answers
# 200 -- its documented surface is the /v1/realtime WebSocket -- so a probe in
# this change has to be a TCP or WebSocket connect, which the Compose file owns.
ENTRYPOINT ["/opt/voice/entrypoint.sh"]
