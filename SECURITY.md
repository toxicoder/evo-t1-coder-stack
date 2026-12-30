# Security

## Threat model

This stack's default shape assumes a trusted LAN or VPN. Its own TLS is
self-signed - the dashboard's proxy cert and the cert Coder serves on `:3001`; it
has no reverse proxy or SSO of its own.

Publishing the services on public names through the external Traefik (README,
"Public subdomains (optional)") is a supported opt-in rather than a prohibition,
and it changes this threat model: TLS then comes from real certificates on that
machine, and every access decision beyond the application's own credential is
whatever Traefik, Cloudflare and Authelia are configured to enforce - none of
which this repo can verify.

## Front doors

Every published surface, its default state, and what gates it.

| Surface | Default state | Exposure |
|---|---|---|
| Coder web (`:3001`) | on; host bind | LAN; TLS from the self-signed cert `bootstrap.sh` issues; the Coder login |
| LiteLLM (`:4000`) | on; host bind | LAN; plain HTTP; `LITELLM_MASTER_KEY` on every request |
| Homepage dashboard | on; the container publishes no port | `homepage-proxy` on `:80` / `:443`; the `HOMEPAGE_AUTH_PASSWORD` gate |
| Hermes Webapp | on | LAN `:9120` / `:8080` with basic auth; a public name is supported |
| Kasm | on; privileged (DinD) | LAN; Kasm's own login, or Authelia if it covers the name |
| Grafana | on | LAN on `GRAFANA_PORT` (3005); admin credentials; can take a public name |
| NoteDiscovery (`:8183`) | on; host bind | LAN; the auth gate ships `change-me-*` placeholders - set random values in `.env` |
| Anchor (`:8184`) | on; host bind | LAN; signup locked to admin approval by the `USER_SIGNUP` default |
| draw.io (`:8185`) | on; host bind | LAN; no auth upstream - the plain editor face |
| `router` sidecar | on | LAN plain HTTP on `${STACK_PROXY_HTTP_PORT:-8080}`; refuses unknown Host |
| Public names through the external Traefik | off; opt-in with `STACK_PUBLIC_HOSTS` | WAN when set; real TLS, plus whatever Traefik / Cloudflare / Authelia enforce |
| Authelia | policy lives outside this repo | the gate on those public names |

With `STACK_PUBLIC_HOSTS` set, Coder, the dashboard, Hermes and Grafana can be
reachable from the WAN.

- Keep the Coder login strong: that account is the site admin and the control plane
  it authenticates to creates containers on this host's docker socket.
- The dashboard's NextAuth password (`HOMEPAGE_AUTH_PASSWORD`) stays the only gate
  unless an Authelia policy covers the new names too; that policy is an
  Authelia-side choice, not something this stack configures.
- `LITELLM_MASTER_KEY` is the sole credential on the public model endpoint: if
  Authelia is not exempting that host (it must not gate `Authorization`-header API
  traffic), a leaked or weak master key exposes the local iGPU models and the Spark
  boxes behind it, since that proxy was LAN-oriented and is now WAN-reachable.

## Ports and exposure

What binds where. LAN rows are reachable by any host that can route to the stack
host; the `127.0.0.1` rows need a shell on the stack host.

| Port | Service | Binds | Default |
|---|---|---|---|
| `:80` / `:443` | `homepage-proxy` | host; self-signed cert; `:80` redirects | on |
| `:3001` | Coder | host; TLS (self-signed) | on |
| `:4000` | LiteLLM | host; plain HTTP | on |
| `:8080` | `router` sidecar | host; plain HTTP | on |
| `:9120` | Hermes | LAN listener; the router sends to `hermes:9120` | on |
| `:3005` | Grafana | host (`GRAFANA_PORT`) | on |
| `:2112` | Coder metrics | `127.0.0.1` only | on |
| `:9090` | Prometheus UI | `127.0.0.1` (`PROMETHEUS_PORT`) | on |
| `:8183` | NoteDiscovery | host; plain HTTP | on |
| `:8184` | Anchor | host; plain HTTP | on |
| `:8185` | draw.io | host; plain HTTP | on |
| none | Mimir / Loki / Tempo / Alloy | compose network only | on |
| `:4001` | switchyard | host (`SWITCHYARD_PORT`) | off; `switchyard` profile |
| `:4002` | switchyard-api | host (`SWITCHYARD_API_PORT`) | off; `switchyard-api` profile |
| `:1234` | PAIR broker | host interfaces (`PAIR_PORT`) | off; `pair` profile |
| `14318-14323` | PAIR peer ports | host interfaces | off; `pair` profile |
| `:11434` | PAIR's Ollama-compatible twin | host interfaces | off; `pair` profile |
| `:11434` | IPEX-LLM Ollama | compose network only; never publish | on |
| `:8889` | decision box | off-stack, `DECISION_HOST:DECISION_PORT` | opt-in deploy |
| `:2375` | workspace DinD daemon | per-workspace bridge network; no host port | off; `dind` toggle |
| `:13337` | code-server | all interfaces inside the workspace | on |

