---
title: Live voice
description: "The opt-in speech-to-speech door: a Silero VAD, STT, LLM and TTS cascade behind one OpenAI-Realtime WebSocket, the fifteen VOICE_* keys that configure it, what barge-in actually cancels, and the proof an operator runs when the door does not answer."
tags: [voice, speech, realtime, hermes, operate]
---

# Live voice

**What's on this page**

- What the service is, and why it is a cascade of four stages rather than one native
  speech-to-speech model
- The one flag that decides whether the service exists, and the two CLIs that read it
- Every `VOICE_*` key, its default, and what it changes
- How barge-in works, which of its knobs the server reads and which the client does
- The WebSocket path, the smoke check that proves a connect, and the client to point at it
- What latency to expect, and the knobs that trade quality for it
- What to check when the door does not answer

**What this enables**

- Talking to Hermes by voice from a browser on the LAN
- Interrupting a half-finished answer and having the turn actually stop, not just go quiet
- Turning the whole thing off with one key, with the core stack unaffected either way

One service sits behind one Compose profile: `voice`, built from `./voice` as the image
`evo-t1-voice`. It is off by default, and the core stack starts clean without it - the same
opt-in shape as the observability bundle and the three routing doors.

## What it is

A cascade, four stages in a row:

```text
microphone
     |
     v
  Silero VAD -------- is this speech, and has it ended?
     |
     v
  Parakeet STT ------ speech to text
     |
     v
  an OpenAI-compatible LLM ---- LiteLLM, or Hermes on :8642
     |
     v
  Kokoro TTS --------- text back to speech
     |
     v
speaker
```

The four stages are separate models on purpose. The native speech-to-speech models that
would do the whole round in one network - PersonaPlex, NemotronLabs VoiceChat - want
datacenter GPUs, and this is an Intel Arc box. A cascade lets the two speech stages run on
CPU while the language stage goes out to a model the stack already serves, which is the
only shape that fits the hardware this stack deploys to.

The language stage is not a service of its own either. Hermes already exposes an
OpenAI-compatible API server on `:8642`
([hermes.md](hermes.md), the API server door), and the speech-to-speech server points at
that, or at LiteLLM, as its LLM backend. So there is no vendored gateway in the middle: one
container, two existing doors it can dial.

Everything about the cascade is configurable through the fifteen keys below, and every one
of them is off or defaulted until an operator says otherwise.

## Quick actions

| Task | Command | When |
|---|---|---|
| Prove the door is wired | `bazelisk run //scripts:voice-check` | Start here. Offline by default; `--probe` is the flag that opens a socket |
| Is the profile selected | `bazelisk run //scripts:prod-stack -- status` | One `voice` row when `VOICE_ENABLED` is on, none when it is off |
| Bring it up | `bazelisk run //scripts:prod-stack -- up` | Also `dev-stack`, for the dev project |
| Watch the first start | `bazelisk run //scripts:prod-stack -- logs --tail 200 voice` | The stage models download here before the door listens |
| Connect | `ws://<host>:8765/v1/realtime` | Any Realtime client. The packaged one is `speech-to-speech talk`; the upstream browser demo is not in this image |
| Turn it off | set `VOICE_ENABLED=false`, then `bazelisk run //scripts:prod-stack -- up` | The container stays up until you stop it |

## Enabling it

One key decides whether the service exists: `VOICE_ENABLED`, default `false`, in
`.env.example` and `.env.sample`.

The stack CLIs take no `--profile` flag, so `prod-stack -- up --profile voice` is not a
command this repo answers; the env key is the switch, and `prod-stack -- up` after setting
it is the whole procedure. The flag below is compose's own, which `compose_voice_args()`
adds for you.

The service carries `profiles: ["voice"]`, and `compose_voice_args()` in
`scripts/lib/common.sh` is the single place that reads the key - it prints
`--profile voice` when the value is truthy and nothing for `false`, `0`, `no` or `off`. It
follows `compose_switchyard_args()` and `compose_pair_args()` exactly, for the same reason
those take one function each: a runner that forgot the flag would address a service it never
starts.

Two CLIs append it, both in the argv builder that names the project:

