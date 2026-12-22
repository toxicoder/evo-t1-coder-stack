---
title: Observability bundle
description: "The eleven profile-gated monitoring services: what each one does, how metrics, logs and traces reach Grafana, how an alert reaches Alertmanager, where each config file lives, what the data costs on disk, and what is deliberately left out."
tags: [observability, prometheus, grafana, loki, tempo, mimir, operate]
---

# Observability bundle

**What's on this page**

- What each of the eleven services does, and why this stack ships it at all
- The path a metric, a log line and a span take before Grafana renders them
- The one flag that decides whether the bundle exists, and how to turn it off
- Where each component's config lives in the checkout, and what it costs to change
- Which of the seventeen provisioned dashboards answers which question, and how a panel actually gets changed
- Retention caps, the named volumes the data lands on, and how to reach each UI
- What is not here - no pager destination until you set one, no object storage, no trace caller beyond Grafana's own spans

**What this enables**

- Reading the box's history from Grafana instead of from `docker compose logs`
- Telling a scrape fault from a write fault from a read fault in three commands
- Deciding what to add next without guessing what is already wired

Eleven services sit behind one Compose profile. Six of them store and read - `prometheus`,
`mimir`, `loki`, `tempo`, `grafana` and `alloy`; five watch the box and speak up -
`node_exporter`, `cadvisor`, `blackbox_exporter`, `alertmanager` and `host-gpu-sampler`.

They answer one question the rest of the stack cannot - what this box was doing ten
minutes ago - and they are the only part of the stack that keeps data after a container
is gone. Everything else on this page is about the seams between them, because that is
where a monitoring stack silently stops working: a service can be `running`, a dashboard
can be green, and a panel can still be empty.

## Quick actions

| Task | Command | When |
|---|---|---|
| Prove the bundle is wired | `bazelisk run //scripts:observability-check` | Start here: it asks every question below at once |
| Is the profile selected | `bazelisk run //scripts:prod-stack -- status` | Eleven rows when `OBSERVABILITY_ENABLED` is on, none when it is off |
| Reach Grafana | `http://<lan>:3005` (`GRAFANA_PORT`), or `grafana-<suffix>.<base>` when `STACK_PUBLIC_HOSTS` names it | The only published UI; login is `GRAFANA_ADMIN_USER` / `GRAFANA_ADMIN_PASSWORD` |
| Open the home board | `http://<lan>:3005/d/evo-home` | A link tile to each of the other sixteen pages |
| Open the stack host board | `http://<lan>:3005/d/evo-host-taskmanager` | Per-core CPU, PSI, memory and IOPS for the box the bundle runs on |
| Open the Spark fleet board | `http://<lan>:3005/d/evo-sparks-fleet` | The fleet as one number; `/d/evo-spark-host?var-host=<hostname>` for one box |
| Mint the read-only agent credential | `bazelisk run //scripts:grafana-agent-token -- --dry-run` | Then re-run with `-- --owner coder`; **Minting it** below is the whole procedure |
| Prove the credential works | `bazelisk run //scripts:observability-query -- --self-test` | Before trusting a token: it pulls back no sample and prints no payload |
| Ask the plane from a shell | `bazelisk run //scripts:observability-query -- logs '{container="coder"}' --since 30m` | No browser and no admin login needed |
| Change a dashboard | edit its JSON under `observability/grafana/dashboards/`, then `bazelisk run //scripts:prod-stack -- up` | The folder is source; the UI refuses the save |
| Turn the bundle off | set `OBSERVABILITY_ENABLED=false`, then `bazelisk run //scripts:prod-stack -- up` | The eleven containers stay up until you stop them |

## The eleven services

| Service | Image | Job on this box |
|---|---|---|
| `prometheus` | `prom/prometheus:v3.17.0` | Scrape. Holds the last `PROMETHEUS_RETENTION_TIME` of series on its own TSDB and copies every sample to Mimir. |
| `mimir` | `grafana/mimir:3.2.7` | Long-term metric store. Prometheus `remote_write`s into it; Grafana queries the long view out of it. |
| `loki` | `grafana/loki:3.7.11` | Log store. Takes the lines Alloy ships and answers LogQL from Grafana's Explore. |
| `tempo` | `grafana/tempo:3.1.2` | Trace store. Listens for OTLP on `4317` and answers trace queries on `3200`. |
| `grafana` | `grafana/grafana:13.4.0` | The only read path and the only published UI. Metrics, logs and traces all render here, from four provisioned datasources. |
| `alloy` | `grafana/alloy:v1.23.0` | The collector. Tails the host's Docker json-file logs and pushes them to Loki. |
| `node_exporter` | `quay.io/prometheus/node-exporter:v1.13.1` | The stack host as a machine. Reads `/proc` and `/sys` read-only under `--path.rootfs=/host` with `pid: host`, and adds `--collector.processes` so the process series exist at all. |
| `cadvisor` | `ghcr.io/google/cadvisor:v0.61.1` | Per-container metrics. The bundle's one privileged container, `--docker_only` with `image,name` whitelisted as labels. |
| `host-gpu-sampler` | `curlimages/curl:8.24.0` | The stack host's GPU gauges. Runs `scripts/lib/probes/host_gpu.sh` every 60 seconds and writes the four `evo_t1_host_gpu_*` gauges into the textfile directory `node_exporter` reads; its healthcheck goes unhealthy when the drop stops advancing for more than 180 seconds. |
| `blackbox_exporter` | `prom/blackbox-exporter:v0.30.0` | The prober for anything with no `/metrics` to scrape: Prometheus hands it each URL as `__param_target`, so one container probes every Spark. |
| `alertmanager` | `prom/alertmanager:v0.35.1` | Delivery. Groups, inhibits and silences what the rule files fire, and holds the repeat interval. |

The split is upstream's own:

- Prometheus is a fast local scratch store
- Mimir is the same PromQL over longer retention
- Alloy is the single agent that touches the host filesystem

This box needs all three because a container that dies takes its own log file out of
`docker compose logs` reach only if you are too late - but a workspace that was slow at
03:00 is unrecoverable without retention.

## How the data moves

### The path each signal takes

```text
app /metrics                        host docker log files
coder:2112  litellm:4000            /var/lib/docker/containers/*-json.log
     |        |                          |  (mounted read-only into alloy)
     v        v                          v
  prometheus:9090 ----remote_write---->  mimir:8080/api/v1/push
     |                                     ^
     |                                     |  /prometheus (long view)
     |                                     |
     +--> local TSDB (short view)           |
                                            |
  alloy ---> loki:3100  (log push)          |
  any OTLP client ---> tempo:4317 (grpc)    |
                                            v
                                       grafana:3000
                              four datasources, one login
```

### Four places a panel goes empty

Four things are worth naming precisely, because each is a place a panel goes empty while
every container stays up:

- **Prometheus is the only scraper.** Its scrape config targets the apps that publish
  `/metrics` - `coder:2112` and `litellm:4000` - plus:

  - the six components that publish their own (`prometheus:9090`, `mimir:8080`,
    `loki:3100`, `tempo:3200`, `grafana:3000`, `alloy:12345`)
  - the stack host through `node_exporter:9101` and `cadvisor:8080`
  - Alertmanager itself at `alertmanager:9093`
  - the Spark jobs that reach `blackbox_exporter:9115` as their prober

Fifteen jobs in all - `prometheus`, `mimir`, `loki`, `tempo`, `grafana`, `alloy`, `coder`,
`litellm`, `node_exporter`, `cadvisor`, `spark-node`, `blackbox-spark`,
`blackbox-spark-models`, `blackbox` and `alertmanager`. The LiteLLM
scrape carries a bearer token, so the metrics stay behind `LITELLM_MASTER_KEY` the way
every other LiteLLM endpoint is.

