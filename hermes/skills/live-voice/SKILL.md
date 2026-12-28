---
name: live-voice
description: Start, stop, and check the opt-in voice door, and explain how an operator connects and why a voice-driven turn still runs through the Hermes approvals gate.
version: 1.0.0
license: MIT
platforms: [linux]
metadata:
  hermes:
    tags: [evo-t1, voice, speech, docker, compose]
---

# live-voice

Use when the operator asks about the voice door: how to turn it on or off, whether
it is running, how to connect to it by voice, or what a voice-driven turn may do.

## What the door is

An opt-in Compose service named `voice`, gated on `VOICE_ENABLED` (default
`false`), running the Hugging Face `speech-to-speech` cascade: Silero VAD ->
Parakeet STT -> an OpenAI-compatible LLM -> TTS, served on an OpenAI-Realtime
WebSocket. With `VOICE_LLM_BACKEND=hermes` the LLM stage is this assistant's own
API server, so a voice turn runs with Hermes' persona, skills, and tools. The
full operator detail is `docs/voice.md`.

## Opening and closing the door

Two flags, both in the host `.env`, both off by default:

- `VOICE_ENABLED=true` selects the Compose `voice` profile. The `dev-stack` and
  `prod-stack` CLIs append `--profile voice` only while it is on, so a core
  stack that never opted in starts clean.
- The voice path needs this assistant's API server door:
  `HERMES_API_SERVER_ENABLED=true` and a real `HERMES_API_SERVER_KEY`
  (bootstrap generates it with the other secrets; the server fails closed
  without one). The voice path reuses that key and introduces no new secret.

The voice door publishes on `VOICE_PORT` (default `8765`); the container
listens on 8765. The voice container reaches the API server by name on the
compose network (`VOICE_HERMES_URL`, default `http://hermes:8642/v1`), so the
API server's loopback publish bind stays as it is.

Start and stop are host-shell acts, the same as every other compose mutation:
`bazelisk run //scripts:prod-stack -- up` (or `dev-stack`) with the flag on, or
the compose line with `--profile voice` on it. This image has no bazelisk, so
both lines are the operator's: print them and hand them over. From this
container `ps` and `logs` are the reads you may run; the mutation is theirs:

```sh
ROOT="${STACK_HOST_PATH:-/opt/stack}"
docker compose -p evo-t1-prod -f "$ROOT/docker-compose.yml" ps voice
docker compose -p evo-t1-prod -f "$ROOT/docker-compose.yml" logs --tail 100 voice
```

The first start downloads the STT and TTS weights (`VOICE_STT_MODEL`, default
`nvidia/parakeet-tdt-0.6b-v3`; `VOICE_TTS_MODEL`, default `hexgrad/Kokoro-82M`): a
slow first start is the download, not a failure. Both are full Hugging Face repo
ids and the org prefix is part of the name: the bare names 401, so a value with
the prefix stripped fails on the first download with `Repository Not Found`.

## Checking it is up

- On the host: `bazelisk run //scripts:voice-check` reports the door's
  predicates. `prod-stack -- status` (or `dev-stack -- status`) prints the
  reported command with the profile the flag selects.
- From this container: the `ps` and `logs` lines above.

## How an operator connects

The door speaks OpenAI-Realtime over a WebSocket on the published port
(`VOICE_PORT`, default `8765`). The client is whatever the operator points at it: the
packaged `speech-to-speech talk` client, or the upstream project's separate browser demo,
which this service does not ship. `docs/voice.md` carries the connection detail.

## Approvals still apply to a voice turn

A voice turn is a Hermes turn: the same seeded config, `approvals.mode: manual`,
and the same `approvals.deny` floor apply to whatever the voice path asks for.
But the voice door is headless - it has no approval card. The Chat tab renders a
prompt as a card the operator answers; a voice turn cannot, so a mutating
request that arrives by voice needs care: propose and confirm over the voice
channel, and run the mutation itself from the Chat tab, where the card is
answerable. The seed also denies approvals in unattended and cron contexts
(`approvals.unattended_mode: deny`, `approvals.cron_mode: deny`), and a headless
turn is the context where no card can be answered.

## Do not

- Do not relax `approvals.mode` from `manual`, do not set `off`, do not work
  around the `approvals.deny` floor, and never treat `--yolo` as a convenience
  that makes a voice mutation go through. Those are off limits on every door.
- Do not print `HERMES_API_SERVER_KEY` or any `.env` value.
- Do not run the voice `up` or `down` from this container; hand the operator
  the host line.
- Do not edit `hermes/config.yaml` or the compose file from the running
  container: edit the checkout and recreate the service.

## Related skills

- `evo-stack-ops` for the stack mutation door and the compose reads
- `host-diagnostics` when the service is up but a turn misbehaves
- `docs/voice.md` for the full operator detail