- Coder publishes its Prometheus metrics on 2112 and Prometheus' own UI binds
  `PROMETHEUS_PORT` (9090), both mapped to `127.0.0.1` only, so a scrape or a look
  needs a shell on the stack host; the series name every LiteLLM model alias and
  its traffic volume.
- The observability bundle adds exactly one new published port - Grafana on
  `GRAFANA_PORT` (3005) - and no other new door. Mimir, Loki, Tempo and Alloy
  declare no `ports:` at all and answer on the compose network only; Mimir's query
  API in particular has no auth of its own once tenancy is off, which is why
  publishing it would be publishing the whole metric set.

### Port 11434 is not published to the host

IPEX-LLM Ollama listens on 11434 inside the compose network only and is
deliberately not published to the host. Never add a `11434:11434` port mapping.

### The router sidecar port

The `router` sidecar publishes plain HTTP (`${STACK_PROXY_HTTP_PORT:-8080}`) and
enforces no policy beyond refusing an unknown Host: on the LAN, sending a matching
Host header to that port reaches the same upstreams without Traefik or Authelia in
the path, so treat 8080 as a LAN-only port. For Hermes that bypass still has HTTP
basic auth; leave the Authelia policy on the public name.

### Coder and LiteLLM bind to the host for LAN use

Coder (`:3001`) and LiteLLM (`:4000`) bind to the host for LAN use.

- Coder's published port carries TLS (the self-signed cert `bootstrap.sh`
  issues); LiteLLM stays plain HTTP, so its traffic is not encrypted in transit.
- Reach them from outside the LAN through the supported path - the `router`
  sidecar behind the external Traefik, which brings real TLS and whatever
  proxy-side policy you configure - not by ad-hoc port-forwarding, which skips
  both.
- LiteLLM requires `LITELLM_MASTER_KEY` for every request; Coder has its own
  login, and once either name resolves publicly assume it is being probed.

## Per-service exposure

### Hermes Webapp

**Hermes is root-equivalent, and a public name is supported.** The fifth name
(`hermes-*`, which `STACK_PUBLIC_HOSTS=auto` composes as `hermes-<suffix>.<base>`,
for example `hermes-mybox.example.com`) follows the same Cloudflare ->
Traefik -> Authelia -> `:8080` path as the dashboard and Coder, and the router
sends it to `hermes:9120`. See [docs/hermes.md](docs/hermes.md).

- Leave Authelia on this name: it is an interactive session, not an API bypass.
- HTTP basic auth (`HERMES_DASHBOARD_USER` / `HERMES_DASHBOARD_PASSWORD`) stays.
- Hermes refuses a `0.0.0.0` bind with no provider (measured at v0.22.5).
  `HERMES_DASHBOARD_INSECURE` is a deprecated no-op.
- v0.23.0 added the Webapp: `webapp.enabled: true` makes the gateway serve the
  Desktop workspace on its own listener, single-user and acting as the signed-in
  operator. The seed opens it on :9120 and the basic-auth triple guards it - the
  Webapp is the stack's browser door, and the dashboard it replaced is
  deprecated upstream.
- On the LAN, `:9120` and `:8080` with a matching Host both skip Authelia, so
  that basic auth is load-bearing.

### Hermes host access and approvals

- The container mounts the host docker socket (same standing as a public `coder`)
  and the stack checkout at `STACK_HOST_PATH`, so a command it runs can affect the
  real host.
- The seeded config keeps `approvals.mode: manual`, `cron_mode: deny`,
  `unattended_mode: deny`, and `terminal.backend: local` (the `docker` backend
  skips dangerous-command checks). Never set the mode to `off`.

### The hermes tier contract

The assistant's verbs ride three tiers, and the contract binds in chat (the seeded
`hermes/SOUL.md`) and in the two CLIs it drives - `workspace-ops` (the workspace
lifecycle) and `host-ops` (the allowlisted stack runner):