Measured on v3.16.0: `$VAR` and `${VAR}`
under `global.external_labels` come back filled in at `/api/v1/status/config`, where
`$(VAR)` stays literal, and a scrape target address and `authorization.credentials`
expand nothing at all - `$(VAR)`, `${VAR}` and `$VAR` in the latter each reached a
listener that logs its request headers verbatim - so the key cannot travel that way,
and it arrives as a file instead.

Compose renders `configs.litellm_metrics_token` into
`/etc/prometheus-secrets/litellm_token` in the container, and the `litellm` job presents
that file through `authorization.credentials_file`.

The config's `content:` interpolates the very same
`${LITELLM_MASTER_KEY:-change-me-litellm}` the proxy boots with, so with no dotenv both ends land on the shipped
placeholder and the scrape works, and the fault an operator actually meets is the two
ends disagreeing: rotate the key without recreating `prometheus` and the file still
holds the old one.

- **The apps with no `/metrics` are observed by logs alone, on purpose.** These publish
  no Prometheus endpoint, so scraping them would leave a target answering 404 forever
  and a tally no one trusts:

  - `ollama`
  - `searxng`
  - `kasm`
  - `homepage`
  - the two nginx hops
  - `hermes`
  - the three Infisical containers (`infisical`, `infisical-db`, `infisical-redis`)

  Ollama is the one operators ask about: upstream has had the request for a `/metrics`
  endpoint open since 2024 (ollama/ollama#3144), and the IPEX-LLM image runs a stock
  `ollama serve`, so there is nothing to scrape.

  Its traffic is measured anyway, because every request reaches it through LiteLLM,
  which does publish. What every one of those containers does contribute is its log
  stream, which is where a SearXNG rate limit or a Kasm start failure lands.
- **Mimir is written to, not scraped from.** Prometheus `remote_write`s to
  `http://mimir:8080/api/v1/push`. A query against the `prometheus` datasource answers
  from the local TSDB; the `mimir` datasource answers through
  `http://mimir:8080/prometheus`. Those two disagreeing is the diagnostic, not a bug.
- **Alloy, not Loki, reads the disk.** Loki has no Docker credential and no host mount.
  The only container that sees the host's container log directory is Alloy, and it sees
  it read-only. That directory is `${STACK_DOCKER_LOG_DIR:-/var/lib/docker/containers}`,
  mounted at the same path inside the collector, so a host whose daemon keeps its logs
  somewhere else (rootless Docker does) needs that key set or the collector tails
  nothing.
- **Traces arrive over OTLP only, and one client already speaks it.** Anything that wants
  traces in this stack sends OTLP gRPC to `tempo:4317`. Grafana is the one shipped
  caller: `GF_TRACING_ENABLED` points its own exporter at `tempo:4317`, so the trace
  viewer has the product's own spans before any workspace emits one.

  Tempo's metrics_generator then computes span-metrics and service-graph series and
  `remote_write`s them back into Prometheus, which is why Prometheus carries
  `--web.enable-remote-write-receiver`: without that flag the write is refused with a 404
  and the traces dashboard has nothing to plot.

### The four fixed datasource UIDs

Grafana's four datasources carry fixed UIDs - `prometheus` (the default), `mimir`,
`loki`, `tempo` - and every shipped dashboard references those UIDs, so renaming one in
the UI breaks the dashboards that were provisioned against it.

## Alerts and rules

### Who evaluates and who delivers

Rules are evaluated by Prometheus and delivered by Alertmanager: the `alerting:` block in
`observability/prometheus/prometheus.yml` names `alertmanager:9093`, so grouping,
inhibition, silences and the repeat interval all belong to that one service.

| Rule file | Recording-rule prefix | Alerts | Critical |
|---|---|---|---|
| `observability/prometheus/rules/stack.rules.yml` | `host:` (one `container:` for the cAdvisor throttle ratio) | 12, all `tier="host"` - 7 critical, 5 warning | `HostCpuPegged`, `HostMemoryNearExhaustion`, `HostFilesystemNearFull`, `HostNodeExporterGap`, `HostCadvisorGap`, `HostExportersSilent`, `AlertmanagerGap` |
| `observability/prometheus/rules/spark.rules.yml` | `spark:` | 8, all `tier="spark"` and each stamped `spark=<hostname>` - 4 critical, 4 warning | `SparkDown`, `SparkGpuRowRemapFailure`, `SparkGpuEccUncorrectable`, `SparkGpuSeriesSilent` |
| `observability/prometheus/rules/inference.rules.yml` | `litellm:` | 10, all `tier="inference"` - 5 critical, 5 warning | `LiteLLMModelErrorRatioSustained`, `LiteLLMDeploymentUnhealthy`, `LiteLLMDeploymentCoolingDownRepeatedly`, `LiteLLMBackendSeriesGone`, `LiteLLMMetricsAbsent` |

### Four things to know before editing the wiring

Four things about that wiring are worth knowing before you edit it:

- **The gap alerts select on the job name.** `HostNodeExporterGap` and `HostCadvisorGap`
  fire when `job="node_exporter"` or `job="cadvisor"` carries no series, which is why the
  job name is the Compose service name. Renaming either service without renaming its job makes two alerts permanently
  quiet, and no test will tell you.
- **The Spark tier is quiet until the boxes are enrolled.** Those two jobs read their
  targets from `observability/spark-targets/sparks.json` through `file_sd_configs`, a file
  the stack host generates and `.gitignore` keeps out of git. No file means no target
  groups, which reads as zero Sparks rather than as a broken probe. The boxes' own
  node_exporter and DCGM exporter are installed on the boxes by `scripts/spark-monitor.sh`,
  not by this Compose file.
- **Grafana lists the rules because the datasource says to.** The Prometheus datasource is
  registered `alerting: true` (`observability/grafana/provisioning/datasources/stack.yaml`);
  without that flag the rules answer only on Prometheus' own `/alerts` page and never
  appear under Alerting -> Rules. Delivery still belongs to Alertmanager.
- **An alert a person builds in Grafana goes to the same Alertmanager.** The provisioned
  contact point is `type: alertmanager` at `http://alertmanager:9093`
  (`observability/grafana/provisioning/alerting/stack.yaml`), not a webhook, so it
  speaks `/api/v2/alerts` and Alertmanager's grouping, inhibition and silences apply to
  Grafana-originated alerts exactly as they do to Prometheus'. One place holds the
  silences, whichever engine fired.

### The webhook destination is empty as shipped

Nothing leaves the box until the operator says who to tell.

Alertmanager's own config parser cannot expand an environment variable inside a webhook
URL, so `observability/alertmanager/alertmanager.yml` carries no URL at all: all four
webhook receivers read `url_file: /alertmanager/webhook_url`.

That file is written at container start by the image's entrypoint,
`observability/alertmanager/boot-webhook-url.sh`, from the `ALERTMANAGER_WEBHOOK_URL` key
(empty as shipped), and the script then `exec`s the binary.

An empty key is a working configuration: the container starts, the rules fire, the
receivers are no-ops, and the entrypoint regenerates the file every start so a removed
key cannot survive as a stale destination on disk.

The Alertmanager UI is loopback-bound for the same reason it has no auth - it can silence
alerts - so read it from a shell on the stack host, or use Grafana's Alerting pages,
which need no extra port.

### The paging path: a hermes health digest

On a box that never sets `ALERTMANAGER_WEBHOOK_URL` nothing pages: the rules fire, the four
webhook receivers read `url_file: /alertmanager/webhook_url`, the file stays empty, and every
alert is delivered nowhere. This is the documented paging path for that gap - a scheduled
hermes job that reads the stack's health and pushes a short digest to the operator's phone
over ntfy, so a human has a route without waiting on a webhook URL.

It is a procedure the operator adds, not wiring this bundle ships. Nothing in
`docker-compose.yml` changes, and the digest rides the hermes assistant the box already
runs: the operator adds the hermes cron entry, and this page tells that run what to do. Two
pieces, both already part of the stack:

- **The push channel.** The hermes gateway publishes to an ntfy topic once the assistant's
  own `/opt/data/.env` carries `NTFY_TOPIC`, `NTFY_PUBLISH_TOPIC` and `NTFY_SERVER_URL`; the
  keys, the self-hosted default and the push-only posture are set up once in
  [hermes.md](hermes.md), **The push door**. Leave `NTFY_ALLOWED_USERS` unset and the topic
  stays push-only - the phone receives the digest and nothing can talk back through it.

- **The scheduled job.** The operator adds a hermes cron entry whose run reads the stack's
  health, composes a short digest, and sends it to the topic. A scheduled run is read-only by
  construction: `approvals.cron_mode` and `approvals.unattended_mode` both ship `deny` in
  `hermes/config.yaml`, so a cron run cannot approve a mutating command, and `chat` and
  `shell` refuse from a cron line. A digest is a report, which is what a paging path should be.

What the run reads is the operator's choice between two health sources this page already
proves. The bundle's health endpoints - Grafana's `/api/health` and the three `ready` probes
the **Operator checks** section names - answer liveness over the compose network; the hermes
container sits on that same default network and carries the Docker CLI and the docker socket,
so those reads are reachable from inside it. The read-only `hermes-doctor` audit
(`bazelisk run //scripts:hermes-doctor -- report`) answers the assistant's own posture and
its doors, printing key names with no value. Either is a valid digest input; the point of the
recipe is the push, not the probe.

This is the operator-approved paging path, and it stays a procedure: it tells a human how a
notice reaches them, and it adds no compose service, no webhook, and no new credential. Set
`ALERTMANAGER_WEBHOOK_URL` in the env file when a real webhook destination exists; the digest
is the path for the box that has none.

## The flag

One key decides whether the bundle exists: `OBSERVABILITY_ENABLED`, default `true`, in
`.env.example` and `.env.sample` beside it.

All eleven services carry `profiles: ["observability"]`, and `compose_observability_args()`
in `scripts/lib/common.sh` is the single place that reads the key - it prints
`--profile observability` when the value is truthy and nothing for `false`, `0`, `no` or
`off`.

Every stack runner goes through it:

- `dev-stack.sh` and `prod-stack.sh` in their `compose_prefix()` and `run_compose()`
- `update-stack.sh` in `stack_compose()`

### Turning the bundle off

To turn the bundle off, set the key in the env file that belongs to that project -
`.env` for the stable stack, `dev-stack.env` for the dev one - and bring the stack up:

```sh
bazelisk run //scripts:prod-stack -- up
```

A profile decides which services a command *selects*; it does not delete what is already
running. The eleven containers stay up until you stop them, so after flipping the key off
either take the project down (`bazelisk run //scripts:prod-stack -- down`) or delete the
eleven by name through compose.

Their named volumes survive either way, and `reset` is the one that destroys them.

### Both flag paths are gated

Both flag paths are gated: `bazelisk run //scripts:validate` runs
`docker compose config -q` twice, once plain and once with `--profile observability`, so
a compose file that only parses with the bundle on (or only with it off) fails the build
rather than the deploy.

## Where each config lives

### The payload directory

The bundle's payloads are one directory of their own, bind-mounted read-only, so
`git diff` is the record of every monitoring change and nothing is edited in the running
container:

| Path | Read by |
|---|---|
| `observability/prometheus/prometheus.yml` | Prometheus: the fifteen scrape jobs, the `alerting:` block that names Alertmanager, the three `rule_files:` and the Mimir `remote_write` |
| `observability/loki/loki.yml` | Loki |
| `observability/tempo/tempo.yml` | Tempo |
| `observability/mimir/mimir.yml` | Mimir, including `multitenancy_enabled: false` - see the query path below |
| `observability/grafana/provisioning/datasources/stack.yaml` | The four datasources and their fixed UIDs |
| `observability/grafana/provisioning/dashboards/stack.yaml` | The provider that loads the JSON below: folder `EVO-T1`, `allowUiUpdates: false`, `disableDeletion: true` |
| `observability/grafana/dashboards/` | The seventeen provisioned dashboard JSONs - the section below names each one and what it answers - mounted again at `/var/lib/grafana/dashboards`, which is the path the provider reads |
| `observability/grafana/unified-storage/overrides.yml` | Grafana's unified-storage quota overrides, mounted read-only at `/etc/grafana/stack-overrides.yml` and named there by `GF_UNIFIED_STORAGE_OVERRIDES_PATH` - the note below says what its presence buys |
| `observability/alloy/config.alloy` | The log pipeline: which files to tail, what to ship to Loki |
| `observability/prometheus/rules/` | Prometheus, through that `rule_files:` block: `stack.rules.yml`, `spark.rules.yml`, `inference.rules.yml`. They arrive with the directory this file is mounted from, so there is no second place to register a rule |
| `observability/alertmanager/alertmanager.yml` | Alertmanager: the `tier` routes, three inhibit rules, and five receivers (four webhook, one blackhole for the heartbeat) |
| `observability/alertmanager/boot-webhook-url.sh` | The container's `entrypoint:`: writes `/alertmanager/webhook_url` from `ALERTMANAGER_WEBHOOK_URL`, then execs the binary |
| `observability/blackbox/blackbox.yml` | blackbox_exporter: the two HTTP probe modules the Spark jobs pass by name, `spark_health` and `spark_models` |
| `observability/grafana/provisioning/alerting/stack.yaml` | The `stack-alertmanager` contact point and Grafana's default alerting policy |

### What the read-only mounts mean

Two consequences of the `:ro` mounts, both the same rule the other payload directories
follow:

- A bind follows the *path*, so an edit made in the checkout is already inside the
  running container, and the only question left is when the process reads it again
- These are directory binds, so measured against the pinned image an in-place rewrite
  of a mounted file and a rename of a new one over it both reached the container with no
  restart and no recreate, which is why the dashboards section below can promise a minute
  rather than a redeploy

The one credential that behaves differently is the LiteLLM bearer token, and the reason
is that it is not a bind - Compose writes a `configs` entry when it creates the
container, so rotating `LITELLM_MASTER_KEY` takes `up -d --force-recreate prometheus`,
where a plain `up -d` leaves the old bytes in place, and so does a `restart`.

Provisioned dashboards and datasources stay read-only in the UI too. The provider values,
what a hand-built board costs you, and the way to change a shipped panel are told once, in
**A dashboard is a committed file** below.

### The Grafana environment settings

The `grafana` service carries settings that live in its `environment:` block rather than
in any file above. Two of them quiet a Grafana log-noise defect this box pays for,
observed on 13.3.1 (re-prove on the 13.4.0 pin); the rest are the login, the trace
wiring and the quota path the rest of this page names.

| Key | Value as shipped | What it buys |
|---|---|---|
| `GF_LOG_FILTERS` | `search-manifest-watcher:error` | Drops that one logger to `error`; every other logger keeps its default |
| `GF_UNIFIED_STORAGE_OVERRIDES_PATH` | `/etc/grafana/stack-overrides.yml` | The quota lookup the browse view fires on every page load answers 200 instead of 501 |
| `GF_TRACING_ENABLED`, `GF_TRACING_OTLP_ADDRESS` | `"true"`, `tempo:4317` | Grafana's own spans reach Tempo before any workspace emits one |
| `GF_SECURITY_ADMIN_USER`, `GF_SECURITY_ADMIN_PASSWORD` | `${GRAFANA_ADMIN_USER:-admin}`, `${GRAFANA_ADMIN_PASSWORD:-change-me-grafana}` | The login for the only published UI |
| `GF_AUTH_ANONYMOUS_ENABLED`, `GF_ANALYTICS_REPORTING_ENABLED` | `"false"`, `${GRAFANA_ANALYTICS_ENABLED:-false}` | Anonymous access and analytics reporting are both off |
| `GF_SERVER_ROOT_URL` | `${GRAFANA_URL:-http://${STACK_LAN_HOST:-localhost}:${GRAFANA_PORT:-3005}}` | The same `GRAFANA_URL` key `observability-query` resolves its origin through |

`GF_PLUGINS_PREINSTALL` names the two apps the bundle needs at boot,
`grafana-lokiexplore-app` and `grafana-tempo-app`.

#### The search-manifest-watcher filter

`GF_LOG_FILTERS: search-manifest-watcher:error` drops that one logger to `error` and
leaves every other logger at its default.

The watcher warns twice each poll, and the polls in the log this branch was cut from were
41 to 59 s apart - `source listed zero manifests`, then
`zero manifests, keeping previous set` - whenever no app publishes a search manifest,
which is every OSS install with nothing provisioned into the app platform; upstream calls
that a logging defect (grafana/grafana#137058) and confirms search keeps working, because
retrying an empty source is intended and only the level is wrong.

The filter is a workaround for that defect, not a preference: it comes out when the pin
moves to a release carrying the fix, and the pin today is `grafana/grafana:13.4.0`.

#### The unified-storage overrides file

`GF_UNIFIED_STORAGE_OVERRIDES_PATH: /etc/grafana/stack-overrides.yml`
points the unified-storage resource server at the file the table names: without it the
quota lookup the browse view fires on every dashboard page answers 501, since that
server's quota service is nil with nothing pointed at it (grafana/grafana#136271), and the
box prints one error line per page load while the browser console fills with 501s; with it
the same call answers 200.

Both halves were measured on `grafana/grafana:13.3.1` as two containers differing only in
that variable: the one without the file answered 501 for both
`dashboard.grafana.app/dashboards` and `folder.grafana.app/folders` and the one with it
answered 200 for both, with `/api/health` 200 either way.

On the filter side, over one 300-second window the unfiltered container wrote 16
`search-manifest-watcher` lines, all `level=warn`, and the filtered one wrote none from
that logger - the only line in it that still names it is Grafana's own `level=info` record
that the setting came from the environment.

The overrides file itself says `overrides: {}`, which is Grafana's own defaults - it is
the file's presence that clears the 501, not any limit set in it.

What the quota call then reports is that default, `{"usage":0,"limit":1000}` for
dashboards and for folders on 13.3.1; four plausible cap shapes left the number where it
was, and a scalar or an unparseable document under `overrides:` stops the container at
boot, so the file's header asks for a limit to be proven on the pinned image before it is
written down.

### The LiteLLM board is the credential-dependent one

The seventeen dashboards are provisioned, so they appear on a fresh Grafana in the
`EVO-T1` folder with no clicking - the section below names each one and the question it
answers.

The LiteLLM board is the one that depends on a credential: its metrics sit behind
`LITELLM_MASTER_KEY` like every other LiteLLM route, and the bearer Prometheus presents is
the file Compose rendered from that key. **Four places a panel goes empty** above is where
that file and its rotation are told once; the board-shaped symptom is that every panel on
`evo-litellm` reads empty while the others stay full.

## The dashboards

Seventeen JSON files in `observability/grafana/dashboards/` are the only dashboards this
stack ships. `observability/grafana/provisioning/dashboards/stack.yaml` loads them all
into one `EVO-T1` folder with `disableDeletion: true`,
`updateIntervalSeconds: 60` and `allowUiUpdates: false`.

Read those three values before you try to fix a panel. Then find your question in the
tables below: every page name and every panel name quoted here is copied out of the JSON,
so you can search the UI for it. Panel counts include the panels a collapsed row holds.

### Which page answers which question

The stack host - the box the bundle itself runs on:

| Question | Page | UID | Panels |
|---|---|---|---|
| What is the box doing as a machine: per-core CPU, load, the PSI pressure stats, memory and swap, IOPS and throughput per device, `Space and inode headroom per mount`, dropped packets, conntrack, file descriptors, `Top containers by CPU` | Stack host task manager | `evo-host-taskmanager` | 42 |
| Which container is at fault: `CPU usage against CFS throttling`, `Memory working set against its limit`, `OOM kills`, `Uptime since last start`, `Reported containers and how stale each is` | Containers | `evo-containers` | 16 |

The DGX Sparks - the off-stack boxes Prometheus probes through blackbox:

| Question | Page | UID | Panels |
|---|---|---|---|
| Which box needs looking at: one repeated stat strip per enrolled box, then `Every Spark, one row per box` and `Serving request rate, by deployment` | DGX Sparks overview | `evo-sparks-overview` | 11 |
| Everything about the one box you have picked: the host rows, the GPU rows (`GPU utilisation`, `Framebuffer used and free`, `GPU and memory temperature against the slowdown point`, `ECC row remaps in the last hour`), the blackbox probe rows, and that box's own deployments | One DGX Spark | `evo-spark-host` | 42 |
| The fleet as one number: `Total GPU utilisation`, `Total GPU power draw`, `Hottest GPU core`, `Fullest framebuffer`, `Uncorrectable ECC rows, last hour`, the per-box comparison tables, and the fleet admission queue | DGX Spark fleet | `evo-sparks-fleet` | 19 |
| Is a GPU starting to fail: correctable against uncorrectable ECC, retired pages, XID errors, NVLink error counters, and how long the box spent throttled | GPU integrity | `evo-gpu-integrity` | 16 |

The inference backends - the software that serves the models, not the machines it runs
on, which are two rows above:

| Question | Page | UID | Panels |
|---|---|---|---|
| What callers see, per model: `Request rate by model`, `Error ratio by model, 4xx vs 5xx`, the three latency panels, `Time to first token by model (p50/p95/p99)`, `Cache hit ratio`, `Served models, one row per deployment` | Models | `evo-inference-models` | 24 |
| What the router is doing, per deployment: `Deployment inventory and state`, `Backends off the healthy state`, `Cooldown transitions per deployment`, `Admission rejections by reason`, `Balance per deployment`, `Aliases served per deployment`, `Upstream p95 against total p95, per deployment` | Inference backends | `evo-inference-backends` | 31 |

The dev platform - Coder, the workspace service this stack deploys:

| Question | Page | UID | Panels |
|---|---|---|---|
| How is Coder doing: workspaces by latest build status, agent connections, build start and completion rates and durations, and the coderd API's latency and in-flight requests | Coder | `evo-coder` | 30 |

The bundle itself:

| Question | Page | UID | Panels |
|---|---|---|---|
| Start here: a link tile for each of the other sixteen pages - all seventeen pages are one click from home - then a stat per bundle service beside `Targets up`, `Targets configured` and `Scrape freshness` | EVO-T1 stack | `evo-home` | 37 |
| Is the monitoring still working: `Scrape targets up`, `Prometheus TSDB on disk`, `Remote write to Mimir`, and one reporting-stat per exporter and per bundle process, each reading `0` while that process answers its scrape and `1` when it has no series at all | Stack overview | `evo-stack-overview` | 33 |
| Is the monitoring plane itself healthy: one `up` stat per bundle service, scrape samples per job, rule-group evaluation time, Loki/Mimir/Tempo ingestion, and Grafana's own request duration and API responses | Observability plane | `evo-observability` | 35 |
| What is firing and did it get out: `Firing alerts`, the three severity counts, `Firing series by alert`, `Alertmanager intake`, `Notifications dropped`, `Slowest rule group` | Alerts | `evo-alerts` | 21 |
| What did a container say: `Log volume`, `stdout and stderr`, `Errors only` | Container logs | `evo-stack-logs` | 10 |
| Where did a request spend its time: `Span rate by service`, `Span latency, p95 by service`, `Span errors` | Traces and service map | `evo-stack-traces` | 8 |
| What did the proxy cost and do: `Spend in the selected range`, `Spend per model, selected range`, `Requests by status code`, `Deployment state`, `Cooldown events per deployment` | LiteLLM proxy | `evo-litellm` | 21 |
| What is the trend over weeks rather than hours, read from Mimir: GPU utilisation per box, LiteLLM requests and token rates by model, host CPU and memory, and container working set and throttling | Long window (Mimir) | `evo-long-window` | 18 |

Twelve of the seventeen carry a `How to read this page` text panel - every page except
`evo-containers`, `evo-home`, `evo-sparks-fleet`, `evo-sparks-overview` and
`evo-stack-logs` - and it is worth reading before you chase a flat line on one of them.

### How the Sparks pages reach one machine

`evo-sparks-overview` and `evo-spark-host` each declare a `host` templating variable, both
of them a `query` variable whose query is `label_values(spark:box_up, hostname)`, so the
dropdown lists the boxes Prometheus actually sees and nothing else. On `evo-spark-host` the
variable is labelled `Spark` and every panel on the page filters to whatever it holds.

The overview does not ask you to choose first. Seven stat panels each carry `repeat` on
that same variable with `repeatDirection: h`, so the strip renders one column per enrolled
box:

- `Spark $host`
- `GPU util`
- `Framebuffer fill`
- `Temp headroom`
- `Power`
- `CPU`
- `Memory`

The link panel `Open this Spark` repeats alongside them and points at
`/d/evo-spark-host/one-dgx-spark?var-host=${var:queryparam}`: the tile under the box you
are reading opens that box's page with `host` already set. That is the path from a red tile
on the overview to the GPU rows for that machine, and it is the only link between the two
boards.

`evo-sparks-fleet` declares no variable at all, because it aggregates across every box by
design.

### A dashboard is a committed file

The provider owns the `EVO-T1` folder, so nothing you do in the browser to a shipped panel
survives: `allowUiUpdates: false` refuses the save, `disableDeletion: true` refuses the
delete, and the 60-second poll quietly undoes whatever the UI let you stage.

A board you build from scratch is not thrown away - it lands in Grafana's own database on
`grafana-data` - but it is invisible to git and to the gate below, which is the same drift
the `:ro` mounts above exist to prevent.

So the way to change a panel is to edit its JSON and let the interval apply it. The folder
is bind-mounted read-only onto the path the provider scans, so
an edit to a file that is already there is visible to the running container and shows up
within a minute - no restart, and no recreate. A new file needs no registration either, for
the same reason.

Recreate only when the mount line or the provisioning tree itself changed, and then with the `up -d` rule from the section above:

```sh
bazelisk run //scripts:prod-stack -- up
```

### The gate

The folder is source, so it is tested as source:

```sh
bazelisk test //tests:bats_observability_dashboards_test
```

`tests/bats/observability-dashboards.bats` asserts seventeen properties over every file in
it:

- the folder is non-empty and every dashboard parses with the repo's own parser
- every dashboard is pure ASCII, LF-only, and ends in exactly one newline
- every dashboard carries the pinned top-level keys and the house values
- the four pinned uids are present and no uid or title repeats across the folder
- every panel id is an integer, unique within its file
- every panel carries a full `gridPos` and no two visible panels overlap
- every panel stays inside the house key set
- every target opens with `refId` and carries its own datasource
- every datasource is one of the four provisioned uids
- every panel that issues a query carries a `description`
- every stat says something when its query returns nothing
- every metric named in an `expr` is on the pinned allow-list
- every variable a panel references is declared in `templating`
- every templating variable is well formed
- every dashboard link points at a dashboard that exists in the folder
- the home dashboard reaches every other dashboard in the folder
- no dashboard carries an import block, a host name, or a dead metric shape

#### The metric allow-list

The one to read before you write an `expr`: every metric name in every `expr` has to sit on
a pinned allow-list, and that list is assembled at test time from the recording rules this
repo ships under `observability/prometheus/rules/` as well as the pinned names
(`tests/bats/observability-dashboards.bats`).

A new recording rule therefore needs no test edit, and a metric nothing here records fails
the build instead of rendering an empty tile.

#### The coarser gate

`bazelisk run //scripts:validate` covers the coarser layer: it parses every dashboard JSON
through `scripts/lib/parse_json.py`, the gate that already
covers the three rule files.

Nothing in this section has been rendered in a live Grafana from this checkout: the pages
are proven by that structure and by metric names a source in this repo backs, not by
pixels.

## Retention and disk

### What each component keeps

Everything lands on named volumes under Docker's volume root on the host disk. Nothing
here reaches an object store, so the caps are what protect that disk:

| Component | Cap (env key, default) | Volume -> container path |
|---|---|---|
| Prometheus | `PROMETHEUS_RETENTION_TIME` (15d), `PROMETHEUS_RETENTION_SIZE` (10GB) - whichever hits first | `prometheus-data` -> `/prometheus` |
| Mimir | `MIMIR_RETENTION_PERIOD` (90d) | `mimir-data` -> `/data/mimir` |
| Loki | `LOKI_RETENTION_PERIOD` (168h, 7 days) | `loki-data` -> `/loki` |
| Tempo | `TEMPO_BLOCK_RETENTION_TIME` (168h), applied by the backend-scheduler's compaction work | `tempo-data` -> `/var/tempo` |
| Grafana | n/a (dashboards, not series) | `grafana-data` -> `/var/lib/grafana` |
| Alloy | none shipped; it keeps its own state under `--storage.path` | `alloy-data` -> `/var/lib/alloy/data` |
| Alertmanager | none; it keeps silences and notification state, not series | `alertmanager-data` -> `/alertmanager` |

The four exporters keep nothing between runs: what they hold is a scrape interval deep, so
recreating one costs no history and needs no volume of its own.

### Changing a cap

Change a cap in the env file and recreate. The Prometheus size cap is the one that
actually bounds the box: it is the only figure that does not depend on how fast the
series arrive.

Tempo's cap is the odd one, because Tempo 3.x moved it out of the config file - it reaches
the container as `-backend-scheduler.provider.work.compaction.block-retention`
on the command line in docker-compose.yml, so editing tempo.yml for it changes nothing.

`bazelisk run //scripts:storage-clean` is the interactive janitor for the persistent
layer if a volume outgrows what you meant it to hold.

## Reaching the UIs

| What | Where | Notes |
|---|---|---|
| Grafana | `http://<lan>:3005` (`GRAFANA_PORT`), and `grafana-<suffix>.<base>` when `STACK_PUBLIC_HOSTS` names it | The only published name in the bundle. Login is `GRAFANA_ADMIN_USER` / `GRAFANA_ADMIN_PASSWORD` from `.env`; anonymous access and analytics reporting are off. |
| Prometheus | `http://127.0.0.1:9090` (`PROMETHEUS_PORT`) | Loopback-bound on purpose, with the Coder `:2112` metrics port. Reading a graph there needs a shell on the stack host. |
| Mimir | nothing published - `mimir:8080` on the compose network | Reach it through Grafana's `mimir` datasource. |
| Loki | nothing published - `loki:3100` | Reach it through Grafana Explore. |
| Tempo | nothing published - `tempo:3200` query, `tempo:4317` OTLP | Reach it through Grafana Explore. |
| Alloy | nothing published - `alloy:12345` | The component graph UI stays inside the network; read the container's log instead. |
| Alertmanager | `http://127.0.0.1:9093` (`OBS_ALERTMANAGER_PORT`) | Loopback on purpose. Its UI silences alerts and the service ships no auth, so an Alertmanager reachable by the whole LAN is not something to hand a network. Read silences here from a shell on the stack host, or through Grafana's Alerting pages. |
| The three exporters | `node_exporter` on `127.0.0.1:9101` (`OBS_NODE_EXPORTER_PORT`), `cadvisor` on `127.0.0.1:9290` (`OBS_CADVISOR_PORT`), `blackbox_exporter` on `127.0.0.1:9115` (`OBS_BLACKBOX_PORT`) | Prometheus reaches all three by service name on the compose network; the loopback mapping exists so you can read a metric off the box itself. None reaches the LAN, which matters most for blackbox: it is a general-purpose outbound HTTP prober. |

### The one public name

Public mode follows the same path as the other names: `STACK_GRAFANA_NAME` (default label
`grafana`) is composed by `scripts/lib/domain.sh` with the rest, `bootstrap` writes
`STACK_GRAFANA_URL`, and the router sends that Host to `grafana:3000`.

Only Grafana gets a name - the other ten have no reason to answer the LAN, let alone the
WAN, and Alertmanager least of all.

Full detail on the naming parts and the Traefik side is in
[public-access.md](public-access.md).

## Operator checks

### The one command that asks all of these

Start with the one command that asks all of these at once, then drop to the individual
probes when it names a section:

```sh
bazelisk run //scripts:observability-check
```

It walks the bundle outward from the dotenv - the operator keys, the host's log
directory, the profile render, each container's state, each endpoint, whether data is
actually moving - and prints the stack's usual `summary: N ok, W warnings, F failed`.

It is the check that catches the two failures a `running` state hides: an Alloy pointed at
an empty log root, and a Prometheus that scraped everything for a day and never wrote a
sample to Mimir.

`--no-docker` skips the four unpublished backends when you are not on a shell that can
address the daemon.

#### What that check does not cover

Its service list is the ten bundle services the sampler is not (`OBS_SERVICES` in
`scripts/observability-check.sh`): `prometheus`, `loki`, `mimir`, `tempo`, `grafana`,
`alloy`, `node_exporter`, `cadvisor`, `blackbox_exporter` and `alertmanager`.
`host-gpu-sampler` is the one service outside that list.

### The probes, in order

Then, from the checkout on the stack host, in this order. Each one splits one symptom from
the next.

#### Is the bundle selected at all

```sh
bazelisk run //scripts:prod-stack -- status
```

Eleven rows when `OBSERVABILITY_ENABLED` is on, none when it is off.

Expect `running`, not `healthy`, on the eight that declare no `healthcheck`: `mimir`,
`loki`, `tempo` and `alloy` (those four images are distroless, so they carry no shell and
no `wget`/`curl` for a healthcheck to run), plus `node_exporter`, `cadvisor`,
`blackbox_exporter` and `alertmanager`. Only `prometheus`, `grafana` and `host-gpu-sampler` declare one.

A missing row means the profile was not selected - see the
troubleshooting entry on which env file the dev project actually reads.

#### Did Grafana come up and can it read its own database

```sh
curl -s http://127.0.0.1:3005/api/health
```

#### Are the scrapes up

```sh
curl -s http://127.0.0.1:9090/api/v1/targets
```

Every target should read `"health":"up"`. A target missing entirely is the scrape config;
a target present and `down` is the app not serving `/metrics`, or - for `litellm` alone -
the bearer file not holding the key the proxy answers with.

That failure describes itself twice over: a file that is not there leaves one red target
whose `lastError` names `/etc/prometheus-secrets/litellm_token` while Prometheus loads the
rest of the config normally, and a file holding the wrong key brings LiteLLM's 401 body
`No connected db.`, which at v1.102.1 was the wrong-token branch rather than a database
complaint - its auth path compared the bearer against `LITELLM_MASTER_KEY` and returned
PROXY_ADMIN before it looked for a DB (re-prove on v1.114.2).

Either way the fix is the one **What the read-only mounts mean** above gives for a rotated
key: recreate `prometheus` so Compose renders the file again, and the metrics stay
authenticated.

What that 401 offers instead is turning the endpoint's auth off
(`litellm_settings.require_auth_for_metrics_endpoint`), and this stack refuses it: `:4000`
is published to the LAN, and these metrics name model aliases and traffic volumes.

#### Is the write to Mimir landing

```sh
bazelisk run //scripts:prod-stack -- logs --tail 200 prometheus
```

A refused or failing `remote_write` shows up in the Prometheus log.

The clean version of the same question is asked in the UI: the `prometheus` datasource has
the series and the `mimir` one does not, which is a write fault, not a query fault.

#### Are the three unpublished backends alive

Their health endpoints are `http://loki:3100/ready`, `http://tempo:3200/ready` and
`http://mimir:8080/ready`, all compose-DNS only.

Those exact URLs are the `siteMonitor` of the **Observability** group's cards on the
dashboard, so the card badge is the probe - and because those three containers have no
healthcheck, it is the only automatic one.

For the logs behind a red badge, use the container log rather than an exec, since a
distroless image has no shell to exec into:

```sh
bazelisk run //scripts:prod-stack -- logs --tail 200 alloy
```

#### Is the whole thing still well-formed on both flag paths

```sh
bazelisk run //scripts:validate
```

That gate is what makes the monitoring payloads ordinary source: it parses the three rule
files, `alertmanager.yml`, `blackbox.yml` and the Grafana alerting policy, and parses every
dashboard JSON through `scripts/lib/parse_json.py`.

A panel that is not well-formed JSON, a dashboard whose `title` is blank, and the generated
Spark file-SD document are gate failures now rather than an empty tile someone notices in
the browser.

#### The shipped payload checks

And the shipped payload checks, which cover the dashboard group and its card URLs:

```sh
bazelisk test //tests:bats_homepage_config_test
```

## Asking the plane from a shell

Everything above is written for someone standing at the UI on `:3005`. A coding agent has
no browser and no admin login, and the walls that keep a person out keep an agent out
harder: `loki`, `mimir` and `tempo` publish no host port at all, `prometheus` and
`alertmanager` bind the stack host's `127.0.0.1`, and Grafana - the one published surface -
answers only to a credential.

The door is one CLI, and it is read-only end to end:

```sh
bazelisk run //scripts:observability-query -- VERB [ARGS] [OPTIONS]
```

`scripts/observability-query.sh` is this page's `scripts/observability-check.sh`
counterpart: that one proves the bundle is wired, this one asks it questions. Every query
goes to a provisioned datasource by UID through Grafana's datasource proxy
(`/api/datasources/proxy/uid/<uid>/...`), so the query language is the one the panel already
uses and the read-only service-account token is the only credential involved. The backends
that need no credential and bind loopback are reached with a one-shot
`curlimages/curl:8.24.0` container on `${PROJECT_NAME}_default` - the same transport
`scripts/observability-check.sh` uses, and the only transport that works from a
workspace container, which cannot see the host's loopback. `--no-docker` switches that verb
to the host's own loopback, for a run in a host shell.

### The verbs, and one call each

Seven ways to ask: six verbs and `--self-test`. Each verb's block below carries one call;
the options they share are the table.

| Option | Applies to | Default | Notes |
|---|---|---|---|
| `--since DUR` | `logs`, `metrics` | `1h` | A whole number with `s`, `m`, `h` or `d` |
| `--step DUR` | `metrics` | none | Adds a range step; without it Prometheus returns one point per series, which is what a "what is up right now" question wants |
| `--min-duration DUR`, `--max-duration DUR` | `traces` | none | Bound the trace durations, `s`/`m`/`h`/`d`, sent to Tempo as whole seconds |
| `--limit N` | every verb | 50 | Capped at 500, a whole number above zero |
| `--source NAME` | `metrics` | `prometheus` | `mimir` runs the identical string against the `mimir` datasource, and that is the only thing that changes |
| `--timeout SECS` | every request | 5 | A whole number above zero - `0` and `00` are refused, because both would lift the cap rather than set it |
| `--base-url URL` | every Grafana request | the loopback default | The order below decides it |
| `--token-file PATH` | every Grafana request | `/var/lib/evo-t1-observability/grafana-query-token` | `GRAFANA_QUERY_TOKEN_FILE` overrides the default |
| `--no-docker` | `alerts`, the unpublished backends | off | Reach them over the host's own loopback instead of a one-shot container, for a run in a host shell |
| `--json` | every verb | off | Sends the payload alone to stdout and every report line to stderr - the channel a machine parses |

Where Grafana answers is configuration, never a hard-coded dial: `--base-url`, then the
`GRAFANA_URL` key, then `GRAFANA_BASE_URL` (both read from the environment, then the
dotenv), then the loopback default `http://127.0.0.1:$GRAFANA_PORT`. That order is what
makes the same CLI work from the two places it is run.

- A **host shell** takes the default.
- **A workspace container does not**: host loopback is unreachable from inside it, so from
  there point it at the LAN origin or at `http://host.docker.internal:<GRAFANA_PORT>`
  (`--base-url http://host.docker.internal:3005`, or `GRAFANA_BASE_URL` in the env the
  agent runs with).

The value is checked before the first request - an origin, not a path, query, or
credentials - and the report line names which knob answered.

**`search TERM`** - Grafana's `/api/search?query=TERM`: dashboards, folders, panels and
datasources that match. This is the verb that finds the UID or panel title a sharper
question needs.

```sh
bazelisk run //scripts:observability-query -- search litellm
```

**`dashboards`** - `/api/search?type=dash-db`: what the file provider actually registered.
A JSON committed under `observability/grafana/dashboards/` is not a screen until this
answers for it, so "the dashboard is missing" is a `dashboards` question, not a browser
question.

```sh
bazelisk run //scripts:observability-query -- dashboards
```

**`logs QUERY`** - LogQL over the `loki` datasource
(`observability/grafana/provisioning/datasources/stack.yaml`), as a range query over the window. `QUERY` is one LogQL
expression in single quotes.

```sh
bazelisk run //scripts:observability-query -- logs '{container="litellm", stream="stderr"} |~ "(?i)error"' --since 30m
```

**`metrics QUERY`** - PromQL over the `prometheus` datasource
(`observability/grafana/provisioning/datasources/stack.yaml`), which is the datasource
the shipped panels use. `--source mimir` runs the identical string against
the `mimir` datasource (`observability/grafana/provisioning/datasources/stack.yaml`) instead, and that is the only
thing that changes; reach for it when the window is past Prometheus' retention.

```sh
bazelisk run //scripts:observability-query -- metrics 'rate(litellm_requests_total[5m])' --since 30m
bazelisk run //scripts:observability-query -- metrics 'up' --source mimir --since 7d
```

`--step` adds a range step; without it Prometheus returns one point per series, which is
what a "what is up right now" question wants.

**`alerts`** - Alertmanager's `/api/v2/alerts`, from inside the project network. Alertmanager
needs no token, so this is the one verb that works before anyone has minted one.

```sh
bazelisk run //scripts:observability-query -- alerts
```

**`traces [KEY=VALUE ...]`** - the `tempo` datasource: the spans the plane has collected,
each row a traceID with its root service, root span name and duration. `KEY=VALUE`
arguments are span tag filters, and `--min-duration` / `--max-duration` bound the trace
durations.

```sh
bazelisk run //scripts:observability-query -- traces 'container="coder"' --min-duration 5s
```

**`--self-test`** - proves the token authenticates and that each of the four provisioned
datasources answers through the proxy, by asking each for its label names. It pulls back no
sample and prints no payload, so it is the line to paste into a transcript. It takes no
verb.

```sh
bazelisk run //scripts:observability-query -- --self-test
```

### The four labels, and why a fifth is refused

A LogQL selector may filter on exactly four labels - `container`, `stream`, `job`, `stack` -
the whitelist in `scripts/lib/observability_query.sh`:

- `container` is the compose log tag, which Alloy lifts out of each json-file line
  (`observability/alloy/config.alloy`, with one `options: { tag: ... }` per service). The set of valid values is the set of tags
  in `docker-compose.yml`, nothing more and nothing less.
- `stream` is the json-file driver's own field, `stdout` or `stderr`
  (`observability/alloy/config.alloy`).
- `job` is `docker` and `stack` is `evo-t1`, both stamped on at discovery
  (`observability/alloy/config.alloy`).

A selector naming any other label is **refused before the first request**, with exit 2 and
the allowed set printed back (`obsq_logql_rejects` in
`scripts/lib/observability_query.sh`, enforced in `scripts/observability-query.sh`).
It is not ignored, and not because an unknown label is expensive: Loki never carried that
label, so the query cannot fail, it can only come back empty - and an empty result is the
exact shape of "this box has no logs", which is the one answer an agent must never be
handed by a typo. `{service="litellm"}` and `{container="litellm"}` look the same to type
and mean completely different things.

What the check does *not* touch is the part after the pipe: `|~ "error"`, `!=`, `=~` and
`!~` there compare the line's own text and are not labels, so any filter text is allowed
(`obsq_logql_label_names` in `scripts/lib/observability_query.sh`). A query also has
to be printable ASCII: a multibyte or control
byte in it is a quoting mistake at the call site, and a newline in a query is a header
injection waiting for the wrong transport.

### The four answers, and what each one means next

Every verb answers one of four shapes (`obsq_answer_shape` in
`scripts/lib/observability_query.sh`), and the whole point of the split is that the first
three must never collapse into each other:

| answer | what happened | what the next step is | exit |
|---|---|---|---|
| `off` | the `observability` compose profile key says the bundle was never started, and no request was made at all | ask the operator to bring it up; the report line names `OBSERVABILITY_ENABLED` and `//scripts:dev-stack -- up`. Nothing was asked, so nothing is claimed about the bundle | 0 |
| `nodata` | the query was accepted and this window or filter matched no row - the only answer allowed to say nothing here is broken | widen `--since`, drop a filter, then suspect the writer: the scrape, the `remote_write`, or Alloy's log root | 0 |
| `error` | a query, a credential or the transport failed - a 4xx/5xx, a timeout, a dead backend, or an endpoint that could not be reached at all | read the line: it names the URL, the code and the token *path*, and for a refused socket the base-URL knob that answered. Fix that, then re-run | 1 |
| `data` | rows came back | check the count against `--limit` before concluding you saw everything | 0 |

`off` is decided once, before the first request, from the one seam that owns the profile
(`profile_switched_off` calls `compose_observability_args`) - and from nothing else. A
refused socket is `error`, not `off`: a connection that reached nothing cannot say whether
the profile is on, and from a workspace container the usual cause is the base URL, not the
bundle. An all-clear for a query that reached nothing is the failure this split exists to
kill, so `nothing here is broken` is printed only where the bundle actually answered and
matched no row. A 401 or a 403 is deliberately **not** `off` either - something is listening
and it is refusing the credential, which is a fault with a fix.

The mistake this exists to prevent is an agent that gets `nodata`, prints "no logs found",
and moves on while the answer was `off`: the profile was never up and no log exists to find.
`bazelisk run //scripts:prod-stack -- status` answers the same question from the other side,
and costs no credential.

### The token: one file, one read, never printed

The credential is a **read-only Grafana service-account token**, and the CLI takes it from a
file and nowhere else:

- default `/var/lib/evo-t1-observability/grafana-query-token`, overridable with
  `GRAFANA_QUERY_TOKEN_FILE` or `--token-file`
- `scripts/grafana-agent-token.sh` mints it and writes that file: one
  line, one token, mode `0600`, readable by the agent user only, on the named volume. That
  step is what the CLI tells you has not run when the
  file is unreadable or holds something that is not one token-shaped line
  (`obsq_read_token`, which refuses a value carrying a CR or LF rather than forwarding an
  injectable second header)
- it never enters argv, so it never reaches a process listing, a shell history line, or a
  test stub's argv log; it reaches curl through a `--config` file written under `umask 077`,
  not `-H`
- it is never printed, and every string the CLI prints - the report lines, curl's complaint,
  and the response body - passes through `obsq_redact` first, because a log line is free to
  quote the request that wrote it and a token that comes back in a body is still a token

So: never copy the token into a command, a flag, a URL, an issue, a commit, or a reply. Name
its **path**, which is the thing an operator can act on. A missing token is an `error` and not
`off`, precisely because the profile check already answered "never enabled" - a box that is
enabled and has no credential has a boot step that did not run.

### Minting it: scripts/grafana-agent-token.sh

Nothing file-provisions this credential, and nothing can. Grafana file-provisions
datasources, dashboards and alerting - the three trees Compose mounts read-only -
while a service account is a row in its database and a
token is a secret generated at creation time: there is no provisioning schema for either,
and a token checked into `observability/` would be a committed credential, which this
stack never ships. So the account and its token are created through the same API the
console uses.

```sh
# on the stack host, with the two keys compose already interpolates exported
export GRAFANA_ADMIN_USER GRAFANA_ADMIN_PASSWORD
bazelisk run //scripts:grafana-agent-token -- --help
bazelisk run //scripts:grafana-agent-token -- --dry-run
bazelisk run //scripts:grafana-agent-token -- --owner coder
```

| Flag | What it does |
|---|---|
| `--token-file PATH` | Where the credential is written. Default `$GRAFANA_QUERY_TOKEN_FILE`, else `/var/lib/evo-t1-observability/grafana-query-token` |
| `--owner NAME` | chown the token file to this user after writing it |
| `--account-name NAME` | The service account to create or reuse; default `evo-t1-agent` |
| `--rotate` | Replace a credential that is already live. Without it a second run refuses instead of invalidating a token an agent is holding |
| `--repair` | Write even when the target is absent or holds nothing token-shaped |
| `--ttl SECONDS` | Lifetime, whole seconds above zero. Default `$GRAFANA_AGENT_TOKEN_TTL`, else `2592000` (30 days) |
| `--no-expiry` | Mint with no expiry. Conflicts with `--ttl` and prints a `warning:` line saying so when it is used |
| `--timeout SECS` | Per-request curl budget; default 5 |
| `--compose-file PATH` | The compose file the project network is named after |
| `--no-docker` | Stop before any container runs |
| `--dry-run` | Print the plan, write nothing |
| `-h`, `--help` | That text |

Exit `0` when it minted or planned, `1` when a check or request failed, `2` on a usage
error. The admin credential comes from `GRAFANA_ADMIN_USER` and `GRAFANA_ADMIN_PASSWORD`
in the environment, and the minted token is never printed in any mode.

In order, and each one is a thing the CLI will not let you skip:

1. **it refuses before anything else** unless the write is the one the operator asked for
   (`gat_refuses_overwrite`). A target that already holds a live credential is refused
   without `--rotate`: rotation is never a side effect of re-running setup. A target that
   is **absent or holds nothing token-shaped** is refused without `--repair`, because this
   path (`/var/lib/evo-t1-observability/grafana-query-token`) is box-wide and read by every
   agent on the box - establishing a credential there is an act, not a fall-out. `--dry-run`
   prints what the missing file means instead of refusing.
2. **it reuses the service account `evo-t1-agent`, or creates it with role `Viewer`.**
   The role is a constant in the script, not a flag, so there is no way to ask for an
   editor, and a role the answer disagrees with is a failure rather than a warning
   (`gat_ensure_service_account`). Then, **every run and not only under `--rotate`**, it
   revokes the account's tokens that this CLI's own naming scheme owns
   (`${ACCOUNT_NAME}-token`, or that name with a `-<n>` suffix - `gat_token_name_owned`),
   so ten reruns leave one live credential behind instead of ten, while a token another
   tool minted against the same account is left alone.
3. **it validates the answer before it writes**: one line, the alphabet
   `obsq_read_token` accepts, nothing else - a truncated response or a whole body fails
   and leaves the previous credential in place (`gat_write_token_file`).
4. **it writes the path, mode `0600`, and keeps the value out of everything else.** The
   admin credential travels in a curl `--config` file and both bodies behind a bind mount
   of a `0700` scratch directory, so nothing credential-shaped is ever an argument to
   docker or to curl, and every string the CLI prints is scrubbed by `gat_redact`.
   `--help` and `--dry-run` answer with no docker and no request at all.

The 30-day default is the point of the table above: a credential that outlives its operator
is what it defaults against, so the endless token is an explicit opt-in.

The request is made the way the rest of the bundle reaches the plane: the one-shot
`curlimages/curl:8.24.0` container on `${PROJECT_NAME}_default` calling `http://grafana:3000`
that **Asking the plane from a shell** above describes, so a box where `GRAFANA_PORT` is
taken mints just the same. The token is never taken back: to change it, re-run with
`--rotate`.

### The path to follow when something is broken

Work outward from what exists, and stop at the first answer that explains the symptom:

```sh
# 1. does the plane answer at all, and does the credential work
bazelisk run //scripts:observability-query -- --self-test

# 2. what is registered, and what matches the word you have
bazelisk run //scripts:observability-query -- search coder
bazelisk run //scripts:observability-query -- dashboards

# 3. the container's own words, in the window the symptom covers
bazelisk run //scripts:observability-query -- logs '{container="coder"}' --since 30m
bazelisk run //scripts:observability-query -- logs '{container="coder", stream="stderr"} |~ "(?i)(error|panic|refused)"' --since 30m

# 4. the same window in numbers, so a missing log line becomes a rate
bazelisk run //scripts:observability-query -- metrics 'up' --since 30m
bazelisk run //scripts:observability-query -- metrics 'rate(container_cpu_usage_seconds_total{container="coder"}[5m])' --since 30m

# 5. what the bundle already thinks is wrong
bazelisk run //scripts:observability-query -- alerts
```

`logs` filtered by `container=` before anything else is the step that pays: it is the label
the pipeline guarantees, it is the one every shipped log panel filters on, and it narrows a
whole host down to one service in one request. Then ask the same window of `metrics` - a log
line with no matching series is a scrape problem, and a series with no matching log line is
usually the container not the app. `--source mimir` on step 4 is how you ask "did this start
before Prometheus still remembers".

Print the command you ran and the line it said, one at a time, rather than firing all five
and reading the wall.

### Read-only, all of it

Every verb above is a read: a range query, a search, or an alert list. There is no verb that
creates, edits, moves or deletes a dashboard, a folder, a datasource, a rule, or a receiver -
and the plane itself refuses that even to the admin UI, for the reason
**A dashboard is a committed file** above gives.

A panel an agent "fixes" in the browser is unfixable in the only place that matters: the
JSON under `observability/grafana/dashboards/`, which the gate parses
(`scripts/validate.sh`). Change the file, or say what needs changing.

## What is deliberately not here

- **No destination is configured, so nothing pages anyone as shipped.** The rules, the
  routes and the receivers all exist; only the URL is missing. `ALERTMANAGER_WEBHOOK_URL`
  is empty in `.env.example`, so on a box nobody edited every alert is visible - on
  Prometheus' own alerts page and under Grafana's Alerting pages - and is delivered
  nowhere.

  Who gets woken is an operator decision, made in the env file. The documented path that
  pages a box with no webhook is the hermes health digest, **The paging path: a hermes
  health digest** above.
- **No healthcheck or dashboard card for the four new services.** None of
  `node_exporter`, `cadvisor`, `blackbox_exporter` or `alertmanager` declares a
  `healthcheck`, and the dashboard's **Observability** group still carries five cards
  ([dashboard.md](dashboard.md)), so their liveness is the `status` row plus the container
  log.
- **No object storage.** Loki, Mimir and Tempo keep blocks on named volumes on this
  box's disk. The follow-up is a bucket and the storage config in each of those three
  files; nothing about the read path changes when it lands.
- **No trace client beyond Grafana's own spans.** Grafana is the one shipped caller:
  `GF_TRACING_ENABLED` points its own exporter at `tempo:4317`, so the trace viewer has the
  product's own spans before any workspace emits one. A service that wants its own spans in
  that viewer sends OTLP gRPC to `tempo:4317`, which is a change in that service, not in
  this bundle.

When a symptom shows up as an empty panel, start at
[troubleshooting.md](troubleshooting.md), Observability section: the failures an operator
actually hits are all on one side of a seam:

- the scrape
- the write
- the tenant path
- the log root Alloy was given