- `scripts/dev-stack.sh`, in `compose_prefix()` and in `run_compose()`
- `scripts/prod-stack.sh`, in `compose_prefix()` and in `run_compose()`

So the reported command that `status` prints and the argv that `up` runs agree on the
profile, and `down` addresses the service on the words `up` started it with.

The env file is the one that belongs to the project you are bringing up - `.env` for the
stable stack, `dev-stack.env` for the dev one. A profile decides which services a command
*selects*; it does not delete what is already running, so after flipping the key off either
take the project down or delete the container by name.

The Homepage dashboard carries a Voice card always, through the `HOMEPAGE_VAR_VOICE_URL`
token the compose `homepage` service declares. It is unconditional: the card is part of the
dashboard payload, not of the profile, so it links to the port whether or not the voice
service is running. It carries no status badge, because the server has no HTTP health path
for one to read.

## The keys

| Key | Default | Meaning |
|---|---|---|
| `VOICE_ENABLED` | `false` | the Compose profile gate |
| `VOICE_PORT` | `8765` | published port; container listens on 8765 |
| `VOICE_IMAGE` | `evo-t1-voice` | the locally built image name |
| `VOICE_DEVICE` | `cpu` | STT/TTS device: `cpu` or `cuda` |
| `VOICE_STT_MODEL` | `nvidia/parakeet-tdt-0.6b-v3` | the STT stage model id, a full repo id |
| `VOICE_TTS_MODEL` | `hexgrad/Kokoro-82M` | the TTS stage model id, CPU-viable |
| `VOICE_LLM_BACKEND` | `litellm` | `litellm` or `hermes` |
| `VOICE_LLM_MODEL` | `agent` | the LiteLLM alias used when backend is `litellm` |
| `VOICE_LITELLM_URL` | `http://litellm:4000/v1` | the LiteLLM base URL |
| `VOICE_HERMES_URL` | `http://hermes:8642/v1` | Hermes' OpenAI-compatible API server |
| `VOICE_HERMES_MODEL` | `hermes` | the model name Hermes advertises |
| `VOICE_VAD_THRESHOLD` | `0.5` | Silero VAD sensitivity, 0.0-1.0 |
| `VOICE_INTERRUPT_RESPONSE` | `true` | barge-in: user speech cancels the response |
| `VOICE_ECHO_CANCELLATION` | `false` | AEC on or off |
| `VOICE_BLOCK_MIC_DURING_PLAYBACK` | `false` | mute the mic while TTS plays |

The two backend keys are a choice, not a pair. `VOICE_LLM_BACKEND=litellm` dials
`VOICE_LITELLM_URL` with the alias named in `VOICE_LLM_MODEL`, which is any model the
router already serves. `VOICE_LLM_BACKEND=hermes` dials `VOICE_HERMES_URL` with the model
name `VOICE_HERMES_MODEL` names, which is the assistant this box already runs - so the voice
turn is a Hermes turn, approvals included
([hermes.md](hermes.md)).

The Hermes path needs that door open: `HERMES_API_SERVER_ENABLED=true` and a real
`HERMES_API_SERVER_KEY`. There is no `VOICE_HERMES_API_KEY` - the voice path reuses the key
Hermes already carries and introduces no new secret of its own.

## Barge-in

Interrupting is the part of a voice door that decides whether it feels like a conversation,
so it is worth being precise about who does what.

When you speak over a half-finished answer, the cancellation goes through the server's
interrupt path: the server stops sending audio and cancels the in-flight upstream LLM
request. It does not merely mute playback. That difference is the one that matters - a mute
leaves the model generating tokens nobody will hear, and the next turn starts behind a
request still running. The request that gets cancelled is the one the server sends to
`VOICE_LITELLM_URL` or `VOICE_HERMES_URL`, so the token spend stops with the audio.

Four keys shape it, and they are not all read by the same process:

