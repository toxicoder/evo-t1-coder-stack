---
title: Hermes host assistant
description: "The on-host assistant with the Webapp Chat tab as its primary entry point, the host terminal via hermes-shell as the second door, and the workspace-ops and host-ops CLIs as the doors it drives: how to reach it, what it may touch, and how approvals and the tiers gate a mutating command."
tags: [hermes, webapp, terminal, operate, safety]
---

# Hermes host assistant

**What's on this page**

- How to reach the Webapp, on the LAN and on the public name
- Opening the same assistant in your own terminal with `hermes-shell`
- The lifecycle and stack doors: `workspace-ops` and `host-ops`, and the tiers that bind them
- Sign-in: HTTP basic auth, with Authelia in front of the public name
- The models it calls through LiteLLM
- Web research through the stack's own SearXNG, with the third-party fallback off
- What the container mounts, and what "be the host" costs
- Approval prompts, bootstrap seeding, and the skills directory
- Quick actions, and reference tables for aliases, skills, checks and env keys

**What this enables**

- Running stack operations by conversation with a plan and an approval first - the
  workspace lifecycle through `workspace-ops` and the stack mutations through the
  `host-ops` allowlist, each verb in its tier
- Reaching the assistant on the LAN, and on the public name `auto` composes from the parts
- Asking from a terminal you already have - the right Linux command, a triage, a
  GitHub project deployed into the deploy workspace - with the same skills, memory
  and approval gate behind the answer

Hermes is the Nous Research Hermes Agent running as the interactive assistant **on the
stack host itself**: not inside a workspace, not in a streamed desktop, but with the
checkout, the compose project and the docker socket in reach.

It adds the official Webapp with a Chat tab that carries approval prompts, so the
assistant can plan a change, show the plan, and wait for you to approve it before it
touches anything. The standalone dashboard (`HERMES_DASHBOARD=1`) is deprecated
upstream, and this stack no longer starts it.

That is the whole point of the service: stack ops by conversation.

- "Recreate the dev stack and tell me which container restarts"
- "why is the coder agent offline"
- "run the gate and fix what it reports"

Each one runs with a plan first and an approval card before the mutating command.

Related:

