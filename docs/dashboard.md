---
title: Dashboard and desktops
description: "The Homepage dashboard and Kasm Workspaces: what each card reads, how the password is issued, and how a desktop gets streamed."
tags: [homepage, kasm, dashboard, operate]
---

# Dashboard and desktops

**What's on this page**

- What each dashboard card shows and which API it reads, the search lane included
- The **Notes** and **Diagrams** groups: the three always-on cards and the one fact each
  description carries
- The turbo and bench cards: what a green badge proves, and why the served-model row
  outranks the alias name
- The header tiles: CPU, memory, temperature, disk, interface throughput, clock, search
- The password gate, the proxy in front of it, and how to rotate the password
- The payload gate: which dashboard mistakes the build catches before a deploy does
- Kasm's wizard-and-UI port pair, and what resetting it destroys

**What this enables**

- Reading the box's health from one page without a shell
- Fixing a card that reports down when the service itself is up

Two services that read the box rather than serve code: the Homepage dashboard (the
landing page) and Kasm Workspaces (streamed desktops).

## Homepage dashboard

### What it shows

#### Service cards

A card per service, with status pulled from each service's own API over the compose
network - `http://coder:3000`, `http://litellm:4000`, `http://ollama:11434`,
`http://hermes:9120/api/status` - so nothing here needs a daemon credential.

The header carries boxed tiles for host CPU, memory, CPU temperature, disk and `eth0`
throughput, beside the clock (date and 24-hour time), local weather (open-meteo,
keyless) and a search box.

#### The turbo and bench cards

Two inference tiers sit off-stack, so these cards are the only place their health is
automatic: the vLLM box and the two llama.cpp EVO-X2 bench boxes. Compose DNS cannot
reach any of them, so each badge polls the box's own `/health` over the LAN through a
token that compose composes from those host and port keys, which is why the keys live
in `.env` and no card carries a `192.168.*` literal. Move a box and the card follows
the key; see [config-updates.md](config-updates.md).

| Card | What it shows | Where the data comes from |
|---|---|---|
| **Turbo** | The vLLM box answered `/health` | `TURBO_HOST` on `TURBO_PORT`; badge `{{HOMEPAGE_VAR_TURBO_HEALTH}}`; opens `{{HOMEPAGE_VAR_TURBO_URL}}` |
| **Bench box 1** | Health badge plus a served-model row | `EVOX2_1_HOST` on `EVOX2_PORT`; badge `{{HOMEPAGE_VAR_EVOX2_1_HEALTH}}`; opens `{{HOMEPAGE_VAR_EVOX2_URL}}` |
| **Bench box 2** | Health badge plus a served-model row | `EVOX2_2_HOST` on `EVOX2_PORT`; badge `{{HOMEPAGE_VAR_EVOX2_2_HEALTH}}`; opens `{{HOMEPAGE_VAR_EVOX2_URL}}` |

- A green badge proves one thing: that box answered `/health`. On the turbo card that is
  less than it looks, because the box carries roughly one stream at a time (measured
  2026-12-06), so a second session queueing behind the first while the badge reads up is
  the box working as shipped, not a stalled proxy.
- The bench cards' served-model row is the one to trust: both boxes ignore the model id
  a request asks for and answer with whatever GGUF is loaded, carrying the real id in
  the reply's `model` field - which is exactly why no `bench` alias names a model family
  (see [litellm-routing.md](litellm-routing.md)).
- The operator swaps a model by changing `MODEL_FILE` in the `llama-server` systemd unit
  and restarting it, so a card read a few minutes after a swap states what the box is
  actually serving while the alias name says nothing about it. Ask the card, not the alias.

