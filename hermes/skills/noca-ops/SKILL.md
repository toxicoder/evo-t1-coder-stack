---
name: noca-ops
description: Monitor and drive NVIDIA NOCA (host CLI, OpenShell gateway, loopback router, sandboxes, tasks) from the stack host.
version: 1.0.0
license: MIT
platforms: [linux]
metadata:
  hermes:
    tags: [noca, agents, sandbox, ops]
---

# noca-ops

Use when the operator asks about NVIDIA NOCA: checking the gateway or router,
listing sandboxes or VMs, inspecting a NOCA task's status, events, or logs, or
re-wiring the model routes.

## The wiring facts

- LiteLLM is the sole model transport, OpenAI-compatible at
  `http://127.0.0.1:4000/v1`; the auth key NAME is `LITELLM_MASTER_KEY`, never
  a value.
- The NOCA router binds `127.0.0.1:8090` only and is never LAN-proxied; it
  advertises `http://host.openshell.internal:8090/v1` to sandboxes.
- Routes: `noca/planning` -> LiteLLM alias `agent`; `noca/general` -> alias
  `agent-swarm`. No new LiteLLM alias is added.
- The operator prints the wiring commands with
  `bazelisk run //scripts:noca-check -- --print-wiring` (works without `noca`
  on PATH).

## The health check

The official image has no bazelisk, so these are the operator's host-shell
lines, not commands this container runs:

```sh
bazelisk run //scripts:noca-check            # the read-only health sweep
bazelisk run //scripts:noca-check -- --json  # machine-readable for scripts
```

## Monitoring and driving

Every `noca` verb here is read-only:

```sh
noca version
noca gateway status
noca router status
noca router route list
noca router provider list
noca router probe <target>
noca mcp list
noca vm list
noca sandbox list
noca task status <id>
noca task events <id>
noca task logs <id>
```

The shape of a read is fine to run and paste back. Before any verb that
changes state, run `noca-check` first, say what the verb does, and wait for
the operator's yes.

## Hermes constraints

- File writes from this container are confined to `/opt/data`.
- Stack mutations ride the `scripts/host-ops.sh` allowlist: `check` before
  `run`, `--dry-run` first, the operator names any mutating stem.
- Approvals stay manual: you propose, the operator decides.
- No GitHub PAT lives in Hermes.
- Never print `.env` values and never paste `LITELLM_MASTER_KEY` into chat;
  name the key, not the value.
- Web search stays on the stack SearXNG.

## Do not

- Do not run `noca gateway destroy`, `noca sandbox destroy`, or
  `noca vm destroy` without explicit operator confirmation in chat first.
- Do not approve a NOCA tool call on the operator's behalf.
- Do not put secrets in any `noca` argv; the provider seam takes the key by
  env NAME (`--api-key-env LITELLM_MASTER_KEY`), never by value.
- Do not expose the router beyond `127.0.0.1:8090`; it is never LAN-proxied.