| Key | Default | Who reads it | What it does |
|---|---|---|---|
| `VOICE_VAD_THRESHOLD` | `0.5` | the server | Silero VAD sensitivity, 0.0-1.0. Higher means less likely to mistake a cough or a room noise for speech, and slower to notice you starting |
| `VOICE_INTERRUPT_RESPONSE` | `true` | the client | Your speech cancels the response instead of queueing behind it |
| `VOICE_ECHO_CANCELLATION` | `false` | the client | Acoustic echo cancellation, so the speaker's own voice does not reach the VAD as yours |
| `VOICE_BLOCK_MIC_DURING_PLAYBACK` | `false` | the client | Mute the microphone while TTS plays, the blunt alternative to cancellation |

The last three belong to the connecting client, not to the server: upstream carries them as
`--local_audio_interrupt_response`, `--local_audio_echo_cancellation` and
`--local_audio_block_mic_during_playback`, which the `talk` and `local` clients read and
`serve` does not. The server never mutes a microphone - it has no microphone to mute.
`voice/entrypoint.sh` validates those three and reports that they belong to the client, and
never passes them to `serve`; a server that ignores them is the correct behaviour. Echo
cancellation and block-mic-during-playback also cannot be combined: pick one.

The server's own barge-in timing comes from `--thresh`, which the entrypoint passes from
`VOICE_VAD_THRESHOLD`. Upstream 1.1.0 has no `--barge_in_ms` and no
`--min_interruption_words`: neither name appears anywhere in the package, so there is no
server flag for overlap or for how much has to be said before an interruption counts.

What actually cancels an in-flight response is the client. When the VAD reports speech over
an active response, the server finishes that response with `status=cancelled` and
`reason=turn_detected`, provided the session's `turn_detection.interrupt_response` is on -
which defaults to on. That is a genuine cancel of the generation, not a mute of the audio,
and it is the client's `--local_audio_interrupt_response` that decides whether the client
asks for it. The remaining VAD shaping (`--min_speech_ms`, default 384) is real and stays
at its upstream default, because the contract pins no env key for it.

## Connecting

The door speaks OpenAI-Realtime over a WebSocket. The path is `/v1/realtime` on the
published port:

```text
ws://<stack-host>:8765/v1/realtime
```

`VOICE_PORT` moves the host side; the container listens on 8765 either way. The server's
`--host` defaults to `127.0.0.1`, so the entrypoint has to pass `0.0.0.0` for the published
port to reach anything - a door that answers only from inside the container is that flag
missing, not a firewall.

The documented clients are the ones the upstream project ships, and this service ships neither
of them. The packaged client is `speech-to-speech talk`, which carries the client-side settings
above. The browser demo is a separate upstream application with its own server and port; it is
not part of this image, and starting it is a step outside this stack. A hand-written Realtime
client works too, and the two facts a minimal one needs are the path and the event below.

**There is no HTTP health endpoint on that port.** Do not go looking for a `200` to curl:
`POST /v1/realtime/calls` answers 501 without the WebRTC extra, and
`/v1/chat/completions` answers 501 without `--enable_llm_proxy`. The documented smoke check
is a WebSocket connect that expects a `session.created` event, and that is the check to run
before blaming the network. A closed socket with no event is the failure, and an HTTP 404
from a plain `curl` is not.

Concurrency is capped by the server's `--num_pipelines`, which caps concurrent WebSocket
sessions and defaults to `1`: one conversation at a time unless an operator moves it.

## Latency

There is no measured figure for this page to give you, and none is invented here. STT and
TTS both run on CPU by default - `VOICE_DEVICE` is `cpu` - on an Intel Arc box, and the
language stage is a network hop to LiteLLM or to Hermes on the compose network. A round trip
is therefore the sum of four stages, two of them on the box's own cores, and the number
depends on which stage models the two keys name.

What can be said without measuring:

- The first start is the slow one. No model weights are baked into the image: the server
  fetches its models on first start into a named volume the Compose service mounts, so the
  first `up` after a clean checkout is a download rather than a conversation, and a rebuild
  does not re-pull gigabytes
- A smaller stage model is the direct trade. `VOICE_STT_MODEL` and `VOICE_TTS_MODEL` pick
  the two speech stages; `hexgrad/Kokoro-82M` is the CPU-viable TTS default for that reason