- [dashboard.md](dashboard.md) (the card that links here)
- [litellm-routing.md](litellm-routing.md) (the aliases Hermes calls)
- [public-access.md](public-access.md) (the public name, which `auto` composes)
- [SECURITY.md](https://github.com/toxicoder/evo-t1-coder-stack/blob/main/SECURITY.md)

## Quick actions

| Task | Command | When |
|---|---|---|
| Is the assistant reachable? | `bazelisk run //scripts:hermes-shell -- check` | the first thing to run when an answer looks impossible |
| Open the assistant in this terminal | `bazelisk run //scripts:hermes-shell` | at the box; the same store as the Chat tab |
| Ask one question and exit | `bazelisk run //scripts:hermes-shell -- ask "why is coder offline"` | `chat` refuses from a pipe or a cron line |
| A shell inside its container | `bazelisk run //scripts:hermes-shell -- shell` | to write `/opt/data/.env`, say the push topic |
| The CLI this image version spells | `bazelisk run //scripts:hermes-shell -- commands` | the subcommand names do not match this page |
| Print the compose command, run nothing | `bazelisk run //scripts:hermes-shell -- --dry-run` | you want the command, not the run |
| Audit what it was created with | `bazelisk run //scripts:hermes-doctor` | before a `--force` re-seed and after a merge |
| Security and privacy only | `bazelisk run //scripts:hermes-doctor -- posture` | the doors, the keys, the approvals mode |
| The search lane and its guards | `bazelisk run //scripts:hermes-doctor -- web` | after a change to the search lane |
| The volume copy against the seed | `bazelisk run //scripts:hermes-doctor -- diff` | a box that ran an earlier seed |
| Two named checks only | `bazelisk run //scripts:hermes-doctor -- --check approvals --check web-lane` | a short re-run |
| Print the compose line, inspect nothing | `bazelisk run //scripts:hermes-doctor -- --dry-run` | on a box you may not touch |
| List the stack's Coder workspaces | `bazelisk run //scripts:workspace-ops -- list` | T0, read-only: the lifecycle door in one line |
| Can a stack-host run start? | `bazelisk run //scripts:host-ops -- check` | T0: proves the daemon, the golden image, and the checkout before any run |
| Bring up the stable stack | `bazelisk run //scripts:prod-stack -- up` | `hermes` comes up with the rest |
| Dev sandbox | `bazelisk run //scripts:dev-stack -- up` | the Webapp lands on 19120, and every published port shifts the same way |
| Re-seed the volume deliberately | `bazelisk run //scripts:hermes-bootstrap -- --data <mount> --force` | `restart` keeps the old mounts |
| Bootstrap options | `bazelisk run //scripts:hermes-bootstrap -- --help` | before `--data` and `--force` |

The full reference - every subcommand and flag, and what the stack runners take - is
[Commands](#commands).

## Access

- Webapp on host port **9120**, from `HERMES_WEBAPP_PORT`. The dev sandbox shifts
  it to **19120** the same way it shifts every other published port.
- **LAN:** `http://<STACK_LAN_HOST>:9120` - plain HTTP, exactly like LiteLLM on `:4000`.
  There is no self-signed cert for this port and no redirect to HTTPS. This URL stays
  when the public name is on. Tailscale reaches it the same way, on that port.

### The public name

- **Public name, opt-in:** `hermes-<suffix>.<base>`, so
  `https://hermes-mybox.example.com` with `STACK_DOMAIN_BASE=example.com` and
  `STACK_SUBDOMAIN_SUFFIX=mybox`, when `STACK_PUBLIC_HOSTS=auto` composes it or an
  explicit list names it. Bootstrap classifies `hermes-*` and `hermes.*` and writes
  `STACK_HERMES_URL`.

  The path is the same as the other public names:

  1. Cloudflare (orange cloud, WebSockets on by default)
  2. Traefik on the other LAN server (TLS `*.example.com`, Authelia)
  3. the `router` on this box `:8080`
  4. `http://hermes:9120`, with the original Host preserved

  Traefik's backend is `:8080`, not `:9120`. See [public-access.md](public-access.md).

### Signing in

- Sign-in is HTTP basic auth from `.env`: `HERMES_DASHBOARD_USER` (default `admin`) and
  `HERMES_DASHBOARD_PASSWORD`. Bootstrap generates the password; it is **not** the
  Homepage password, and `bazelisk run //scripts:dashboard-password` does not rotate it.

  That basic auth stays on every door. Hermes refuses to bind `0.0.0.0` with no
  provider (measured at v0.22.5; the release notes through v1.0.8 record no change
  to it). v0.23.0 added a second door - the Webapp, which serves the Desktop
  workspace from the gateway on its own listener - and this stack ships it open on
  `:9120` behind the same basic auth: the seed sets `webapp.enabled` to `true`.

  On the public URL Authelia challenges first and basic auth challenges second; two
  logins are expected. LAN `:9120`, and LAN `:8080` with this name's Host header, never
  see Authelia, so basic auth is the credential on those paths.

### The Chat tab

- The **Chat tab** is the primary UX. It embeds the Hermes TUI - a PTY over WebSocket
  on `/api/pty` and `/api/ws` - so the terminal agent and the browser are the same
  process, and approval prompts render as cards in the chat rather than vanishing into
  a detached tty.

  - Hermes sends a keepalive every 20 seconds. Traefik and Authelia have to pass the
    `Upgrade` hop. A close code **4403** is the Host / Origin / peer guard.

  - Compose sets `HERMES_WEBAPP_PUBLIC_URL` from `STACK_HERMES_URL`, and the seed
    carries `public_url: ${HERMES_WEBAPP_PUBLIC_URL}`, which the gateway expands
    against the container env at boot. The seeded `dashboard.trusted_proxies` is
    shared with the Webapp: `["172.16.0.0/12"]`, which is what makes Hermes honour
    `X-Forwarded-Proto` from the router (the Secure cookie and `wss`).

  - `HERMES_WEBAPP_PUBLIC_URL` is environment and applies when the container is
    recreated: the ref expands at gateway boot from the container env compose
    always sets, so the public origin lands on recreate, not on a reseed.

  - An existing `hermes-data` volume does not pick up `trusted_proxies` until a reseed or
    `hermes config set` - the volume seed is copy-once. The reseed command is below.

### The Homepage card

- The Homepage card in the **Host** group links to `STACK_HERMES_URL` (the public
  origin when set, otherwise the LAN URL). Its `siteMonitor` is
  `http://hermes:9120/api/status`, which resolves over compose DNS, so the card stays
  correct whatever the browser link is. See [dashboard.md](dashboard.md).

## From the host terminal

The Chat tab is the door for someone at a browser. The terminal door is for someone
already on the box, and it opens the **same** assistant - same `SOUL.md`, same seeded
`config.yaml`, same git-tracked skills, same LiteLLM lane, same memory, same manual
approval gate:

```sh
bazelisk run //scripts:hermes-shell                 # the agent, in this terminal
bazelisk run //scripts:hermes-shell -- check        # readiness report, launches nothing
bazelisk run //scripts:hermes-shell -- ask "why is coder offline"
bazelisk run //scripts:hermes-shell -- commands     # the CLI this image version spells
bazelisk run //scripts:hermes-shell -- shell        # a shell in its container
bazelisk run //scripts:hermes-shell -- --dry-run    # print the compose command, run nothing
```

### Subcommands and options

- **Subcommands:** `chat` (the default), `ask TEXT` for one question and exit, `shell`
  for a shell with the container's mounts and socket, `check` for the readiness report,
  `commands` for the assistant's own help. Every word after the subcommand is handed to
  the assistant verbatim, so a flag this script has never heard of still works.
- **Options** (before the subcommand): `-p/--project-name` (`evo-t1-prod`; the dev
  sandbox is `evo-t1-dev`), `-f/--file`, `-e/--env-file`, `-m/--model <alias>` for one
  session, `-w/--writable <dir>`, `--one-shot`, `--dry-run`, `-h/--help`.

### One container, not two

- **It enters the running container rather than starting a second one.** Hermes keeps
  its sessions and memory in a SQLite store under `/opt/data`, and two containers on one
  data directory is the documented way to corrupt it - the WAL sidecars and the lock
  only mean something inside one container.

  So while the gateway is up this is `docker compose exec`, and the terminal agent and
  the dashboard agent are literally the same process on the same store. Only when
  nothing is running does it `docker compose run --rm --no-deps` a lone container.
  `--one-shot` forces the second container anyway and says out loud what it risks.

### check, the approval gate, and the tty

- **`check` is the first thing to run when an answer looks impossible.** It reports:

  - the daemon, the compose CLI, the project, the container state
  - whether the service resolves, the image
  - whether the data volume is seeded, whether the model key is set or still a shipped
    placeholder
  - whether LiteLLM answers `/health/liveliness`, the work directory

  It prints key names and never a value, and it launches nothing.

- **Approvals are the same gate, inline.** A dangerous command stops in your tty and does
  not proceed until you answer, deny by default, and there is no browser card here. The
  mode, the prompt and `--yolo` are explained once: [Approvals](#approvals).

- **An interactive session needs a real tty** (the TUI draws on a pty compose allocates
  from your terminal), so `chat` and `shell` refuse from a pipe or a cron line - that is
  what `ask` is for.

### What it can see, and where it may write

- **What it can see:** the checkout at `$STACK_HOST_PATH`, the deploy workspace at
  `${STACK_DEPLOY_PATH:-/opt/stack-deploy}`, `/opt/stack-skills`, the data volume, and
  the docker socket.

  **What it cannot:** `/home` is not mounted, so no dotfiles, SSH keys or shell
  history - by design. The image carries git and the Docker CLI but not bazelisk, so
  inside the container the same operations go through
  `docker compose -p evo-t1-prod -f "$STACK_HOST_PATH/docker-compose.yml"`.

- **`--writable` matters more than it looks.** The official image sets
  `HERMES_WRITE_SAFE_ROOT=/opt/data`, so a file-tool write anywhere else is refused
  outright and no approval card even appears.

  To have the assistant edit files on the host, name the directory:
  `--writable "${STACK_DEPLOY_PATH:-/opt/stack-deploy}"` or the checkout path.

## The lifecycle and stack doors: workspace-ops and host-ops

Two CLIs join the stack, and they are the doors the assistant drives when you ask
it - from the Chat tab or the terminal - to shape your workspaces or run a
stack-host command: `workspace-ops` manages the Coder workspace lifecycle, and
`host-ops` runs the allowlisted stack-host commands from inside the golden dev
image. Both are bash-and-docker CLIs over the same seams the rest of the stack
uses, and both ship on the host and inside the Hermes container.

### The tiers

The tier table is the contract, and it binds in chat (`hermes/SOUL.md`) and in
the CLIs' own help:

| Tier | Verbs | What happens first |
|---|---|---|
| T0 - free | read-only state: `list`, `show`, `auth-check` (workspace-ops); `check`, `list` (host-ops) | nothing; it just runs |
| T1 - the approval card | reversible lifecycle: `create`, `start`, `stop`; and every host-ops `run` of a stem that mutates no stack state | the assistant proposes the exact verb and waits for the card |
| T2 - the operator names it | `delete` (always `--yes`) and every host-ops `run` of a mutating stem | the exact command and its blast radius are shown first, and the operator names it before it executes |

Underneath the table the seed keeps `approvals.mode: manual`, and
`approvals.deny` is an absolute floor: seven destructive globs - named-volume
destruction in its docker and compose forms (the compose form is
`docker compose down -v*`), container removal, and both force-push forms -
block even under `--yolo`, and the operator performs those in a host shell. The
floor is an anchored case-insensitive fnmatch over the deobfuscated command, so
the same acts in other shapes stay with the tier table and
`approvals.mode: manual`: a `+refspec` push, `git push origin --force`, or the
`--force` long form of `docker rm`.

### workspace-ops: the workspace lifecycle

| Verb | Tier | What it does |
|---|---|---|
| `list` | T0 | every workspace the minted identity can see |
| `show WORKSPACE` | T0 | one workspace: owner, template, status |
| `auth-check [WORKSPACE]` | T0 | verify the minted token, and a workspace if named |
| `create [--template T] [--param k=v]... NAME` | T1 | create a workspace (default template: `workspace`) |
| `start WORKSPACE` | T1 | start a stopped workspace |
| `stop WORKSPACE` | T1 | stop a running workspace (waits for the build) |
| `delete WORKSPACE --yes` | T2 | delete a workspace (irreversible; `--yes` required) |

Every verb authenticates with a short-lived session token minted straight from
Coder's own database - a hashed `api_keys` row scoped `coder:all` with a roughly
ten-minute life, handed to the coder CLI as an environment variable and deleted
on the way out - so no static token is read from the environment, a file, or
this tree, and no HTTP client is added. The globals `--json`, `--dry-run`, and
`--as USER` go before the verb; exit codes are 0 (ran or dry run), 1 (a
workspace is missing or the token was denied), 2 (bad subcommand or argument),
and 5 (the Docker daemon does not answer).

Two forms, the same verbs:

```sh
# on the stack host
bazelisk run //scripts:workspace-ops -- list
bazelisk run //scripts:workspace-ops -- --dry-run create --template devcontainer myrepo

# inside the Hermes container, whose image ships no bazelisk
bash "$STACK_HOST_PATH/scripts/workspace-ops.sh" list
```

The habit that matters: `auth-check` before `create` - a workspace whose GitHub
auth is broken is one the operator has to repair by hand later, and the check is
free.

### host-ops: the allowlisted stack runner

`host-ops` runs the stack's host commands inside the golden dev image
(`evo-t1-dev:latest`) with the checkout bind-mounted at its identical host path
and the host's docker socket mounted, so a stem sees the daemon and the tree it
would see on the host. The allowlist is closed - twelve stems and nothing else -
because the container runs with the host's docker socket, which is
root-equivalent on the daemon:

| Stem | Tier | Purpose |
|---|---|---|
| `update-stack` | T2 | pull the latest stack code and deploy it, in one step |
| `push-template` | T2 | push the Coder templates and their routing descriptions |
| `refresh-configs` | T2 | re-materialize the stack's managed workspace configs |
| `update-configs` | T2 | bring a checkout's config in line after a git pull |
| `pull-models` | T2 | pull `OLLAMA_MODELS` into the IPEX-LLM container |
| `storage-clean` | T2 | sweep stale files and re-sync configs in workspace storage |
| `new-workspace` | T2 | create a Coder workspace for one git repository, in one command |
| `new-repo` | T2 | create a new GitHub repository from the project template, in one command |
| `github-auth` | T1 | workspace GitHub credential doctor and one-line auth |
| `test-in-image` | T1 | run the Bazel gates inside the golden dev image |
| `subagent-check` | T1 | prove the subagent width a session actually gets |
| `build-dev-image` | T1 | build the local golden Coder workspace image |

The verbs are `check` (T0: the daemon, the golden image, and the checkout - exit
0 only when all three hold), `list` (T0: the allowlist), and `run STEM [-- ARGS...]`
(T1 for a read-or-local-only stem, T2 for a mutating one; every word after the
stem belongs to the stem). Two habits bind: `check` before `run`, every time -
it names what is missing - and `--dry-run` first on a mutating stem, which
prints the exact docker run line and starts nothing. The dry-run carries no
secret by construction: the container receives `HOME` and `USER` only, never a
credential-bearing variable, and the argv is the whole contract.

```sh
# on the stack host
bazelisk run //scripts:host-ops -- check
bazelisk run //scripts:host-ops -- --dry-run run update-stack

# inside the Hermes container
bash "$STACK_HOST_PATH/scripts/host-ops.sh" check
bash "$STACK_HOST_PATH/scripts/host-ops.sh" run update-stack
```

`reset` is not on the allowlist at all: it destroys volumes and stays an
operator act on the host.

## From a phone, or anywhere

The point of the assistant is that the operator leaves the desk and the box keeps
working for them. The Chat tab is the primary door - the browser session where the
plan, the approval cards, and the lifecycle and stack verbs above all meet - and
five doors reach the same agent, the same seeded config, the same skills and the
same memory store; which one is open is a decision in `.env`, not a rebuild.

### The five doors

| door | what it is | shipped state | open it with |
|---|---|---|---|
| Webapp | the Chat tab: browser chat + PTY, basic auth, LAN `:9120` or the public name - the primary entry point | on | `STACK_PUBLIC_HOSTS` for remote |
| Terminal | `hermes-shell` on the host: `ask`, `chat`, `shell`, `check` | always | nothing |
| API server | `POST /v1/chat/completions`, `/v1/runs`, `/api/sessions/*` on `:8642` | **off** | `HERMES_API_SERVER_ENABLED=true` |
| Live voice | a `speech-to-speech` cascade on a Realtime WebSocket, `:8765` | **off** | `VOICE_ENABLED=true` |
| Push | ntfy notifications to a phone app | **off** | keys in `/opt/data/.env` |

### The API server door

**The API server** is the headless door: an iOS Shortcut or a Tasker profile can
POST a prompt and read the answer with no browser and no dashboard login.

```sh
curl -sS -X POST "http://<host>:8642/v1/chat/completions" \
  -H "Authorization: Bearer $HERMES_API_SERVER_KEY" \
  -H 'Content-Type: application/json' \
  -d '{"model":"hermes","messages":[{"role":"user","content":"what is running?"}]}'
```

It ships off and the published mapping binds **loopback**, because this server
"adds full access to the toolset, including terminal commands" per upstream, on a
container that holds the docker socket.

Turning it on is two deliberate edits:

1. the flag
2. `HERMES_API_BIND` if something off this host should reach it

`API_SERVER_KEY` is generated by bootstrap with the other secrets and is required
whenever the server is on; upstream fails closed rather than serving unauthenticated.

`API_SERVER_MODEL_NAME` (default `hermes`) is what a model-listing frontend shows.

`API_SERVER_CORS_ORIGINS` stays unset: a browser calls the dashboard, not this port,
and an origin allowlist is only for a client you named on purpose.

### The live voice door

**Live voice** is the door you use with your mouth. The `speech-to-speech` service runs a
cascade - Silero VAD, Parakeet STT, an LLM, then TTS - and serves the result as an
OpenAI-Realtime WebSocket on `VOICE_PORT`, default `8765`. It ships off and rides its own
Compose profile: `VOICE_ENABLED` is the gate, `voice` is the profile word, and
`compose_voice_args()` in `scripts/lib/common.sh` is the one place that reads the key.

With `VOICE_LLM_BACKEND=hermes` the turn is a Hermes turn - the same agent, the same
skills, the same memory - and that is what makes it a voice door on the assistant rather
than a microphone pointed at the router. That path needs the API server door above open:
`HERMES_API_SERVER_ENABLED=true` and a real `HERMES_API_SERVER_KEY`. The voice path reuses
that key and carries no key of its own, so opening the door adds no secret.

Two things about the port surprise people. There is no HTTP health endpoint on it - the
documented smoke check is a WebSocket connect that waits for a `session.created` event -
and this stack ships no browser client: the packaged `speech-to-speech talk` client is the
one to reach for, and the browser demo is a separate upstream project with its own server.
`bazelisk run //scripts:voice-check` proves the wiring offline.

[voice.md](voice.md) carries the env keys, the barge-in knobs, the latency trade, and the
connect steps.

### The push door

**Push** is what makes a phone viable, because pull means opening a dashboard every
time. It rides upstream's ntfy adapter and is configured in the assistant's own
`/opt/data/.env`, not in compose:

```sh
bazelisk run //scripts:hermes-shell -- shell
printf '%s\n' 'NTFY_TOPIC=<a-topic-nobody-can-guess>' \
  'NTFY_PUBLISH_TOPIC=<the-same-topic>' \
  'NTFY_SERVER_URL=https://ntfy.<your-domain>' >> /opt/data/.env
```

Two reasons it lives on the volume:

- the gateway registers the adapter from the *presence* of `NTFY_TOPIC`, so an empty
  `NTFY_TOPIC=` in compose would hand it a half-configured platform
- a token in a container's environment is readable by anyone who can `docker inspect` it

Leave `NTFY_ALLOWED_USERS` unset and the channel is push-only - your phone gets the
notices, and nobody can talk back to the agent through the topic. Set it (to the topic
name) only for inbound, and only on a topic no one else can guess: upstream's own
warning is that every publisher to a topic is treated as the same user.

`NTFY_SERVER_URL` defaults to `https://ntfy.sh`; a self-hosted ntfy keeps the notices
on your hardware.

The `anywhere-door` doctor check reports the channel's state without printing it:
`push: an ntfy channel is configured (topic and token not printed)` once
`NTFY_TOPIC` is set in the volume's `.env`; `push: push-only (no NTFY_ALLOWED_USERS),
so nobody can answer through the topic` while the allowlist stays unset; a warning
when `NTFY_ALLOWED_USERS` is set, because inbound is then open on the topic; and a
warning when `NTFY_SERVER_URL` is unset, because the notices then go to the public
ntfy.sh. A box with no channel at all answers `push: no ntfy channel configured, so
nothing reaches a phone unprompted`.

### The mobile app door (not opened here)

The official Hermes Mobile app - iOS and Android, from the same vendor as the agent -
is a remote control for this assistant, not a second agent: it connects to the
gateway and drives the same sessions, memory, and approvals. This stack does not
wire it, by the operator's decision, and it reads here as a door not yet opened.

What adopting it takes, in order:

- **The Webapp listener.** The app talks to the gateway's Webapp listener - the
  second listener v0.23.0 added, which serves the Desktop workspace single-user,
  acting as the signed-in operator. It is the shipped browser door on `:9120`,
  guarded by the dashboard basic-auth triple, and the `webapp-door` doctor check
  fails when the seed closes it, and warns when an operator edit closes the
  volume copy or the container env.
- **Reach.** This stack publishes the listener on LAN `:9120` behind the basic-auth
  triple, and it rides the public name when one is set, so a phone's reach is the
  LAN or the public origin with those credentials; upstream's own path for a
  listener you keep off the LAN is a tunnel or Tailscale, never the listener
  published directly
  (https://hermesagent.com/docs/user-guide/mobile).
- **The connector plugin.** The app pairs through the official
  `hermes-mobile-app-connector` plugin
  (https://github.com/NousResearch/hermes-official-plugins), which this stack does
  not install: the seed carries no plugin configuration.

The first two are shipped; until an operator installs the connector plugin, the
phone story is the Chat tab over the public name or LAN, the push channel above,
and the coding-agent verbs - every one of them already wired.

### The questions you ask, and the verbs that answer them

**What to ask from a phone** is the same list you would run at the desk, and the
`coding-agents`, `coder-workspace`, and `evo-stack-ops` skills are what teach the
assistant to answer it:

- *what are my agents doing* -> `//scripts:coder-sessions -- list` / `show`
- *what did it get stuck on* -> `tail <workspace> <session> 40`, then quote the pane
- *tell it yes* -> `send <workspace> <session> "yes"`
- *start one on repo X* -> `launch --dir /home/coder/<repo> <workspace>`
- *wake me when it finishes* -> `watch <workspace> <session> 1800`, then `hermes send`
  to the ntfy topic above
- *what workspaces are up, and can I start one* -> `//scripts:workspace-ops -- list` /
  `show`, then `start <workspace>` (T1, the approval card)
- *is the stack host ready for a run* -> `//scripts:host-ops -- check`
- *is the box healthy* -> `//scripts:hermes-shell -- check`, and the `host-diagnostics` skill

Session control needs no credential and no open browser: the verbs read the Docker
daemon by workspace label. See
[grok-build-and-agents.md](grok-build-and-agents.md#watching-those-sessions-from-anywhere).

## Audit and drift

`hermes-shell -- check` answers "can I open the assistant". It cannot answer "is this
still the assistant this repo describes", and the two come apart on a long-lived box:
an operator edits the config inside the volume, a recreate reads a stale `.env`, a
merge changes the seed and a seed-only-when-absent copy never takes it.

`hermes-doctor` answers the second question. It is read-only and prints key names with
no value.

### The commands

```sh
bazelisk run //scripts:hermes-doctor              # every check
bazelisk run //scripts:hermes-doctor -- posture   # security and privacy only
bazelisk run //scripts:hermes-doctor -- web       # the search lane and its guards
bazelisk run //scripts:hermes-doctor -- diff      # the volume copy against the seed
bazelisk run //scripts:hermes-doctor -- --check approvals --check web-lane
bazelisk run //scripts:hermes-doctor -- --dry-run # print the compose line, inspect nothing
```

### Where its facts come from

- **What it reads:** the config the container actually loads, the environment it was
  created with, the mounts it was given, and the two seed files beside the checkout.

  The created environment is the fact and the `.env` beside the compose file is the
  intention: compose interpolated the former at create time, so a key can be right in
  the file and stale in the container until the next recreate.

  Every container-level fact comes from `docker inspect` or `docker compose ps`; nothing
  writes, restarts, recreates, or execs.

### The check names, and the exit codes

**The seventeen checks:**

| Check | What it reports |
|---|---|
| `approvals` | manual, with cron and unattended both deny |
| `terminal-cwd`, `write-root`, `web-lane`, `keyless-egress`, `mcp-servers`, `seed-drift`, `mount-identity`, `image-pin`, `model-key`, `dashboard`, `memories` | - |
| `anywhere-door` | the API server's enabled/keyed/bound state, and whether the push channel can be answered by strangers |
| `webapp-door` | whether the Webapp listener is switched on in the seed, in the volume copy, or in the container env; it is open on `:9120` behind basic auth, so the gateway's browser door is the Webapp. A seed that closes the door, or a seed holding no `webapp:` block, fails. A volume copy that closes the door, or one holding no block because it was seeded before that block existed, warns and names the `--force` reseed: an absent block is reported as absent, never read as an open door |
| `agent-verbs` | whether the assistant can still reach `scripts/coder-sessions.sh` and the socket those verbs read |
| `workspace-ops` | whether `scripts/workspace-ops.sh` is on the checkout, parses, and its read-only `list` verb answers 0 |
| `host-ops` | whether `scripts/host-ops.sh` is on the checkout, parses, and its read-only `check` verb answers 0 |

The `webapp-door` and `agent-verbs` rows are the ones that keep the phone story
honest: an open door nobody configured, and a closed door nobody can find, are the
same class of surprise. The two new rows confirm the lifecycle and stack doors are
on the box; each is read-only by construction, and a box that has not pulled the
CLIs yet warns instead of failing.

**It reports, it does not gate.** Exit 0 on a clean bill (warnings allowed), 1 when a
check failed, 2 on a bad invocation, 5 when it cannot find a checkout.
`hermes-shell -- check` stays the thing that decides whether to launch a session.

### The findings it exists to catch

- **Three findings it exists to catch**, each one measured on a live box:

  - `terminal.cwd` still carrying the `${STACK_HOST_PATH}` token (Hermes validates that
    value with `expanduser()` alone, so the token reads as a missing directory while
    `hermes config get` prints it looking healthy)
  - `STACK_HOST_PATH` naming a directory with no checkout (compose mounts an empty
    directory over the repo and every container-level check still reads healthy)
  - a `web` block that stopped pinning `searxng` or flipped a keyless switch back on,
    which routes a search to a vendor's free tier while the config still looks local

- **`--data DIR`** points the two volume checks at a directory instead of asking the
  daemon where the volume is mounted, so the audit can be run against a copy of one.
- **Run it before a `--force` re-seed and after a merge.** The drift check names the
  file that differs and prints the `hermes-bootstrap --data <mount> --force` line that
  would overwrite it, which is the pair an operator wants side by side.

## Auth

- Hermes since the June 2026 hardening refuses a non-loopback bind without a
  `DashboardAuthProvider`. Binding `0.0.0.0` with no provider is a boot error, not a
  warning - and the Webapp door on `:9120` is exactly such a bind.
- `HERMES_DASHBOARD_INSECURE` is a deprecated no-op. Setting it changes nothing and buys
  nothing, and it is not how the public name is opened.
- Compose supplies the provider: `HERMES_DASHBOARD_BASIC_AUTH_USERNAME`,
  `HERMES_DASHBOARD_BASIC_AUTH_PASSWORD` and `HERMES_DASHBOARD_BASIC_AUTH_SECRET`,
  interpolated from `.env` with the same non-empty fallbacks `.env.sample`
  carries (`admin` / `change-me-hermes` / `change-me-hermes-secret`).

  An empty interpolation default is a boot error on `0.0.0.0`: the plugin skips
  registration and the gateway refuses to bind.
- The result fails closed: no credentials, no Webapp door. There is no unauthenticated
  read-only mode to fall back to.

## Models

| Alias | What it is | Where it routes | Baked thinking |
|---|---|---|---|
| `agent` | the default, and the tool-capable Spark lane | the three Spark boxes | `xhigh` |
| `agent-low`, `agent-medium`, `agent-xhigh` | the same Qwen4-35B-A3B-NVFP4 weights as `agent`, with real `tool_calls` | the three Spark boxes | `low`, `medium`, `xhigh` |
| `agent-swarm` | pinless: each request goes to the least-busy healthy box | the same boxes as `agent` | `xhigh` |
| `agent-swarm-high` | a wave of writers one level below the session's, so the children think less than the orchestrator | the same boxes as `agent` | `high` |
| `agent-swarm-low` | the same wave at `low`, for a job that is a lookup rather than a judgement | the same boxes as `agent` | `low` |
| `agent-explore` | a wave of read-only mappers | the same boxes as `agent` | `low` |
| `agent-review` | the skeptics that check what that fleet wrote | the same boxes as `agent` | `xhigh` |
| `agent-swarm-fast` | a wave of writers; the summary hops to `compaction-spark` | the same boxes as `agent` | `xhigh` |
| `agent-xhigh-fast` | `agent-swarm-fast`'s pinned twin, the same one-call hop | the same boxes as `agent` | `xhigh` |
| `agent-turbo` | roughly one stream at a time; one deep conversation, not a lane | the vLLM turbo box | `xhigh` |
| `deep-chat` | the same served id as `agent-turbo` | the vLLM turbo box | `medium` |
| `compaction-turbo` | the turbo family's compaction target | the vLLM turbo box | - |
| `bench` | the pair, and the alias that keeps answering while one box is down | the pair of EVO-X2 boxes running llama.cpp | - |
| `bench-1`, `bench-2` | one box each, and a bench box loads one GGUF at a time | the EVO-X2 boxes | - |
| `chat` | `qwen2.5:7b`, and it returns real `tool_calls` | the Arc | - |
| `coder`, `coder-fast` | the Qwen2.5-Coder weights; the tool call lands in the message body as plain text | the Arc | - |
| `compaction-fast` | served by the proxy, kept out of the picker, and it carries no tool support | the proxy | - |

- Hermes talks to the LiteLLM proxy the stack already runs: base URL
  `http://litellm:4000/v1`, model alias **`agent`**. That is the tool-capable Spark lane,
  which is what an agent loop needs, and it stays the default.
- `agent` also thinks hard by default: it bakes `reasoning_effort: xhigh`.
  **`agent-low`**, **`agent-medium`** and **`agent-xhigh`** are the thinking variants of
  it - the same Qwen4-35B-A3B-NVFP4 on the same three Spark boxes, with real
  `tool_calls` and that level baked into the alias instead.

  Use one when a run needs a different level; Qwen4-35B-A3B-NVFP4 takes `low`,
  `medium`, `high` and `xhigh` and nothing else.

### The pinless aliases

- **`agent-swarm`** is one of the Spark aliases `litellm/config.yaml` defines - the
  deployment ids there are the roster, and `bazelisk run //scripts:subagent-check` prints
  the verdict - and one of six - with **`agent-explore`**, **`agent-review`**,
  **`agent-swarm-fast`**, **`agent-swarm-high`** and **`agent-swarm-low`** - that the
  LiteLLM session pin does not cover: same model, the
  same boxes as `agent`, but each request is placed on the least-busy healthy box, and
  the table above carries the level each one bakes.

  It is the lane for a parallel fan-out, not for one long Hermes session - a single
  thread would give up the pin's prefix-cache locality and could be prefilled on a
  different box each turn. Hermes keeps `agent` as its default.

  The other three pinless groups serve a Grok Build subagent fleet rather than a chat;
  the table above carries what each one bakes.

  The two `-fast` aliases, that one and its pinned twin **`agent-xhigh-fast`**, differ
  from their parents in one call only: the proxy, not the client, re-serves that
  session's conversation summary on **`compaction-spark`** - the Spark family's
  compaction target, the same three boxes with `low` baked in - and every other turn
  still runs on a Spark.

  See [litellm-routing.md](litellm-routing.md#the-swarm-lane-agent-swarm).

### The turbo and the bench aliases

- Six more aliases sit behind the same door, on the two machines neither the Spark
  fleet nor the Arc covers: **`agent-turbo`**, **`deep-chat`** and **`compaction-turbo`**
  on the vLLM turbo box, and **`bench`**, **`bench-1`**, **`bench-2`** on the pair of
  EVO-X2 boxes running llama.cpp. The `litellm` row declares all six
  (`hermes/config.yaml:106-111`), so each is as pickable as a Spark alias:
  `/model agent-turbo` inside a session,
  `bazelisk run //scripts:hermes-shell -- -m bench-1` from the host,
  `hermes config set model.default bench` to keep it. `deep-chat` is the dense
  conversational alias of the turbo box: the same served id as `agent-turbo`, with
  `medium` baked instead of `xhigh`. What each routes to, and what
  each was measured doing, is
  [litellm-routing.md](litellm-routing.md#the-turbo-tier-and-the-bench-tier).
- Two facts decide which of the six a session should sit on, and both are about the
  box rather than the weights:

  - A bench box loads one GGUF at a time, gets that file swapped for whatever someone
    is testing, and is sometimes simply switched off. So `bench` - the pair - is the
    alias that keeps answering while one box is down, and what comes back is whatever
    the live box loaded, never a model the alias promises. Read the box instead of
    remembering it: `bazelisk run //scripts:bench -- status` prints which boxes are up
    and what each one serves right now.
  - The turbo box takes roughly one stream at a time (measured 2026-12-06 against that
    box's own `/v1`). It is one deep conversation, not a lane: a fan-out still belongs
    on the pinless Spark aliases above, which the least-busy picker spreads over three
    boxes.

- `compaction-turbo` is declared where `compaction-fast` is not, and the difference is
  exactly the reason that one was hidden: these weights answer a real `tool_calls`
  array, so nothing about them makes a session that drives itself with them wrong. It
  is the turbo family's compaction target: `EVO_T1_FAST_COMPACTION_TARGET` ships
  blank, which leaves the choice to the router's family map, so a session riding
  `agent-turbo` or `deep-chat` compacts here by default - the two `-fast` lanes hop
  to `compaction-spark` instead - and naming a group in that key overrides the map
  for every default lane. `agent` stays the default for a session. The key is in
  [config-updates.md](config-updates.md#opting-the-compaction-hop-onto-the-fast-box).

### The key and the fallbacks

- The key is `LITELLM_MASTER_KEY`, substituted from the environment into the seeded
  `config.yaml`. Do not copy the key into a Hermes file - one secret, one owner.
- Fallbacks, in the order worth trying them:
  - `chat` - `qwen2.5:7b` on the Arc, and it returns real `tool_calls`. The reliable
    degrade path when every Spark box is down.
  - `coder` / `coder-fast` - the Qwen2.5-Coder weights on the Arc. Chat is good, but
    those weights write the tool call into the message body as plain text, so agent
    turns silently lose their tools. See
    [litellm-routing.md](litellm-routing.md#tool-calls-the-measured-limitation).

### How the providers block declares aliases

- The models come from a `providers:` block in `hermes/config.yaml`. Its `litellm` row
  declares the shared catalogue - the aliases that are not one of the Arc's own three
  weights - and each Arc row declares its weight with its `default_model`.

  Between them those declarations are every client-selectable alias in
  `litellm/config.yaml`, and a declaration is what makes an alias routable.

  Hermes matches a typed `/model <alias>` against the ids each row declares and routes
  it to the row that declares it, while a name no row declares is left on the current
  provider as an unknown hidden model.

  `litellm/config.yaml` owns the set, so an alias is added there and a row follows; the
  gate fails when the two drift apart, or when one alias ends up on two rows.

### Route and model are separate switches

- Route and model are two separate switches. A `providers:` row selects the route -
  base URL, api key, api mode - and the model for a turn is otherwise the value in
  the `model:` block.

  Measured on the shipped image, `--provider <row>` moves the route and takes that
  row's `default_model` with it:

  - `--provider arc-chat` sends `"model":"chat"`
  - `--provider arc-coder` sends `"model":"coder"`
  - `--provider arc-coder-fast` sends `"model":"coder-fast"`
  - `--provider litellm` sends `"model":"agent"` - that row's `default_model` is
    `agent`, which is also what the `model:` block holds

  `-m/--model <alias>` overrides it: `--model agent-swarm` sends `"model":"agent-swarm"`,
  and `--provider litellm --model chat` sends `"model":"chat"`.

  A run with no flags sends the `model:` block's value (`agent`) whatever rows exist,
  and `hermes config set model.provider <row>` changes the route and leaves that value
  alone - the `default_model` pickup is gated on the CLI flag, not on the config key.

### The verbs that change the model

- The verbs that do change the model:

  - `/model <alias>` inside a session
  - `bazelisk run //scripts:hermes-shell -- -m <alias>` from the host, which sets
    `HERMES_MODEL` in the container
  - `hermes config set model.default <alias>` to persist it in the live config under
    `/opt/data`

  `model.model` is the legacy spelling of that same value: the loader copies it to
  `default` only while the block carries none, and drops it after that - which is the
  shape a persisted `/model` writes.

  So after one in-session switch, `hermes config set model.model <alias>` prints a
  success line and changes nothing, and `hermes config get model.model` answers "Config
  key not set" for the same reason even when a model is set; read it back with
  `hermes config get model.default`.

### The Arc rows and the picker

- The Arc's own weights also ship as named rows beside that catalogue - `arc-chat`,
  `arc-coder` and `arc-coder-fast` - each pointing at the same LiteLLM door.

  - The picker does not show them beside it: Hermes folds rows that share an endpoint,
    credential and wire protocol into one group, so a single `litellm` entry lists
    every alias those rows declare, and the Arc rows stay reachable as `--provider`
    routes and as a typed `/model <alias>`.

  - Each row's `default_model` is its weight's one declaration, and that declaration is
    what makes `/model chat` routable: two rows declaring the same id makes `switch_model`
    refuse the name outright, so `chat`, `coder` and `coder-fast` are declared only by
    their Arc rows.

  These are the route verbs, and `arc-chat` is the row to route through when a session
  wants the Arc's tool-capable model:

  ```sh
  hermes --provider arc-chat                  # route one session through arc-chat
  hermes config set model.provider arc-chat   # make that row the default
  ```

  - `hermes --provider arc-chat` does not need the model named beside it - it sends
    `chat` on its own, and `-m <alias>` is there only to send something else through
    that row. A run that names no flag is untouched by any of this, so the default stays
    `agent` and a healthy Spark box behaves exactly as before.

  - The rows go through LiteLLM rather than `http://ollama:11434` because the proxy is
    the stack's sole model transport, it is where the aliases and the Arc's context
    window are defined, and 11434 is deliberately unpublished.

### What the picker hides

- Two parts of that list are deliberate. `compaction-fast` is served by the proxy and
  kept out of the picker on purpose: it carries no tool support, and a session must not
  drive itself with it. It is not where the hop lands by default either - the router's
  family map sends each lane's summary to its own family's compaction group - but
  naming it in `EVO_T1_FAST_COMPACTION_TARGET` still parks every summary there.

  `discover_models: false` on the `litellm` row is what keeps it out of the list - left
  on, Hermes probes the proxy's `/v1/models` and adopts whatever it advertises.

  Read that as a hide rather than a wall: no row declares the id, and a name no row
  declares is *accepted* as an unknown hidden model on the current provider, so a typed
  `/model compaction-fast` still puts a turn on it. Nothing refuses it for you.

### The seed reaches the volume once

- All of that lives in the seed, and the seed reaches the volume once:
  `scripts/hermes-bootstrap.sh` copies `hermes/config.yaml` into the data volume only
  when the file is absent.

  A box that ran an earlier seed therefore has no `litellm` row at all -
  `--provider litellm` names a row its config does not have, every alias that row
  declares is undeclared there, and with no row carrying `discover_models: false` the
  picker adopts `compaction-fast` off the proxy.

  Check it with `bazelisk run //scripts:hermes-doctor -- diff`, which names the file
  that differs and prints the `hermes-bootstrap --data <mount> --force` line that
  re-seeds it; a hand-edited volume copy is worth reading before you overwrite it.
- Nous Portal is an optional upstream, not a default, and this page does not document it.
  Nothing here needs an account.

## Web research

The assistant can look things up, and the query leaves through your own SearXNG.

- `web_search` goes to the stack's SearXNG container: the seeded config sets
  `web.search_backend: searxng`, and compose gives the container
  `SEARXNG_URL=${STACK_HERMES_SEARCH_URL:-http://searxng:8181}`.

  The variable's presence is what registers the provider (`plugins/web/searxng` reads
  `SEARXNG_URL` as its key env), and it is the only bundled web provider that
  needs no API key. The name resolves on the compose network, so this adds no
  published port.
- **Both keyless switches stay off, and that is the part that keeps the promise.**
  `agent/web_search_registry.py` resolves a backend in five steps, and its last
  one is an anonymous free-tier ring - `exa`, `parallel`, `firecrawl`,
  `keenable` - reached with no key at all.

  A seed that named no backend and left `web.keyless_fallback` and `web.keyless_rescue`
  at their shipped `true` would answer a search from a vendor's public endpoint while
  looking local. With both false, a query either goes to your instance or fails on the
  box.
- `web_extract` is deliberately unconfigured. SearXNG aggregates engine results
  and does not fetch pages, so the seed leaves `web.backend` and
  `web.extract_backend` empty and page extraction fails with "no extract provider
  configured".

  Set `web.extract_backend` yourself when you decide a fetch is worth a third-party
  extractor; nothing reaches one by default.
- Query the lane the same way the agent does:

  - `bazelisk run //scripts:search-check` from a host shell counts results per
    engine, which is how an empty answer stays distinguishable from no answer
  - inside the container,
    `curl -s -H 'Accept: application/json' "$SEARXNG_URL/search?q=hermes&format=json"`
    is the exact request the provider makes

  The instance only answers JSON because `searxng/settings.yml` adds `json` to
  `search.formats`; without it the request is refused with 403 before the query is
  parsed.
- Re-point the lane with `STACK_HERMES_SEARCH_URL` in `.env` (a sibling box, say)
  and recreate.

  An operator who wants a keyed provider sets `web.search_backend` plus that vendor's
  key env in the container themselves - the seed carries neither, and adding one is a
  decision with a privacy cost.

## Mounts and "be the host"

| Mount | Inside | Why |
|---|---|---|
| `hermes-data` (named volume) | `/opt/data` | config, sessions, memory, SQLite |
| `${STACK_HOST_PATH:-.}` | `${STACK_HOST_PATH:-/opt/stack}` | identical-path checkout |
| `${STACK_DEPLOY_PATH:-/opt/stack-deploy}` | the same absolute path | the deploy workspace |
| `./hermes/skills` | `/opt/stack-skills` (ro) | git-tracked skills |
| `/var/run/docker.sock` | `/var/run/docker.sock` | compose and container control |

### The data volume and the checkout

- `/opt/data` is a **named volume on purpose**. Hermes keeps a SQLite database there in
  WAL mode, and WAL on a virtiofs bind mount is not safe. Bind-mounting that path is how
  you corrupt the assistant's own memory.

- `STACK_HOST_PATH` is the checkout's `pwd -P`, or, from a subdirectory or a linked
  worktree, its git top-level. Compose bind-mounts that host path at
  the same path inside the container, so `docker compose -f $STACK_HOST_PATH/docker-compose.yml`
  talking through the socket names bind sources the daemon can find.

  Empty (CI `compose config`) falls back to `.:/opt/stack`.

  `bootstrap` refreshes the key only after checking the path holds this
  `docker-compose.yml`: compose mounts whatever the key names, so a stale value leaves
  the assistant working an empty directory while every container-level check still reads
  healthy.

### The working directory must be a literal path

- The working directory the agent runs in is `terminal.cwd`, and it has to be a literal
  path. Hermes validates it in `agent/runtime_cwd.py` with `expanduser()` alone:

  - a `${VAR}` left in the file is reported as `does not exist` and the agent works
    somewhere else
  - `hermes config get terminal.cwd` still prints the token because the config *loader*
    does expand `${VAR}`

  The two paths disagree, and only the runtime one runs commands.

  `hermes-bootstrap` renders the placeholder in the seeded `config.yaml` at seed time
  (`--cwd DIR` overrides what it renders), which is the part that fixes a long-lived box.

  compose also sets `TERMINAL_CWD` from the same key, as the backstop for a config that
  names no `terminal.cwd`: `apply_terminal_config_to_env` lets an explicit
  `terminal.cwd` in the file own that variable, so the file decides wherever it carries
  one.

  Re-seed a volume that predates the render with
  `hermes-bootstrap --data <mount> --force`.

### The skills directory

- `hermes/skills/` is tracked in git. Add a skill by editing the repo, never by editing
  the volume; the volume copy is not the record.

### The deploy workspace

- `STACK_DEPLOY_PATH` (default `/opt/stack-deploy`) is the **deploy workspace**: the one
  directory meant for clones, builds, and the compose project of a third-party project
  the assistant brings up.

  It is mounted at its own absolute path for the same reason `STACK_HOST_PATH` is - a
  bind source inside a project file the assistant writes has to resolve on the host
  daemon - and bootstrap fills it in without overwriting a path you set yourself.

  It is deliberately outside `/home`, so giving the assistant somewhere to work did not
  mean giving it your dotfiles. An existing container gains the mount on recreate, since
  `restart` keeps the old mounts.

### What the docker socket costs

- `group_add: ${DOCKER_GID}` plus the socket is the same credential the `coder` service
  already holds: root-equivalent on the host.

  Nothing new is exposed here that the Coder container does not already have - which is
  precisely why approvals, below, are the control rather than the mount list. A public
  Hermes name has that same standing as public Coder.
- `HERMES_UID` / `HERMES_GID` are set to the host operator, so a file Hermes writes into
  `$STACK_HOST_PATH` is yours to commit and not owned by uid 10000.
- `/home` is **not** mounted in v1. Hermes cannot see your dotfiles, your SSH keys or
  your shell history, and it should not need to.

## Approvals

One gate on both doors, and the one place its mode and `--yolo` are explained.

| Setting | Shipped value | What it does |
|---|---|---|
| `approvals.mode` | `manual` | a mutating command stops for a card. `off` is `--yolo`: every mutating command executes on the host with no card |
| `approvals.cron_mode` | `deny` | a scheduled run cannot approve anything either |
| `approvals.unattended_mode` | `deny` | same, unattended |
| `approvals.deny` | seven destructive globs | an absolute floor beneath the tier table: named-volume destruction in its docker and compose forms (`docker compose down -v*`), container removal, and both force-push forms block even under `--yolo` / `mode=off`, and the operator performs those in a host shell |
| `terminal.backend` | `local` | keeps the dangerous-command checker active. The `docker` backend skips that checker, because it treats the container as the safety boundary - and here the container is mounted onto the host, so that boundary is not real |

- Working agreement with the assistant: it explains the plan in chat, then waits for the
  approval card in the Chat tab before running anything mutating. If a run looks like it
  is acting without one, stop it and re-read the mode.
- From the terminal door the same gate is inline in your tty: a dangerous command stops
  with `[o]nce | [s]ession | [a]lways | [d]eny` and does not proceed until you answer,
  with deny the default. There is no browser card there, and nothing to approve
  elsewhere.

  An approval is scoped to the session you answer in, so a yes given over there does not
  cover a fresh session opened at this door.
- `--yolo` and `HERMES_YOLO_MODE` bypass the gate entirely; the terminal door does not
  loosen `approvals.mode: manual`, and neither has a place in this stack.

## Bootstrap and skills

### What the first up seeds

- The first `compose up` runs `hermes-init`, which is the in-container equivalent of
  `bazelisk run //scripts:hermes-bootstrap`: it runs
  `scripts/hermes-bootstrap.sh --in-container` and copies `hermes/config.yaml` and
  `hermes/SOUL.md` into `/opt/data` **only when those files are missing**.

  Editing the copy in the volume is how an operator ends up with a config no one can
  reproduce.

- The seed is a template for one key: `${STACK_HOST_PATH}` in `terminal.cwd` is rendered
  to a literal path on the way into the volume, from `--cwd`, then `STACK_HOST_PATH`,
  then `/opt/stack` (announced when it falls back).

  `${LITELLM_MASTER_KEY}` stays a token on purpose - Hermes expands it at boot, and a
  byte of the key in a volume copy is what
  [Mounts and "be the host"](#mounts-and-be-the-host) argues against.

### Reseed the volume deliberately

- To reseed deliberately:

```sh
bazelisk run //scripts:hermes-bootstrap -- --data <mount> --force
```

`<mount>` is the host directory of the Hermes data volume (what compose mounts at
`/opt/data`). `--force` is how an existing volume picks up the seeded
`dashboard.trusted_proxies`, and `--cwd /absolute/path/to/checkout` is how a host re-seed
names the working directory when the shell running it carries no `STACK_HOST_PATH`.

Setting that key with `hermes config set` is the
in-container alternative. `HERMES_WEBAPP_PUBLIC_URL` is not in the volume; the
seed's `public_url` ref expands against the container env at gateway boot, so
recreate the container and the env applies.

The rule bites on a pull: a change to the seed cannot reach an existing volume,
because `config.yaml` is written only where there is none. One that changed
`hermes/config.yaml` - the `webapp:` block that moved the browser door onto
`:9120` - needs the `--force` reseed above and a recreate, and a box that missed
it binds nothing on `:9120` and its public name answers `502`
([troubleshooting.md](troubleshooting.md)).

### Adding a skill

- A skill is one directory: `hermes/skills/<name>/SKILL.md`, with
  [agentskills.io](https://agentskills.io) frontmatter for the name and description.
  Commit it, and the next `up` has it.

What ships, and which question each one answers:

| Skill | Which question it answers |
|---|---|
| `evo-stack-ops` | pull, status, restart, logs for this stack - and stack mutations ride the `host-ops` allowlist, `check` before `run`, `--dry-run` first |
| `coder-workspace` | workspaces and their GitHub auth - the lifecycle is `workspace-ops`, each verb in its tier, with `auth-check` before `create` |
| `coding-agents` | what the coding agents in those workspaces are doing right now, and how to answer, start, or stop one - the `//scripts:coder-sessions` verbs, each in its tier |
| `model-routing` | which LiteLLM alias, and how to switch it |
| `noca-ops` | monitor and drive NVIDIA NOCA - gateway and router health, sandbox, VM, and task reads, and the read-only wiring to the stack LiteLLM |
| `host-linux-ops` | the right Linux command, what each flag does, and the blast radius before it runs |
| `host-diagnostics` | read-only triage for a slow, hot, full or failing box |
| `web-research` | what is worth looking up, how to read an empty answer from the lane above, and what that lane refuses to do |
| `deploy-from-github` | a named repository to running, with the read-first, pin-the-ref, isolate, preflight, health-check, keep-a-rollback order |

The last four are what make the terminal door worth opening: they carry the mentoring
stance - inspect, explain, propose, then act on the yes.

- A bind-mounted skill needs no recreate when the agent reloads skills from disk; start a
  **new session** - a fresh Chat tab, or a new `hermes-shell` run - and the new skill is
  offered. Recreate only if it still does not show up, since `restart` keeps the old
  mounts.

### The identity file

- `SOUL.md` is the identity - voice and stance, a short persona. It is not a fork of
  [AGENTS.md](https://github.com/toxicoder/evo-t1-coder-stack/blob/main/AGENTS.md): the repo's shell conventions stay in that file, where the
  writers and the linters read them.

## Security notes

### The public name and its doors

- The public name is opt-in (`hermes-*`, which `auto` composes from the naming parts or
  an explicit list pins). It does not change what the container can do: local terminal,
  host mounts and the docker socket still mean this agent can affect the real host.

  Treat its approvals the way you treat a root shell. That is the same standing as
  public Coder.
- HTTP basic auth stays, including on the public URL. Authelia is the gate in front of
  that name only. LAN `:9120` and a matching Host on `:8080` bypass Authelia, so the
  basic-auth provider is load-bearing. It is a provider, not a toggle.
- `HERMES_DASHBOARD_INSECURE` does not remove that requirement. Leave
  `approvals.mode` on `manual`.

### Secrets and ad-hoc shell

- Secrets live in gitignored `.env` and in the `hermes-data` volume. Never commit them,
  and never paste `LITELLM_MASTER_KEY` into a chat to prove a route works.
- Prefer structured commands - the existing Bazel scripts and `docker compose` - over
  ad-hoc shell. A script the repo owns is reviewable and test-covered; a one-liner the
  model invented is neither. See [AGENTS.md](https://github.com/toxicoder/evo-t1-coder-stack/blob/main/AGENTS.md).
- No GitHub PAT in Hermes. GitHub auth in this stack is Coder External Auth only, and a
  token here would sit on a container that can both write to the checkout and drive the
  host daemon. See [SECURITY.md](https://github.com/toxicoder/evo-t1-coder-stack/blob/main/SECURITY.md).

### The extra doors

- The terminal door adds a way in for someone who already has a shell on this host, and
  opens no new listener, no new port and no new credential. `hermes-shell` authenticates
  nothing of its own: `docker` on that host is the credential, and it was always
  root-equivalent here.

  Its one guard is that the assistant's approvals stay `manual` on both doors.
- The API server is the widest door here and ships closed. It carries the same
  toolset as the dashboard, terminal included, and its only gate is the bearer key,
  so it is off in compose and its host mapping binds loopback until an operator
  names both.

  Treat `HERMES_API_SERVER_KEY` as a root credential: rotate it by editing `.env` and
  recreating the container, and give a phone a Shortcut that holds it rather than a URL
  that carries it.
- A push channel is an inbound door even when you only use it to listen. Every
  publisher to an ntfy topic is one identity to the gateway, so the push-only
  posture - `NTFY_TOPIC` and `NTFY_PUBLISH_TOPIC` set, `NTFY_ALLOWED_USERS` not -
  is the one this doc recommends, and the topic name is the secret.
- The deploy workspace is writable by the assistant's file tools only when you say so
  with `--writable`, and the file tools refuse anything outside the image's
  `HERMES_WRITE_SAFE_ROOT` (the official default is `/opt/data`) with no prompt at all.
  Name the narrowest directory that finishes the job.

## Environment keys

Every key below is read from `.env` or by compose, except the four `NTFY_*` keys, which
live in the assistant's own `/opt/data/.env`.

| Key | What it sets | Shipped default |
|---|---|---|
| `HERMES_WEBAPP_PORT` | the Webapp's host port | `9120`; the dev sandbox shifts it to `19120` |
| `HERMES_DASHBOARD_USER` | the basic-auth username (**Signing in**) | `admin` |
| `HERMES_DASHBOARD_PASSWORD` | the basic-auth password; bootstrap generates it | - |
| `HERMES_DASHBOARD_BASIC_AUTH_USERNAME` | the provider compose supplies (**Auth**) | `admin` |
| `HERMES_DASHBOARD_BASIC_AUTH_PASSWORD` | the provider compose supplies | `change-me-hermes` |
| `HERMES_DASHBOARD_BASIC_AUTH_SECRET` | the provider compose supplies | `change-me-hermes-secret` |
| `HERMES_DASHBOARD_INSECURE` | nothing: a deprecated no-op, and not how the public name is opened | - |
| `HERMES_WEBAPP_PUBLIC_URL` | the public origin, set by compose from `STACK_HERMES_URL` and expanded by the gateway at boot; applies when the container is recreated | - |
| `STACK_HERMES_URL` | what bootstrap writes, and what the Homepage card links to | - |
| `STACK_PUBLIC_HOSTS` | `auto` composes `hermes-<suffix>.<base>`, or an explicit list names it | - |
| `HERMES_API_SERVER_ENABLED` | the headless API door | off |
| `HERMES_API_BIND` | where the API server binds, when something off this host should reach it | the published mapping binds loopback |
| `HERMES_API_SERVER_KEY` | the bearer key, generated by bootstrap with the other secrets and required whenever the server is on | - |
| `API_SERVER_MODEL_NAME` | what a model-listing frontend shows | `hermes` |
| `API_SERVER_CORS_ORIGINS` | an origin allowlist, only for a client you named on purpose | unset |
| `NTFY_TOPIC` | its presence is what registers the push adapter | - |
| `NTFY_PUBLISH_TOPIC` | the topic this box publishes to | - |
| `NTFY_SERVER_URL` | the ntfy endpoint | `https://ntfy.sh` |
| `NTFY_ALLOWED_USERS` | inbound; leave it unset and the channel is push-only | unset |
| `HERMES_WRITE_SAFE_ROOT` | the directory the file tools may write in; anywhere else is refused outright and no approval card appears | `/opt/data` |
| `HERMES_UID`, `HERMES_GID` | the host operator, so a file Hermes writes into `$STACK_HOST_PATH` is yours to commit | - |
| `HERMES_MODEL` | what `-m/--model <alias>` sets in the container | - |
| `TERMINAL_CWD` | the backstop for a config that names no `terminal.cwd` | - |
| `STACK_HOST_PATH` | the checkout's `pwd -P`, or its git top-level, mounted at the same path inside the container | empty falls back to `.:/opt/stack` |
| `STACK_DEPLOY_PATH` | the deploy workspace | `/opt/stack-deploy` |
| `STACK_HERMES_SEARCH_URL` | the SearXNG the `web_search` provider dials | `http://searxng:8181` |
| `LITELLM_MASTER_KEY` | substituted from the environment into the seeded `config.yaml` | - |
| `EVO_T1_FAST_COMPACTION_TARGET` | naming a group overrides the router's family map for every default lane | blank |
| `DOCKER_GID` | `group_add`, with the socket | - |

## Commands

Open the assistant in your own terminal (subcommands `chat`, `ask`, `shell`, `check`,
`commands`; `--help` for the flags):

```sh
bazelisk run //scripts:hermes-shell -- check
bazelisk run //scripts:hermes-shell
```

Read-only audit of what the assistant was created with, and how far it has drifted from
this checkout (`report`, `posture`, `web`, `diff`; `--check` narrows to one):

```sh
bazelisk run //scripts:hermes-doctor -- posture
```

The two doors the assistant drives - the workspace lifecycle and the allowlisted
stack runner, each verb in its tier (the tiers and both CLIs above):

```sh
bazelisk run //scripts:workspace-ops -- list
bazelisk run //scripts:host-ops -- check
```

Stable stack - `hermes` comes up with the rest:

```sh
bazelisk run //scripts:prod-stack -- up
```

Bootstrap options, including `--data` and `--force`:

```sh
bazelisk run //scripts:hermes-bootstrap -- --help
```

Dev sandbox, which puts the Webapp on 19120:

```sh
bazelisk run //scripts:dev-stack -- up
```

The stack runners take `up`, `down`, `status`, `logs`, `reset`; `status` and `logs` are
where a Hermes that will not bind its port is diagnosed first.

Status across the whole box, including this card, is in
[dashboard.md](dashboard.md); the LAN and public routing rules are in
[public-access.md](public-access.md), and the service inventory is in
[README.md](https://github.com/toxicoder/evo-t1-coder-stack/blob/main/README.md).