| Tier | Verbs | What happens first |
|---|---|---|
| T0 - free | read-only state: `list`, `show`, `auth-check` (workspace-ops); `check`, `list` (host-ops) | nothing; it just runs |
| T1 - the approval card | reversible lifecycle: `create`, `start`, `stop`; and every host-ops `run` of a stem that mutates no stack state | the exact verb is proposed and the approval card is answered first |
| T2 - the operator names it | `delete` (always `--yes`) and every host-ops `run` of a mutating stem | the exact command and its blast radius are shown, and the operator names it, before it runs |

The seed's `approvals.deny` floor sits beneath the table: seven destructive
globs - named-volume destruction in its docker and compose forms (the compose
form is `docker compose down -v*`), container removal, and both force-push
forms - block even under `--yolo`, and the operator performs those in a host
shell. The floor is an anchored case-insensitive fnmatch over the deobfuscated
command, so the same acts in other shapes stay with the tier table and
`approvals.mode: manual`: a `+refspec` push, `git push origin --force`, or the
`--force` long form of `docker rm`. The full contract is
[docs/hermes.md](docs/hermes.md).

### Hermes web search lane

- Its web lane is local too: `web.search_backend: searxng` dials the stack's own
  SearXNG over the compose network, and `web.keyless_fallback` /
  `web.keyless_rescue` stay false so a search cannot fall through to a vendor's
  anonymous free tier.
- Secrets stay in `.env` and the `hermes-data` volume; there is no GitHub PAT in
  Hermes. See [docs/hermes.md](docs/hermes.md).

### Homepage dashboard

- The Homepage container publishes no port; `homepage-proxy` owns :80 / :443 with
  a self-signed cert that `bootstrap.sh` issues, so the encryption is real but
  untrusted, and the redirect on :80 is the only thing keeping the dashboard off
  plain HTTP.
- Homepage v2's password gate (`HOMEPAGE_AUTH_PASSWORD`) is a single shared
  password with no rate limiting - leave it enabled, since the dashboard
  enumerates every service on the box.
- The dashboard is handed the LAN IP and `LITELLM_MASTER_KEY` in its environment,
  so treat the homepage container as holding LiteLLM credentials.

### NoteDiscovery, Anchor, and draw.io

All three publish a LAN port directly (8183, 8184, 8185) and bypass the router,
which enforces nothing beyond refusing an unknown Host, so like :8080 these are
LAN doors. Each name is eligible for `STACK_PUBLIC_HOSTS`; on a public name the
external Authelia policy is the only gate, and that policy lives outside this
repo.

- NoteDiscovery ships its auth on with `change-me-*` placeholders. They are a
  barrier, not a secret: the app signs session cookies with
  `AUTHENTICATION_SECRET_KEY` and never fails closed on a known value, so a
  real deploy sets random `NOTEDISCOVERY_PASSWORD` and
  `NOTEDISCOVERY_SECRET_KEY` in the host `.env`. Clearing the secret is worse -
  the app then signs sessions with a hardcoded key.
- Anchor's schema reads `USER_SIGNUP` (`disabled`, `enabled`, `review`; unset
  means open signup). The stack ships `review`, so a new account waits for an
  admin approval and the mode is locked against the admin panel; override in
  the host `.env`. The compose notes say the first account to register becomes
  admin; upstream docs do not confirm that ordering, so treat an open signup as
  handing the admin seat to whoever registers first.
- draw.io has no auth upstream at all: the published face is the plain editor,
  and anyone the LAN can route to can create and edit diagrams. Firewall the
  port, or cover the name with Authelia, when that is not wanted.

### The routing front doors

**All three routing front doors are off by default, and each flag maps 1:1 to a
compose profile**: `SWITCHYARD_ENABLED` adds the `switchyard` profile,
`SWITCHYARD_API_ENABLED` the `switchyard-api` one, and `PAIR_ENABLED` the `pair`
one, and the `dev-stack` CLI appends a profile word only while its flag is true,
so a flag left off builds no image and publishes no port. The threat model above
assumes a trusted LAN, and each door below is a LAN door while its profile is on:
reachable by any host that can route to the stack host.

| Door | Host port | Flag (off by default) |
|---|---|---|
| switchyard | 4001 (`SWITCHYARD_PORT`) | `SWITCHYARD_ENABLED` |
| switchyard-api | 4002 (`SWITCHYARD_API_PORT`) | `SWITCHYARD_API_ENABLED` |
| PAIR | 1234 (`PAIR_PORT`) + peer ports 14318-14323 | `PAIR_ENABLED` |

