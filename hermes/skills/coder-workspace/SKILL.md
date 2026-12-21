---
name: coder-workspace
description: Inspect, restart, and prepare Coder workspaces on the evo-t1 stack; check their GitHub auth.
version: 1.0.0
license: MIT
platforms: [linux]
metadata:
  hermes:
    tags: [evo-t1, coder, workspace, github-auth]
---

# coder-workspace

Use when the operator asks about Coder workspaces:

- what is running
- create one
- restart one
- delete one
- whether its GitHub auth works

## Reach Coder

### Which port to dial

Two doors reach Coder:

- Compose DNS inside the network: `http://coder:3000` (plain listener)
- TLS is the host's `:3001`, fronted by `router` — from this container use `:3000`

### The docker socket

The Docker socket is mounted here, so `docker` talks to the **host** daemon:

```sh
docker ps --format '{{.Names}}\t{{.Status}}'          # stack + coder-<owner>-<ws>
docker logs --tail 100 coder-<owner>-<ws>
```

### Which container is a workspace

A workspace container is `coder-<owner>-<ws>`; the `dind` sidecar inside it is not
a workspace and should be skipped when enumerating.

## The lifecycle door: workspace-ops

Every workspace lifecycle act goes through `scripts/workspace-ops.sh`. From this
container it is bash and docker only, the same as coder-sessions:

```sh
bash "$STACK_HOST_PATH/scripts/workspace-ops.sh" list              # T0
bash "$STACK_HOST_PATH/scripts/workspace-ops.sh" show <ws>         # T0
bash "$STACK_HOST_PATH/scripts/workspace-ops.sh" auth-check        # T0
bash "$STACK_HOST_PATH/scripts/workspace-ops.sh" auth-check <ws>   # T0
bash "$STACK_HOST_PATH/scripts/workspace-ops.sh" create <name>     # T1
bash "$STACK_HOST_PATH/scripts/workspace-ops.sh" start <ws>        # T1
bash "$STACK_HOST_PATH/scripts/workspace-ops.sh" stop <ws>         # T1
bash "$STACK_HOST_PATH/scripts/workspace-ops.sh" delete <ws> --yes # T2
```

The tiers are the contract, and they bind in chat:

- T0 - free, read-only: `list`, `show`, `auth-check`.
- T1 - the approval card: `create`, `start`, `stop`. Reversible lifecycle; propose
  the exact verb and get the yes first.
- T2 - the operator names it: `delete`, always with `--yes`, only after the
  operator has seen the exact workspace it removes.

`create` defaults to the `workspace` template and takes `--template <t>` and
`--param k=v` pairs. Every verb also takes the globals `--dry-run`, `--json`, and
`-h`. On a host shell it is `bazelisk run //scripts:workspace-ops -- <verb>`;
this image has no bazelisk, so from here the bash form above is the one you run.

The habit that matters: `auth-check` before `create`. A workspace whose GitHub
auth is broken is one the operator has to repair by hand later, and the check is
free. The docker commands above stay for inspection - `ps` and `logs`; a restart
is `stop` then `start`, both T1, never `docker restart`.

## Preflight from the mounted checkout

Run these from a host context: they address the stack host, and this image has
no bazelisk, so from here you print the line and hand it over.

```sh
bazelisk run //scripts:new-workspace -- --dry-run <git-url>   # plan only, creates nothing
bazelisk run //scripts:github-auth -- check                   # every workspace container
bazelisk run //scripts:github-auth -- check <repo-url>        # one repo, one container
```

### What github-auth check prints

`github-auth check` prints one line per credential slot and marks a slot
`shadowed` when the `GH_TOKEN`/`GITHUB_TOKEN` pair outranks it.

## Do not

- Do not mint, paste, or recommend a PAT. GitHub auth is Coder External Auth only
  (id `github`, or `CODER_EXTERNAL_AUTH_0_ID` in `coder.env`).
- Do not create, start, stop, or delete a workspace by hand, and never through a
  direct Coder HTTP call. Those acts are workspace-ops verbs, each in its tier;
  the CLI provisions through Coder's own doors, so there is nothing to bypass and
  no token to reach for.
- Do not exec into a workspace to fix its config — the seed lives in this repo;
  re-materialize it with `bazelisk run //scripts:update-configs -- workspace`.