Read a bench box in the error state as "someone stopped this box" before reading it as
"the stack is broken": one model per box at a time, a box may be down, and a box stopped
for testing between swaps is the ordinary cause. `bazelisk run //scripts:bench -- status`
asks the same endpoints and names which box answers. And a red bench badge does not mean
the `bench` alias stopped answering: that group declares two deployments and leaves
LiteLLM's health filter on, so the filter drops the dead box and keeps serving from the
live one. `bench-1` and `bench-2` each hold one box and take that filter off, so those
two aliases keep routing to the box the badge just called down, and the failure surfaces
in the request instead of on the card.

#### The search box and the SearXNG card

That box asks the stack's own SearXNG rather than a public engine, so a search from the
dashboard goes to the same instance the workspace agents and Hermes dial.

The **Host** group carries the matching card: its badge probes `http://searxng:8181/healthz`, which
answers from the instance's own state without querying an upstream engine, and its three
fields come from `GET /config` on the same port - the release tag, and the two switches
that decide whether the box is a public instance (`limiter`, `public_instance`).

The dashboard never asks the instance for result rows: a polled `/search` would park engines
on the rate-limit and CAPTCHA walls, which is why that probe is
`bazelisk run //scripts:search-check`'s job, run on demand. See
[troubleshooting.md](troubleshooting.md).

#### The secrets vault card

The **Host** group carries one more card, for the secrets vault: its badge probes
`http://infisical:8080/` - the container port, not the published `INFISICAL_PORT`,
because this dashboard reaches every service over compose DNS - and `/` is the path the
pinned image's own healthcheck calls live. Its `href` rides
`{{HOMEPAGE_VAR_INFISICAL_URL}}`, which bootstrap fills from `STACK_INFISICAL_URL` when
the public names are set.

The bundle is one flag, `INFISICAL_ENABLED`, off as shipped:
with it off compose starts none of the three containers and the badge reads down with
them, so run `bazelisk run //scripts:infisical -- status` before chasing the card.

#### The Notes group

The **Notes** group sits between **Host** and **Observability**: one `style: row` band of
two cards, so its `columns` is 2.

The NoteDiscovery card's badge probes `http://notediscovery:8000/health`, the endpoint the
image answers `200` on, and its `href` rides `{{HOMEPAGE_VAR_NOTEDISCOVERY_URL}}`, which
bootstrap fills from `STACK_NOTEDISCOVERY_URL` when the public names are set. The one fact
its description carries: it is a single-user instance - the login is on as shipped, and
both the password and the signing secret default to a `change-me-*` placeholder that
`NOTEDISCOVERY_PASSWORD` and `NOTEDISCOVERY_SECRET_KEY` replace.

The Anchor card's badge probes `http://anchor:3000/api/health`, which answers `200` JSON,
and its `href` rides `{{HOMEPAGE_VAR_ANCHOR_URL}}` from `STACK_ANCHOR_URL`. Its description
carries the fact that decides who owns it: the first account to sign up becomes admin, and
signup is locked to review as shipped; `USER_SIGNUP` is the knob, `USER_SIGNUP=enabled` opens it.

#### The Diagrams group

The **Diagrams** group is the other new band, one card and `columns: 1`, placed with
**Notes** between **Host** and **Observability**.

The drawio card's badge probes `http://drawio:8080/` - the plain HTTP face on the
container port, and the path the image's own HEALTHCHECK calls live. Its `href` rides
`{{HOMEPAGE_VAR_DRAWIO_URL}}` from `STACK_DRAWIO_URL`. Its description carries what makes
it unlike the other two: drawio is stateless. The instance stores no diagrams, mounts no
volume, and has no login of its own, so the router edge in front of the public name is
the only gate it has.

#### Card links

Card `href`s come from `STACK_CODER_URL` / `STACK_KASM_URL` / `STACK_LITELLM_URL` /
`STACK_HERMES_URL`, which default to LAN URLs built from `STACK_LAN_HOST` and the
port variables. Change a port or re-detect the LAN IP and the links follow; set `auto`
in `STACK_PUBLIC_HOSTS` and the cards follow the names bootstrap composes from the
naming parts ([public-access.md](public-access.md)).