- **switchyard** fronts the LiteLLM front door with its own routing config.
  - Compose publishes `${SWITCHYARD_PORT:-4001}` and mounts read-only the profile
    directory `SWITCHYARD_PROFILE` names, `stage` by default.
  - It is a LiteLLM deployment: compose hands it the same `LITELLM_MASTER_KEY` the
    front door uses, and the profile routes both aliases upstream through
    `litellm:4000` with that key, so it stands credentialed like the front door
    rather than open.
  - Keep `SWITCHYARD_ENABLED` off unless the option is wanted, and firewall
    `SWITCHYARD_PORT` on the host while it is on.
- **switchyard-api** is an unauthenticated door by design.
  - Any caller on the network can POST `/v1/chat/completions`; the service makes
    an unauthenticated route decision (decision model via the LiteLLM
    pass-through) and forwards the request to the LiteLLM front door, where it is
    authenticated upstream.
  - On classifier failure it fails open to the first candidate.
  - The forward carries the `LITELLM_MASTER_KEY` compose hands the container, so
    an unauthenticated caller spends model traffic under that key while the door
    itself asks for nothing.
  - Keep `SWITCHYARD_API_ENABLED` off unless a trusted network needs it, and
    firewall `SWITCHYARD_API_PORT` (default 4002) or limit the network while it
    is on.
- **PAIR** rides `network_mode: host` and binds directly on the host's
  interfaces.
  - The upstream binary refuses plaintext proxy from non-loopback sources, so
    PAIR cannot run behind the compose proxy: the broker on port 1234 (env
    `PAIR_PORT`) plus the peer/management ports its entrypoint opens all answer
    on the host's own interfaces (upstream fixes the peer ports at 14318-14323
    and the Ollama-compatible twin at 11434, and exposes no port knob of its
    own).
  - It is reachable from the LAN while the pair profile is on, and host
    networking leaves no publish line to read in docker-compose.yml and no
    network isolation between the container and the host.
  - Keep `PAIR_ENABLED` off unless the option is wanted; while it is on, firewall
    the broker port 1234, the Ollama-compatible twin port 11434, and the peer
    port range on the host itself.
- **The decision box is off-stack, and `DECISION_API_KEY` ships a default.**
  - The classifier box lives at `DECISION_HOST:DECISION_PORT` (default 8889),
    deployed by `scripts/decision-deploy.sh` and never a compose service of its
    own.
  - `DECISION_API_KEY` (default `local-decision`) is carried by the LiteLLM
    pass-through headers that every classifier call rides.
  - The default lives in the environment sample and the compose interpolation
    (`.env.example` and `docker-compose.yml`), which frame it as the
    keyless-LAN-box case; a real deployment should set it to a non-default value
    in `.env`.

## Secrets and credentials

### Credential surfaces

Each secret, where it lives, and who can read it.

| Secret | Where it lives | Who can read it |
|---|---|---|
| `LITELLM_MASTER_KEY` | `.env` (git-ignored) | LiteLLM on every request, `homepage-proxy`, switchyard + switchyard-api, the Prometheus token file, and every workspace as `LITELLM_API_KEY` |
| `HOMEPAGE_AUTH_PASSWORD` | `.env` | the dashboard gate (`homepage-proxy`) |
| `GRAFANA_ADMIN_USER` / `GRAFANA_ADMIN_PASSWORD` | `.env`; generated by `scripts/bootstrap.sh` | the Grafana admin login |
| `HERMES_DASHBOARD_USER` / `HERMES_DASHBOARD_PASSWORD` | `.env` | the Hermes basic auth |
| `NOTEDISCOVERY_PASSWORD` / `NOTEDISCOVERY_SECRET_KEY` | `.env`; `change-me-*` placeholders ship in `.env.sample` | the NoteDiscovery gate; the secret signs its session cookies |
| `CODER_PG_PASSWORD` | `.env`; re-applied on every db start | Coder's Postgres |
| `SPARK_n_API_KEY` | `.env` | gates the Spark endpoints; unset means LAN reachability only |
| `DECISION_API_KEY` | `.env`; default `local-decision` ships in `.env.example` + compose | the LiteLLM pass-through headers on classifier calls |
| `GH_TOKEN` / `GITHUB_TOKEN` | workspace env; gh auth store (0600) | the workspace's git/gh; minted per-host, short-lived |
| `CONTEXT7_API_KEY` | workspace env; sensitive `context7_api_key` variable | the rendered `config.toml`, which names `$CONTEXT7_API_KEY` |
| `XAI_API_KEY` | workspace env; sensitive `xai_api_key` variable | the `web_search` role's calls to api.x.ai |
| Template push token | a Postgres `api_keys` row (`stack-template-push`) | docker access to the db container; scope `coder:all`; deleted on the way out |
| TLS private key | `proxy/certs/` (git-ignored) | the host only; never enters git |
| The editor's LiteLLM key | the `vscode-settings-<owner-id>` volume + each workspace's `settings.json` | code-server, Cline and Roo |