- `VOICE_DEVICE=cuda` moves both stages off the CPU, but only on a box with a CUDA device
  the container can see - `cpu` is the default because this is not that box
- `VOICE_LLM_MODEL` and `VOICE_LLM_BACKEND` pick the stage that usually dominates the wait,
  and it is the one stage that is not on this box at all
- `VOICE_VAD_THRESHOLD` and the server's `--min_speech_ms` decide how long the server waits
  before it treats silence as the end of your sentence. Lowering them makes the door feel
  quicker and makes it interrupt itself on pauses

Measure it on your box before you quote it to anyone. The steps below are how.

## Proving it end to end

No end-to-end conversation has been exercised from this checkout: this is documentation
written where there is no stack host to talk to. These are the steps an operator runs to
prove it, in order, and each one splits one symptom from the next:

1. **The profile is selected.**

   ```sh
   bazelisk run //scripts:prod-stack -- status
   ```

   One `voice` row when `VOICE_ENABLED` is on, and the reported command names
   `--profile voice`. No row means the flag was not read - check which env file the project
   you brought up actually uses.

2. **The door's predicates pass.**

   ```sh
   bazelisk run //scripts:voice-check
   ```

3. **The stages finished loading.**

   ```sh
   bazelisk run //scripts:prod-stack -- logs --tail 200 voice
   ```

   The first start downloads both stage models. A container that is `running` with the door
   not yet listening is that download, not a crash.

4. **A connect answers.** Open the browser demo against
   `ws://<stack-host>:8765/v1/realtime` and wait for `session.created`. That event is the
   proof the server is up; there is no HTTP path that gives you the same answer.

5. **A turn completes.** Speak one sentence and wait for the reply. A reply that arrives is
   the whole cascade working: VAD, STT, the LLM backend, TTS.

6. **An interruption cancels.** Start a long answer, then speak over it. The audio stops -
   and the upstream request stops with it, which is the claim in **Barge-in** above. Watch
   the LiteLLM or Hermes side for the request ending rather than running to completion.

## Troubleshooting

**The service is not up.** The profile was not selected. `VOICE_ENABLED` has to be truthy in
the env file the project you are bringing up reads, and the row appears in
`prod-stack -- status` only when the flag reached the argv. A port collision on
`VOICE_PORT` shows up as a container that will not bind; move the key, it is the only place
the host side is named.

**The container is running but nothing connects.** Two candidates, and the log tells them
apart. Either the stage models are still downloading - the first start after a clean
checkout is slow, and the door is not listening until they are in place - or the server is
bound to `127.0.0.1` instead of `0.0.0.0`, which makes it reachable from inside the compose
network and from nowhere else. Do not settle this with `curl`: there is no HTTP health
endpoint, so a 404 proves nothing either way.

**It interrupts itself, or hears its own voice.** The speaker is feeding the microphone.
Reach for the client-side knobs first: `VOICE_ECHO_CANCELLATION=true` is the real fix, and
headphones are the cheaper one. `VOICE_BLOCK_MIC_DURING_PLAYBACK=true` is the blunt
alternative and cannot be combined with echo cancellation. If the door is still cutting
itself off mid-sentence, raise `VOICE_VAD_THRESHOLD` so room noise stops counting as
speech. `VOICE_INTERRUPT_RESPONSE=false` turns the client's interrupt off entirely,
which is a way to prove which side is doing the cutting.

**The log names `Repository Not Found` or a 401 while the STT stage loads.** The model id
lost its org prefix. Both defaults are full Hugging Face repo ids
(`nvidia/parakeet-tdt-0.6b-v3`, `hexgrad/Kokoro-82M`) and the unprefixed name is a different
path that does not exist, so `VOICE_STT_MODEL=parakeet-tdt-0.6b-v3` fails on the first
download with an auth error that reads like a credentials problem and is not one.

**The log ends in `module 'torch.jit' has no attribute 'load'`.** The image was built before
the torch bound landed, or the bound was removed. The VAD stage loads silero through
`torch.hub`, and silero's own loader calls `torch.jit.load`, which torch 2.16 removed; the
Dockerfile therefore installs `torch<2.16` in the same resolver pass as the package. A
rebuilt image from this tree does not hit it. Upstream carries the fix on `main` and no
release yet, so when one ships, the bound comes out with its comment.