The Hermes card
follows `STACK_HERMES_URL` when bootstrap sets it, and stays on
`http://<STACK_LAN_HOST>:9120` when that key is empty. See [hermes.md](hermes.md).

The search card and the header box share `STACK_SEARCH_URL`. The router composes public
names for every service on the box except search, so search has no public name to fall
to: leave the key empty and both stay on the LAN, where the card's status still reports
for anyone who can reach the dashboard.

#### The Observability group

The **Observability** group is the one group that reports on services publishing no port.

Its five cards - Grafana, Prometheus, Loki, Tempo, Mimir - carry a `siteMonitor` on
compose DNS (`http://grafana:3000/api/health`, `http://prometheus:9090/-/healthy`,
`http://loki:3100/ready`, `http://tempo:3200/ready`, `http://mimir:8080/ready`), which is
what proves the bundle is wired up: three of those five containers ship no healthcheck at
all (distroless image, no shell), so the badge is the only automatic signal they have.

The bundle's six other services - `alloy`, `node_exporter`, `cadvisor`,
`host-gpu-sampler`, `blackbox_exporter` and `alertmanager` - carry no card and publish
nothing beyond the stack host's loopback, so their liveness is read there, not here.

The hrefs go through `HOMEPAGE_VAR_GRAFANA_URL`, which defaults to the LAN URL built
from `STACK_LAN_HOST` and `GRAFANA_PORT` and follows `STACK_GRAFANA_URL` once bootstrap
composes the public name. The Prometheus, Loki and Tempo cards all open that same
Grafana - its Explore screen pinned to the card's datasource - because only Grafana
publishes a port a browser can reach.

The Grafana card also carries a `customapi` widget on
`/api/health` - the one endpoint that needs no session or API key - so the tile shows the
storage state and the running version, which is what you compare against the image pin in
`docker-compose.yml` after a pull.

Only Grafana has a URL a browser can resolve; the
three backends are reached from inside it. See [observability.md](observability.md).

### Login

`https://<host>/` serves the dashboard behind a self-signed certificate that
`scripts/bootstrap.sh` issues, so expect a one-time browser warning. Port 80 redirects
to HTTPS.

The password gate is homepage v2's built-in one, and it is worth keeping: the page
lists every service on the box.

`HOMEPAGE_AUTH_PASSWORD` holds the plaintext, because
homepage hashes that env var itself but still needs the value.

```sh
bazelisk run //scripts:dashboard-password
```

```sh
bazelisk run //scripts:dashboard-password -- --prompt
```

Either form:

1. rewrites `.env`
2. recreates the container
3. verifies the new value landed

The script's job is keeping the secret out of shell history, `ps` and git, and leaving
`.env` at mode 600.

### Config files

`homepage/config/*.yaml` plus `custom.css` are bind-mounted read-only, so `git diff`
stays the record of dashboard changes, and the directory itself has to stay writable
because the app creates `logs/` inside it.

A new config file (`kubernetes.yaml`, ...)
needs its own mount line in `docker-compose.yml` before the app sees it.

`custom.css` lives in `/app/config` and is served by the allow-listed
`/api/config/custom.css` route. It styles the sign-in page too, so keep internal
hostnames out of it.

### What the gate checks

#### What the check runs

`//:validate` proves these files parse. `tests/homepage_config_check.py` reads them the
way the app does and fails on the mistakes that parse happily:

```sh
bazelisk test //tests:bats_homepage_config_test
```

#### Invariants across the configs

- every `{{HOMEPAGE_VAR_*}}` token has a key in `docker-compose.yml`, and every
  `HOMEPAGE_VAR_*` key is used by some config file
- every service and bookmark group has a `layout` entry, and every `layout` key names a
  real group; a `style: row` group's `columns` equals the number of cards it holds
- a card `href` is a token or a public URL, never a compose service name: the browser
  cannot resolve `http://coder:3000`, only the dashboard server can