### Environment files and rotation

- `.env` is git-ignored. `.env.sample` / `.env.example` ship only `change-me-*`
  placeholders.
- `scripts/bootstrap.sh` generates fresh values; rotate any value that was ever
  shared.
- Never commit `.env`, API keys, or SSH material.
- `proxy/certs/` is git-ignored too - the private key never enters git.
- `CODER_PG_PASSWORD` is re-applied on every db start (the image only honours it
  on first volume init), so rotating it in `.env` and running
  `bazelisk run //scripts:prod-stack -- up` is enough.

### The template push token

- `scripts/push-template.sh` cannot use a CLI session: the public API is gated by
  Authelia, which answers unauthenticated CLI probes with an HTML page.
- It mints an API key by inserting a row into the stack's own Postgres - the same
  route `coder reset-password` takes - and it needs docker access to the database
  container, which is already root-equivalent here.
  - The key is scoped `coder:all`, so treat it as you would an admin token: it is
    named `stack-template-push`, lives for `CODER_PUSH_TOKEN_MINUTES` (default 10)
    minutes, is deleted on the way out including on a failed or interrupted run,
    and is never printed.
- If a run is SIGKILLed mid-push the row survives until it expires; check with
  `docker compose exec db psql -U coder -d coder -c "select id, token_name,
  scopes, expires_at from api_keys where login_type = 'token';"`.

### The ephemeral Coder session mint

- `scripts/workspace-ops.sh` reaches Coder the same way `push-template.sh` does,
  and for the same reason: no static Coder token is read from the environment, a
  file, or the tree. Every verb mints its own session token straight from the
  stack's Postgres - a hashed `api_keys` row scoped `coder:all` with a roughly
  ten-minute life, named `stack-workspace-ops-$$` so each run's rows carry its
  own PID and a concurrent run's pre-clean can only ever target its own rows -
  passes it to the coder CLI as an environment variable rather than argv,
  where `ps` would show it, and deletes the row on the way out (the EXIT/INT/HUP
  traps).
- A run killed by SIGKILL leaves the row until it expires; the run-unique name
  means no later run's pre-clean matches it, and the same query as the template
  push token above finds any survivor.

## Metrics and the observability bundle

### Grafana, the one published UI

- The one LAN-published UI is Grafana on `GRAFANA_PORT` (3005). Grafana is also
  the only one of the six that can take a public name, and it is credentialed:
  anonymous access is off (`GF_AUTH_ANONYMOUS_ENABLED=false`) and the admin login
  comes from `GRAFANA_ADMIN_USER` / `GRAFANA_ADMIN_PASSWORD` in `.env`, which is
  git-ignored and never committed.
- `scripts/bootstrap.sh` replaces the `change-me-grafana` placeholder with a
  generated value the way it does the other secrets, and no output prints it.
- Treat `grafana-data` as holding whatever is rendered into a dashboard from it.

### What the Alloy collector can read

- Alloy mounts the host's container log directory (`STACK_DOCKER_LOG_DIR`,
  default `/var/lib/docker/containers`) read-only at the same path inside the
  container, which is host filesystem content - every line every container
  printed - but not the daemon: the docker socket stays unmounted here as it does
  for the dashboard, so Alloy can read logs and cannot start, stop or inspect
  anything.
- It runs as root (`user: "0:0"`) for that read alone, because those json-file
  logs are mode 0600 and owned by the daemon's uid on a rootful host; the mount
  is the only host path it gets and it is read-only.
- The volumes behind it (`alloy-data`, `loki-data`, `mimir-data`, `tempo-data`)
  hold that same text at rest, so a shell that can read them reads what the
  containers said.

### The LiteLLM scrape token

- LiteLLM's `/metrics` sits behind `LITELLM_MASTER_KEY` like every other LiteLLM
  endpoint - keep it that way, since the metrics name your model aliases and
  traffic volumes, and LiteLLM's `:4000` is published to the LAN.