**The log ends in `PermissionError: [Errno 13]` on a path under `site-packages`.** The
image was built before the inductor-cache fix landed. Upstream points
`TORCHINDUCTOR_CACHE_DIR` at `<site-packages>/speech_to_speech/tmp` when its module is
imported, which is a root-owned directory in this image, so torch's first compile is
refused by the non-root service user. The Dockerfile creates that directory and hands it
to `s2s`. Rebuild; an environment override cannot win, because upstream assigns the
variable itself at import time.

**The log ends in `OSError: [E050] Can't find model 'en_core_web_sm'`.** The TTS stage was
built without the spaCy data package. Kokoro turns text to phonemes through misaki, which
asks spaCy for that model by name, and the model is published on the spaCy models release
rather than PyPI, so the extra alone does not bring it. The Dockerfile installs the wheel in
the same resolver pass as the package. This one fails after VAD and STT load cleanly, which
is what makes it look like a Kokoro fault.

**A second client is refused with `session_limit_reached`.** The server holds a pool of
pipelines and one session at a time is the default, so a second connection is closed with
`All session slots are in use` rather than queued. That is upstream's
`--num_pipelines`, which this service's argv does not render; raising it is a change to the
serve argv in `voice/entrypoint.sh`, not an env key. For one operator at a time, which is
what this profile is for, the default is the right answer.

**The reply never comes, or comes as an error.** That is the LLM half, not the speech half.
`VOICE_LLM_BACKEND=litellm` needs `VOICE_LLM_MODEL` to name an alias the router actually
serves, and `VOICE_LITELLM_URL` to be reachable on the compose network.
`VOICE_LLM_BACKEND=hermes` needs `HERMES_API_SERVER_ENABLED=true` and a real
`HERMES_API_SERVER_KEY` - the voice path reuses that key and has no key of its own. A
silent STT or TTS stage reads as a connect that answers `session.created` and then nothing.

**What `voice-check` reports.** It is this service's operator CLI, and it prints the stack's
usual `summary: N ok, W warnings, F failed`. A plain run is offline: `docker-compose.yml`
and the two env twins answer the whole wiring question - the service's `profiles:` line, and
the two twins agreeing key for key - so it costs no network and is safe in a gate. `--probe`
is the one flag that opens a socket, and what it opens is the Realtime WebSocket, for the
reason above: there is no HTTP 200 to fall back on.

## What is deliberately not here

- **No measured latency figure.** Nothing on this page quotes a millisecond number, because
  none has been measured on this hardware. The knobs in **Latency** are the trade; the
  steps in **Proving it end to end** are how your box gets its own number.
- **No HTTP health endpoint.** The door is a WebSocket and nothing else. Any future probe
  that assumes an HTTP `200` path exists is wrong before it runs.
- **No public name.** The door is published on the LAN port and nothing more. Public
  exposure follows the same path as every other name in the stack
  ([public-access.md](public-access.md)), and this change does not add one.
- **No authentication on the WebSocket.** Anyone who can route to `VOICE_PORT` on the host
  can open `/v1/realtime` and drive the cascade. The speech stages cost CPU; the language
  stage spends whatever credential the service was given, so an unauthenticated door is a
  way to spend that credential without holding it. The Compose service publishes on every
  interface, the way 4000, 8181 and 8080 do, because a `127.0.0.1:` prefix would answer
  nothing to a workspace reaching the host through the host-gateway. Treat the port as
  reachable by whoever can reach the host, and keep it off any interface you do not mean.
  `VOICE_ENABLED=false` is the off switch, and it is the default.
- **No second conversation.** `--num_pipelines` ships at `1`. Two operators talking at once
  is a change to that cap, not a configuration of it.

When a symptom shows up as "it connected and then said nothing", start at
[troubleshooting.md](troubleshooting.md) for the stack-wide symptoms, and work the entries
above in order - the fault is on one side of a seam: the profile, the download, the bind, or
the LLM backend.