- a `siteMonitor` or widget `url` names a compose service or a token, never a loopback
  or LAN-address literal, which would bake the LAN into git

#### The Observability group, card by card

- the **Observability** group, card by card: five cards, one per bundle service, each
  probing its own health path over compose DNS - `http://grafana:3000/api/health`,
  `http://prometheus:9090/-/healthy`, `http://loki:3100/ready`,
  `http://tempo:3200/ready`, `http://mimir:8080/ready`. Those four distroless containers
  ship no in-container healthcheck, so this probe is the only liveness read the stack has
  for them, and a badge pointed anywhere else is caught here
- the same group's links: every href rides a `{{HOMEPAGE_VAR_*}}` token and none carries
  a URL literal (Loki, Tempo and Mimir publish no port, so their two hrefs open
  `{{HOMEPAGE_VAR_GRAFANA_URL}}/explore` rather than a store nobody can reach), and no
  probe bakes a loopback or LAN address
- the group's place on the page: `Observability` has its own `layout` entry, renders as
  one `style: row` band whose `columns` equals the cards it holds, and sits after the
  **Host** group

#### The two GPU cards in the Host group

- both cards query the Prometheus HTTP API over the compose network - `http://prometheus:9090/api/v1/query`
  with the PromQL carried inline - and both badge on `http://prometheus:9090/-/healthy`.
  Neither badges an exporter: `OBSERVABILITY_ENABLED=false` starts no Prometheus, so both
  cards read `down` together with a stack that was never asked to run the bundle, which is
  the same honest signal the **Observability** band gives. A gauge nobody writes is a
  different answer - the query succeeds with an empty vector, so that one row stays blank
  while the badge still says `UP`
- the **Spark fleet GPU** card reads the DCGM series per box: `DCGM_FI_DEV_GPU_UTIL`,
  `DCGM_FI_DEV_FB_USED`, `DCGM_FI_DEV_GPU_TEMP`, `DCGM_FI_DEV_POWER_USAGE`. One `customapi`
  widget per field, because one widget is one endpoint, and four mappings each: the number
  of boxes reporting that field, reduced from the same response with `format: size`, then
  the three box rows
- no box is named in the file: the fleet target list is generated on the host by
  `//scripts:spark-monitor` into `observability/spark-targets/sparks.json`, which stamps
  every group with `hostname`, so `box 1` / `box 2` / `box 3` are positions in Prometheus'
  own sort of that label, not machines. It is the same rule that keeps `SPARKn_HOST` in
  `.env` instead of a `spark-1.lan` literal in a committed file (see the last bullet below)
- the **evo-t1 host GPU busy ratio** card reads the four `evo_t1_host_gpu_*` gauges the host
  sampler (`scripts/lib/probes/host_gpu.sh`) writes into the node_exporter textfile directory:
  `evo_t1_host_gpu_utilisation_pct`, `evo_t1_host_gpu_clock_mhz`,
  `evo_t1_host_gpu_power_watts`, `evo_t1_host_gpu_temp_celsius`. The Arc exports no DCGM
  series, so none of these can ride the fleet queries
- the busy row is a **ratio, not a measured utilisation**, and the card is titled for that.
  The gauge carries a `source` label with exactly two values. `source="intel_gpu_top"` is
  the busiest engine percentage, a measured reading. `source="freq_ratio"` is
  `gt_cur_freq_mhz` over `gt_max_freq_mhz` - the card's own clock against its own ceiling -
  which reads 100 for an idle GPU pinned at max and reads low for a busy one held down. The
  shipped sampler container holds no perf permission at all, so `freq_ratio` is what it
  produces every run; the row prints the label Prometheus reports (`from`), so the reader
  sees which of the two they are looking at rather than assuming the flattering one