- The key reaches Prometheus as a file, never as a variable: compose's `configs:`
  block renders `litellm_metrics_token` from `${LITELLM_MASTER_KEY:-change-me-litellm}`
  and hands it to the prometheus container at
  `/etc/prometheus-secrets/litellm_token`, mode 0444, and the `litellm` job reads
  that path with `authorization.credentials_file`
  (observability/prometheus/prometheus.yml).
- The pinned Prometheus (v3.17.0) expands `$VAR` and `${VAR}` under
  `global.external_labels` - measured at `/api/v1/status/config`, where `$(VAR)`
  stays literal even there - and leaves them verbatim in a scrape target address
  and in `authorization.credentials`, measured at a listener that logs its request
  headers, so that file is the only door the token can come through - and it is
  what keeps the key out of the committed scrape config and out of
  `docker inspect`'s command line alike.
- If the `litellm` target goes red, do not take the auth off. The 401 LiteLLM
  returns offers `litellm_settings.require_auth_for_metrics_endpoint: false`, and
  that switch publishes to the LAN exactly the model aliases and traffic volumes
  this bullet is protecting. Fix the token file instead.

## Workspace credentials

### The LiteLLM API key

- The LiteLLM master key reaches each workspace as the `LITELLM_API_KEY`
  environment variable, which the startup script injects into the rendered
  `~/.grok/config.toml` (the key lives in the file as an `env_key` reference, so
  nothing secret is written to disk by the template).
- It is also shown redacted in `coder_metadata.workspace_info`. Anyone with that
  key can use every alias, including the Spark boxes, so treat a workspace as
  holding LAN credentials.

### The GitHub token pair

- A workspace may also hold `GH_TOKEN` / `GITHUB_TOKEN` in that environment, but
  only for a workspace whose owner has connected a GitHub account to the External
  Auth provider (id `github` by default) - there is no GitHub-token template
  variable and no PAT in `.env`, so an owner who connected nothing has no GitHub
  credential anywhere.
- The pair reaches the workspace as environment, like `LITELLM_API_KEY`, plus one
  copy per workspace that the `gh_token_refresh` script writes into the gh auth
  store (0600, under the home volume) so shells launched outside the agent
  environment resolve it too; nothing git-tracked carries the token and no output
  prints it.

### The minted GitHub write credential

- That one is a GitHub WRITE credential: push and PR rights for whatever the
  connection can reach, usable from a workspace terminal and from Grok Build's
  Bash tool, because the startup script seeds `~/.gitconfig` with
  `credential.https://github.com.helper = !gh auth git-credential` and `gh`
  prefers the environment variable, falling back to that auth-store copy.
- The minted token is short-lived and per-host, so keep the GitHub-side grant
  narrow anyway: it decides which repositories the workspace can write to, and a
  connected-but-unscoped credential authenticates and is denied on every write to
  a repo it can read (reads prove nothing about write: a public repo answers read
  probes for any authenticated caller).

### Checking a workspace credential

`scripts/github-auth.sh` reads that state from the host and from inside a
workspace (inside a workspace, where docker reaches only the workspace's own DinD
sidecar, `check` runs SELF mode with no docker and probes this environment's own
credential chain):

- `check` names which credential a workspace's git/gh would present (env pair,
  auth-store copy, or direct mint) and whether that credential can WRITE to a
  given repo - one read-only GET of the `git-receive-pack` ref advertisement, the
  endpoint `git push` negotiates through, printing sources and verdicts only,
  never token bytes.
- `auth` pipes a PAT into one container's gh credential store, where it stands in
  for a workspace whose owner connected no account - with a connected account,
  the next `gh_token_refresh` run (start, then every 20 minutes) rewrites that
  store with a minted pair.
- `gh auth logout` inside the container - or a rebuild - removes it either way.

## Spark model endpoints

- `SPARK1_OPENAI_URL` / `SPARK2_OPENAI_URL` / `SPARK3_OPENAI_URL` point off-box
  at TensorFold servers - the `qwen4-tensorfold` systemd user unit on `:8888`,
  serving `qwen4-35b-a3b-nvfp4`.
- TensorFold accepts any non-empty bearer token unless it was started with
  `--api-key`, so an unset `SPARK_n_API_KEY` means the only thing gating that
  endpoint is LAN reachability. Set the keys to match how the servers were
  launched.

## Privileged containers

### Kasm

- **Kasm is privileged (DinD).** Kasm runs with `privileged: true` because it
  uses Docker-in-Docker to stream containers, which makes it root-equivalent on
  the host kernel.
- It is the only *always-on* privileged service here; the other is the opt-in
  workspace DinD sidecar below.
