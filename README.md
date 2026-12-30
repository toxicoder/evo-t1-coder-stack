# EVO-T1 Coder Stack

[![Docs](https://img.shields.io/badge/docs-toxicoder.github.io-2563eb)](https://toxicoder.github.io/evo-t1-coder-stack/latest/)

One `bazelisk run //scripts:prod-stack -- up` turns a GMKtec EVO-T1 (Intel Ultra 9
285H, Arc 140T iGPU, 96 GB DDR5) into a self-hosted dev-workspace server.

- **Coder** - the control plane: provisions one Docker container per workspace.
- **IPEX-LLM Ollama** - local models on the Arc 140T. **LiteLLM** is the one
  OpenAI-compatible door in front of them by default, plus optional NVIDIA Spark
  boxes; three opt-in routing doors sit beside it - Switchyard (:4001), the
  Switchyard API (:4002) and PAIR (:1234), each behind its own flag and Compose
  profile ([The selectable front doors](#the-selectable-front-doors)).
- **Kasm Workspaces** - streams desktops. **Homepage** - the dashboard that links them
  all and shows live status.
- **Hermes** - on-device host assistant (official Webapp on :9120, Chat tab
  with approval prompts). LAN `:9120` stays; the public name is opt-in with the
  other public hosts.
- **SearXNG** - the keyless metasearch lane.
- **Infisical** - self-hosted secrets manager holding the stack's credentials, behind a
  second Compose profile. Off by default; `INFISICAL_ENABLED=true` brings up the server
  with its own Postgres and Redis. Compose keeps reading `.env`, which the vault feeds.
- **Observability bundle** - Prometheus, Mimir, Loki, Tempo, Grafana and Alloy behind
  one Compose profile: metrics, container logs and traces, with Grafana as the single
  read path, plus the four exporters that feed them - node_exporter, cAdvisor,
  blackbox_exporter and Alertmanager.

  - On by default; `OBSERVABILITY_ENABLED=false` drops all ten.
  - The four new ones publish on loopback only, on `OBS_NODE_EXPORTER_PORT` (9101),
    `OBS_CADVISOR_PORT` (9290), `OBS_BLACKBOX_PORT` (9115) and
    `OBS_ALERTMANAGER_PORT` (9093), and with `ALERTMANAGER_WEBHOOK_URL` empty nothing
    is paged.
  - The three DGX Sparks are a second, separate opt-in: `SPARK_MONITOR_ENABLED` ships
    false, and `bazelisk run //scripts:spark-monitor` is what makes a box a target with
    node_exporter on 9100 and the DCGM exporter from `SPARK_DCGM_EXPORTER_IMAGE` on 9400.

The box runs **two isolated copies** of the stack on purpose: a *stable* one you work
in and a *dev* one you break. [Spin up the stack](#spin-up-the-stack) has the
commands; [Two stacks on one box](#two-stacks-on-one-box) explains the split.

Everything is a Bazel target, addressed as `bazelisk run //scripts:<stem> -- <args>`
(`<stem>` is the file name under `scripts/`). On the stack host,
`scripts/setup-host.sh` is the one script meant to run straight from a shell, and it
runs before Bazel exists.

On a laptop, reopen this repo in the
[contributor dev container](docs/contribute/devcontainer.md) or run
`bazelisk run //scripts:test-in-image`.

## Quick start

One path from a fresh clone to a working stack. Every step is one copy-paste
command, quoted from the detailed section it came from; run them from a
**host** shell.

1. Clone the stack:

   ```sh
   git clone https://github.com/toxicoder/evo-t1-coder-stack.git ~/evo-t1-coder-stack
   ```

2. Work from the checkout:

   ```sh
   cd ~/evo-t1-coder-stack
   ```

3. Create the env file - the one file holding real secrets:

   ```sh
   cp .env.sample .env
   ```

4. Lock it down - it stays mode 600 and never gets committed:

   ```sh
   chmod 600 .env
   ```

5. Bootstrap the host - Bazelisk plus the lint toolchain; one-time, and the only
   step that runs straight from a shell:

   ```sh
   bash scripts/setup-host.sh
   ```

6. Check the box - read-only: missing tools, placeholder secrets, certs, images:

   ```sh
   bazelisk run //scripts:bootstrap -- --check
   ```

7. Prepare the box: rotate secrets, set `CODER_ACCESS_URL`, issue the self-signed
   certs, build `evo-t1-dev:latest`, pull `docker:29.10.2-dind`:

   ```sh
   bazelisk run //scripts:bootstrap
   ```

8. Start the **stable** (production) stack, as the compose project `evo-t1-prod`
   on the default ports:

   ```sh
   bazelisk run //scripts:prod-stack -- up
   ```

9. Pull the models named by `OLLAMA_MODELS` in `.env` (a big download):

   ```sh
   bazelisk run //scripts:pull-models
   ```

10. Once Coder answers, push both workspace templates - `workspace` first,
    `devcontainer` last:

    ```sh
    bazelisk run //scripts:push-template
    ```

Then register the first account, wire the control-plane chat agent and create your
first workspace: [Spin up the stack](#spin-up-the-stack) has them in order. The
dev stack beside the stable one is [Two stacks on one box](#two-stacks-on-one-box),
and the gates a change has to pass are under [Develop](#develop).

## Quick actions

The commands operators run most. Each row is one copy-paste command; the section
it came from carries the flags and the rules.

| Task | Command | When |
|---|---|---|
| Start the stable stack | `bazelisk run //scripts:prod-stack -- up` | after `bootstrap`, on the stack host |
| Start the dev stack | `bazelisk run //scripts:dev-stack -- up` | beside the stable one; its ports shift by 10000 |
| See what is running | `bazelisk run //scripts:prod-stack -- status` | before `down` or `reset`; each runner reports its own project, so ask both |
| Deploy a pull | `bazelisk run //scripts:update-stack` | host shell, in the checkout; `--dry-run` to plan |
| Port the env files, reseed the workspaces | `bazelisk run //scripts:update-configs -- all` | when a pull added env keys or touched workspace config |
| Create a workspace from a git URL | `bazelisk run //scripts:new-workspace -- https://github.com/foo/bar.git` | `--dry-run` first to see the template it picks |
| Push the workspace templates | `bazelisk run //scripts:push-template` | after a template change, or when bootstrap skipped the push |
| Pull the local models | `bazelisk run //scripts:pull-models` | after naming them in `OLLAMA_MODELS` |
| Probe the search lane | `bazelisk run //scripts:search-check` | after a SearXNG change; an empty answer is not an answered one |
| Read the fan-out sizing | `bazelisk run //scripts:subagent-check` | before a fleet wave; `-- --all` sweeps every workspace on the host |
| Fix GitHub auth in a workspace | `bazelisk run //scripts:github-auth -- check <repo-url>` | on any push or `gh` auth error; its last line is the verdict |
| Audit the branch topology | `bazelisk run //scripts:branch-hygiene` | before deleting a branch; it reports and never deletes |
| Check the MCP lanes | `bazelisk run //scripts:mcp-check` | after a config change; binaries, credentials and handshake |
| Check the voice door | `bazelisk run //scripts:voice-check` | after a `VOICE_ENABLED` change; the profile line and the two env twins, `--probe` opens a socket |

## Read me first

1. [Quick start](#quick-start) and [Quick actions](#quick-actions) - the commands,
   up top
2. [Hardware](#hardware) and [Shape](#shape)
3. [Spin up the stack](#spin-up-the-stack) - first boot, top to bottom
4. [Two stacks on one box](#two-stacks-on-one-box) - the dev/prod split and its commands
5. [Develop](#develop) - the gates a change has to pass
6. [After a git pull](#after-a-git-pull) - the two things that go stale, and the one
   command that refreshes them
7. [Ports](#ports)
8. [Public subdomains (optional)](#public-subdomains-optional)
9. [LiteLLM model aliases](#litellm-model-aliases)
10. [Coder workspace templates](#coder-workspace-templates)
11. [Workspaces, terminals and agents](#workspaces-terminals-and-agents)
12. [Kasm](#kasm), [Homepage dashboard](#homepage-dashboard),
   [Hermes host assistant](#hermes-host-assistant),
   [Memory budget](#memory-budget), [What not to run here](#what-not-to-run-here)
13. [Why this shape](#why-this-shape), [Repo layout](#repo-layout),
    [Troubleshooting](#troubleshooting)

The long version of each topic is a page of its own, published at
[toxicoder.github.io/evo-t1-coder-stack/latest](https://toxicoder.github.io/evo-t1-coder-stack/latest/)
and kept in `docs/` beside this file. Each page opens with what is on it and what
reading it lets you do:

- [coder-templates.md](docs/coder-templates.md)
- [dashboard.md](docs/dashboard.md)
- [hermes.md](docs/hermes.md)
- [grok-build-and-agents.md](docs/grok-build-and-agents.md)
- [litellm-routing.md](docs/litellm-routing.md)
- [luks-unlock.md](docs/luks-unlock.md)
- [noca.md](docs/noca.md)
- [operate/secrets.md](docs/operate/secrets.md)
- [public-access.md](docs/public-access.md)
- [config-updates.md](docs/config-updates.md)
- [observability.md](docs/observability.md)
- [operate/monitoring.md](docs/operate/monitoring.md)
- [spark-monitoring.md](docs/spark-monitoring.md)
- [troubleshooting.md](docs/troubleshooting.md)
- [voice.md](docs/voice.md)

That address only serves once the repository's **Settings -> Pages -> Source** is set to
`gh-pages` (root `/`) - a one-time flip, since the first successful *Deploy
Documentation* run is what creates the branch.

## Hardware

Target machine: **GMKtec EVO-T1**

| | |
|---|---|
| CPU | Intel Core Ultra 9 285H (Arrow Lake-H) |
| GPU | Intel Arc 140T iGPU (`/dev/dri`) |
| RAM | 96 GB DDR5 (CPU + iGPU unified) |

Sized for that machine: local models run on the iGPU through IPEX-LLM, and the 96 GB of
unified memory is what makes a 32B MoE coder model comfortable.

## Shape

```text
LAN clients (laptops, phones, the EVO-T1 itself)
  |
  +-- :80 / :443 -> homepage-proxy (nginx: TLS terminator; 80 redirects to https)
  |                  |
  |                  v
  |               Homepage dashboard (compose network only, password gate)
  |                 * links + live status for every service below
  |                 * host CPU / memory / disk / CPU temp in the header
  |
  +-- :3001 ----> Coder UI (HTTPS, control plane, Postgres-backed)
  |      :2112 ----> Coder /metrics (loopback-bound; for a scraper)
  |                   | provisions workspaces via /var/run/docker.sock
  |                   v
  |              Coder workspaces (Docker containers)
  |                * built from the golden image evo-t1-dev:latest
  |                * two templates: workspace (plain container) and devcontainer
  |                  (builds the cloned repo's .devcontainer on its own DinD
  |                  sidecar; toggle it off, or no devcontainer.json, and the
  |                  clone opens on the plain container)
  |                * both clone the create form's repo_url (empty = no clone);
  |                  code-server, the web terminal and the terminal profiles all
  |                  start on that clone
  |                * ~/.grok/config.toml rendered by the template: model aliases
  |                  (default + role fallbacks), native web_search on the hosted
  |                  grok-web-search model, and the github, context7, searxng and
  |                  drawio MCP servers on by default
  |                * Cline / Kilo Code ---> host.docker.internal:4000
  |
  +-- :4000 ----> LiteLLM proxy (master key, model aliases)
  |                 +-- local:  http://ollama:11434 (compose network only)
  |                 +-- remote: SPARKn_HOST + SPARK_HTTP_PORT
  |                 |           compose every Spark URL from them - TensorFold
  |                 |           on 8888 - one `agent` group, one deployment per Spark
  |                 |           box, the only tool-capable path. SPARKn_OPENAI_URL
  |                 |           overrides a whole URL
  |
  +-- :9120 ----> Hermes Webapp (host assistant; Chat tab + approvals;
  |               basic auth). LAN port stays; the public name is opt-in and
  |               arrives through the :8080 router. Models via LiteLLM.
  |
  +-- (no host port) IPEX-LLM Ollama on the Arc 140T (/dev/dri)
  |
  +-- :8181 ----> SearXNG metasearch (loopback + LAN face) - keyless engines only,
  |               no key, no account, no request logging. A workspace reaches it
  |               through the host gateway, so the workspace networks stay untouched.
  |               Both templates render it into the workspace config.toml as the
  |               MCP server `searxng` (gated on `search_mcp`, default on), which is
  |               the self-hosted fallback lane. Grok's native web_search is on
  |               (`disable_web_search = false`) and dials the hosted
  |               grok-web-search model. Measure the SearXNG lane with
  |               `bazelisk run //scripts:search-check` (an empty answer is not
  |               an answered one, and the probe names each engine the instance
  |               parked along with the reason its backend gave).
  |
  +-- :8182 ----> Infisical secrets manager (UI + API on one port; `INFISICAL_ENABLED`
  |               gates the whole bundle, and off is the shipped state). Published for the
  |               same reason as :8181 - a workspace reaches the host through its gateway.
  |               Compose itself never dials it: `bazelisk run //scripts:infisical -- pull`
  |               writes `.env`, and compose reads that file as it always has.
  |
  +-- :8183 ----> NoteDiscovery (markdown notes, no database: its files are the
  |               notediscovery-data volume on /app/data). Auth is off upstream, so the
  |               stack ships it on with the NOTEDISCOVERY_PASSWORD /
  |               NOTEDISCOVERY_SECRET_KEY change-me placeholders - replace both before
  |               the name is public. Always on, no Compose profile gates it, and
  |               `GET /health` is what its badge probes.
  |
  +-- :8184 ----> Anchor (the first account created becomes admin, and signup is locked
  |               to review as shipped: `USER_SIGNUP` is the knob; `USER_SIGNUP=enabled`
  |               opens it). Its whole state is the anchor-data volume on /data - an
  |               embedded Postgres 18, the uploads and `.jwt_secret`. Always on, no
  |               Compose profile gates it, and `GET /api/health` is its probe. The sync
  |               stream is SSE on /api/sync/events, so that one vhost carries buffering
  |               off and a 300s read timeout.
  |
  +-- :8185 ----> drawio (the diagram editor). It serves plain HTTP on 8080 and self-signed
  |               HTTPS on 8443; only the plain face is published, Traefik and the router
  |               owning TLS as they do for Coder on :3000. The instance stores no
  |               diagrams, so it carries no volume, and it has no login of its own - the
  |               public face sits behind the router edge. Health is the image's own
  |               HEALTHCHECK on `/`.
  |
  +-- :3005 ----> Grafana (the read path for metrics, logs and traces; one login from
  |               GRAFANA_ADMIN_USER / GRAFANA_ADMIN_PASSWORD). The only observability
  |               name that is published
  |
  +-- :9090 ----> Prometheus (scrapes the apps' /metrics and remote_writes every sample
  |               to Mimir; bound to 127.0.0.1 like :2112, so the graph UI there needs
  |               a shell on the stack host)
  |
  +-- (no host port) the rest of the observability bundle - Mimir :8080 (long-term
  |               metrics), Loki :3100 (logs), Tempo :3200 query and :4317 OTLP,
  |               Alloy :12345 (tails the host's Docker json-file logs), plus the four
  |               exporters that feed them - node_exporter, cAdvisor, blackbox_exporter
  |               and Alertmanager, every one published on 127.0.0.1 only. All ten sit
  |               behind profiles: ["observability"] and OBSERVABILITY_ENABLED
  |               (default true), so the flag is what adds or drops the whole group
  |
  +-- :3000 ----> Kasm install wizard (first boot only)
  +-- :4443 ----> Kasm Workspaces UI (privileged DinD desktop streaming)
```

### Key properties

1. **Ollama is never published to the host.** It listens on 11434 inside the compose
   network. LiteLLM is the default gateway to the models and sits behind a master key;
   the three opt-in doors - Switchyard, the Switchyard API and PAIR - sit beside it,
   off as shipped ([The selectable front doors](#the-selectable-front-doors)).
2. **Workspaces reach models through the host** on `host.docker.internal:4000`
   (host-gateway), and their agents dial the plain listener on
   `host.docker.internal:3002`. `CODER_ACCESS_URL` is the LAN IP by default, or the
   public coder name in public mode; those two doors stay on the box either way.
3. **The control-plane chat agent dials `http://litellm:4000/v1`** from the server
   side over the compose network, with the same master key.
4. **Kasm owns :3000 and :4443**, so the Coder UI lives on :3001.
5. **The dashboard publishes no port of its own.** Homepage serves plain HTTP and
   cannot load a certificate, so the nginx sidecar owns :80 and :443 and proxies to it
   over the compose network.
6. **Public subdomains are opt-in and additive.** The LAN shape above is the default
   and stays intact when the public names are on - all ten, `grafana-*` among them.
   `scripts/lib/domain.sh` composes the `grafana-*` name whatever the bundle's flag
   says, so a stack started with `OBSERVABILITY_ENABLED=false` still has the vhost and
   nothing behind it.
7. **Hermes publishes `:9120` with HTTP basic auth.** The public `hermes-*` name is
   the supported opt-in in that same list: Authelia in front, basic auth still on
   (LAN `:9120` and a matching Host on `:8080` never see Authelia), and the docker
   socket still root-equivalent. Traefik aims at `:8080`, not at `:9120`.
8. **The observability bundle is one profile, not ten switches.**

   - The flag it reads is `OBSERVABILITY_ENABLED`, and one helper -
     `compose_observability_args` in `scripts/lib/common.sh` - turns it into
     `--profile observability` for all ten services; the host ports behind them are the
     `OBS_*_PORT` keys beside `PROMETHEUS_PORT` and `GRAFANA_PORT`.
   - Grafana is the only UI the bundle publishes beyond loopback and the only one with a
     public name; Mimir, Loki, Tempo and Alloy publish no port at all, and Prometheus,
     the three exporters and Alertmanager keep the loopback rule the Coder `:2112`
     metrics port follows - Alertmanager included, because that UI can silence a firing
     alert, and nothing is paged while `ALERTMANAGER_WEBHOOK_URL` is empty.
   - The Sparks' own two exporters are a second opt-in (`SPARK_MONITOR_ENABLED`, off as
     shipped) that compose does not install: `bazelisk run //scripts:spark-monitor -- --apply`
     does. Full pages: [docs/observability.md](docs/observability.md) and
     [docs/operate/monitoring.md](docs/operate/monitoring.md).

## Ports

Default numbers, plus the shifted set a dev stack uses when `dev-stack.env` exists. A
port binds once, so two stacks on one box need two sets.

| Host | Dev | Service | Env key | Notes |
|---:|---:|---|---|---|
| 80 / 443 | 10080 / 10443 | Homepage | `HOMEPAGE_HTTP_PORT` / `HOMEPAGE_HTTPS_PORT` | dashboard; 80 redirects to HTTPS |
| 8080 | 18080 | Router | `STACK_PROXY_HTTP_PORT` | plain-HTTP Host router for the public subdomains; runs in both modes, Traefik is its only real client |
| 3001 | 13001 | Coder | `CODER_HTTP_PORT` | web UI + control plane over TLS |
| 3002 | 13002 | Coder | `CODER_AGENT_TUNNEL_PORT` | second path to Coder's plain listener, for workspace agents via `host.docker.internal` |
| 2112 | 12112 | Coder | `CODER_METRICS_PORT` | Prometheus `/metrics`, bound to 127.0.0.1; point a scraper at it from the stack host |
| 3000 | 13000 | Kasm | `KASM_WIZARD_PORT` | first-boot install wizard |
| 4443 | 14443 | Kasm | `KASM_UI_PORT` | workspaces UI after install |
| 4000 | 14000 | LiteLLM | `LITELLM_PORT` | the OpenAI-compatible proxy; the default front door |
| 4001 | 14001 | Switchyard | `SWITCHYARD_PORT` | the NVIDIA NeMo door beside LiteLLM; nothing listens until `SWITCHYARD_ENABLED=true` selects the `switchyard` profile |
| 4002 | 14002 | Switchyard API | `SWITCHYARD_API_PORT` | scores each chat request against the decision classifier and routes it to the winning alias; nothing listens until `SWITCHYARD_API_ENABLED=true` selects the `switchyard-api` profile |
| 1234 | 11234 | PAIR | `PAIR_PORT` | the Personal AI Router broker; rides the host network, so its listen port is the host port; nothing listens until `PAIR_ENABLED=true` selects the `pair` profile |
| -- | -- | Decision box | `DECISION_HOST` / `DECISION_PORT` (default `8889`) | the Nemotron 3.5 Decision classifier, off-stack, reached through the LiteLLM pass-through paths `/v1/decisions` and `/v1/systemone`, not a direct host port of this stack |
| 9120 | 19120 | Hermes | `HERMES_WEBAPP_PORT` | host-assistant Webapp, Chat tab + approvals; LAN listener with HTTP basic auth; the public name is opt-in and reaches it through the router on 8080 |
| 8181 | 18181 | SearXNG | `STACK_SEARCH_PORT` | metasearch, published because a workspace reaches the host through its gateway; `push-template.sh` reads this key and pushes `--var searxng_url=http://host.docker.internal:<that port>`, so a remapped port reaches each new workspace's config |
| 8182 | 18182 | Infisical | `INFISICAL_PORT` | secrets UI and API on one port; a whole Compose profile, so nothing listens until `INFISICAL_ENABLED=true`; published for the same host-gateway reason as 8181, and not a Prometheus target |
| 8183 | 18183 | NoteDiscovery | `NOTEDISCOVERY_PORT` | markdown notes, no database - its files are the `notediscovery-data` volume on `/app/data`; auth is off upstream, so it ships with the `NOTEDISCOVERY_PASSWORD` / `NOTEDISCOVERY_SECRET_KEY` change-me placeholders; replace both before the name is public; always on |
| 8184 | 18184 | Anchor | `ANCHOR_PORT` | the first account becomes admin and signup is locked to review as shipped (`USER_SIGNUP` is the knob; `USER_SIGNUP=enabled` opens it); one `anchor-data` volume on `/data` carries the embedded Postgres 18, the uploads and `.jwt_secret`; always on |
| 8185 | 18185 | drawio | `DRAWIO_PORT` | diagram editor; publishes the plain HTTP face on 8080 only, the self-signed 8443 listener left to Traefik and the router as for Coder on :3000; stores no diagrams, so it carries no volume, and has no login of its own |
| 3005 | 13005 | Grafana | `GRAFANA_PORT` | the observability read path - metrics, logs and traces behind one login (`GRAFANA_ADMIN_USER` / `GRAFANA_ADMIN_PASSWORD`); the only bundle UI that is published |
| 9090 | 19090 | Prometheus | `PROMETHEUS_PORT` | scrape and `remote_write`, bound to 127.0.0.1, so the graph UI needs a shell on the stack host |
| 9093 | 19093 | Alertmanager | `OBS_ALERTMANAGER_PORT` | grouping, silences and the notification route; bound to 127.0.0.1, because that UI can silence a firing alert, and nothing leaves the box while `ALERTMANAGER_WEBHOOK_URL` is empty |
| 9101 / 9290 / 9115 | 19101 / 19290 / 19115 | Stack exporters | `OBS_NODE_EXPORTER_PORT` / `OBS_CADVISOR_PORT` / `OBS_BLACKBOX_PORT` | node_exporter, cAdvisor and blackbox_exporter; all three bound to 127.0.0.1 and scraped by the Prometheus above |
| - | - | Mimir | `8080` on the compose network only | long-term metrics, queried through Grafana |
| - | - | Loki | `3100` on the compose network only | logs, queried through Grafana |
| - | - | Tempo | `3200` (query) and `4317` (OTLP/gRPC) on the compose network only | traces |
| - | - | Alloy | `12345` on the compose network only | the collector's own UI |
| - | - | Homepage app | `3000` on the compose network only | reached through the proxy |
| - | - | Infisical Postgres | `5432` on the compose network only | the vault's own database; Infisical supports no other |
| - | - | Infisical Redis | `6379` on the compose network only | the vault's job queue and locks, which is why it needs the `noeviction` policy |
| - | - | Ollama | `11434` on the compose network only | deliberately not published |

Change a port in `.env` for the stable stack and in `dev-stack.env` for the dev one. A
dev stack still carrying the stable numbers cannot start beside it, and `.env` does not
reach the dev stack when `dev-stack.env` exists.

The Grafana, Prometheus, Alertmanager and exporter rows bind only while
`OBSERVABILITY_ENABLED` selects the `observability` profile, and the Infisical row only
while `INFISICAL_ENABLED` selects the `secrets` one - that profile is off as shipped, so
`8182` answers nothing until a box opts in. The Switchyard, Switchyard API and PAIR rows
bind only while `SWITCHYARD_ENABLED`, `SWITCHYARD_API_ENABLED` and `PAIR_ENABLED` select
the `switchyard`, `switchyard-api` and `pair` profiles - all three off as shipped, like
Infisical; the default front door stays LiteLLM on `4000`.

## Spin up the stack

### What names a stack

- The Compose **project name** namespaces one stack's volumes and networks, and the
  **env file** supplies its host ports.
- `//scripts:dev-stack` and `//scripts:prod-stack` name the project on every call and
  carry the compose file with it, so neither can land on the wrong stack by guessing the
  folder it was called from. `dev-stack` also picks the env file that belongs to the dev
  project; `prod-stack` passes none unless `-e` names one.
- The name each assumes is a sandbox: `evo-t1-dev` for `dev-stack`, `evo-t1-prod` for
  `prod-stack`. A stack brought up by hand sits under `evo-t1-coder-stack`, the checkout
  folder's name, so `--project-name` has to name that folder to address it.

### First boot

1. Clone the repo and change into it.

   ```sh
   git clone https://github.com/toxicoder/evo-t1-coder-stack.git ~/evo-t1-coder-stack
   ```

   ```sh
   cd ~/evo-t1-coder-stack
   ```

2. Create the env file - the one file holding real secrets - and lock it down. It
   stays mode 600 and never gets committed.

   ```sh
   cp .env.sample .env
   ```

   ```sh
   chmod 600 .env
   ```

3. Bootstrap the host: Bazelisk plus the lint toolchain. One-time, and the only step
   that runs straight from a shell.

   ```sh
   bash scripts/setup-host.sh
   ```

4. Check the box - read-only: missing tools, placeholder secrets, certs, images.

   ```sh
   bazelisk run //scripts:bootstrap -- --check
   ```

5. Prepare the box: rotate secrets, set `CODER_ACCESS_URL`, issue the self-signed
   certs, build `evo-t1-dev:latest`, pull `docker:29.10.2-dind`.

   ```sh
   bazelisk run //scripts:bootstrap
   ```

6. Start the **stable** (production) stack. `prod-stack` addresses it by default, as the
   compose project `evo-t1-prod`, on the default ports and with the `.env` beside the
   compose file read by compose itself.

   Postgres only honours `CODER_PG_PASSWORD` on
   first volume init; the db wrapper re-applies it on every start, so a later secret
   rotation does not leave Coder crash-looping on `password authentication failed`.

   ```sh
   bazelisk run //scripts:prod-stack -- up
   ```

   A stable stack you brought up by hand runs under the checkout folder's name instead.
   The project name travels, so this names it from any directory:

   ```sh
   bazelisk run //scripts:prod-stack -- up --project-name evo-t1-coder-stack
   ```

   Start the **dev** stack instead, or beside it - on ports shifted by 10000:

   ```sh
   bazelisk run //scripts:dev-stack -- up
   ```

7. Pull the models named by `OLLAMA_MODELS` in `.env` (a big download).

   ```sh
   bazelisk run //scripts:pull-models
   ```

### Notes on those commands

- **A Bazel target ships the files its script reads by path.** Running a script by path
  from a foreign working directory would not find them, which is why `dev-stack` always
  passes both `-f` and `-p`.
- **`bootstrap` is idempotent.** Re-run it after changing `docker-compose.yml`,
  `litellm/config.yaml`, `searxng/settings.yml` or `proxy/*.conf`, then start the stack
  again.
- Its expensive steps (golden image build, DinD pull, template push, Agents wiring) are
  **non-fatal when they cannot run yet** - a fresh clone has no Coder account, so the
  push and the wiring skip themselves and say why.
- Each has an off switch that `bootstrap` reads from the process environment, never
  from `.env`: `SKIP_DEV_IMAGE_BUILD=1`, `SKIP_TEMPLATE_PUSH=1`, `SKIP_CODER_AGENTS=1`,
  `SKIP_SPARKS=1`.

### Then, once Coder answers

1. **Register the first account** - that account becomes the site admin. Browsers only
   expose `crypto.randomUUID()` in a secure context, and plain `http://` on a LAN IP
   breaks pages like the template builder, hence HTTPS on :3001.

   ```sh
   coder login https://<host>:3001 \
     --first-user-email you@example.com \
     --first-user-username you \
     --first-user-password 'a-long-passphrase' \
     --first-user-trial=false
   ```

   Target the address the server itself answers on: `https://<host>:3001` on the LAN,
   or `http://127.0.0.1:3000` inside the coder container.

   Point it at a public subdomain in public mode and it fails before it can prompt -
   Authelia answers the CLI's unauthenticated first-user probe with its HTML sign-in
   page, which the CLI reports as
   `unexpected non-JSON response "text/html; charset=utf-8"`.

   `POST /api/v2/users/first` and `coder server create-admin-user` behave the same way.

2. **Push the workspace templates** - both, `workspace` first and `devcontainer` last.
   Name one to retry just that one. No `coder login` and no host coder CLI involved.

   ```sh
   bazelisk run //scripts:push-template
   ```

3. **Wire the control-plane chat agent.** `prod-stack` / `dev-stack` `up` already start
   this with `--wait` after compose is up, so registering the first account is enough.
   The seeder writes:

   - the `litellm` AI provider
   - the `agent` default plus the `agent-low` / `agent-medium` / `agent-xhigh` thinking
     aliases
   - the `agent-swarm` fleet lane, the `agent-turbo` and `deep-chat` turbo-box aliases,
     and the `bench` / `bench-1` / `bench-2` bench aliases
   - the `chat` fallback
   - the subagent lane pins
   - the system-prompt addendum

   No extra Coder UI setup. Re-run `--apply` if you skipped that, or print the plan
   first:

   ```sh
   bazelisk run //scripts:coder-agents -- --dry-run
   ```

   ```sh
   bazelisk run //scripts:coder-agents -- --apply
   ```

4. **Create a workspace.** The sample `REPO_URL` prefills this stack's own repo, so
   **VS Code Web** opens `~/workspace/evo-t1-coder-stack`. A different git URL still
   works from the create form, or:

   ```sh
   bazelisk run //scripts:new-workspace -- https://github.com/org/repo.git
   ```

5. **Kasm:** run the install wizard once at `https://<host>:3000`, then use
   `https://<host>:4443` for the UI. Both ports serve TLS with the self-signed
   certificate Kasm's installer generates, so expect the same one-time browser warning
   the dashboard gives - plain `http://` reaches neither port.

6. **Dashboard:** `https://<host>/`, signed in with the `HOMEPAGE_AUTH_PASSWORD` that
   `bootstrap` printed.

## Two stacks on one box

The dev copy exists so a stack change gets tried out while the stable one keeps serving
you: a bad compose file, model alias or template change costs you a sandbox instead of
your working stack, and you keep a stack that still answers while you fix it.

They are separate Compose **projects**, so each gets its own volumes and networks, and
they sit on different host ports so both can bind at once.

| | stable (production) | dev (testing) |
|---|---|---|
| Compose project | `evo-t1-prod` (`prod-stack`'s default), or `evo-t1-coder-stack`, the checkout folder's name, for a stack brought up by hand | `evo-t1-dev` |
| Stack runner (default project) | `prod-stack` (`evo-t1-prod`) | `dev-stack` (`evo-t1-dev`) |
| Env file (host ports) | `.env`, which compose reads when `--env-file` names none | `dev-stack.env` |
| Volume prefix | `evo-t1-prod_`, or `evo-t1-coder-stack_` for a hand-raised stack | `evo-t1-dev_` |

`evo-t1-prod` and `evo-t1-coder-stack` are two projects, not two spellings of one:
`prod-stack` addresses the first unless `-p` names another.

### Bring either one up

The stable stack, from anywhere, because the project name travels. `prod-stack` names the
stable project for you - `evo-t1-prod` by default, and `-p` (or `PROD_PROJECT` on the
`make` shim) names another:

```sh
bazelisk run //scripts:prod-stack -- up
```

A stable stack you brought up by hand lives under the checkout folder's name, so name
that folder; `prod-stack` does not guess it, and `dev-stack` takes the same flag:

```sh
bazelisk run //scripts:prod-stack -- up --project-name evo-t1-coder-stack
```

The dev stack - the dev project, on ports shifted by 10000:

```sh
bazelisk run //scripts:dev-stack -- up
```

Stop either one and keep its volumes:

```sh
bazelisk run //scripts:prod-stack -- down
```

```sh
bazelisk run //scripts:dev-stack -- down
```

Check what is actually running before you destroy anything. Each runner reports its own
project, so ask both:

```sh
bazelisk run //scripts:prod-stack -- status
```

```sh
bazelisk run //scripts:dev-stack -- status
```

### Give the dev stack its own ports

It needs them to coexist with a running stable stack. Copy `.env`, keeping the secrets
and the LAN host, and move every published port by 10000:

```sh
awk -F= '{ if ($1 ~ /^[A-Z0-9_]*PORT$/ && $2 ~ /^[0-9]+$/) print $1 "=" $2 + 10000; else print }' .env > dev-stack.env
```

That maps 3001 to 13001, 443 to 10443, 80 to 10080, 2112 to 12112, 9120 to 19120, and
the two observability ports to 13005 and 19090.

### Rules that keep them apart

1. `docker-compose.yml` declares no top-level `name:` key, so the project name never
   comes from the file: pass `--project-name`, or run compose from the checkout root
   and let compose derive the name from that folder.
2. A hand-written `docker compose` call takes the name from its own folder, so away
   from the checkout root it needs `-f <path>/docker-compose.yml` and the name.
   `dev-stack` and `prod-stack` always pass both (`-p` and `-f`).
3. The env file comes with the project name: a run naming the dev project reads
   `dev-stack.env` when that file exists, and any other project gets no `--env-file`
   at all, so dev port numbers stay out of a run aimed at another stack. `prod-stack`
   names no env file unless `-e` says so, which leaves the stable stack on the `.env`
   beside the compose file.
4. **One port, one stack.** A dev run on the stable stack's ports cannot bind them
   twice, and a `dev-stack.env` still carrying the stable numbers isolates nothing.
5. `reset` and `down --volumes` destroy data, and naming the stable project there
   destroys the volumes your workspaces live in. `reset` asks for `--yes` first:

   ```sh
   bazelisk run //scripts:dev-stack -- reset --yes
   ```

6. **Scripts that run something inside a container pick the oldest match.**
   `pull-models`, `push-template`, `coder-agents` and `dashboard-password` look their
   service up by label across the whole daemon and use the oldest running container -
   the stable stack's, as long as it came up first.

   None of the four takes a project flag, so stop the stable stack first when a check has
   to run against the dev stack. `storage-clean` is the exception: its `--project-name`
   defaults to `evo-t1-dev`.

## Develop

Test a stack-affecting change on the dev stack before it becomes a pull request, then
hand its volumes back with `reset --yes`.

The merge-gate runtime is the golden image in `images/dev/`. Open this checkout in the
[contributor dev container](docs/contribute/devcontainer.md), or run
`bazelisk run //scripts:test-in-image --` from a host that is not that container.
Native Darwin `bazelisk test` is a convenience path.

### The gates

```sh
bazelisk test //:test-fast
```

```sh
bazelisk test //:lint --test_tag_filters=manual
```

```sh
bazelisk run //:validate
```

```sh
bazelisk test //:test-all
```

```sh
bazelisk run //scripts:install-hooks
```

```sh
bazelisk run //:fix
```

- `//:test-fast` is hermetic Bats plus two gates: every function under `scripts/` is
  named by a test, and every function has a `# @function` docstring. It builds no
  image and starts no Compose stack.
- `//:test-all` is the full gate a pull request is reviewed against: `//:test-fast`,
  `//:lint`, the npm-backed docs-site gates, and the measured coverage targets
  (`//tests:shell_coverage`, `//tests:py_coverage`, `//docs-site:unit_coverage`).
  `//:test-fast` only proves a function is *named* by a test; `//tests:shell_coverage`
  runs the suite against an instrumented mirror and proves it is *called*.
- `//tests:owned_files_audit` asks the graph who owns every file `git ls-files`
  reports: each one is a target's source or data, Bazel's own control plane, or listed
  in `unowned-files.txt` with a reason.

  - A committed file no target can open is invisible to `//:test-fast` and `//:lint` and
    fails nothing else, which is why pre-push and CI run this too.
  - It is a `bazel run` rather than a member of `//:test-fast` because it asks
    `bazelisk query`, and a test action holds the server that query needs.
  - The deliberate exceptions live in `unowned-files.txt`; a file a target could own
    belongs in a filegroup instead.
- `//scripts:install-hooks` points this checkout's `core.hooksPath` at `.githooks`,
  after which `.githooks/pre-commit` runs the hermetic gate on every commit and
  `.githooks/pre-push` runs `//:test-all` before anything is pushed. CI runs the
  same set again. `//scripts:pre-commit` is the same gate to invoke by hand.
- `//:fix` reformats with shfmt; `//:lint` and `//:validate` also run shellcheck,
  buildifier, and the compose / YAML / terraform checks.
- Conventions: [docs/project-conventions.md](docs/project-conventions.md). Bazel
  itself: [docs/contribute/building-with-bazel.md](docs/contribute/building-with-bazel.md)
  and [docs/contribute/test-with-bazel.md](docs/contribute/test-with-bazel.md).

### The `make` shims

They delegate to the same targets (`test`, `lint`, `fix`, `validate`,
`stack-up`/`stack-down`/`stack-status`/`stack-logs`/`stack-reset` and the five
`prod-stack-*` twins).

The `stack-*` shims pass `PROJECT` (default `evo-t1-dev`, the dev stack) and the
`prod-stack-*` shims pass `PROD_PROJECT` (default `evo-t1-prod`, the stable stack, on
default ports) as `--project-name`, so either family can be repointed at another
project:

```sh
make stack-up PROJECT=evo-t1-coder-stack
make prod-stack-up PROD_PROJECT=evo-t1-coder-stack
```

Bazelisk is still the ingress and the shim only saves typing the flag - the same call
is `bazelisk run //scripts:prod-stack -- up --project-name evo-t1-coder-stack`.

### Branching

`main` is the only long-lived branch and it stays green and deployable: every machine
is built from `main`, so a merge to `main` is by definition deployable to a stack host.

Feature work happens on short-lived `feat/`, `fix/`, `refactor/` and friends cut from
the tip of `main`, integrate by pull request into `main`, and are deleted on merge.

Rules, the branch protection behind them, and the commit prefixes are in
[CONTRIBUTING.md](CONTRIBUTING.md) and [docs/branching.md](docs/branching.md).

## After a git pull

From a **host** shell, in the checkout, one command pulls and deploys:

```sh
bazelisk run //scripts:update-stack
```

### What the run does

It runs the whole sequence in the order that makes each step land:

1. fast-forwards the checkout
2. re-enters the updated tree
3. runs the host repair
4. reconciles the env files
5. converges the compose project
6. applies the changed bind-mounted payloads: recreates the services whose
   `proxy/` conf changed, restarts every other changed payload's services
7. pushes the Coder templates
8. reseeds the running workspaces
9. prints the stack status

It stops the project first when the pull touched `docker-compose.yml` or an env file,
because `up -d` leaves a service deleted from the compose file running.

The payload step is the part no other tool here does: editing `litellm/config.yaml`
or `homepage/config/services.yaml` changes the file behind an unchanged bind mount, so
`up -d` reports success and keeps the old process. A `proxy/` conf is a harder case:
compose mounts `./proxy/${STACK_ROUTER_CONF:-router.conf}` as one read-only file, and
the renderer replaces it with `mv -f`, which swaps the inode, so the running container
stays on the old conf until its service is recreated. That is why a `proxy/` path
recreates instead of restarting, and why the run re-renders `proxy/router.gen.conf`
from `proxy/router.conf.template` first when `STACK_ROUTER_CONF` names
`router.gen.conf` - on a `proxy/` path or when the mounted conf has drifted in
structure from the template's render, with public names compared aside, so a conf
that went stale heals on the next deploy.

### Useful flags

- `--dry-run` prints the plan and changes nothing
- `--stack dev` drives the dev project
- `--restart` forces a stop even for a docs-only pull
- `--pull-images` also runs `compose pull` (what advances the services pinned to a
  mutable `:latest` tag)
- `--branch <name>` deploys another branch
- `--skip-pull`, `--skip-repair`, `--skip-configs`, `--skip-templates`,
  `--skip-workspaces` drop single steps

`--litellm-url` names a remapped `LITELLM_PORT` for the reseed, the way
`refresh-configs` does.

### What it refuses

It refuses rather than guesses: a tree with uncommitted changes, a detached HEAD,
and a branch that cannot fast-forward all stop the run before anything reaches the
network (`--allow-dirty` is the way past the first). It never destroys a volume,
never reaches `reset`, and never passes `--force` to a reseed.

### The steps it replaces

The steps it replaces, if you want to run them one at a time:

```sh
git pull
bash scripts/setup-host.sh --repair
bazelisk run //scripts:update-configs -- all
bazelisk run //scripts:prod-stack -- up
```

### The host repair

`--repair` is the recovery Bazel cannot do itself.

Leftover Docker bind-mounts in `bazel-out/.../prod-stack.runfiles` (a directory sitting
where `homepage/assets/icons/evo-t1.svg` belongs, or a root-owned copy) make the next
`bazelisk run //scripts:prod-stack` die with `FileAccessException ... Permission
denied` before the stack script starts.

On Linux it also installs public DNS (`1.1.1.1` / `8.8.8.8`) beside Tailscale MagicDNS
so `git pull` still resolves `github.com`. `make prod-stack-up` runs `--repair` first.
`--check` lists leftovers and whether `github.com` resolves, and writes nothing.

### The env files

`update-configs env` on a TTY keeps every value you already set, reuses a sibling
env file (`.env` filling `dev-stack.env`) for a new key, and walks you through new
keys, placeholders (`change-me...`, `NOTSET`, `YOUR_LAN_IP`) and empty values.
`--dry-run` is the report-only shape.

`workspace` re-materialises the stack-owned copies inside running workspaces; a file you
hand-edit is left alone. Run `workspace` from a **host** shell - inside a workspace the
`docker` CLI only reaches that workspace's own DinD sidecar, which is why `status` there
prints which daemon it asked.

### When github.com will not resolve

If `git pull` itself fails with `Could not resolve host: github.com`, Docker or
Kasm has made Tailscale MagicDNS (`100.100.100.100`) unreachable and it was the
only nameserver.

Run the copy-paste under [troubleshooting.md](docs/troubleshooting.md)
(`Could not resolve host: github.com`) on the current checkout, then `git pull`.

After that, `bash scripts/setup-host.sh --repair`
is the durable path (Linux: resolved drop-in plus `tailscale set --accept-dns=false`,
MagicDNS kept for `ts.net`).

### A dev stack on a remapped LiteLLM port

A dev stack that remapped `LITELLM_PORT` away from 4000 needs that address named
too: `bazelisk run //scripts:refresh-configs -- --litellm-url http://host.docker.internal:<PORT>/v1`
re-renders `settings.json` against that stack's own LiteLLM port, where the default
`http://host.docker.internal:4000/v1` names the stable stack's.

[config-updates.md](docs/config-updates.md) has both passes, the flags, and what the
tool refuses to do. [troubleshooting.md](docs/troubleshooting.md) quotes both error
strings.

## Public subdomains (optional)

The default shape is LAN-only. Set the naming parts in `.env` (`STACK_DOMAIN_BASE`,
`STACK_SUBDOMAIN_SUFFIX`, `STACK_ENV_LABEL`, the per-service `STACK_*_NAME` keys) and
`STACK_PUBLIC_HOSTS=auto`, and `bazelisk run //scripts:bootstrap` composes the ten
public names from them and serves the same ten services over real TLS.

Grafana and Infisical are the only two behind a Compose profile:
`scripts/lib/domain.sh` reads no flag, so each name composes with
`OBSERVABILITY_ENABLED=false` and `INFISICAL_ENABLED=false` too and the router answers
that Host with no container behind it.

A comma-separated list in `STACK_PUBLIC_HOSTS` is still the way to pin a name by hand;
empty stays LAN-only. Full detail, including what `bootstrap` rewrites and how to check
the Traefik side, is in [docs/public-access.md](docs/public-access.md).

### The composed names

With `STACK_DOMAIN_BASE=example.com` and `STACK_SUBDOMAIN_SUFFIX=mybox`, `auto` composes:

| Name | Upstream |
|---|---|
| `mybox.example.com` | `homepage:3000` |
| `coder-mybox.example.com` | `coder:3000` - plain listener |
| `coder-dev-mybox.example.com` | `coder:3000` - the dev stack's own name |
| `kasm-mybox.example.com` | `https://kasm:4443` (TLS verify off) |
| `litellm-mybox.example.com` | `litellm:4000` |
| `hermes-mybox.example.com` | `hermes:9120` |
| `grafana-mybox.example.com` | `grafana:3000` - the observability bundle's only name |
| `infisical-mybox.example.com` | `infisical:8080` - the secrets bundle's only name |

The dev row is what `bazelisk run //scripts:dev-stack -- up` composes: it applies
`STACK_ENV_LABEL=dev` for the `evo-t1-dev` project only, and only when neither the shell
nor the env file already sets a label. A label goes on every name, so that stack's
dashboard is `dev-mybox.example.com` as well.

`bazelisk run
//scripts:prod-stack -- up` never invents one.

The rules that make those names work, and what to check when one of them misbehaves,
are on [docs/public-access.md](docs/public-access.md):

- the one-label-under-the-zone shape a wildcard certificate allows
- the `bootstrap` run that composes the names and rewrites the card URLs
- the recreate that applies it
- the plain-HTTP hop to the `router` sidecar on `:8080` (every name, including Hermes -
  not `:9120`)
- why the interactive names 302 to Authelia while workspace agents never reach it and
  LiteLLM stays an API bypass

The other machine needs one file: the paste-ready Traefik config - ten routers, TLS
on all of them, `passHostHeader: true`, Authelia on every name except LiteLLM, and
the long-lived timeouts - is
[docs/public-access.md#traefik-configuration](docs/public-access.md#traefik-configuration).

## LiteLLM model aliases

Workspaces and desktops talk to one base URL by default -
`http://host.docker.internal:4000/v1` with `LITELLM_MASTER_KEY` - and pick a model
alias; the opt-in doors in [The selectable front doors](#the-selectable-front-doors)
are the exception, picked per workspace by the `model_front_door` create-form parameter.

The internals (pinning TTLs, `least-busy`, the `agent` -> `coder` fallback, the
measured 30-request burst, the **Agent backend** card) are in
[docs/litellm-routing.md](docs/litellm-routing.md).

### The selectable front doors

LiteLLM on `:4000` stays the default front door and is unchanged: a workspace that
opts into nothing keeps talking to `http://host.docker.internal:4000/v1` as it always
has. Three more OpenAI-compatible doors ship beside it, and each is opt-in - one flag
mapped 1:1 to one Compose profile, all three off as shipped:

- **Switchyard** - `SWITCHYARD_ENABLED` selects the `switchyard` profile; host port
  4001 (`SWITCHYARD_PORT`). The NVIDIA NeMo front door: the same two models this
  stack already routes, wrapped in the upstream plugin instead of the least-busy
  picker. The door serves one public group under the name `switchyard` and
  rewrites the model to the candidate its profile picks, so pair it with the
  `switchyard` model choice on the create form. Health: `/health/readiness` on
  container port 4000.
- **Switchyard API** - `SWITCHYARD_API_ENABLED` selects the `switchyard-api` profile;
  host port 4002 (`SWITCHYARD_API_PORT`). The API-shaped option: a thin front door
  that scores each chat request's candidates with the decision classifier and routes
  the call to the winning alias. Health: `/health` on container port 4002.
- **PAIR** - `PAIR_ENABLED` selects the `pair` profile; host port 1234 (`PAIR_PORT`).
  The Personal AI Router: a local-inference router that decides between its own
  in-process engine and the upstream deployment per request. It refuses plaintext
  proxy connections from anything but loopback, so it rides the host network - its
  listen port is the host port and compose carries no publish line for it.

The decision box is off-stack: it runs at `DECISION_HOST:DECISION_PORT` (default
`8889`), and the LiteLLM front door reaches it through the `/v1/decisions` and
`/v1/systemone` pass-through paths - not by a direct host port of this stack.

Which door a workspace rides is the `model_front_door` create-form parameter, default
`litellm`: a flag is what makes a door exist on the box, and the parameter is what
picks it per workspace.

| Alias | Model | Backend | Tool calls |
|---|---|---|---|
| `agent` | `qwen4-35b-a3b-nvfp4` | the Spark boxes (TensorFold); thinking `xhigh` by default, a request can pick `low` / `medium` / `high` / `xhigh` | yes (measured) |
| `agent-low` | `qwen4-35b-a3b-nvfp4` | the same Spark boxes, thinking baked to `low` | yes (same as `agent`) |
| `agent-medium` | `qwen4-35b-a3b-nvfp4` | the same Spark boxes, thinking baked to `medium` | yes (same as `agent`) |
| `agent-xhigh` | `qwen4-35b-a3b-nvfp4` | the same Spark boxes, thinking baked to `xhigh` | yes (same as `agent`) |
| `agent-swarm` | `qwen4-35b-a3b-nvfp4` | the same Spark boxes, `xhigh`, no session pin: every request lands on the least-busy healthy box; the default `grok_subagents_lane`, so the writer types fan out over every Spark box the fleet declares | yes (same as `agent`) |
| `agent-explore` | `qwen4-35b-a3b-nvfp4` | the same Spark boxes, `low`, no session pin either; the default `grok_explore_lane`; not a Coder Agents chat model | yes (same as `agent`) |
| `agent-review` | `qwen4-35b-a3b-nvfp4` | the same Spark boxes, `xhigh`, no session pin like `agent-explore`; the default `grok_review_lane`; not a Coder Agents chat model | yes (same as `agent`) |
| `agent-xhigh-fast` | `qwen4-35b-a3b-nvfp4` | `agent-xhigh` with the session pin kept; the conversation-summary call hops to `compaction-spark` | yes (same as `agent`) |
| `agent-swarm-fast` | `qwen4-35b-a3b-nvfp4` | `agent-swarm` with the pin lifted; the same summary hop | yes (same as `agent`) |
| `agent-swarm-high` | `qwen4-35b-a3b-nvfp4` | `agent-swarm` at `high` baked, no session pin: the child side of an orchestrator split, a writer fleet one level below the `agent-turbo` (`xhigh`) session; `grok_subagents_lane` names it and no default does, and its fallback hops to `agent`, which carries `xhigh` | yes (same as `agent`) |
| `agent-swarm-low` | `qwen4-35b-a3b-nvfp4` | the same lane at `low` baked, no session pin: the lookup-shaped child fleet, selected the same way and falling back to `agent-low`, the lane that bakes its level | yes (same as `agent`) |
| `agent-turbo` | `Qwen4-35B-A3B-NVFP4` | vLLM on the turbo box, `xhigh`; the box validates the requested id and answers only the served `/models/Qwen4-35B-A3B-NVFP4` verbatim (`github.com/toxicoder/proxmox-lxc-qwen-rtx5090`), and publishes a 262144-token window with 2 concurrent streams by default (`--max-num-seqs 2`), so one deep conversation and not a fan-out lane; the default `grok_default_model` session lane | yes (measured before this checkpoint swap) |
| `deep-chat` | `Qwen4-35B-A3B-NVFP4` | the same turbo box at `medium` baked, the dense conversational alias; registered as a Coder Agents chat model; the summary hops to `compaction-turbo` | yes (same box and weights as `agent-turbo`) |
| `coder` | `qwen2.5-coder:32b` | local IPEX-LLM Ollama (Arc 140T) | no (measured) |
| `coder-fast` | `qwen2.5-coder:14b` | local IPEX-LLM Ollama | no (measured) |
| `compaction-spark` | `qwen4-35b-a3b-nvfp4` | the Spark family's compaction target: three deployments at `low` baked, no session pin; not a client choice | none declared - the hop strips `tools` and `tool_choice` from the call it moves |
| `compaction-fast` | `qwen2.5-coder:14b` | local IPEX-LLM Ollama (Arc); the cross-family summary target of `EVO_T1_FAST_COMPACTION_TARGET`; not a client choice | no (measured on these weights, as on `coder-fast`) |
| `compaction-turbo` | `Qwen4-35B-A3B-NVFP4` | the turbo box with no baked thinking level; the turbo family's compaction target and the opt-in `EVO_T1_FAST_COMPACTION_TARGET` target | yes (measured before this checkpoint swap, as on `agent-turbo`) |
| `chat` | `qwen2.5:7b` | local IPEX-LLM Ollama | yes (measured) |
| `bench` | whichever GGUF the boxes have loaded | llama.cpp on the two EVO-X2 bench boxes; one GGUF per box at a time, each box ignores the requested model id, and a box may be down - `bazelisk run //scripts:bench -- status` says what is loaded and which box answers; measured 24.5 / 15.6 tok/s | yes (measured on both boxes) |
| `bench-1` | whichever GGUF its box has loaded | the first EVO-X2 bench box only; same one-GGUF-per-box, ignores-model-id and may-be-down caveats as `bench`; measured 24.5 tok/s | yes (measured) |
| `bench-2` | whichever GGUF its box has loaded | the second EVO-X2 bench box only; same one-GGUF-per-box, ignores-model-id and may-be-down caveats as `bench`; measured 15.6 tok/s | yes (measured) |

The box roster keys (`SPARK1_HOST` / `SPARK2_HOST` / `SPARK3_HOST`, `SPARK_HTTP_PORT`,
`TURBO_HOST`, `TURBO_PORT`, `EVOX2_1_HOST`, `EVOX2_2_HOST`, `EVOX2_PORT`), the
`*OPENAI_URL` / `*API_KEY` overrides, the compaction window arithmetic and every
measured figure are in [docs/litellm-routing.md](docs/litellm-routing.md), which owns
the full alias table.

### What the measured tool calls decide

One measured fact decides what you can actually run: the Qwen2.5-Coder weights do not
emit structured tool calls on this box's IPEX-LLM Ollama, so agent mode needs the Spark
`agent` lane or the small `chat` model.

The measurement, the TTL and `least-busy`
routing, the `agent` -> `coder` fallback, the burst that produced it, and the two
`docker compose restart litellm` commands (one per stack) are on
[docs/litellm-routing.md](docs/litellm-routing.md).

### The chat models Coder registers

`scripts/coder-agents.sh` registers
`agent` (default), the three thinking aliases, `agent-swarm`, `agent-turbo`,
`deep-chat`, the three bench aliases, and `chat` as the Coder Agents chat models, so an
alias edited here moves in the Agents dropdowns too. The Spark lane answers `low` /
`medium` / `high` / `xhigh` per request, and `high` has no baked alias in that roster:
the one group that bakes it is the fan-out `agent-swarm-high`, which no dropdown names.

### Fan-out sizing and the fast lanes

The fleet's fan-out is a seam, not numbers to remember. The lane pins
(`grok_subagents_lane` for the writers, `grok_explore_lane` for the read-only
mappers, `grok_review_lane` for the skeptics), the width pair
(`grok_subagent_max_concurrent` per session, `grok_swarm_width` as the fleet's own
ceiling) and the depth all live in the rendered profile, and
[docs/grok-build-and-agents.md](docs/grok-build-and-agents.md#the-fan-out-seam)
covers the seam, the three readings of the rendered pair, and the `/ez-micro-plan`
plan that fills the slots.

- `bazelisk run //scripts:subagent-check` reads one workspace's pins, width and
  depth against the fleet; `bazelisk run //scripts:subagent-check -- --all` sweeps
  every workspace container on the stack host.
- `--var grok_subagents_lane=agent` is the rollback that re-pins the writers to one
  box.
- Depth ships at 2 and only `reviewer`, `security-auditor`, `tester` and
  `documenter` name `spawn_subagent`, so a deeper wave is read-only work; every
  in-flight child holds one of the fleet's streams.

The four fast compaction lanes - `agent-xhigh-fast`, `agent-swarm-fast`,
`agent-turbo` and `deep-chat` - and their `EVO_T1_FAST_COMPACTION*` keys are owned
by [docs/litellm-routing.md](docs/litellm-routing.md#the-fast-compaction-lanes-agent-xhigh-fast-agent-swarm-fast-agent-turbo-and-deep-chat):
the summary hop, the family targets, the guard rails and the degradation chains.

## Coder workspace templates

Two templates live under `templates/`, and the push covers both: `workspace` (the plain
dev container, `templates/workspace/`) goes first and `devcontainer` (the DinD-backed
one, `templates/devcontainer/`) last - a dependent template pushes last so a partial
failure leaves the base template usable.

What each one puts inside a workspace, the
template variables and their defaults, and the create-form fields are in
[docs/coder-templates.md](docs/coder-templates.md).

### Push them

Both, in order:

```sh
bazelisk run //scripts:push-template
```

One of them, to retry just that one (an unknown name is an error that lists the known
names, so a typo cannot quietly do nothing):

```sh
bazelisk run //scripts:push-template -- devcontainer
```

Why the push runs inside the coder container against `http://127.0.0.1:3000`, how its
short-lived Postgres-minted credential is scoped and deleted, and how the source travels
as a tar on stdin:
[docs/coder-templates.md](docs/coder-templates.md#how-push-template-works).

### Also worth knowing

- `templates/common/` exists once and both templates consume it, staged beside each
  staged `main.tf` and read there with `file()` / `filebase64()`:

  - `GROK_BUILD_AGENTS.md` (the seed text the startup scripts inline)
  - `vscode-alt.svg` (the editor icon)
  - `notes-setup.sh` (the library behind each clone's private `notes.md`, which also
    leaves one background watcher per container copying those files to the owner's notes
    volume (`grok-notes-<owner-id>`, mounted at `~/.grok/notes`) between boots)

  The SVG stays small enough that the inlined data URL fits Coder v2.39's 256-character
  `workspace_apps.icon` column. A push missing any payload, or an SVG that would overflow
  that column, fails early by design. Every other `.tftpl` payload is copied per template
  - edit both twins.
- `bootstrap.sh` calls the same push, and skips with a one-line reason while the coder
  or db container is down or nobody has registered yet.
- A template whose push or verification failed is counted in the
  `N of M template(s) did not reach an active version` line and makes the run exit
  non-zero, while every other template still gets its push attempt.

## Workspaces, terminals and agents

Deep detail: [docs/grok-build-and-agents.md](docs/grok-build-and-agents.md) and
[docs/coder-templates.md](docs/coder-templates.md).

### Create a new repository from the scaffold

The repository template is a separate GitHub repository,
`https://github.com/toxicoder/ezrepo`: governance files, a pinned toolchain, three CI
workflows, a test dispatcher, an agent contract, and per-language lane overlays.

`bazelisk run //scripts:new-repo -- <name>` clones it, substitutes the `__PROJECT_*__`
tokens in contents and paths, overlays the lanes you asked for, creates the GitHub
repository, applies the settings the template asks for, and can queue a Coder task so
a workspace exists the moment you open it.

`--template-ref <ref>` pins a branch or tag; `--template-dir <dir>` renders a local tree
you already hold and fetches nothing.

Plan without touching GitHub:

```sh
bazelisk run //scripts:new-repo -- --dry-run demo-tool --lane shell
```

Deep detail: [docs/new-repo.md](docs/new-repo.md).

### Create a workspace from a git URL

`bazelisk run //scripts:new-workspace -- <git-url> [name]` picks the template by
shallow-cloning the repository on the host and looking for a dev container:
`.devcontainer/`, `.github/devcontainers/`, or a `devcontainer.json`/`.yml` anywhere in
the tree.

Found: `devcontainer`. Not found: `workspace`.

A tracked `.devcontainer/contributor-env` is a miss even when `devcontainer.json` sits
beside it, so a Coder workspace of *this* repo stays on `workspace` (the
`.devcontainer/` here is the laptop/CI contributor env). Probe failed: `workspace`, with
a warning.

Decision only, creates nothing:

```sh
bazelisk run //scripts:new-workspace -- --dry-run https://github.com/foo/bar.git
```

Create it:

```sh
bazelisk run //scripts:new-workspace -- https://github.com/foo/bar.git
```

Force the plain template:

```sh
bazelisk run //scripts:new-workspace -- --plain git@git.example.com:org/private.git
```

Clone siblings beside the primary repository:

```sh
bazelisk run //scripts:new-workspace -- --additional-repos "url1,url2" https://github.com/foo/bar.git
```

### Flags and credentials

- `--` ends Bazel's own flags, so a URL that begins with a dash still reaches the script.
- Other flags: `--devcontainer`, `--template <name>`, `--plain`, `--dind`,
  `--additional-repos <list>`, `--name <name>`; anything else is an unknown option. A
  workspace name can also follow the URL (Coder names start with a letter; the derived
  default is the repo leaf).
- The clone is a plain `git clone` from the host, so it consults the host's own git
  credentials: a private repository needs a grant covering it on the machine you run
  this from.
- The script always hands `coder create` a `--no-wait`, so the create returns while the
  build runs in the background - watch it with `coder ls` / `coder logs <name>`. It
  passes no `--stop-after`, so a script-made workspace gets no autostop deadline.
- It never mints, reads or stores a token - unlike `push-template.sh`, which mints its
  own because a template push has no other credential path.

### One repository per workspace

- That is the default: one URL, cloned into one folder, and that folder is what
  code-server, the Web Terminal button and the Grok Build session open on. Inside a dev
  container, code-server sees the same folder under its mount target,
  `/workspaces/<repo-name>`.
- `--additional-repos` is the opt-in escape hatch for the service-and-the-library-it-uses
  case. The extras clone **beside** the primary, into sibling folders, by the same
  clone-once rule: a folder that already holds a `.git` is left alone on later starts,
  never pulled on.
- An extra folder never becomes the folder the tools open on, and a private extra
  repository still has to be GRANTED to the connected GitHub account, or its clone is
  refused - like the primary one.

The list format, the two clone paths, and what `--dry-run` prints:
[docs/coder-templates.md](docs/coder-templates.md#cloning-more-than-one-repository).

### Terminals, Grok Build state and Coder Agents

[docs/grok-build-and-agents.md](docs/grok-build-and-agents.md):

- the `tmux` terminal profiles and the app-bar buttons
- what `grok doctor` should report inside a workspace and which findings are expected
  there
- the three per-owner state volumes `shared` mode mounts under `~/.grok` (notes, memory,
  sessions) beside that workspace's own `config.toml` (and what `shared` vs `private`
  costs on a rebuild)
- the host-wide `grok-session-archive` volume the boot mirrors sessions into for later
  out-of-band inspection (read by nothing inside the workspace)
- the pre-installed MCP servers and the `search_mcp` / `GITHUB_MCP` / `CONTEXT7_MCP` /
  `DRAWIO_MCP` toggles; the `drawio-diagrams` skill documents the diagram lane
- the control-plane Coder Agents chat that needs nothing enabled

#### The five stack-seeded skill commands

The five stack-seeded skill commands at the Grok Build prompt are:

- `/ez-learn` (flush this session into a memory log, dream those logs into organized
  memory, remember one note, or browse and clear the store - this stack's copy of the
  upstream `/flush`, `/dream`, `/remember` and `/memory`)
- `/ez-skillify` (capture the session that just worked)
- `/ez-create-skill` (scaffold one from a description)
- `/reflect-and-evolve` (rank past Grok Build sessions with the bundled
  `scripts/session_signals.py` sweeper - the only sanctioned way into
  `~/.grok/sessions/` - and turn what they show into planned changes to the seeds this
  stack ships, never into the copies a workspace booted with)
- `/reflect-and-evolve-repo` (the same review aimed at this repository rather than at
  the agent setup, so its findings land on code, conventions, scripts, docs and configs)

The payloads to edit are `templates/common/ez-learn.SKILL.md`,
`templates/common/ez-skillify.SKILL.md` and `templates/common/ez-create-skill.SKILL.md`,
seeded into both skill homes by `coder_script "stack_skills"`. That same body also lays
`templates/common/reflect-and-evolve-repo.SKILL.md` with the `references/checklist.md`
it reads, while `/reflect-and-evolve` rides two bodies of its own:
`templates/common/reflect-seed.sh.tftpl`, under `coder_script "reflect_and_evolve"`, lays
that runbook beside its own checklist, and
`templates/common/reflect-sweeper-seed.sh.tftpl`, under
`coder_script "reflect_and_evolve_sweeper"`, lays the session sweeper. What each one reads
and changes:
[docs/grok-build-and-agents.md](docs/grok-build-and-agents.md#the-reflection-runbooks).

#### The repository converters

Three more convert whatever repository the workspace is sitting in:

- `/ez-bazel-first` (every tracked file owned by a target, `glob()` budgeted, one
  umbrella gate)
- `/ez-strong-types` (a strict checker profile per language and a broad-type census
  wired as a ratchet)
- `/ez-trunk-based-repo` (environment branches become environments, unfinished work
  lands behind a flag, and the stray branches get inventoried for deletion)

Their payloads are `templates/common/ez-bazel-first.SKILL.md`,
`templates/common/ez-strong-types.SKILL.md` and
`templates/common/ez-trunk-based-repo.SKILL.md`, plus three `*.py` helpers that ride
alongside, seeded into both skill homes by `coder_script "stack_repo_skills"`.

A fourth command belongs to that family and converts nothing: `/ez-micro-plan` cuts one
multi-file change into micro tasks (one deliverable, three files or fewer, a 15-call
budget, an `owns` set) for a fleet of subagents, in a repo-local plan at
`.grok/plans/<slug>/plan.md` with layered `ctx/` briefs beside it. It no longer rides the
body above: its two payloads carried that body past the single-argument ceiling the agent
execs every `coder_script.script` under
([docs/coder-templates.md](docs/coder-templates.md#the-one-argument-ceiling)), so it seeds
from `templates/common/ez-micro-plan-seed.sh.tftpl` under its own
`coder_script "ez_micro_plan_command"`.

Its dispatch gate prints the wave to spawn, run from the repository root:

```sh
python3 templates/common/ez-micro-plan.plan_check.py .grok/plans/<slug>/plan.md --ready
```

Inside a checkout that carries `templates/common/ez-micro-plan.plan_check.py`, run THAT
copy, because the one under `~/.agents/skills/ez-micro-plan/scripts/plan_check.py` is
whatever the workspace booted with and a rule landed after that boot is invisible to the
gate deciding your wave -- every run opens stderr with `note: checker <path> (<n> lines)`,
and names the checkout's copy when it is not the file that answered. Outside a checkout
that booted copy is the only one there is, so a width rule newer than the boot needs the
checkout's file. That command refuses two live tasks sharing an owned path, a dependency
cycle, and a
missing brief, and it refuses an opening wave too narrow to fill the session's subagent
slots. The width rule is not wave 1 alone: any later level of the `needs:` graph whose wave
comes back narrower than both `slots` and the tasks ready at that level is refused rather than
merely flagged, because the fleet idles there while ready work waits behind one coarse task.
The run prints the level it turned away as an `error:` line, in the checker's own words:

```text
error: wave <n> is <w> tasks wide against <slots> slots; the fleet idles, so split the coarse tasks further, or say why in `narrow:`
```

A wave that is small
because few tasks are genuinely ready is the right shape and stays quiet: the check needs two
candidates to compare, so a level left with one dispatchable task, and one whose forecast wave
already fills `slots`, are both silent (`plan_check.py`'s `check_level_width`, which
forecasts the wave through its `fill_wave`). The `review:`
panel level is exempt - its task needs everything, so it is narrow by construction - and a
plan that means to run narrow says so with `narrow waves ok:` in its `## Dispatch` block, which
takes a reason rather than a switch, so a bare `- narrow waves ok:` with nothing after the
colon waives nothing (`plan_check.py`'s `parse_dispatch` and its `check_level_width`, which
reads a placeholder as no waiver). That plan-wide key excuses every level at once; to clear the
one wave a thin task sits in, and no other, give that task's own block a `narrow: <why>` line -
the key the refusal names - and the checker holds the rest of the plan to the rule.

The payloads are `templates/common/ez-micro-plan.SKILL.md` and
`templates/common/ez-micro-plan.plan_check.py`, the helper landing under `scripts/` in the
same skill directory as the family's other three.

#### The advisor commands

Five more commands advise rather than convert:

- `/documenter` (make the pages match a change that already exists, then let a skeptic
  run every command the new prose names)
- `/performance-optimizer` (baseline, one change, re-measure)
- `/debugger` (no fix until the failing command and its real output are quoted)
- `/migrator` (one dependency or API move, plan and rollback written first)

`/ez-code-index` writes a map of the clone beside that repository's notes file, outside
the clone, so the next session reads a map instead of grepping the tree again:

```sh
python3 ~/.agents/skills/ez-code-index/scripts/code_index.py --repo <clone>
```

That prints one `ok:` line and leaves `code-index.json` and `code-index.md` under
`~/.grok/notes/<host>/<owner>/<repo>/`; compare the `sha` the markdown records against
`git rev-parse HEAD` before trusting a line the map gives you.

#### The advisor seed, the hooks and the workflows

The four advisors and the index ride `coder_script "stack_advisors"` into both skill
homes, with `templates/common/documenter.AGENT.md` landing beside the fleet roles as
`~/.grok/agents/documenter.md`.

The guard family under `~/.grok/hooks/` - secret guard, dangerous-command guard reading
`hooks/bin/deny-patterns.txt`, the post-edit formatter, and the selective test runner that
is off until `EVO_T1_HOOK_TESTS=1` - rides `coder_script "stack_hooks"`.

The three `.grok/workflows/` files added alongside `fleet-verify.js` are
`implement-reviewed`, `debug-fix`, and `open-bugs`. The last of them keeps a bug associated
with its fix: it writes the pull-request body to `/tmp/open-bugs/pr-body-issue-<n>.md`, prints
that path, and posts the issue comment that names the branch, the tip sha, and the file - with
`Closes #<n>` only when the independent skeptic kept every claim and `Refs #<n>` otherwise. It
pushes nothing and opens nothing unless you pass `openPr: true`, so the push and
`gh pr create --body-file <that path>` stay your two commands.

Detail:
[docs/grok-build-and-agents.md](docs/grok-build-and-agents.md#the-five-advisor-commands).

#### The pattern skills

Five more commands are the stack's multi-agent patterns, each an independent
command at the Grok Build prompt:

- `/builder-verifier` (one context builds a change, then a fresh read-only
  verifier in a clean context checks the result against the original request
  rather than against the builder's account of it)
- `/parallel-lanes` (cleanly divisible work split across parallel writers, one
  per non-overlapping folder, then integrated and proven together)
- `/best-of-n` (the identical task N times in parallel, every run scored by a
  real automatic scorer, the highest-scoring candidate merged)
- `/council-of-models` (independent proposals with no cross-talk, fresh judges
  scoring with the authoring identities hidden, the strongest elements merged
  into one recommendation)
- `/team-of-reviewers` (parallel narrow read-only reviewers - UX, security,
  simplicity, edge cases, performance - fixing and re-reviewing until every
  role approves or the rest are explicitly accepted)

Their payloads are `templates/common/builder-verifier.SKILL.md`,
`templates/common/parallel-lanes.SKILL.md`, `templates/common/best-of-n.SKILL.md`,
`templates/common/council-of-models.SKILL.md` and
`templates/common/team-of-reviewers.SKILL.md`, seeded into both skill homes by
`coder_script "stack_patterns"`, the body
`templates/common/stack-patterns.sh.tftpl`.

## Kasm

- **First boot:** `https://<host>:3000` - run the install wizard once.
- **After install:** the UI is on `https://<host>:4443` (`KASM_UI_PORT`). That variable
  has to match on **both** sides of the port mapping: the daemon-side listener listens
  on that number, so `4443:4443` is the mapping, not `4443:443`.
- The image ships default users (`admin@kasm.local` / `user@kasm.local`) - change them
  during the wizard.
- Keep Kasm LAN-only unless you have decided who is allowed to reach the public name
  (see [SECURITY.md](SECURITY.md)).

Details, including how to reset it: [docs/dashboard.md](docs/dashboard.md).

## Homepage dashboard

The [Homepage](https://gethomepage.dev) dashboard is the landing page: a card per
service with live status from each service's own API (Coder version, LiteLLM health and
alias count, Ollama version, SearXNG release and limiter state), plus a header of boxed
tiles - host CPU, memory, CPU temperature, disk, `eth0` throughput - beside the clock
(date and 24-hour time), local weather (open-meteo, keyless) and a search box that asks
the stack's own SearXNG, the same instance the workspace agents and Hermes dial.

With the observability bundle on, an **Observability** group adds five cards - Grafana,
Prometheus and the three stores - each badged by its own health path over compose DNS.

Four of the six bundle containers are distroless and ship no healthcheck, so for those the
badge is the only automatic liveness read the stack has; Alloy has no card, and its
container log is the read there.

- **URL:** `https://<host>/` - self-signed cert, so expect a one-time browser warning;
  port 80 redirects to HTTPS.
- **Login:** homepage v2's built-in gate, with `HOMEPAGE_AUTH_PASSWORD`. Worth keeping:
  the dashboard lists every service on the box. Rotate it:

  ```sh
  bazelisk run //scripts:dashboard-password
  ```

  Or type your own:

  ```sh
  bazelisk run //scripts:dashboard-password -- --prompt
  ```

- **Config:** `homepage/config/*.yaml` plus `custom.css`, each bind-mounted read-only,
  so `git diff` stays the record of dashboard changes.
- **After a recreate, revalidate once** - v2.10.0 serves a prerendered page with the
  settings baked in, so a fresh container shows an empty default layout until the
  config is re-read. Click the refresh button in the header, or:

  ```sh
  curl -k -X POST https://<host>/api/revalidate
  ```

- **The docker socket stays unmounted.** Service status comes from each service's API,
  which avoids handing the dashboard a root-equivalent host credential.
- **Host stats caveat:** CPU, memory, CPU temp and disk are host-wide through `/proc`,
  but a network widget only sees the container's netns (`lo`/`eth0`), so that tile
  shows `eth0`.

Full detail (mounts, `custom.css`, widget URLs, the wallpaper trick):
[docs/dashboard.md](docs/dashboard.md).

## Hermes host assistant

[Hermes Agent](https://github.com/nousresearch/hermes-agent) is the on-device assistant
for this host, and its primary entry point is the official Webapp's Chat tab on
`:9120` (dev `:19120`), with approval prompts; this machine's own terminal opens the
same agent. The standalone dashboard (`HERMES_DASHBOARD=1`) is deprecated upstream
and no longer started by this stack.

Both doors reach one agent, one memory store, and one approval gate, with models going
through LiteLLM. Through them the assistant drives two CLIs - `workspace-ops` (the
Coder workspace lifecycle) and `host-ops` (the allowlisted stack-host runner) - each
verb in its tier; the full contract is in [docs/hermes.md](docs/hermes.md).

It mounts the stack checkout at `STACK_HOST_PATH` and
the docker socket (root-equivalent, same standing as Coder), so approvals stay `manual`.

### Models and how to pick one

- **Models:** the default is the LiteLLM `agent` alias.

  - Every client-selectable alias in `litellm/config.yaml` ships declared as a pickable
    model in the seed's `providers:` block, and that file owns the list.
  - Pick one for a session with `hermes ... --model <alias>` (or
    `//scripts:hermes-shell -- -m <alias>`), switch in-session with `/model <alias>`, and
    keep it across restarts with `hermes config set model.default <alias>`.
  - The Arc rows `arc-chat`, `arc-coder` and `arc-coder-fast` stay as named routes that
    take their row's alias with them (`hermes --provider arc-coder` runs `coder`), and
    `chat` is the Arc alias that still emits real `tool_calls`.

### The dashboard URL and the public name

- **URL:** `http://<STACK_LAN_HOST>:9120` - plain HTTP, basic auth
  (`HERMES_DASHBOARD_USER` / `HERMES_DASHBOARD_PASSWORD` in `.env`). The LAN
  port stays.

  The public name (`hermes-<suffix>.<base>`, so
  `https://hermes-mybox.example.com` in the example zone above) is
  opt-in with `STACK_PUBLIC_HOSTS=auto`: Authelia in front, the same basic
  auth behind it, Traefik pointed at `:8080`.

### The terminal door and the audit

- **Terminal door:** `bazelisk run //scripts:hermes-shell` opens the same agent in the
  terminal you are already in - `exec` into the running container, so both doors are one
  agent on one memory store, with inline `[o]nce | [s]ession | [a]lways | [d]eny`
  approvals. `-- check` reports readiness without launching, and `ask`, `shell`,
  `commands`, `--model` and `--writable` cover the rest.
- **Audit:** `bazelisk run //scripts:hermes-doctor` reads what readiness does not - the
  config the container actually loads, the environment it was created with, its mounts,
  and the seed beside the checkout - and reports whether these are still what this repo
  ships:

  - approvals
  - the working directory
  - the web lane
  - the write fence
  - the image pin
  - the dashboard door (now the Webapp's)
  - the anywhere door (the gateway API server and the push channel)
  - the coding-agent verbs
  - the workspace-ops and host-ops doors (the lifecycle CLI and the allowlisted runner)

  Read-only, and it prints key names with no value.

### Skills, approvals and the web lane

- **Skills:** nine tracked under `hermes/skills/` - stack ops (mutations ride the
  `host-ops` allowlist, `check` before `run`, `--dry-run` first), Coder workspaces
  (the lifecycle is `workspace-ops`, each verb in its tier), the coding-agent door
  (`coding-agents`: watch, answer, launch, and stop the Grok Build sessions inside
  a running workspace, over `//scripts:coder-sessions`), model routing, the NOCA lane
  (`noca-ops`: monitor and drive the NOCA gateway, router, sandboxes, and tasks),
  the web lane (`web-research`: what to look up and what the lane refuses), plus
  the host-side trio:

  - `host-linux-ops` (the right command, and what each flag does)
  - `host-diagnostics` (read-only triage playbooks)
  - `deploy-from-github` (a repository to running, in `${STACK_DEPLOY_PATH:-/opt/stack-deploy}`)

- **Approvals:** seeded `manual`; never `off`. `terminal.backend: local` keeps the
  dangerous-command checker on. The docker socket stays root-equivalent.
- **Web research:** `web_search` dials the stack's own SearXNG on the compose network
  (`SEARXNG_URL`, default `http://searxng:8181`), and both keyless switches stay off, so
  a query reaches your instance or fails on the box - it never falls through to a
  vendor's anonymous free tier. `web_extract` stays unconfigured for the same reason.

Full detail (mounts, skills, bootstrap, security): [docs/hermes.md](docs/hermes.md).

## Voice in and out

A self-hosted speech-to-speech door, so an operator can talk to the stack instead of
typing into it. It ships off: `VOICE_ENABLED=false` is the default, the service carries
`profiles: ["voice"]`, and nothing about it applies until that key is truthy.

The shape is a cascade rather than one native model, which is what makes barge-in real:
Silero VAD listens, Parakeet turns speech into text, an OpenAI-compatible LLM answers
through LiteLLM on an existing alias, and Kokoro speaks the reply back. The server exposes
the OpenAI-Realtime WebSocket on `VOICE_PORT` (default `8765`), and an interrupt cancels
the in-flight generation and the TTS synthesis rather than only muting playback.

```
VOICE_ENABLED=true bazelisk run //scripts:prod-stack -- up   # the CLIs take no --profile flag
bazelisk run //scripts:voice-check -- --probe                # opens the Realtime socket
```

The language stage defaults to the LiteLLM `agent` alias. `VOICE_LLM_BACKEND=hermes` dials
the assistant this box already runs, so a voice turn is a Hermes turn with its approvals;
that path needs `HERMES_API_SERVER_ENABLED=true` and a real key, which is why it is not the
default. VAD and barge-in timing are tunable through `VOICE_VAD_THRESHOLD`,
`VOICE_INTERRUPT_RESPONSE`, `VOICE_ECHO_CANCELLATION` and `VOICE_BLOCK_MIC_DURING_PLAYBACK`.

The first start downloads the stage weights, so it is slow before the door listens. Full
detail (setup, how barge-in works, latency, troubleshooting): [docs/voice.md](docs/voice.md).

## Memory budget

96 GB DDR5, CPU + iGPU unified. Only models you actually load are resident; Ollama
keeps them in RAM until they age out.

| Item | Typical footprint |
|---|---|
| `qwen2.5-coder:32b` (Q4) | ~20 GB weights + 4-8 GB KV cache / activations |
| `qwen2.5-coder:14b` | ~10 GB |
| `qwen2.5:7b` | ~5 GB |
| Each Coder workspace | 2-8 GB depending on toolchain |
| Coder + Postgres + LiteLLM | ~2-3 GB |
| Kasm desktop session | 4-16 GB (more for GPU apps) |
| Homepage + nginx sidecar | ~120 MB measured (`docker stats`: 100 + 18 MiB) |

## What not to run here

- **Training / fine-tuning.** This box is for inference and dev workspaces.
- **Public internet exposure beyond the optional mode above.** The default install
  assumes a trusted LAN or VPN: the dashboard has an nginx sidecar with a self-signed
  cert and its own password gate, which is far short of a real reverse proxy, and
  nothing at all stands in front of Coder, LiteLLM, Hermes or Kasm until
  `STACK_PUBLIC_HOSTS` is set.

  Public Hermes is that supported opt-in: Authelia
  plus Hermes basic auth, Traefik aimed at this box's `:8080`, and the container
  still root-equivalent on the docker socket.
- **Heavy video encode or render.** The Arc 140T is strong for LLM inference; do not
  plan media pipelines around it.
- **Multi-tenant teams.** A handful of trusted users, not an org-wide SaaS.
- **CI that downloads models.** No pipeline here pulls 40 GB of weights; model pulls
  are a manual `bazelisk run //scripts:pull-models`.

## Why this shape

- **IPEX-LLM over vanilla Ollama (CPU/Vulkan):** the IPEX-LLM runtime is Intel's XPU
  path (oneAPI / Level Zero) for the Arc stack. `OLLAMA_NUM_GPU=999` offloads every
  layer to the 140T, and the iGPU pulls weights straight out of the 96 GB DDR5.

  Vanilla Ollama on an Intel iGPU is effectively CPU-bound and several times slower on
  a 32B coder model. `runners=[ipex_llm]` in the ollama logs is that GPU backend
  confirming itself:

  ```sh
  bazelisk run //scripts:dev-stack -- logs --tail 200 ollama
  ```

- **MoE over dense:** `qwen2.5-coder:32b` is a Mixture-of-Experts model - 32B-class
  quality with far fewer active parameters per token, which is the sweet spot on a
  memory-rich but bandwidth-constrained iGPU.
- **One default front door, three opt-in beside it:** workspaces see a stable
  OpenAI-compatible URL and alias names through LiteLLM, so you can flip `coder`
  from the local Arc to a Spark box, or add an alias, and no workspace setting has
  to change. Switchyard (:4001), the Switchyard API (:4002) and PAIR (:1234) ship
  beside it, each off until its flag selects the profile, and the `model_front_door`
  create-form parameter picks the door per workspace
  ([The selectable front doors](#the-selectable-front-doors)).
- **Kasm on the same box:** the 96 GB runs a desktop (X11 + GPU) beside the local
  models, so "open a full desktop when the editor is not enough" is one Kasm click away.

The full version of these three: [docs/litellm-routing.md](docs/litellm-routing.md#why-this-shape).

## Repo layout

```text
.
├── docker-compose.yml
├── .env.sample            # canonical env template: ports + the public naming parts
│                          #   (.env.example is a copy)
├── .devcontainer/         # laptop/CI contributor env (probe sentinel keeps Coder on workspace)
│   ├── contributor-env    # new-workspace treats this as a miss; do not copy to other repos
│   ├── devcontainer.json  # builds images/dev, cacheFrom the CI image, Bazel caches in volumes
│   └── library-scripts/   # configure.sh (cache seam, seed, hooks, warm-up) + warmup.sh
├── hermes/                # Hermes seed: config.yaml, SOUL.md, skills (ro-mounted)
├── homepage/config/       # dashboard: services, widgets, settings, bookmarks, custom.css
├── homepage/assets/icons/ # dashboard wallpaper + header logo, served at /icons/
├── images/dev/            # golden workspace image
│   ├── Dockerfile
│   └── tool-versions.env  # every version pin, single source of truth
├── infisical/             # the vault's one key inventory: managed-secrets.txt
│                          #   (one KEY per line; read via infisical_managed_keys)
├── litellm/config.yaml    # model aliases
├── observability/         # the monitoring bundle, behind profiles: ["observability"]:
│   ├── prometheus/        #   prometheus.yml + rules/ (30 alerts: 12 host, 8 spark, 10 inference, across
│   │                      #     three *.rules.yml files)
│   ├── alertmanager/      #   the alert route - grouping,
│   │                      #     silences, the optional webhook
│   ├── mimir/ loki/ tempo/#   one config file each
│   ├── grafana/           #   provisioning/ (datasources, dashboards) + dashboards/*.json
│   └── alloy/             #   config.alloy - the only service that reads the host's
│                          #     Docker log dir, and it reads it read-only
├── proxy/homepage.conf    # nginx TLS terminator for the dashboard
├── proxy/router.conf      # nginx Host-header router for the public subdomains (no cert):
│                          #   the render below, under the example zone
├── proxy/router.conf.template # the same ten vhosts with __EVO_HOST_*__ tokens; bootstrap
│                          #   renders them into proxy/router.gen.conf (gitignored), and
│                          #   STACK_ROUTER_CONF tells compose which one to mount
├── searxng/settings.yml   # SearXNG metasearch config, mounted read-only
├── scripts/
│   ├── bootstrap.sh          # .env + secrets + access URL + certs + router conf + checks
│   ├── branch-hygiene.sh    # audit branch topology against docs/branching.md: environment
│   │                        #   names, merged-but-undeleted, past-lifetime; reports only
│   ├── build-dev-image.sh   # builds images/dev -> evo-t1-dev:latest
│   ├── coder-agents.sh      # wires the control-plane chat agent (LiteLLM + thinking models)
│   ├── coder-sessions.sh    # list, tail, answer, launch, stop, and watch the Grok Build
│   │                        #   agent sessions inside running Coder workspaces (docker + tmux)
│   ├── dashboard-password.sh # rotate the dashboard login password and apply it
│   ├── dev-stack.sh         # up / down / status / logs / reset for one compose project
│   ├── github-auth.sh       # GitHub credential doctor and one-command fix
│   ├── hermes-bootstrap.sh  # seed Hermes /opt/data (config.yaml, SOUL.md)
│   ├── hermes-doctor.sh     # audit the Hermes assistant's posture and its seed drift
│   ├── hermes-shell.sh      # open the Hermes assistant in the terminal you are in
│   ├── infisical.sh         # move the managed keys between .env and the vault
│   │                        #   (check, pull, push, rotate); off unless INFISICAL_ENABLED
│   ├── install-hooks.sh     # point this checkout's git hooks at .githooks
│   ├── lib/                 # sourced-only helpers (no Bazel target of their own)
│   ├── luks-unlock.sh       # make an encrypted root unlockable over SSH after a reboot
│   ├── mcp-check.sh         # prove the Grok Build MCP lanes: binaries, creds, handshake
│   ├── new-repo.sh          # clone ezrepo -> render tokens/lanes -> GitHub repo + Coder task
│   ├── new-workspace.sh     # git URL -> workspace: picks the template + parameters
│   ├── observability-check.sh # prove the monitoring bundle: dotenv, log source, render,
│   │                          #   containers, endpoints, and the two write paths
│   ├── pull-models.sh       # pulls OLLAMA_MODELS into the IPEX-LLM container
│   ├── pre-commit.sh        # the gate the hooks run: hermetic, --all, --image
│   ├── prod-stack.sh        # up / down / status / logs / reset for the stable stack

│   ├── push-template.sh     # pushes both templates from inside the coder container
│   ├── refresh-configs.sh   # re-materialize the tracked config seeds in a workspace
│   ├── search-check.sh      # probe the search lane, one GET per engine x query
│   ├── seed-dev-env.sh      # materialize grok/settings/notes into a laptop or CI home
│   ├── setup-host.sh        # stack-host bootstrap; the one script run straight from a shell
│   ├── spark-configure.sh   # assert the per-Spark setup; --apply writes the override file
│   ├── spark-monitor.sh     # make the three DGX Sparks Prometheus targets: plan, prove
│   │                        #   with --status, install with --apply
│   ├── spark-verify.sh      # read-only fleet check
│   ├── storage-clean.sh     # interactive janitor for the persistent layer
│   ├── subagent-check.sh    # read one workspace's fan-out sizing against the fleet: the
│   │                        #   rendered # fleet-width:, the writers' lane, the depth;
│   │                        #   --all sweeps every workspace container on the host
│   ├── test-in-image.sh     # run the Bazel gates inside evo-t1-dev:latest
│   ├── update-configs.sh    # after a pull: port the env files, reseed workspace config
│   ├── update-stack.sh      # one step: git pull, then redeploy what the pull changed
│   └── validate.sh          # the local gate behind //:validate
└── templates/
    ├── common/                   # single-copy payloads, staged beside each main.tf
    │   ├── GROK_BUILD_AGENTS.md  # the seed text the startup scripts inline
    │   ├── notes-setup.sh        # seeds each clone's notes.md and syncs it to the profile volume
    │   └── vscode-alt.svg        # the code-server editor icon
    ├── workspace                 # plain dev container (base template, pushed first)
    │   ├── main.tf
    │   ├── coder.tf
    │   ├── startup.sh.tftpl          # staged workspace bootstrap (blocking)
    │   ├── settings.json.tftpl       # editor-settings seed
    │   └── grok-config.toml.tftpl    # ~/.grok/config.toml
    └── devcontainer              # clones repo_url and, toggle on, builds its
                                   # .devcontainer on an always-on DinD sidecar;
                                   # pushed second
```

## Troubleshooting

The symptom-first list - the error string, the cause, the recipe, and what the fix costs
- is one page: [docs/troubleshooting.md](docs/troubleshooting.md). The four entries an
operator hits most:

- **Grok agent mode narrates instead of calling tools** - an Arc alias answered. Check
  the dashboard's **Agent backend** card, or probe the fleet with
  `bazelisk run //scripts:spark-verify -- --no-tests`.
- **Workspace stuck in *starting*** - startup is blocking by design, so the reason is in
  the workspace startup log (`coder logs <workspace>`), where each boot body narrates
  itself; which body failed, which stage it died in, and what a truncated log means is
  [How do I read the workspace start log?](docs/troubleshooting.md#how-do-i-read-the-workspace-start-log---the-body-header-the-last-stage-line-and-the-truncated-tail).
- **Any `git push` or `gh` failure inside a workspace** - start with
  `bazelisk run //scripts:github-auth -- check <repo-url>`, once, and read its last line.

  `push would FAIL` means one command: `bazelisk run //scripts:github-auth -- fix <repo-url>`,
  which mints a live token, writes the gh auth store, and points git's credential helper at
  the store so the stale `GH_TOKEN` Coder injected at workspace start can no longer shadow a
  healthy credential.

  A line beginning `HANDOFF` is the three clicks a human owes it in the Coder UI. The
  doctor answers "can the credential git would really send WRITE to that
  repo?"; on the stack host it takes a container slot (`check [container] [repo-url]`) and
  enumerates the fleet with none.
- **Private-repo clone or push denied while a credential is present** - the grant is the
  problem, not the credential format, once `check` has ruled out the stale pair. A
  `REFUSED-GRANT` or `NOT VISIBLE` verdict names the GitHub App grant to fix.
- **`Cannot connect to the Docker daemon at tcp://dind:2375`** - the sidecar is
  unhealthy, its image was never pulled, or the workspace was created with DinD off;
  read the *docker-in-docker* tile rather than the variable.