- the real path is an operator grant, not a compose setting, and `docker-compose.yml`
  grants none of it: `intel_gpu_top` bind-mounted read-only into the sampler at the path
  `HOST_GPU_INTEL_GPU_TOP` names (the opt-in, unset by default), `CAP_PERFMON`
  (`CAP_SYS_ADMIN` below kernel 5.8), a seccomp posture that does not errno
  `perf_event_open` back, an AppArmor that leaves unprivileged perf_event alone with a host
  `kernel.perf_event_paranoid` that container's uid satisfies, and the card's `/dev/dri`
  node. With the grant the gauge flips to `source="intel_gpu_top"` with no change to this
  file; without it the probe runs the binary, gets nothing, logs one `warning:` naming
  `perf_event_open`, and publishes the labelled ratio
- the drop directory carries three names, not one: `host_gpu.prom` and the sampler's two
  dot-prefixed siblings `.host_gpu.prom.building` and `.host_gpu.prom.lock`. node_exporter
  parses only `*.prom`, which is why neither helper is named that way. `host-gpu-sampler`
  ships a healthcheck that goes unhealthy when `host_gpu.prom` stops advancing for more
  than 180 seconds, because a parked sampler otherwise stays `Up` and the card keeps
  graphing its last sample
- that sampler is not a daemon the host has to run: the `host-gpu-sampler` compose
  service, in the same `observability` profile, runs the script every 60 seconds and
  writes `/var/lib/node_exporter/textfile_collector`, which `node_exporter` mounts
  read-only at `/textfile` under `--collector.textfile.directory=/textfile`. So the
  bundle being up is what puts numbers on this card: with the profile off every row
  answers an empty vector, which is the same blank the card shows for a sensor the box
  does not carry

#### Widgets, bookmarks, icons, and search hosts

- no `block` customapi widget declares more than four mappings - the shipped bundle
  slices the list, so a fifth row silently never renders
- a bookmark's value is a list of single-key mappings carrying both `abbr` and `href`;
  written as a plain mapping the entry loads with a name and nothing else, because the
  app drops the keys it did not ask for
- a local `icon:` path is under `/icons/`, the one path the auth middleware exempts from
  the sign-in redirect
- a `search` widget with `provider: custom` carries a url ending in `=`, because v2.10.0
  appends the encoded query to whatever `url` says and has no `{{query}}` token