- Treat it as high-trust: keep it LAN-only - publishing its public name puts a
  privileged container behind nothing but Kasm's own login unless Authelia covers
  that host - and review image updates before pulling a new tag.

### Workspace DinD sidecars

- **Workspace DinD sidecars are privileged too.** With the template's `dind`
  toggle on, a workspace gets its own `docker:29.10.2-dind` container running
  `privileged: true` - the same root-equivalent-on-the-host-kernel standing Kasm
  has, so a compromised workspace reaches the host kernel and the blast radius
  widens from the workspace to the machine.
- The daemon is started with `DOCKER_TLS_CERTDIR=`, which means no TLS and no
  authentication on `tcp://0.0.0.0:2375`; what contains that is the per-workspace
  bridge network (`coder-<wsid>-dind`) - no published host port, and two
  workspaces never share a network, because a shared one would let each reach
  the other's daemon and therefore each other's builds.
- That network is deliberately not `internal` - an internal network has no NAT,
  which would break the workspace's `host.docker.internal` route to the Coder
  agent listener - so the isolation is simply that nothing else is attached to it
  and nothing is published to the host.
- Keep the toggle off unless someone is actually building containers. See
  README, "Coder workspace templates".

## Workspace profile, MCP, and editor

### shared mode mounts state only

- **What `shared` mode shares is state, not configuration, and it is per-user,
  not host-wide.** That is the default mode (template variable `grok_profile_mode`;
  the create form's **Grok profile** field can drop one workspace to `private`),
  and in it each workspace mounts three of its owner's volumes read-write, each
  keyed by workspace **owner** id:
  - `grok-notes-<owner-id>` at `/home/coder/.grok/notes`
  - `grok-memory-<owner-id>` at `/home/coder/.grok/memory`
  - `grok-sessions-<owner-id>` at `/home/coder/.grok/sessions`.
- Nothing else under `~/.grok` crosses between that owner's workspaces:
  `config.toml`, the MCP caches and the skills are per-workspace files on that
  workspace's own home volume, rendered from the template on its own start, so no
  other user's workspace is ever configured to mount any of them and no workspace
  can rewrite another's config.

### private mode and the legacy volume

- `private` mode mounts none of them: that workspace's notes, memory and sessions
  sit on its own home volume with the rest of `~/.grok` and die with it.
- The one leftover is the owner's old whole-profile volume
  `grok-profile-<owner-id>`, mounted READ-ONLY at `/home/coder/.grok-legacy`
  purely so the boot can copy those three directories across once; nothing reads
  it afterwards, and a later `chore:` removes the mount.

### What the shared volumes widen

- The accepted cost in `shared` mode is that the SQLite memory/index files in the
  shared memory volume are opened live by every holder, so concurrent writers can
  race.
- Nothing credential-bearing lives in `~/.grok` either, because `config.toml`
  names `LITELLM_API_KEY` through `env_key` - and `GH_TOKEN` by a `${GH_TOKEN}`
  reference when the `github_mcp` server is on (the template default) - while both
  keys travel in the workspace environment.
- No secret bytes land in any rendered file, but the trust boundary widens to
  GitHub, outside the LAN, as soon as an owner connects a GitHub account.
- Park it with `GITHUB_MCP=false` and a template re-push if a workspace must not
  gain GitHub tools. See
  [docs/grok-build-and-agents.md](docs/grok-build-and-agents.md).

### The context7 MCP server

- **The `context7` MCP server follows that same rule and the same default-on.**
  `CONTEXT7_API_KEY`, when it is set, also travels in the workspace environment,
  and the rendered `config.toml` only names `$CONTEXT7_API_KEY` - never the
  value. The push forwards it as the sensitive `context7_api_key` template
  variable and does not log what it carries.
- An empty key still renders the block (public rate limit / one failed handshake
  per session). Park it with `CONTEXT7_MCP=false` and a template re-push; with
  the flag on and a key present, the trust boundary widens outbound to Context7's
  API.

### The drawio MCP server

- **The `drawio` MCP server is default-on and carries no credential at all.**
  The gate is the template variable `drawio_mcp`, `true` by default in both
  templates, and `scripts/push-template.sh` relays `DRAWIO_MCP=false` from the
  stack env file as `--var drawio_mcp=false`, dropping the block everywhere on
  the next push. The `@drawio/mcp` package has no credential and no auth
  concept - there is no `AUTH_TOKEN` anywhere in it - and the stack's draw.io
  instance has no login of its own and speaks plain HTTP on the LAN
  (`docker-compose.yml` publishes `${DRAWIO_PORT:-8185}:8080`), so this lane
  adds no row to the credential table above: there is no secret for it to
  carry.
- **The base URL steers where a diagram opens; it gates nothing.** The package
  never requests `DRAWIO_BASE_URL`: it concatenates the value into a diagram
  URL and hands that URL to a browser, so the whole diagram rides in the URL
  fragment and no persistent instance is needed. `scripts/push-template.sh`
  composes the value from `DRAWIO_PORT` as `http://host.docker.internal:<port>`
  (8185 by default) - the host gateway on purpose, because the compose-internal
  `drawio:8080` does not resolve inside a workspace. Diagram XML leaves the
  machine only inside that URL, and the instance stores no diagrams (the
  compose service carries no volume), so a link is not a copy: an agent that
  wants the diagram keeps the XML itself.
- **The one content-carrying call is off.** `DRAWIO_ICON_SERVICE_URL = "off"`
  resolves to null (`off`, `none`, `0` and `false` all do), so `search_shapes`
  skips the `icons.diagrams.net` icon lookup - the one outbound request the
  package makes that would carry the agent's own query text off the machine,
  and it is off. `DRAWIO_BROWSER = "off"` suppresses the `xdg-open` spawn; the
  tools still return the full URL, so an operator can open a diagram by hand.
- **What remains is documented, not suppressed.** There is no telemetry,
  analytics, update check or phone-home anywhere in the package, but four
  egress paths stay open: `viewer.diagrams.net` serves the libavoid routing
  bundle at install time and revalidates it lazily; `viewer.diagrams.net`
  serves `drawio-elk.min.js` on the first `postLayout: "elk"`;
  `cdn.jsdelivr.net/gh/jgraph/drawio-mcp@main/shape-search/search-index.json`
  (about 4.8 MB) is fetched on the first `search_shapes` and tracks a
  third-party `main` branch; and `search_shapes` can bake an `image=` style
  pointing at a hardcoded `https://app.diagrams.net/`. The ELK and shape-index
  URLs have no `off` sentinel, and a non-HTTP value is read as a local file
  path the package does not ship, so pointing them at local files would break
  those two tools instead of closing the calls - that trade is why they remain.
- The lane's detail - the ten tools, the XML rules, what leaves the box - lives
  in the `drawio-diagrams` skill and in
  [docs/grok-build-and-agents.md](docs/grok-build-and-agents.md).

### The hosted grok-web-search model

- **The native `web_search` tool dials a hosted endpoint, and the key travels by
  the same rule as `CONTEXT7_API_KEY`.** The workspace environment carries
  `XAI_API_KEY`, the rendered config.toml only names it, and the push forwards
  the sensitive `xai_api_key` template variable, which is never logged. It
  authenticates only the `web_search` role's calls to api.x.ai; every other model
  role stays on the local LiteLLM aliases.
- An empty key leaves the role to a signed-in grok session on the xAI-host
  base_url. Park it with `disable_web_search = true` in both template twins and a
  re-push; while `disable_web_search` reads `true`, nothing dials the hosted
  model.

### The workspace editor

- **Workspace code-server.** Each workspace runs Coder's code-server fork on
  13337 with `--auth none`, published as a `coder_app` with `share = "owner"` and
  `subdomain = false` (this stack sets no `CODER_WILDCARD_ACCESS_URL`, so only
  path-based routing is available).
- It listens on all interfaces inside the workspace; access control is the Coder
  app proxy plus Authelia/Cloudflare in front of the public URL. Extension
  installs are manual from Open VSX; neither editor auto-installs them.

### Where the editor keeps the LiteLLM key

- The shared editor-settings overlay lives on a per-owner volume,
  `vscode-settings-<owner-id>`, mounted at `/home/coder/.shared/vscode` - every
  workspace that owner has reads it, and no other user's workspace mounts it.
- The file code-server actually opens,
  `~/.local/share/code-server/User/settings.json`, is a real per-workspace file:
  the boot renders it, then layers that overlay on top so an API key entered in
  any one workspace reaches all of them.
- The git seed does not contain the LiteLLM master key. The startup script writes
  `LITELLM_API_KEY` into the shared file at seed time, because Cline and Roo read
  the key from `settings.json` and have no environment-key field, and the merge
  carries that key into the per-workspace copy.
- So the key rests in two places, not one: the owner's settings volume and each
  of that owner's workspace home volumes. Treat a copy of either like a copy of
  the key.

## Reporting a vulnerability

- **Reporting.** Report vulnerabilities by opening an issue marked `security`;
  please do not disclose working exploits publicly.