- a Spark URL in `docker-compose.yml` takes its host from an env var. The boxes are
  off-stack, so compose DNS cannot reach them and a hostname written here names a
  machine nobody owns: `SPARKn_HOST` in `.env` names each box once and compose
  composes the card's probe URL from it (see
  [config-updates.md](config-updates.md#spark-agent-model-group))

The suite also breaks each invariant in a scratch copy, so a check that has stopped
failing fails the build.

### After a recreate: revalidate once

v2.10.0 serves a prerendered page with the settings baked in, so a freshly created
container shows an empty default layout (`initialSettings {}`) until the config is
re-read. Click the refresh button in the header, or:

```sh
curl -k -X POST https://<host>/api/revalidate
```

A plain `restart` keeps the generated page, so day-to-day YAML edits need nothing.
New asset files do need a recreate (`up -d`), since `restart` keeps the old mounts.

### Host stats, and the docker socket

CPU, memory, CPU temperature and disk are host-wide through `/proc`. A network widget
only sees the container's own netns (`lo`/`eth0`) - `/sys/class/net` is namespaced, so
the host Wi-Fi NIC stays invisible even with `/sys` mounted. That tile reads `eth0`.

Those numbers are also series now: `node_exporter` reads the same `/proc` and `/sys`
read-only and `cadvisor` covers the containers, so the tile answers "what is the box doing
now, as the dashboard sees it" and the Grafana board answers "and what was it at 03:00".
The tile survives the bundle being off; the board does not.

Which board, exactly, is catalogued in [observability.md](observability.md) under
`## The dashboards`. The folder holds seventeen pages, and `evo-home` carries a link
tile for each of the other sixteen, so all seventeen are one click from home:

| Page | UID | What it answers |
|---|---|---|
| Stack host task manager | `evo-host-taskmanager` | What the box is doing as a machine |
| Containers | `evo-containers` | Which container is at fault |
| DGX Sparks overview | `evo-sparks-overview` | Which Spark needs looking at |
| One DGX Spark | `evo-spark-host` | Everything about one picked box |
| DGX Spark fleet | `evo-sparks-fleet` | The fleet as one number |
| GPU integrity | `evo-gpu-integrity` | Whether the GPUs are degrading: ECC, retired pages, XID, NVLink, throttling |
| Models | `evo-inference-models` | What callers see, per model |
| Inference backends | `evo-inference-backends` | What the router is doing, per deployment |
| Coder | `evo-coder` | How Coder is doing: workspaces, agents, builds, coderd API latency |
| EVO-T1 stack | `evo-home` | Start here: the hub of tiles, one per other page |
| Stack overview | `evo-stack-overview` | Is the monitoring still working |
| Observability plane | `evo-observability` | Is the monitoring plane itself healthy, service by service |
| Alerts | `evo-alerts` | What is firing and did it get out |
| Container logs | `evo-stack-logs` | What did a container say |
| Traces and service map | `evo-stack-traces` | Where did a request spend its time |
| LiteLLM proxy | `evo-litellm` | What did the proxy cost and do |
| Long window (Mimir) | `evo-long-window` | The trend over weeks, read from Mimir |

The question-to-page table lives there; this page stays about the dashboard and the
desktops.

The docker socket stays unmounted: service status comes from each service's API, which
avoids handing the dashboard a root-equivalent host credential.

The Hermes card in the
**Host** group is the same pattern (`siteMonitor` of `http://hermes:9120/api/status`);
the Hermes container itself *does* mount the socket - that credential lives there, not
here. See [hermes.md](hermes.md).

### Look

The layout follows the upstream README example - logo plus greeting top-left, boxed
resource tiles, clock, weather and search top-right, cards on a wallpaper.

The
wallpaper (`background.webp`) and the logo (`evo-t1.svg`) live in
`homepage/assets/icons/`, mounted at `/app/public/icons` and served as `/icons/...`.

Homepage's auth middleware exempts only that path from the sign-in redirect, which is
what lets the same wallpaper render on the login page, and is why `favicon` points at
`/icons/evo-t1.svg` too: a tab icon from anywhere else 307s to `/auth/signin`.

`disableIndexing: true` is the whole anti-crawler measure: the app then serves
`/robots.txt` with `User-agent: *` / `Disallow: /`, and writes no robots meta tag into
the page.

It matters only when `STACK_PUBLIC_HOSTS` gives the dashboard a public name -
the page already sits behind the password, and its paths should not reach a crawler
either.

## Kasm Workspaces

- **First boot:** `https://<host>:3000` - run the install wizard once.
- **After install:** the UI is on `https://<host>:4443`. Both ports serve TLS with the
  self-signed certificate Kasm's own installer generates, and plain `http://` reaches
  neither port.
- `KASM_UI_PORT` has to match on **both** sides of the port mapping. The daemon-side
  listener listens on that number, so the mapping is `4443:4443`.
- The image ships default users (`admin@kasm.local` / `user@kasm.local`); change them
  during the wizard.
- Kasm is a privileged Docker-in-Docker container, and privileged whether or not the
  observability bundle is on. The other privileged containers are `cadvisor`, which comes
  up only with the `observability` profile
  ([observability.md](observability.md)), and the opt-in workspace DinD sidecar. Keep Kasm
  LAN-only unless you have decided who may reach the public name
  (see [SECURITY.md](https://github.com/toxicoder/evo-t1-coder-stack/blob/main/SECURITY.md)).
- Losing the wizard after install is expected: use `:4443`. Resetting Kasm means
  removing the `kasm-data` volume, which destroys all Kasm config.
