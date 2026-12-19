---
title: LiteLLM model routing
description: "The model lane: the aliases in `litellm/config.yaml`, how a request picks a backend, and what happens when a Spark box goes down."
tags: [litellm, models, routing, spark]
---

# LiteLLM model routing

**What's on this page**

- The one front door every client dials, and why nothing else is published
- The three opt-in front doors beside it: which flag opens each, how the decision box is
  reached, and how one is turned off again
- The alias table, which backend each alias resolves to, and which aliases keep the session pin
- Tool calls: the measured limitation and the path that supports them
- Thinking levels: what `agent` bakes, and what the baked aliases change
- Routing inside the `agent` group, the four unpinned lanes (`agent-swarm`,
  `agent-explore`, `agent-review`, `agent-swarm-fast`), and the `agent` to `coder`
  fallback
- What pulls a dead Spark box out of rotation, how it comes back on its own, and what
  the container's own healthcheck does not do
- The four fast-compaction lanes, the one compaction alias per model family, and the
  proxy callback that moves one summary call of a session onto its family's tier
- The turbo and bench tiers: why the one-stream vLLM box is never a fan-out lane, why
  `bench` rides unpinned and its two singles do not, and why no bench alias names a
  model family
- Reading the routing back, and editing an alias safely

**What this enables**

- Moving a workload between the Arc iGPU and a Spark box without touching a workspace
- Diagnosing a wrong-backend answer from the routing rather than from the client

Deep reference for the model lane:

- the aliases in `litellm/config.yaml`
- how a request picks a backend
- what a pinned conversation does
- what happens when a Spark box goes down

Short version lives in [README.md](https://github.com/toxicoder/evo-t1-coder-stack/blob/main/README.md) ("LiteLLM model aliases"); this file is
the long version behind it. Symptom-first checks live in
[troubleshooting.md](troubleshooting.md).

Related: [coder-templates.md](coder-templates.md) (the templates that render
`~/.grok/config.toml`), [grok-build-and-agents.md](grok-build-and-agents.md) (the CLI and
the control-plane chat), [project-conventions.md](project-conventions.md).

## One front door

### Two doors, one key

- Workspaces and desktops always talk to one base URL,
  `http://host.docker.internal:4000/v1`, and pick a model alias. That is the
  host-gateway door.
- The control-plane chat agent dials the same proxy at `http://litellm:4000/v1`, over the
  compose network, from inside the `coder` container. That is the server-side door.
- Both doors authenticate with the same `LITELLM_MASTER_KEY` value.
- Inside a workspace the key travels as the `LITELLM_API_KEY` environment variable, which
  `~/.grok/config.toml` references by `env_key`, so no key byte lands in a file.

### What an alias is

- An alias is a `model_name:` entry in `litellm/config.yaml`, not a model.
- Every alias is a stable name. A workspace setting never has to change when a backend
  moves behind one.
- A rename or deletion is the edit that can reach workspaces: both
  `templates/*/grok-config.toml.tftpl` twins render the alias list into
  `~/.grok/config.toml`, a running workspace keeps the copy it rendered at start, and
  the next start re-renders it.

### Config keys that gate all of this

#### The two top-level blocks

- `model_list:` is the alias list; `router_settings:` is the routing.
- `routing_strategy: least-busy` is the picker;
  `optional_pre_call_checks: ["session_affinity"]` is the pinning layer above it.

#### Fallbacks and the cooldown rule

- `fallbacks:` has one entry per alias group in `model_list:` that declares a hop -
  every group except the five with nothing to fall back to (`coder`, `coder-fast`,
  `chat`, `bench-1`, `bench-2`). The compaction groups are among them:
  `compaction-fast` and `compaction-spark` hop to `agent-low` because an alias of the
  box they already share is already down when the hop fires, and `compaction-turbo`
  hops to the Spark fleet on the level a summary was after. The deployment ids in
  `litellm/config.yaml` are the roster those entries follow,
  and `bazelisk run //scripts:subagent-check` prints it as the verdict. The pinned lanes
  hop straight to `coder`, because those groups go down with exactly the same boxes; the
  unpinned ones hop one step further, through the lane that bakes their own level, so a
  lane that asked for `low` is not served an `xhigh` answer.
- `cooldown_time: 60` is how long a box that tripped the rate rule sits out, and it is
  also the fail window that rule counts over.
- There is no `allowed_fails` key in the config, and the absence is deliberate: naming it
  with a non-default number selects the counting branch of the cooldown decision instead
  of the rate rule, and that branch counts inside a window of `cooldown_time`.
  - The `allowed_fails: 40` and `cooldown_time: 5` this replaced therefore asked for 41
    failures inside 5 s, which is why it never fired.
  - Without the key the vendor's rate rule decides when a box stops being a candidate; see
    [what `cooldown_time: 60` is for](#what-cooldown_time-60-is-for-now).

#### What the health sweep does

- `background_health_checks: true` and `enable_health_check_routing: true` do the
  re-probing and then make the result decide routing, so recovery does not wait for
  user traffic to rediscover it.
  - They sit beside `health_check_interval: 120`, `health_check_staleness_threshold: 900`
    and `health_check_concurrency: 2`.
  - Those keys have to sit in `general_settings:`; `health_check_interval` and
    `health_check_concurrency` under `router_settings:` make the proxy raise `ValueError`
    at boot.
  - The concurrency is deliberately small: a probe is a real generation that carries the
    lane's baked `reasoning_effort`, and on a box whose prompt cache sits full it evicts
    a warm conversation to fit itself. See the TensorFold log section of
    [troubleshooting.md](troubleshooting.md).
- `health_check_ignore_transient_errors: true` is load-bearing rather than tidy. A box
  that is merely busy can answer a 16-token probe with a 429 or a 408, and with the
  key on those endpoints are dropped before the state is written
  (`proxy_server.py:3971-3974`) and again before the cooldown loop takes them
  (`proxy_server.py:4002-4006`). Flipping it off would cost a session-pinned
  conversation its warm box and that box's prompt cache its next prefill, over one
  slow probe.
- The nine single-deployment groups - the four Arc ones (`coder`, `coder-fast`, `chat`,
  `compaction-fast`) and the five new ones (`agent-turbo`, `deep-chat`, `compaction-turbo`,
  `bench-1`, `bench-2`) - carry `model_info.disable_background_health_check: true`, so the sweep
  drops them (`proxy_server.py:4116-4118`).
- A group's only deployment can never be pulled out by the health filter anyway - dropping
  it empties the candidate list, which is the `router.py:14177` fail-open - so the mark buys
  no routing, and it is not free: the same cycle cools what it marked
  (`proxy_server.py:4013`) and the cooldown list has no fail-open under this config, because
  the bypass at `router.py:12774` needs a policy the file refuses to set.
- `coder` is the terminal hop of every Spark lane, so a 401 or a 404 from a probe would park
  the fallback for `cooldown_time` with no user request having failed.
- Read the two functions in order and the family is exact: that pair clears
  `_is_cooldown_required` on its own named arms (`cooldown_handlers.py:239` and `:243`), and
  the arm at `:400-401` then cools it on the bare question of whether LiteLLM would retry
  the status, with no single-deployment guard -- `_should_retry` returns False for
  everything outside 408/409/429/5xx (`utils.py:6854-6880`).
- No other probe reply strands anything: 429 and 408 are skipped at the call site by
  `health_check_ignore_transient_errors` (`proxy_server.py:4001-4004`), any other 4xx is
  refused at `:248`, and a genuine 5xx clears the catch-all at `:252` only to fall through
  every base-case arm.
- That reading is the source's, not the harness's -- the arm which recorded
  `exception_status` 500 had the Arc unreachable, and `proxy_server.py:3999` derives the
  status with `getattr(original_exception,
  "status_code", 500)`, so a box answering no HTTP at all arrives pre-labelled retryable, and is
  vetoed at `:223-227` on its `APIConnectionError` text besides.
- The consequence that is measured, and which stands without the stranding argument: those
  eight no longer appear in the cached `/health` report at all, and eight of the 37 probes a
  cycle stop being paid.
- `health_check_staleness_threshold` has to be named because the shipped default does
  not follow the interval: it is `DEFAULT_HEALTH_CHECK_INTERVAL * 2`, 600 s whatever
  `health_check_interval` says (`router.py:993`), and it is the window the health filter
  trusts before it stops filtering. 900 s is what keeps a slow sweep from opening that
  window; see [how long it takes, and how it comes
  back](#how-long-it-takes-and-how-it-comes-back).

#### Retries and timeouts

- `num_retries: 2` covers a transient blip; moving off a busy box is routing's job, not
  the retry chain's. `request_timeout: 1200` is now the tightest deadline on the chain -
  the CLI's streaming idle allowance (`inference_idle_timeout_secs`) sits at 1800 s - so
  the proxy is the end that gives up first, at a full twenty minutes per attempt.
- `model_group_retry_policy:` gives the nine agent lanes and the five turbo and
  bench groups their own `RetryPolicy`. The
  reason it exists is narrow enough to be worth its own section below.

### When a box answers `NoRoom`

#### Why the router sees a connection error

TensorFold on the Spark boxes refuses an over-admitted stream with the Zig error value
`NoRoom`, delivered as an HTTP 500 body.

The OpenAI SDK hands that to LiteLLM with no int
`status_code`, which at the pinned `v1.102.1` puts it on the status-less branch of
`exception_mapping_utils`, so the router sees `APIConnectionError`.

`RetryPolicy` in that tag has no `APIConnectionErrorRetries` field.

`DefaultRetries` is the only field that can reach the error,
which is why each agent lane declares one:

```yaml
model_group_retry_policy:
  # one block per Spark group: agent, agent-low, agent-medium, agent-xhigh,
  # agent-swarm, agent-explore, agent-review, agent-xhigh-fast, agent-swarm-fast
  agent:
    DefaultRetries: 2
    ...
```

#### What to read before changing the block

Read these three facts before changing the block:

- The Spark groups the deployment ids in `litellm/config.yaml` define are independent and
  none inherits `agent`, so each needs its own six keys. The zeros pin the exceptions
  `DefaultRetries` would otherwise reach; at this
  tag `NotFoundError` has no field of its own, so without a policy a typo'd model id is
  retried on `DefaultRetries`.
- The policy covers the Spark lanes, the Spark summary target, the three turbo groups
  and the three bench groups. `coder`, `coder-fast`, `chat` and `compaction-fast` (the
  Arc group the cross-family summary override hops to) keep the plain `num_retries`
  path.
- These retries are instant and stay on the same box. A status-less exception means
  `_deployment_ids_to_skip_on_retry` excludes nothing and `_time_to_sleep_before_retry`
  returns 0 while any deployment is healthy, and on the five pinned groups the
  workspace-wide `x-litellm-session-id` pin sends every subagent of a workspace to one
  box anyway. The block makes a refusal less likely to surface. Relocation comes from the
  box and the fan-out.
  - The four unpinned lanes - `agent-swarm`, `agent-explore`, `agent-review` and
    `agent-swarm-fast` - are the exception: with no pin to name a box, each of their
    retries is re-placed by `least-busy` and can land on another one.

#### The two levers that move load

The two levers that actually move load off a shedding box:

1. The box-side reclaim switch. The recipe measured the same refusal going from
   "2 of 5 streams refused" to "5 of 5 admitted" (the 5 being that box's `PARALLEL` then, the figure `recipe_parallel` reads) once patch 0029 is live with
   `TF_FLASHNEXT_ADMIT_RECLAIM=1`. `//scripts:spark-configure --apply` owns the per-host
   override file those settings belong in, and `//scripts:spark-verify` already fails a
   box whose `max_batch_size` drifts from the fleet's `PARALLEL`. Asserting the
   admit-reclaim setting itself is still open work: neither script names that key today.
2. Keep what one workspace puts on one box at or under that box's `PARALLEL` - the figure
   `recipe_parallel` (`scripts/lib/spark_recipe.sh`) reads off the recipe line
   `scripts/spark-configure.sh` writes. A pinned lane sends the whole fan-out to the box its
   session key resolves to, so the width worth asking for there is that figure less one: one
   box's streams, minus the parent's own request.
   - The unpinned `agent-swarm` lane is what the writers ride by default, and the one that
     can afford a wider wave: a wave at the fleet's stream count - the swarm's
     `agent-swarm-spark-` deployments in `litellm/config.yaml` times the `PARALLEL` above,
     the product `bazelisk run //scripts:subagent-check` prints - spread by `least-busy` over
     those boxes fills each box's `PARALLEL` exactly, which is the difference between buying
     wall-clock and buying queue depth.
   - That default asks every box for all of its streams, and it reserves nothing for the
     parent's own request the way the one-box width above does. That is a deliberate trade
     rather than an oversight: the parent's conversation, the reader waves and the review
     pass all arrive on the same boxes and share those `PARALLEL` streams, so at the shipped width a
     single busy workspace can have the fleet fully subscribed and the last arrivals wait.
   - What makes that survivable is `limit_behavior = "queue"` holding the overflow instead
     of failing the spawn, so the cost of overshoot is a subagent's latency.
   - That width is `grok_subagent_max_concurrent`'s own shipped `default` (`templates/workspace/coder.tf:67`), the same on every lane
     whatever the operator picks there.
   - `grok_swarm_width` is the fleet's own ceiling, rendered as the `# fleet-width:` line
     beside `max_concurrent`, and the width a workspace gets only when it sets
     `grok_subagent_max_concurrent = null` on purpose. So an operator who shares the
     fleet shrinks it with two knobs, not one: `grok_swarm_width` moves the ceiling and
     `grok_subagent_max_concurrent` moves the width. Drop the first alone and the session
     still ships its own `max_concurrent` width, and a width past the fleet's stream count
     is refused by the box with `NoRoom`.
   - The ceiling line is push-derived. `bazelisk run //scripts:push-template` derives the
     width from the live fleet - the box count times the per-box `PARALLEL` that
     `recipe_parallel` (`scripts/lib/spark_recipe.sh`) reads - and when that number is
     fully derived, the recipe reachable and measured rather than a fallback, it forwards
     both `--var grok_swarm_width=<boxes x PARALLEL>` and
     `--var grok_fleet_note="<N> boxes x PARALLEL <M>"` as a pair, so the rendered
     `# fleet-width:` line carries the derivation: it reads
     `# fleet-width: 24 (3 boxes x PARALLEL 8)` instead of the bare `# fleet-width: 24`.
     Otherwise the push forwards neither and logs a note line, and the typed default stands.
     Both knobs are validated 1..64 in both template twins.
   - Each workspace boot re-checks that line against the live fleet. After writing the
     profile it counts the live `agent-swarm-spark-` deployments and compares the count
     with the box count baked in the parenthetical of the rendered `~/.grok/config.toml`
     fleet-width line. Drift prints exactly one line, `warning: fleet moved since push:
     baked <w> (<note>), live <n> boxes - re-push the template and restart (host:
     bazelisk run //scripts:push-template)`; a match prints nothing, and an unreachable
     proxy, a missing key, or a missing note prints exactly one `note: fleet probe skipped
     (<reason>)` line. The probe is fail-open and never fails the boot.
   - The two reader lanes spread the same way, and each group counts its own in-flight
     requests, but the box's `PARALLEL` streams are one pool that every alias arriving on it
     shares. Past the fleet's stream count the boxes have no streams left to give, whatever
     the lane - `bazelisk run //scripts:subagent-check` prints that count beside the width's
     verdict.
   - That same stream count is the budget of a whole tree, because `max_depth` (rendered from
     `grok_subagent_max_depth`, default 2, validated 1..3) lets a child spawn.
     - `reviewer`, `security-auditor`, `tester` and `documenter` name `spawn_subagent` in
       their `tools`, each of the four writing only its own deliverable - a test, a review,
       a page - and every mapper such a child raises holds a stream the same way its parent
       does, so
       a parent sums the in-flight `1 + spawns` over every task and keeps that total at or
       below the fleet's stream count (`fleet:` in the plan, 24 by default as `FLEET_DEFAULT`,
       the plan checker's own constant in
       `templates/common/ez-micro-plan.plan_check.py`). That default is derived rather than
       remembered: `fleet_stream_count` in `scripts/lib/spark_recipe.sh` multiplies the
       `agent-swarm-spark-` deployments in `litellm/config.yaml` by the per-box streams
       `recipe_parallel` reads off the recipe, `derive_fleet_width` in
       `scripts/subagent-check.sh` rescales that product onto the `--parallel` this run
       trusts, `profile_fleet_width` reads the `# fleet-width:` ceiling line back off the
       rendered profile, and `bazelisk run //scripts:subagent-check` prints both.
     - That checker refuses a wave whose cost passes the fleet, and the sum is a separate
       figure from the session cap `[subagents] max_concurrent` sets, because a grandchild
       opens its own session.
     - The box refuses an over-admitted stream the same way it refuses any other, with
       `NoRoom`.

#### Knobs that look right and do nothing

Two knobs that look right and do nothing here:

- `retry_after` is only a `min_timeout` and is never consulted while the group has healthy
  deployments.
- `fallbacks_by_model` does not exist in this tag (the proxy warns and ignores an unknown
  `router_settings` key, so a config that looks correct silently does nothing, which is why
  `//tests:bats_litellm_config_test` rejects it by name).

## The opt-in front doors

The least-busy proxy on `:4000` that [One front door](#one-front-door) describes is the
default front door, and it stays the default and unchanged: a workspace that names no
other door gets exactly the door it got before these shipped. Three more doors land beside
it in `docker-compose.yml`, all off by default, each one a compose profile that a single
flag gates. The mapping is 1:1, and the flags file is the inventory that names the three
(`config/flags.yaml.example:65-67`):

| Flag | Compose profile it gates | Image | Host port, default, and the key that moves it |
|---|---|---|---|
| `SWITCHYARD_ENABLED` (`config/flags.yaml.example:68`) | `switchyard` (`docker-compose.yml:551`) | `evo-t1-switchyard` (`docker-compose.yml:552`) | `4001`, moved by `SWITCHYARD_PORT` (`docker-compose.yml:570`) |
| `SWITCHYARD_API_ENABLED` (`config/flags.yaml.example:78`) | `switchyard-api` (`docker-compose.yml:592`) | `evo-t1-switchyard-api` (`docker-compose.yml:593`) | `4002`, moved by `SWITCHYARD_API_PORT` (`docker-compose.yml:610`) |
| `PAIR_ENABLED` (`config/flags.yaml.example:88`) | `pair` (`docker-compose.yml:635`) | `evo-t1-pair` (`docker-compose.yml:636`) | `1234`, moved by `PAIR_PORT` (`docker-compose.yml:647`) |

All three flags default off (`config/flags.yaml.example:69`, `:79`, `:89`), and `dev-stack`
adds a profile from its flag - each service's own header says so, "Off until the
switchyard profile is added by dev-stack from `SWITCHYARD_ENABLED`"
(`docker-compose.yml:544-545`).

### The switchyard door: `SWITCHYARD_ENABLED`

The door is the same two models this stack already routes, wrapped in the upstream NeMo
Switchyard plugin instead of the least-busy picker (`docker-compose.yml:542-543`). The
container listens on 4000 inside and publishes `${SWITCHYARD_PORT:-4001}:4000`
(`docker-compose.yml:570`), so the host-side door is :4001 by default.
`SWITCHYARD_PROFILE` picks the profile directory compose mounts read-only at
`/app/deployment`, defaults to `stage`, and that mount is the service's whole surface
(`docker-compose.yml:565-568`). Its health endpoint is `/health/readiness`.

### The switchyard-api door: `SWITCHYARD_API_ENABLED`

This door makes a route decision per chat request: it asks the decision model for a JSON
probability map over the configured options via a chat-completions call through the
LiteLLM pass-through, takes the argmax to pick the target model, then forwards the request
to the LiteLLM front door with the model name replaced. On classifier failure it fails
open to the first candidate. It dials LiteLLM at `http://litellm:4000/v1` over the compose
network (`docker-compose.yml:603`): the classifier call rides the `/v1/decisions`
pass-through under that root, and the forward is the `/v1` chat completions endpoint
beside it (`docker-compose.yml:600-602`). It listens on 4002 inside and publishes
`${SWITCHYARD_API_PORT:-4002}:4002` (`docker-compose.yml:610`), so here the host port and
the container port agree. `DECISION_MODEL` names the alias the classifier answers under,
default `nemotron-3.5-decision-8b` (`docker-compose.yml:607`). Its health endpoint is
`/health`, the one the container's own healthcheck probes (`docker-compose.yml:612`).

### The PAIR door: `PAIR_ENABLED`

PAIR (Personal AI Router) is a local-inference router that decides between its own
in-process engine and the upstream deployment per request
(`docker-compose.yml:627-629`). It refuses plaintext proxy connections from anything but
loopback, so it rides the host network and its listen port is the host port: there is no
publish line here by design (`docker-compose.yml:630-633` and `:642`). `PAIR_PORT`
defaults to `1234` (`docker-compose.yml:647`); upstream exposes no port knob, so that key
declares the wiring port rather than moving it, and with host networking the container
port is the host port (`docker-compose.yml:644-646`). Its state - model inventory, node
settings - rides the `pair-data` named volume so an image rebuild or a dev-stack reset
does not wipe it (`docker-compose.yml:1859-1860`).

### How the decision box is reached

The decision box is off-stack: it is not a compose service, and the proxy reaches it
through the two `pass_through_endpoints` entries under `litellm_settings:` in
`litellm/config.yaml` - `/v1/decisions` and `/v1/systemone`, both forwarding to
`os.environ/DECISION_OPENAI_URL` with `include_subpath: true` and the header
`Authorization: "Bearer os.environ/DECISION_API_KEY"`.

The two keys are read by the `litellm` service at `docker-compose.yml:451-452`:
`DECISION_OPENAI_URL` composes from `DECISION_HOST` (default `127.0.0.1`) and
`DECISION_PORT` (default `8889`), and `DECISION_API_KEY` defaults to `local-decision`.
The loopback default is deliberate: a stack that never deployed the model keeps valid
entries, and a request to the pass-through then fails at request time (connection
refused) instead of at startup (`docker-compose.yml:446-448`). `scripts/decision-deploy.sh`
writes the box's own env with the same names, so the `.env` edit is the only host-side
step (`docker-compose.yml:449-450`). `DECISION_MODEL` (default
`nemotron-3.5-decision-8b`, `docker-compose.yml:607`) is the alias the classifier answers
under on the box - the same value `decision-deploy.sh` serves with `--served-model-name`
(`docker-compose.yml:605-606`).

### Choosing a door per workspace

The Coder create-form parameter `model_front_door`, in both template twins, selects the
front door per workspace and defaults to `litellm`. The flags file names the same seam:
"the operator picks per workspace through the `model_front_door` template parameter"
(`config/flags.yaml.example:66-67`). A workspace that leaves the parameter alone rides the
default door; the three above are what a workspace that names them gets instead.

### Turning a door off again

Unset the flag and the profile stops: each flag carries the profile it gates as its
`compose_profile` key (`config/flags.yaml.example:73`, `:83`, `:93`), which is the
mechanism that keeps a plain `docker compose up` clean without the service
(`config/flags.yaml.example:53-54`), and `dev-stack` adds the profile from the flag
(`docker-compose.yml:544-545`). With the profile unselected the door's container does not
start and its port stops answering.

What stays is inert. The two pass-through entries in `litellm/config.yaml` and
the `DECISION_*` keys on the `litellm` service are not profile-gated: they stay in place
and stay resolved at startup whatever the flags say. At the shipped defaults the decision
URL is the loopback address that answers nothing (`docker-compose.yml:446-448`), so an off
door costs no boot failure and serves no traffic - the entries fail at request time, and
only if something dials them. Nothing in the default door's routing changes when one of
the three is turned off: those entries were never part of a route the `:4000` door takes.

## The alias table

Two placements, and the pin column that says which row is which. A `kept` row carries the
LiteLLM session pin, so one conversation and every subagent the session spawns behind it
resolve to the single Spark box that session id reached, and a wave dispatched there shares
one box's streams. A `lifted` row runs with no pin at all, so `least-busy` places each
request on the healthy box with the fewest requests in flight and a wave spreads over the
whole group instead of queueing behind one box.

| Alias | Model | Backend | Session pin, and what that placement buys | Structured tool calls |
|---|---|---|---|---|
| `agent` | `qwen4-35b-a3b-nvfp4` | `SPARK1/2/3_OPENAI_URL` (TensorFold on :8888 - one deployment per Spark box, optional; the box count is the `SPARKn_HOST` roster in `.env`, which `scripts/spark-configure.sh` enumerates and `bazelisk run //scripts:subagent-check` counts) | kept - no entry in `model_group_affinity_config` in `router_settings` in `litellm/config.yaml`, so the global `optional_pre_call_checks: ["session_affinity"]` in that same block resolves one conversation to one box; that buys that box's warm prefix cache, and it costs every subagent the session spawns that same one box; the default `grok_plan_lane` in both `templates/*/coder.tf` twins, which `[subagents.models]` in both `templates/*/grok-config.toml.tftpl` twins gives `plan` and `architect` | yes (measured) |
| `agent-low` | `qwen4-35b-a3b-nvfp4` | the same Spark boxes as `agent`, as its own group; thinking baked to `low` | kept - no entry in that map either, so the conversation holds the box its session id first reached, at `low` | yes (same model and boxes as `agent`) |
| `agent-medium` | `qwen4-35b-a3b-nvfp4` | the same Spark boxes as `agent`, as its own group; thinking baked to `medium` | kept - no entry in that map either, so the conversation holds one box, at `medium` | yes (same model and boxes as `agent`) |
| `agent-xhigh` | `qwen4-35b-a3b-nvfp4` | the same Spark boxes as `agent`, as its own group; thinking baked to `xhigh` | kept - no entry in that map, so the conversation holds one box at `xhigh`; `agent-review` is this lane with that one key removed | yes (same model and boxes as `agent`) |
| `agent-swarm` | `qwen4-35b-a3b-nvfp4` | the same Spark boxes as `agent`, as its own group of three deployments - `model_info.id` `agent-swarm-spark-1`, `agent-swarm-spark-2`, `agent-swarm-spark-3` in `litellm/config.yaml`; thinking baked to `xhigh` | lifted - `agent-swarm: []` in `model_group_affinity_config` replaces the affinity flags for this group alone, so no pin resolves and `least-busy` places each request on the healthy box with the fewest requests in flight; that is what lets a fan-out fill every box instead of one box's streams, and the width that wave meets is that triple of deployments times the `PARALLEL` each box serves - the figure `recipe_parallel` (`scripts/lib/spark_recipe.sh`) derives off the recipe `scripts/spark-configure.sh` writes and `bazelisk run //scripts:subagent-check` prints, never a number this page carries; the default `grok_subagents_lane` in both `templates/*/coder.tf` twins, which `[subagents.models]` in both `templates/*/grok-config.toml.tftpl` twins gives `general-purpose`, `implementer`, `documenter` and `tester` | yes (same model and boxes as `agent`) |
| `agent-explore` | `qwen4-35b-a3b-nvfp4` | the same Spark boxes as `agent`, as its own group; thinking baked to `low` | lifted - `agent-explore: []` in `model_group_affinity_config`, over the three deployments `agent-explore-spark-1/2/3`, so a wave of one-shot read-only children is placed across the fleet rather than queueing behind one box; the default `grok_explore_lane` in both twins, which `[subagents.models]` gives `explore` and `explorer` | yes (same model and boxes as `agent`) |
| `agent-review` | `qwen4-35b-a3b-nvfp4` | the same Spark boxes as `agent`, as its own group; thinking baked to `xhigh` like `agent` | lifted - `agent-review: []` in `model_group_affinity_config`, over the three deployments `agent-review-spark-1/2/3`, the same spread as `agent-swarm` at `xhigh`, so the skeptics dispatched in one turn land on every box at once; the default `grok_review_lane` in both twins, which `[subagents.models]` gives `reviewer` and `security-auditor` | yes (same model and boxes as `agent`) |
| `agent-xhigh-fast` | `qwen4-35b-a3b-nvfp4` | the same Spark boxes as `agent-xhigh`, as its own group; the same deployments, the same baked `xhigh`, and one call of the conversation the proxy callback moves to `compaction-spark`, the Spark family's own compaction group | kept - no entry in `model_group_affinity_config`, on purpose, as the comment beside `agent-swarm-fast: []` there says, so it pins exactly like `agent-xhigh` and keeps its warm box between turns; only the summary call leaves | yes (same model and boxes as `agent`) |
| `agent-swarm-fast` | `qwen4-35b-a3b-nvfp4` | the same Spark boxes as `agent-swarm`, as its own group; baked `xhigh`, and the same summary hop to `compaction-spark` | lifted - `agent-swarm-fast: []` in `model_group_affinity_config`, over the three deployments `agent-swarm-fast-spark-1/2/3`, the same spread as `agent-swarm`, with the summary hop on top | yes (same model and boxes as `agent`) |
| `compaction-spark` | `qwen4-35b-a3b-nvfp4` | the same Spark boxes as `agent`, as its own group of three deployments - `model_info.id` `compaction-spark-spark-1/2/3` in `litellm/config.yaml`; thinking baked to `low`, the output ceiling every Spark group carries at 73728; the Spark family's compaction target - the group the proxy callback serves the Spark lanes' summary calls to by default | lifted - `compaction-spark: []` in `model_group_affinity_config`: the hop's call carries the session's id, so a kept pin would send every summary of one workspace to the one box that answered its last one, and a summary is one shot with no warm prefix to keep; least-busy spreads the three | none declared - the router strips `tools`, `tool_choice` and `reasoning_effort` from the call it moves, and a summary wants plain text |
| `coder` | `qwen2.5-coder:32b` | local IPEX-LLM Ollama (Arc 140T) | kept the same way - no entry in that map - but it is one deployment on the one Arc box (`model_name: coder` in `litellm/config.yaml`), so the pin has no second box to choose between | no (measured) |
| `coder-fast` | `qwen2.5-coder:14b` | local IPEX-LLM Ollama | kept the same way, and likewise a single Arc deployment (`model_name: coder-fast`), so placement is fixed either way | no (measured) |
| `compaction-fast` | `qwen2.5-coder:14b` | local IPEX-LLM Ollama (Arc); the cross-family summary target - `EVO_T1_FAST_COMPACTION_TARGET=compaction-fast` still moves every default lane's summary here, and the shipped default names no family on it: the Spark lanes compact on `compaction-spark`, the turbo lanes on `compaction-turbo`; not a client choice - no `[model.*]` block, no `local.model_choices` entry, and no Coder Agents chat model row names it | kept the same way, and one Arc deployment named `compaction-fast-arc` in `litellm/config.yaml`, so there is nothing for a pin to decide | no (measured on these weights, as on `coder-fast`) |
| `chat` | `qwen2.5:7b` | local IPEX-LLM Ollama | kept the same way, and one Arc deployment (`model_name: chat`), so the pin decides nothing here either | yes (measured) |
| `agent-turbo` | `/models/Qwen3.8-27B-NVFP4` - the served id verbatim, because this box validates it | vLLM on the turbo box (`TURBO_OPENAI_URL`, one deployment `model_info.id` `agent-turbo-1` in `litellm/config.yaml`); thinking baked to `xhigh` | kept - no entry in `model_group_affinity_config`, so the global `optional_pre_call_checks: ["session_affinity"]` applies and, with one deployment, decides nothing; that is the shape the box needs, since it holds roughly one stream and joining a multi-deployment group would make `least-busy` prefer it; its conversation-summary call hops to `compaction-turbo` | yes (measured) |
| `deep-chat` | `/models/Qwen3.8-27B-NVFP4` - the served id verbatim, same as `agent-turbo` | vLLM on the turbo box (`TURBO_OPENAI_URL`, one deployment `model_info.id` `deep-chat-1` in `litellm/config.yaml`); thinking baked to `medium`, the shape the alias stands for on a box where the bake is a label; the same `max_tokens: 73728` output ceiling the other two turbo groups carry, since the three groups answer from one box | kept - no entry in `model_group_affinity_config`, and one deployment leaves the pin nothing to choose; it is registered as a Coder Agents chat model and offered in both create-form dropdowns, and its conversation-summary call hops to `compaction-turbo` | yes (same box and weights as `agent-turbo`) |
| `compaction-turbo` | `/models/Qwen3.8-27B-NVFP4`, the same weights as `agent-turbo` with no baked `reasoning_effort`; the turbo family's compaction target - the shipped default for `agent-turbo`'s and `deep-chat`'s summary calls - and the opt-in target of `EVO_T1_FAST_COMPACTION_TARGET`; not a client choice | the same turbo box (`TURBO_OPENAI_URL`), as its own group; one deployment `model_info.id` `compaction-turbo-1` | kept - absent from that map, and one deployment again leaves the pin nothing to choose | yes (same box and weights as `agent-turbo`) |
| `bench` | whatever GGUF that box has loaded - the runtime never reads the request id, so `model: openai/evo-x2-bench` is a deliberate placeholder | llama.cpp `llama-server` on both EVO-X2 boxes (`EVOX2_1_OPENAI_URL`, `EVOX2_2_OPENAI_URL`); two deployments, `model_info.id` `bench-llama-1` and `bench-llama-2` | lifted - `bench: []` in `model_group_affinity_config` replaces the affinity flags for this group alone, so `least-busy` places each request on the box with fewer requests in flight; with a box that may be down for a model swap that is what keeps the alias answering | yes (measured) |
| `bench-1` | whatever GGUF the first box has loaded - same inert request id | llama.cpp on the first EVO-X2 box (`EVOX2_1_OPENAI_URL`); one deployment `model_info.id` `bench-1-llama-1` | kept - no entry in that map, and one deployment on one machine leaves the pin nothing to choose; it is the first hop of `bench`'s chain, so being a fixed address is the job | yes (measured) |
| `bench-2` | whatever GGUF the second box has loaded - same inert request id | llama.cpp on the second EVO-X2 box (`EVOX2_2_OPENAI_URL`); one deployment `model_info.id` `bench-2-llama-1` | kept the same way, the second hop of `bench`'s chain | yes (measured) |

### Pinning and wave width

The pin column above is the whole of a wave's width, and the rule a fleet dispatch
rests on is four sentences:

- The parent conversation stays on `agent-turbo`: the session lane is the pinned,
  one-stream box by design, and its warm prefix between turns is the reason the pin
  exists ([the turbo tier](#the-turbo-tier-agent-turbo-deep-chat-and-compaction-turbo)).
- Writer and fan-out roles must ride unpinned lanes: `agent-swarm` for the writers,
  `agent-explore` for the mappers and `agent-review` for the skeptics. Those three are
  the lifted rows, so `least-busy` spreads a wave over every box the group places
  instead of queueing it behind one.
- A session-pinned writer lane silently caps the useful width at that one box's
  `PARALLEL` streams: the wave goes out at full width and everything past that box
  waits on it while the other boxes stay reachable and idle. Check the lane a session's
  writers ride with `bazelisk run //scripts:subagent-check` - its `-> the lanes` phase
  names it - and lift the pin for any wave of two or more children. The split is worked
  at 12 wide under [the Spark rows](#the-spark-rows).
- The rollback is one variable: `--var grok_subagents_lane=agent` re-pins the writers
  to one box. The unpinned `agent-swarm` default is the normal path.

### Reading the table

#### The Spark rows

- The `agent` row is ONE model group with three deployments, one per Spark box,
  all equal.
- The eight `agent-*` rows are that same lane with a thinking level baked into
  `litellm_params.reasoning_effort`. qwen4-35b-a3b-nvfp4 answers `low`, `medium`, `high`
  and `xhigh`, but the baked aliases stay a trio - there is no `agent-high` group - so the
  level is a name to pick rather than a knob to turn, and `agent-low` / `agent-medium` /
  `agent-xhigh` are how the level reaches Coder Agents: its model dropdown chooses an
  alias, not a request parameter, and a `high` conversation rides the `agent` group with
  the level set per request.
- The `agent-explore` and `agent-review` rows are the same idea aimed at a fleet role rather
  than at a person in that dropdown - see
  [the fan-out lanes](#the-fan-out-lanes-agent-explore-and-agent-review).
- `agent` is not the unthinking default. It bakes `reasoning_effort: xhigh`, so a
  Coder Agents chat on the default alias thinks hard, and `agent-xhigh` asks the
  box for the same level by name. A `reasoning_effort` the client sends in the
  request still wins over the baked one.
- Those eight groups reuse the same `SPARK1/2/3_OPENAI_URL` / `SPARK_n_API_KEY` pairs as
  `agent`. They are separate model groups on the same hardware, not eight more boxes:
  routing state is per group, so least-busy's counters and the session pin are computed
  inside a group and two chats on different aliases can land on the same box at once.
- What does not change is the box - one box's `PARALLEL` of full 262144-token streams in
  total, whichever aliases arrive on it (`recipe_parallel`,
  `scripts/lib/spark_recipe.sh`). This is not the "two deployments on one box" mistake
  below, which is about a single group counting two URLs on one machine as two machines.
- The three rows after `agent-xhigh` differ from the four above them in routing state
  only: same model, the same boxes, the thinking level each row names, and no session
  pin. See
  [the swarm lane](#the-swarm-lane-agent-swarm) and
  [the fan-out lanes](#the-fan-out-lanes-agent-explore-and-agent-review).
- The two rows after those are not new lanes. `agent-xhigh-fast` is `agent-xhigh` and
  `agent-swarm-fast` is `agent-swarm`, deployment for deployment, and what differs is
  where one call of the conversation is answered - the CLI's summary request, which a
  proxy callback re-serves from `compaction-spark`, the Spark family's own compaction
  group at thinking `low`, and from `agent-low` when the summary is too big for that
  group's window. See
  [the fast-compaction lanes](#the-fast-compaction-lanes-agent-xhigh-fast-agent-swarm-fast-agent-turbo-and-deep-chat).
- Read down that pin column and the ten Spark rows split five and five. `agent-swarm`,
  `agent-explore`, `agent-review`, `agent-swarm-fast` and `compaction-spark` are the five
  that carry an empty
  entry in `model_group_affinity_config` in `router_settings` in `litellm/config.yaml`, which replaces the
  affinity flags for that group alone, so no pin resolves and `least-busy` places every
  request. `agent`, `agent-low`, `agent-medium`, `agent-xhigh` and `agent-xhigh-fast` are the
  five absent from that map, so each keeps falling back to the global
  `optional_pre_call_checks: ["session_affinity"]` in that same `router_settings` block and one
  session id resolves to one box for the life of the conversation.
- What that split costs a wave, worked at 12 wide as an example only: the width a session
  really dispatches at is the `slot ceiling = <n>` line `bazelisk run //scripts:subagent-check`
  prints under `-> the ceiling`, and the ceiling that wave meets is the fleet's own stream
  count that same run prints under `-> the width` (swarm deployments x PARALLEL), so read both
  figures there rather than remembering them here. On any of the five lifted aliases
  `least-busy` spreads the wave across every `id: agent-swarm-spark-` deployment in
  `litellm/config.yaml` - the box count `fleet_stream_count` multiplies by the per-box figure
  `recipe_parallel` reads (`scripts/lib/spark_recipe.sh`) off the recipe line
  `scripts/spark-configure.sh` writes - so each box is asked for its share of the wave and the
  ceiling that wave meets is the fleet's stream count. On any of the five kept aliases all 12
  carry that workspace's one `x-litellm-session-id` and resolve to the single box that key
  reached, so the useful width there is one box's `PARALLEL` - the same `recipe_parallel`
  figure, which that CLI prints when it prices a session-pinned lane under `-> the lanes` - and
  everything past it waits on that box while the other boxes stay reachable and idle. The four
  Arc rows are pinned the same way and it decides nothing there, because each is a single
  deployment.

#### The Arc summary row

- `compaction-fast` is the cross-family summary target - the group
  `EVO_T1_FAST_COMPACTION_TARGET=compaction-fast` moves every default lane's summary
  to - and a row no template offers a client: no
  `reasoning_effort` line, no tool-calling flags, and `max_input_tokens: 32768` rather
  than the Spark rows' 262144, because a summary is prose and 32768 is the honest
  window of those weights. The shipped default names no family on it: the Spark lanes
  compact on `compaction-spark` and the turbo lanes on `compaction-turbo`.

#### The turbo and bench rows

- The six rows after the Arc ones are neither Spark nor Arc: `agent-turbo`,
  `deep-chat` and `compaction-turbo` are three groups on the one vLLM box, and
  `bench`, `bench-1` and `bench-2` are the two llama.cpp EVO-X2 boxes - the pair,
  then each box on its own.
- Only `bench` carries an entry in `model_group_affinity_config`. The other five are
  absent from that map exactly as the five pinned Spark lanes are, and in each of those
  five cases there is one deployment for a pin to choose between, so it decides nothing.
- The pin column and the probe column are the two that carry weight on these rows, and
  both follow from the deployment count, not from the box; see
  [the turbo and bench tiers](#the-turbo-tier-and-the-bench-tier).
- The `Model` column on the three bench rows says "whatever GGUF that box has loaded"
  because that is what the runtime reports; see
  [why no bench alias names a model family](#why-no-bench-alias-names-a-model-family).

#### What the backend has to match

- The Spark boxes serve TensorFold's OpenAI-compatible `/v1` and nothing else: Ollama
  runs on the Arc, so a Spark box never sees the Ollama protocol.
- `model:` is sent to the backend verbatim, so `qwen4-35b-a3b-nvfp4` has to match the
  served id byte-for-byte, case and hyphens included. The turbo box is the same way:
  vLLM validates the id it is asked for, so `agent-turbo` carries
  `/models/Qwen3.8-27B-NVFP4` exactly.
- The llama.cpp boxes on the bench tier are the exception: that runtime answers from
  whichever GGUF is loaded and never reads the requested id, so the `model:` line there
  is inert by design. See
  [why no bench alias names a model family](#why-no-bench-alias-names-a-model-family).
- The `agent` lane deliberately carries the `openai/` provider prefix. `ollama_chat/`
  would route those boxes through the Ollama-specific code path, and `api_base` has to
  include `/v1`.

## Tool calls: the measured limitation

### What was measured

- The Qwen2.5-Coder weights do not emit structured tool calls on this runtime.
- Measured against this box's IPEX-LLM Ollama, whose bundled `ollama` is 0.9.3.
- A request carrying `tools` for `qwen2.5-coder:32b` or `:14b` comes back as plain text,
  `finish_reason: "stop"`, and no `tool_calls` field at all.
- It behaves that way on both `/api/chat` and `/v1/chat/completions`.
- The model writes the JSON call into the message body, which no agent driver can consume.
- `qwen2.5:7b` on the same runtime does return a real `tool_calls` array.
- So the limitation tracks the model, not the runtime.
- The three new boxes were measured the same way on 2026-12-06 and all three return a
  real `tool_calls` array, so the two sentences above describe those Arc weights and the
  Spark lane, not every local backend. The five new deployments carry
  `supports_function_calling` and `supports_tool_choice`.

### What agent mode needs

- Agent mode therefore needs either the Spark `agent` lane or the small `chat` model.
- Grok Build defaults to `agent-turbo`; Cline, Roo and Kilo default to `agent`.
- `scripts/coder-agents.sh` registers `agent` (the default, with `chat` standing in when the
  Spark lane is dark), `agent-low`/`agent-medium`/`agent-xhigh`, `agent-swarm`,
  `agent-turbo`, `deep-chat`, `bench`/`bench-1`/`bench-2`, and `chat`
  as Coder Agents chat model configs, for the same reason: an agent turn without callable
  tools cannot browse or edit, so registering `coder` or `coder-fast` would only add a
  visibly broken model to the pickers.
- Every Spark alias drives tools, so any of them could be registered; only the five above
  are - the thinking aliases are there to make the level selectable from that picker,
  while
  `agent-explore` and `agent-review` answer a parent's dispatch rather than a person at the
  dropdown, so registering them would add two names nobody types.
- The two Spark fast-compaction lanes are absent for a mechanical reason of the same
  kind: the hop
  keys on the summary instruction the Grok CLI appends, and the aibridge behind this
  dropdown never sends one, so a chat on `agent-xhigh-fast` is a chat on `agent-xhigh`
  wearing a longer name. `deep-chat` is the exception among the four default compaction
  lanes: it is a chat a person picks, the hop only fires on a CLI summary call, and an
  Agents chat on it is a chat on the turbo box at `medium`.

## Routing inside the `agent` group

### One group, three deployments

- Three deployments, one per Spark box, and no `order:` tier. A tier would make the
  lower boxes unreachable while any tier-1 box stayed healthy.
- Spreading across every reachable box is the point of running three of them, each serving
  its `PARALLEL` full 262144-token streams (`recipe_parallel`,
  `scripts/lib/spark_recipe.sh`). Pinning only narrows the candidate list first.
- One endpoint per box, one box per endpoint. Never point two deployments, or two
  aliases, at the same physical machine: the proxy counts deployments, not machines.

### The picker: least-busy

- `least-busy` picks the deployment carrying the fewest in-flight requests out of a list
  that some filter already made healthy. It has no health input of its own, and that is
  the one thing to know before trusting it to spread load.
- Its counters are raised before the call (`router_strategy/least_busy.py:120`) and given
  back on the failure hook (`:129`, `:143`), so a box that refuses every request sits at
  zero -- and `_least_busy` (`:83`) returns the FIRST deployment at the minimum. A dead box
  listed first in a group is therefore the preferred target, not the avoided one:
  unfiltered, `least-busy` prefers it over a healthy box.
- What pulls it out is the health filter that runs ahead of the strategy, which is the whole
  subject of [when a Spark box goes down](#when-a-spark-box-goes-down-and-comes-back).
- Its counters are per deployment and expire after a hardcoded 3600 s; there is no
  `routing_strategy_args` block to set, and `ttl` there would be a paste from newer docs.
- It decides only for unpinned traffic: the affinity pin below resolves first, and
  `least-busy` runs when nothing is pinned, when the pinned deployment is unhealthy or in
  cooldown, and for any request with no session id. Every `agent-swarm`,
  `agent-explore`, `agent-review` and `agent-swarm-fast` request is unpinned traffic,
  which is the whole of those four lanes.
- Health checks, cooldowns and those counters all attribute per deployment through
  `model_info.id`, which is why each box carries a unique id: `agent-spark-1`,
  `agent-spark-2`, `agent-spark-3`.
- Each thinking group, the swarm group, the two fan-out groups, the two fast groups and
  the Spark summary target carry
  their own triple - `agent-low-spark-1/2/3`, `agent-medium-spark-1/2/3`,
  `agent-xhigh-spark-1/2/3`, `agent-swarm-spark-1/2/3`, `agent-explore-spark-1/2/3`,
  `agent-review-spark-1/2/3`, `agent-xhigh-fast-spark-1/2/3`, `agent-swarm-fast-spark-1/2/3`,
  `compaction-spark-spark-1/2/3`
  - so the same physical box is a separate deployment, with its own health state and its own
  in-flight counter, inside every group it belongs to.
- `compaction-fast` needs no triple: the Arc is one box and its single deployment is
  `compaction-fast-arc`.
- A cooled box therefore stays visibly out of `healthy_deployments` instead of blending
  into the group's aggregate stats.

### The pin: session_affinity

- `session_affinity` sits above the picker, in `router_settings.optional_pre_call_checks`,
  and it arms the router's `DeploymentAffinityCheck`. Checked on LiteLLM 1.102.1.
- One conversation from one client sticks to the box that answered its first turn, for as
  long as that box stays healthy.
- The pin idles out after 1 h (3600 s) without a request, and every request refreshes it.
  It bounds idle time between requests, not conversation length.
- A conversation that goes quiet for longer than the TTL may move.
- A busy pinned box sheds its own overflow in its own scheduler instead of queueing
  inside the proxy.
- The trade is deliberate: stickiness buys prefix-cache locality and one predictable box
  for the whole conversation, so one workspace's agent loop can sit on a busy box.

### The swarm lane: `agent-swarm`

#### Why this lane carries no pin

The fifth Spark group, and the first of the four that carry no pin. Same
`openai/qwen4-35b-a3b-nvfp4` on the same three boxes -- that count is one
`agent-swarm-spark-<n>` deployment per box in `litellm/config.yaml`, which is what
`fleet_stream_count` in `scripts/lib/spark_recipe.sh` counts and what
`bazelisk run //scripts:subagent-check` prints as the fleet's stream count -- same baked
`xhigh`, same tool-calling flags and 262144 window - the
difference is routing state only, so no pin resolves and every request goes to the global
`least-busy` picker, landing on the healthy box with the fewest requests in flight.

#### The one key that lifts the pin

One key lifts the pin; apart from that key and the group's own deployment, retry-policy
and fallback entries, nothing in the config distinguishes it from the five pinned lanes:

```yaml
router_settings:
  model_group_affinity_config:
    agent-swarm: []
```

At the pinned `v1.102.1` tag that key is a real `Router.__init__` argument and is not in
`ROUTER_SETTINGS_MANAGED_OUTSIDE_CONFIG`, so `config.yaml` reaches it, and its valid flags
are exactly `deployment_affinity`, `responses_api_deployment_check`, `session_affinity`
and `encrypted_content_affinity`.

An entry REPLACES the global flag list for the group it names rather than adding to it, so
the empty list means no affinity check of any kind runs for `agent-swarm`. Every group
absent from the map keeps falling back to the global `["session_affinity"]`, which is why
the five lanes a conversation rides still pin exactly as they did. Setting the key also
self-arms the affinity callback, so those groups keep pinning.

This key is the opt-out; a client header is not. An empty or short `x-litellm-session-id`
does not skip the pin at this tag - that header is read verbatim at any length, and only
the generic `x-<vendor>-session-id` family is shape-checked - so a caller that tried to
spread by sending an empty value would collapse every swarm request onto one shared pin.

Two facts not to get wrong:

- It has no pin, and that is what makes it the wrong home for a long single-thread
  conversation. Pinning buys prefix-cache locality; without it the next turn may be
  prefilled on a different box and pay prefill again. A chat, an orchestrator, or
  anything whose turns share a warm prefix belongs on `agent`. The lane is for
  independent parallel work - subagents, batch edits, one-shot jobs, which is also why
  the two reader lanes below lift the pin the same way.
- The spread is bought by removing a pin, not by adding a proxy queue or a cap. There is
  still no `rpm`, `tpm` or `max_parallel_requests` anywhere in the config, and
  `queue_class`, `queue_class_config` and `enable_queue` do not exist at this tag. A
  saturated box keeps shedding load in its own scheduler; the proxy parks nothing behind
  an in-memory semaphore.

That is what the lane exists for: an unpinned wave reaches the stream count of the whole
fleet, where a pinned workspace only ever reaches the streams of the one box its key
resolves to. Neither figure is written down here - the box count is the `agent-swarm-spark-`
deployments in `litellm/config.yaml`, the per-box figure is `recipe_parallel`
(`scripts/lib/spark_recipe.sh`) reading the recipe line `scripts/spark-configure.sh`
writes, and `bazelisk run //scripts:subagent-check` prints that product beside the width's
verdict.

### The fan-out lanes: `agent-explore` and `agent-review`

#### Why a child does not need the pin

The sixth and seventh Spark groups, `agent-explore` and `agent-review`, lift the same pin
the swarm lane lifts, and for the same reason taken one step further: both serve a child
that answers once. The `explore` type and the seeded `explorer` agent dig for evidence and
return a digest; `reviewer` and `security-auditor` read what landed and return findings.

Neither carries a long warm prefix into a next turn, so the prefix-cache warmth the pin
protects is worth nothing here, while its cost is paid in full - the parent loop and every
child it spawns carry that workspace's one `x-litellm-session-id`, so a pinned wave of six
resolves to a single deployment and waits on that box's `PARALLEL` admission slots while
the other two boxes sit reachable and under-offered.

#### The review panel is a wave too

That check is a panel of three skeptics dispatched in one turn - the requirements angle,
the proof angle that re-runs the producers' own `done:` commands, and the adversary angle -
each riding `agent-review`, each owning no file, and each running three read-only mappers
of its own at minimum under `max_depth` 2, with more going out while the tree budget still
has free streams.

Three spawners with the floor's three mappers each is a 12-stream what-if this page does the
arithmetic for, priced against the fleet's stream count rather than a figure written down
here - `bazelisk run //scripts:subagent-check` prints that count - and it fits beside a
parent still holding its own conversation. The panel is cheap precisely because the writers
have all landed by the time it runs: the fleet is then idle, and both the skeptics and the
mappers they spawn are unpinned traffic that `least-busy` can place on every box of the swarm
at once.

The baked level is the only thing that separates them. An explore child is a lookup, so it
takes `low` and answers fast; a review child is the check that a landed claim is actually
true, so it takes the `xhigh` `agent` itself carries. Each names itself with an empty flag
list beside the swarm lane's in `model_group_affinity_config` in `litellm/config.yaml`, and declares its own six-key
`model_group_retry_policy` block, because a group inherits nothing from its siblings.

#### What the lift costs

What the lift costs is what it costs the swarm lane, said plainly: a second turn of the
same conversation is not sticky, so it may be prefilled on a different box and pay prefill
again. For a child that answers once there is no second turn to pay for; point a
conversation at these aliases and there is.

A long single-thread chat, an orchestrator, or anything whose turns share a warm
prefix belongs on `agent`.

#### Rolling one lane back alone

Each reader lane is the default for its own role and is set by its own template
variable, so either rolls back alone without moving the other or the writers'
`agent-swarm` default:

| Lane | Role it carries | Default | `--var` that puts it back on a pinned lane |
|---|---|---|---|
| `agent-explore` | the built-in `explore` type and the seeded `explorer` | `agent-explore` | `--var grok_explore_lane=agent-low` keeps the level and the pin; `=agent` sends mapping work at full depth |
| `agent-review` | the seeded `reviewer` and `security-auditor`, which carry the independent review of a multi-file change | `agent-review` | `--var grok_review_lane=agent-xhigh` keeps the level and the pin; `=agent` matches the parent exactly |

#### Where the lane variables live

The variables are declared in `templates/workspace/coder.tf:24-52` and its devcontainer
twin, and they are what fills `[subagents.models]` in
`templates/workspace/grok-config.toml.tftpl`. The fan-out width rides a different variable
and does not follow any of these three: it is `grok_subagent_max_concurrent`'s own
shipped `default` (`templates/workspace/coder.tf:67`).

`main.tf` renders that through
`grok_subagent_max_concurrent = var.grok_subagent_max_concurrent != null ? var.grok_subagent_max_concurrent : var.grok_swarm_width`,
and the `: var.grok_swarm_width` arm of the ternary answers only a caller that passes null
on purpose - the quote is the opt-in, not the source of the width.

- `grok_swarm_width` (its own `default = 24` at `templates/workspace/coder.tf:57`) is the fleet's own ceiling, rendered as the
  `# fleet-width:` line beside `max_concurrent`. A push that measured the recipe forwards
  `grok_fleet_note` with the width as a pair, and the rendered line then carries the
  derivation in parentheses; both width knobs are validated 1..64 in both template twins.
- The lane decides placement, not width - what a pinned lane changes is where those requests
  land, and one box only ever admits its `PARALLEL` of them, the figure `recipe_parallel`
  (`scripts/lib/spark_recipe.sh`) reads off the recipe line `scripts/spark-configure.sh`
  writes.
- The workspace side of that seam is
  [grok-build-and-agents.md](grok-build-and-agents.md#the-fan-out-seam).
- A contributor home names the same three lanes with `GROK_EXPLORE_LANE`, `GROK_PLAN_LANE`
  and `GROK_REVIEW_LANE` for `//scripts:seed-dev-env`.
- Neither lane is registered as a Coder Agents chat model, so a pin is the only way onto
  either one.

### The fast-compaction lanes: `agent-xhigh-fast`, `agent-swarm-fast`, `agent-turbo` and `deep-chat`

Four lanes, and the only four whose summary call the proxy moves by default: the
eighth and ninth Spark groups `agent-xhigh-fast` and `agent-swarm-fast`, and the
two turbo lanes `agent-turbo` and `deep-chat`.

Everything else about the two Spark aliases is their parent: `agent-xhigh-fast` is
`agent-xhigh` - three equal `openai/qwen4-35b-a3b-nvfp4` deployments, `xhigh` baked, the
session pin kept - and `agent-swarm-fast` is `agent-swarm`, the same boxes with the
pin lifted for it alone among the new lanes.

The ten Spark lane groups are now
`agent agent-low agent-medium agent-xhigh agent-swarm agent-explore agent-review
agent-xhigh-fast agent-swarm-fast compaction-spark`, beside the three turbo groups
`agent-turbo deep-chat compaction-turbo`, the Arc group `compaction-fast`, and the
bench trio.

#### What the hop is

What the hop is: on those four aliases, the proxy recognises the CLI's
conversation-summary call and re-serves it from the compaction group of the alias's
own family - `compaction-spark`, the same three Spark boxes at thinking `low`, for
the two Spark lanes, and `compaction-turbo`, the same turbo box without its baked
level, for the two turbo lanes - and from `agent-low` when the summary is too big for
the family target's window.

That is where the speed comes from - a Spark lane answers at the thinking level it
bakes and a summary does not need it; on the turbo box the level is a label, and
what the hop buys there is a group that shares no routing state with the
conversation.

The CLI appends its summary instruction as the last turn of the body - the
auto-compaction ask, or the `/compact` one wrapped in a `<summary_request>` tag - and the
callback matches a stable clause inside whichever one it sees,
`produce a faithful, concise summary of the conversation so far` and
`summarize the conversation so far`, in a turn short enough to be the instruction itself.

It reads that ask nowhere else in the body: the system prompt rides every turn of the
session, so matching there would move a whole conversation to the summary target the moment
an operator pasted one of those sentences into a workspace rulebook.

It reads it from whichever key the protocol carries the turns under - `messages` for
Chat Completions and Anthropic Messages, `input` for a model whose `api_backend` is
`responses` - so the hop does not quietly stop working on a protocol choice.

A recognized ask is
rewritten to the target model, with `tools`, `tool_choice` and `reasoning_effort` dropped
from it: a summary is prose, the schemas are dead weight to it, and a small model handed a
tool schema may answer with a call instead of a summary.

Every other call of the same conversation stays on its box, and a session on any
other alias compacts exactly as it always has.

The hop is armed by `EVO_T1_FAST_COMPACTION_LANES`, whose shipped default names those
four lanes, and `EVO_T1_FAST_COMPACTION=0` is the kill switch beside it: naming fewer
lanes narrows the hop, and a session on any alias outside the list compacts on its
own lane.

One residue is worth naming: a user turn whose entire content is a quoted ask looks like an ask,
and gets the summary target's answer.

#### It is not a client setting

What it is not: a client setting. The Grok Build CLI has no compaction-model key, so
there is nothing in `~/.grok/config.toml` that points that call anywhere, and
`[models] session_summary` is not the compaction lane either - it serves titles and the
session recap.

The whole remedy therefore lives server-side, and the measurement behind it
is the `compact failed: exceeded wall-clock budget 300s` section of
[troubleshooting.md](troubleshooting.md).

#### Why the extra config is worth it

Why the extra config is worth it: compactions that did succeed on the Spark lane took 107 s
to 1915 s, and 18 of the 36 sampled successes ran past the CLI's 300 s wall-clock budget -
they are the summaries that budget was discarding.

What the hop changes without a stopwatch
is who answers: a 14B Arc weight with no thinking level and no schemas in the prompt, rather
than a Spark box thinking at xhigh over the same request with its tool schemas attached.

No timing has been measured on the hop yet, so no speed-up figure is quoted here for either
tier; `docs/troubleshooting.md` names the one log line that shows it firing, and that line
is where a measurement starts.

#### Which tier answers, and what caps the guard

Which tier answers: the guard is `EVO_T1_FAST_COMPACTION_INPUT_LIMIT` (default 24000), and
it picks a tier rather than ending the hop.

Below it the summary goes to the family target - `compaction-spark` for the Spark
lanes, which declares the 262144-token window, and `compaction-turbo` for the turbo
lanes, which declares the same 262144 (the `max_input_tokens` line the
`compaction-turbo-1` deployment carries in `litellm/config.yaml`) - so the guard is
the fork that binds for both.

When `EVO_T1_FAST_COMPACTION_TARGET` names an Arc group instead, the 32768-token
window of those weights is the ceiling: Ollama clamps an over-long input instead of
refusing it, so a summary pushed in over that comes back quietly truncated, and a
truncated summary is worse than the slower one it would replace.

That window is also the ceiling the guard cannot raise past: the fork happens at the
smaller of `EVO_T1_FAST_COMPACTION_INPUT_LIMIT` and the `max_input_tokens` `config.yaml`
declares for the target group, so `EVO_T1_FAST_COMPACTION_TARGET=compaction-fast` with
`EVO_T1_FAST_COMPACTION_INPUT_LIMIT=100000` forks at
32768 and logs one `compaction router: EVO_T1_FAST_COMPACTION_INPUT_LIMIT=100000 is above
the 32768 tokens config.yaml declares for 'compaction-fast'; forking at the declared window
instead` line.

The declared window is a fact about the weights and the pinned LiteLLM has no
context-window check between the hook and Ollama, so a knob cannot reach past it; a target
group that declares no window leaves the guard whole, and prints one
`compaction router: 'compaction-fast' declares no max_input_tokens in config.yaml; forking at
EVO_T1_FAST_COMPACTION_INPUT_LIMIT alone` line rather than failing quietly.

#### The Spark tier and the token estimate

Above it the summary goes to `EVO_T1_FAST_COMPACTION_SPARK_TARGET` (default
`agent-low`): the same Spark boxes, the 262144-token window a real summary needs, and
the thinking baked to `low` instead of `xhigh`.

Blank that knob, or name the lane the call
arrived on, and an oversized summary stays where it is, which is the pre-hop behaviour.

The estimate is counted over everything the backend prefills - each turn's text, the
payloads the text flattener cannot see, and every request-level schema key - and it
charges three classes of character separately:

- ASCII prose at four characters to a token
- a base64 payload at two
- anything outside ASCII at one

Reading those denser classes at the prose rate was
how a 90,000-character screenshot read as 22,500 tokens and went to a 32768-token model.

Every one of them errs toward the larger number, and the larger number means the Spark tier.

#### Where the guard sits against the client

Where the guard sits against the client: the shipped `[session]` block sets
`auto_compact_threshold_percent = 70` (`templates/workspace/grok-config.toml.tftpl:623`),
and all four default lanes share one window. The two Spark ones declare a
`context_window` of 262144 (`:361` and `:378` for `agent-xhigh-fast` and
`agent-swarm-fast`) and reach their auto-compaction at about 183,500 tokens; the two
turbo ones declare the same 262144 (`:401` and `:444` for `agent-turbo` and
`deep-chat`) and reach theirs at about 183,500 too. Both sit over the guard, and the
turbo figure still leaves the summary's own reply room: 183,500 plus the 73,728
completion budget those two blocks carry (`:402`) is 257,228, under the 262,144 the
box clamps at, so a turbo session compacts before the box can truncate it.

A summary that size cannot be read faithfully by a 32768-token
model, so the guard is what stops the Arc override trying: on
that estimate the call goes to `agent-low`, which keeps the window and drops the baked
`xhigh` thinking.

Pointing `EVO_T1_FAST_COMPACTION_TARGET` at `agent-low` is the lever that
covers a full-size summary even with the limit left alone, and it is a routing choice with
its own trade, not a free win: the summary is still a Spark call, holding a stream on a box
the writers want, at a thinking level turned down from the one the lane exists to bake.

#### The fallback on the Spark tier

The known limit on that tier is its fallback, and it is the stack's standing one: every
Spark group's last resort is the Arc, so `agent-low: ["coder"]`
(`litellm/config.yaml`'s `router_settings.fallbacks`, and the same shape under
`agent-xhigh-fast: ["agent-xhigh", "coder"]` and
`agent-swarm-fast: ["agent-swarm", "coder"]`) means that when all three Sparks
are cooled an oversized summary lands on `coder` - a 32768-token group - and is answered
from a truncated reading, which is the outcome the fork exists to prevent.

Nothing here makes that worse: the pair's own chains end at `coder` too, and so do
`compaction-fast: ["agent-low", "coder"]` and the Spark summary target's own
`compaction-spark: ["agent-low", "coder"]`
(`litellm/config.yaml`'s `router_settings.fallbacks` holds both). The fork changes who
tries first.

What an operator holds is the choice of who tries second: blank
`EVO_T1_FAST_COMPACTION_SPARK_TARGET` to leave the summary on the lane it arrived on,
point it at another Spark group, or edit the fallback list beside it in the same routing
file.

When the Sparks are unreachable the answer is the
one every agent lane already has - the working degraded mode is `chat`.

#### What has been measured so far

What has been measured is the old path, not the new one. The 107 s to 1915 s spread and
the 18 abandoned successes above are both from the Spark lane before the hop existed,
swept out of the session logs in [troubleshooting.md](troubleshooting.md).

Neither tier has a timing of its own yet: the hop has not served a summary on a running
stack, so no speed-up figure is claimed for either one.

`tests/python/test_compaction_router.py` proves which group each
request shape lands on; the operator's own log line is what will prove what it costs.

#### The five knobs

Everything a caller can tune is one of five environment variables, read in
`litellm/compaction_router.py` and nowhere else, which makes the litellm service's
`environment:` block in `docker-compose.yml` the whole policy:

| Knob | Default | What flipping it does |
|---|---|---|
| `EVO_T1_FAST_COMPACTION` | on; `0`, `false`, `off` disable it | the kill switch - off, every call of every lane stays where its alias routes it |
| `EVO_T1_FAST_COMPACTION_LANES` | `agent-xhigh-fast,agent-swarm-fast,agent-turbo,deep-chat` | which groups may hop; name one to narrow the hop to it |
| `EVO_T1_FAST_COMPACTION_TARGET` | empty - the family map decides | the whole-map override: naming a group moves every default lane's summary there, which is how the cross-family policy of `compaction-fast` stays reachable; a name that is no `model_name:` in `config.yaml` is refused and the call stays put |
| `EVO_T1_FAST_COMPACTION_INPUT_LIMIT` | `24000` | the token estimate that decides which of the two tiers takes the call; a ceiling this module may lower and never raise, because the Arc target group's own `max_input_tokens` caps it and logs one line when it does |
| `EVO_T1_FAST_COMPACTION_SPARK_TARGET` | `agent-low` | where a summary above the guard goes, checked against `config.yaml` the same way; blank it, or name the lane it arrived on, and it stays there |

#### Three ways to land it and get nothing

Three ways to land this feature and get nothing.

The first is caught for you at the pinned
LiteLLM and the other two are silent, which is why the silent two are what the gates check:

- `litellm_settings.callbacks` must name the *instance*,
  `compaction_router.proxy_handler_instance`, never the class. `ProxyLogging` dispatches
  `async_pre_call_hook` only to a callback that IS a `CustomLogger` and overrides that hook
  in its own class dict.
  - At the pinned `v1.102.1` a class entry fails loudly:
    `litellm/proxy/common_utils/callback_utils.py` maps it to a `ValueError` that names
    `proxy_handler_instance` and the config does not load.
  - That check is recent, so the older wording you may find in a comment - a class boots
    clean, the lanes keep working, the hop never fires - describes what it used to do.
- The module is mounted as a single file,
  `./litellm/compaction_router.py:/app/compaction_router.py:ro`. A directory mount over
  `/app` hides `config.yaml` beside it, and it has to sit in the same directory as the
  config file because that is the directory the proxy resolves a callback's dotted name
  against - the bare module name in
  `callbacks` resolves no other way.
- A new group inherits neither the retry policy nor the affinity lift. Every group that
  hops or is hopped to declares its own six-key `model_group_retry_policy` block - the
  two Spark fast lanes, `compaction-spark`, the three turbo groups and the three bench
  groups among them - and of the groups beside the conversation lanes, only
  `agent-swarm-fast` and `compaction-spark` join `model_group_affinity_config` with
  `[]`; `agent-xhigh-fast` is absent from that map
  on purpose, so it keeps falling back to the global `["session_affinity"]` and stays
  pinned like its parent. That one key is the whole difference between the pinned twin and
  the spread one.

### What carries a session id

A value has to look like an id to count: alphanumerics, hyphens or underscores, 8
characters or more.

The sources, in order, are `x-litellm-trace-id`, then
`x-litellm-session-id`, then any `x-<vendor>-session-id`, then
`session-id`/`session_id`/`thread-id`/`conversation_id` (Codex style), then W3C
traceparent and baggage, plus `metadata.session_id` in the body.

- The Grok CLI forwards `extra_headers` verbatim.
- Both workspace templates render `x-litellm-session-id = "ws-<workspace-uuid>"` under
  `[models]` in `~/.grok/config.toml`, so one key covers every conversation of a
  workspace, subagent calls included.
- In `shared` profile mode that is one file per workspace, re-rendered on that workspace's own
  start, so two workspaces of one owner can carry different renders of that key.

### What floats freely

- Cline and Roo editor traffic carries no session id: the extension settings have no
  custom-header field.
- Coder Agents chats carry none either. Coder's aibridge forwards model calls with the
  provider key only and adds no per-conversation session id.
- Both float across the healthy boxes by load.

### When a pinned box cools or goes unhealthy

1. That request routes elsewhere, to whichever box `least-busy` picks.
2. The pin itself is kept.
3. The conversation goes back to the box once it is healthy again.

## When a Spark box goes down and comes back

### What actually removes it

The health filter does, and it is the only mechanism that can.

Selection on the chat-completion path runs `async_get_available_deployment` (`router.py:13041`) ->
`async_get_healthy_deployments` (`router.py:12700`) ->
`_async_filter_health_check_unhealthy_deployments` (`router.py:14137`), and that last
call is a no-op unless `enable_health_check_routing` is set in `general_settings:`
(`router.py:14153`).

That is the key the config turns on for exactly this job.

Cooldown cannot do it, and that is not a tuning question. `_is_cooldown_required`
returns False as soon as the exception text contains `APIConnectionError`
(`litellm/router_utils/cooldown_handlers.py:223`, `ignored_strings`).

A refused connection, a dead engine, and a TensorFold `NoRoom` refusal all surface as
that exception, so the failure that most needs a box pulled is the one the cooldown path
is written to skip.

The probe loop writes the health state (`proxy_server.py:3981`)
*before* that veto can reach the same exception: the write sits behind the guard at
`proxy_server.py:3965` and above the routing-only bail at `proxy_server.py:3988-3989`,
so the mark is there whether or not the cooldown loop below it ever runs, which is why
the filter marks what cooldown never marks.

Three settings switch the filter off, and the config avoids all three:

- `enable_health_check_routing` off
- `health_check_interval` unset or <= 0, which returns from the probe loop before it ever
  starts (`proxy_server.py:4071`)
- a router-wide `allowed_fails_policy` with `background_health_check_model_groups` unset
  (`router.py:14161`)

That last one is why `router_settings:` carries no
`allowed_fails_policy` anywhere, and why one added there for an unrelated reason would
quietly disable the filter that keeps a dead box out of `least-busy`.

### What `cooldown_time: 60` is for now

With `allowed_fails` gone, cooldown uses the vendor's rate rule
(`cooldown_handlers.py:392-398`), guarded at `:395`: cool a deployment once it fails
more than `DEFAULT_FAILURE_THRESHOLD_PERCENT` (0.5, `constants.py:69`) of at least
`DEFAULT_FAILURE_THRESHOLD_MINIMUM_REQUESTS` (5, `constants.py:131`) requests in a rolling minute.

The counting branch is the `else` one line below at `:404-405`,
reached only when a router-wide policy is set or `allowed_fails` carries a
non-default number (`:363-366`), and this file names neither.

`SINGLE_DEPLOYMENT_TRAFFIC_FAILURE_THRESHOLD` is 1000, so the "all
requests failed" arm never fires at this fleet's volume.

That is the rule doing what cooldown was always the right tool for: a box that answers
badly - a 500, a timeout, a malformed completion - is parked for `cooldown_time`, 60 s,
and comes back on its own. The same 60 s is the period the probe loop cools a deployment
its previous cycle marked unhealthy (`proxy_server.py:4013`,
`time_to_cooldown=router.cooldown_time`, `:4018`); with routing on, that path runs now,
where it used to return early.

That 60 s is not confined to the probe path.

Both paths read the one `cooldown_time`
knob, so raising it off the 5 s default (`constants.py:75`) widens every group's
exclusion, the three-deployment Spark groups included: a box that fails 3 of 5
requests in a minute now sits out for a minute
instead of 5 s, and a minute without one of the boxes moves a session pin that was
warm there.

### How long it takes, and how it comes back

Detection is one sweep plus the interval, not the interval alone: the probe loop sleeps
`health_check_interval` *after* a sweep finishes (`proxy_server.py:4234`) rather than
firing on a clock.

A sweep is the 32 deployments that did not opt out pushed through
the `health_check_concurrency: 2` gate - the sweep drops every deployment carrying
`model_info.disable_background_health_check` (`proxy_server.py:4116-4118`), which is
nine of the 41 - so the wait before a box is re-probed is one full sweep plus 120 s.

Recovery needs no operator and no restart.

A green probe overwrites the mark with
`is_healthy: True` (`health_check.py:683`), so a box is eligible again on the first
probe that succeeds after it comes back - no request has to fail first to rediscover it.

That is eligible, not proven serving: the same loop cooled what it marked
(`proxy_server.py:4013`), and that cooldown entry has to expire on its own clock, so
the first turn back can still land on another box.

The bound on that state is `health_check_staleness_threshold: 900`, and the filter fails
open: it returns the whole candidate list:

- when the health state is missing
- when it is older than that threshold
- when filtering would leave no candidate at all. A fleet whose probe state has gone
  stale therefore routes to every box rather than to none - a stale sweep costs the
  filter, never the traffic.

The threshold is set explicitly because the
shipped default is `DEFAULT_HEALTH_CHECK_INTERVAL * 2` = 600 s whatever
`health_check_interval` says (`router.py:993`); left at the default it would not track
the 120 s interval this config asks for.

A restart of the proxy is itself a fail-open condition, and it is not logged.

No Redis is configured for this proxy, so the marks live in one process
(`router_utils/health_state_cache.py:32-36`) and every restart or redeploy clears
them until the first sweep finishes; the filter has no log line on any of its
fail-open exits, so nothing proves that window happened while it is open.

### What the filter does not cover

The filter sits on the chat-completion selection path.

The image, audio, embedding and rerank paths select through
`_async_get_healthy_deployments` (`router.py:8554`), which applies the cooldown filter
and the blocked flag only - a dead box stays a candidate there.

This fleet serves chat and streaming completions, so the limit is honest rather
than load-bearing, but it is the reason a new modality on these aliases needs its own
look before anyone calls it covered.

What covers a request already in flight is unchanged by this work and predates it:

- the two attempts the retry chain allows (`num_retries: 2` in `litellm_settings`, and
  `DefaultRetries: 2` inside each Spark lane's `model_group_retry_policy` block)
- the rest of that per-group policy
- the `fallbacks` chains

The filter changes where a retry lands, not whether the turn is retried.

### The container's own probe

The `litellm:` service in `docker-compose.yml` carries a `healthcheck:` block beside
these router settings, and it is a different check on a different thing: it asks whether
the proxy process answers, not whether a Spark box does.

Its `test:` is the JSON-array form invoking the image's own `/app/.venv/bin/python3` -
the image ships no `curl` and no `wget` - at a one-line `urllib` request to
`http://127.0.0.1:4000/health/liveliness` with `timeout=5`, exiting 0 only on a 200,
with `interval: 30s`, `timeout: 10s`, `retries: 3`, and `start_period: 60s` to cover the
boot that imports the config and builds 41 deployments before uvicorn binds.

`/health/liveliness` is the endpoint because it is unprotected and answers `I'm alive!`,
while `/health` sits behind `user_api_key_auth`
(`health_endpoints/_health_endpoints.py:1938` and `:1110`) and a probe on
it would need the master key in the container's own command line.

What it does not do: the compose daemon restarts a container that *exits*, not one that
goes unhealthy.

`restart: unless-stopped` stays the only thing that recovers a crashed
proxy, and this probe buys visibility instead - `dev-stack status` and
`docker compose ps` print (unhealthy), `docker inspect` carries the last three probes,
and the log tag ships the event to Loki.

It also buys a `service_healthy` wait that
nothing here takes: `hermes` keeps `depends_on: litellm: condition: service_started`
deliberately, because compose waits indefinitely for a healthy condition and a probe that
stopped passing would hold the host assistant down with the proxy.

## The turbo tier and the bench tier

Two machines the Spark fleet and the Arc do not cover, landed as their own model groups
rather than as extra deployments of a group that already exists: a vLLM box that answers
fast and holds roughly one stream at a time, and two EVO-X2 boxes running llama.cpp on
whatever GGUF each was handed.

### The turbo tier: `agent-turbo`, `deep-chat` and `compaction-turbo`

- Three groups, one deployment each, on `TURBO_OPENAI_URL` (`TURBO_HOST`:`TURBO_PORT`,
  shipped `192.168.86.83:8000`), at the 262144 window the box must run with: vLLM has
  to launch it with `max_model_len >= 262144`. `bazelisk run //scripts:bench -- status`
  reports what it answers.
- `agent-turbo` bakes `reasoning_effort: xhigh`; `deep-chat` bakes `medium` - the
  dense conversational alias of the tier, registered as a Coder Agents chat model and
  offered in both create-form dropdowns, with the same `max_tokens: 73728` ceiling as
  its neighbours and the served id verbatim for the same reasons as its neighbour;
  `compaction-turbo` is that box with
  the level line removed, and is the family-matched target of the two lanes' summary
  calls by default plus the opt-in target of `EVO_T1_FAST_COMPACTION_TARGET`, and none
  of the three is a client choice for a compaction.
- `agent-turbo` is also the default session lane of both templates: `grok_default_model`
  ships `default = "agent-turbo"` in each `templates/*/coder.tf` twin, so the
  orchestrator conversation - the one that plans, delegates, merges, and verifies - sits
  on this one-stream box with its warm prefix while every subagent wave it dispatches
  rides the Spark fan-out lanes. The orchestrator's own conversation is the stream the
  box holds, which is the shape the rest of this section argues for: the box serves one
  deep conversation at a time, so the fan-out lives beside it on the Spark lanes and
  never on it.
- Measured 2026-12-06 against the box's own `/v1`: 59.8 tok/s, a real `tool_calls`
  array, `/health` 200, and roughly one stream of concurrency.
- The baked level is for parity, not for choice: `reasoning_effort` reaches that box and
  changes nothing about the answer - 59.8 / 59.8 / 59.6 tok/s at `low` / `medium` /
  `xhigh`, with a `reasoning` field emitted whatever the request asks for.

#### Why this box never joins a fan-out lane

- `least-busy` counts requests in flight per deployment and places the next request on
  the smallest counter: the counter is raised before the call
  (`least_busy.py:120`) and `_least_busy` (`:83`) returns the FIRST deployment sitting at
  the minimum. That is the whole argument on this page for why a box's concurrency, not
  just its speed, decides where it may live.
- A one-stream box inside a multi-deployment group therefore holds the lowest counter in
  that group almost always, so it is the *preferred* target precisely when it is the one
  box that cannot take the work. A wave aimed at it lands one request on the box and
  asks the rest of it to queue behind a single vLLM slot, while the 8-stream Spark
  boxes in the same group stay reachable and under-offered - the exact shape the
  swarm lane exists to avoid, arrived at from the other direction.
- The health filter does not rescue that group either. It removes deployments that are
  unhealthy, and a box sitting at capacity is healthy: it answers the probe, then sheds
  or queues the extra request in its own scheduler, because nothing in this config puts
  an `rpm`, `tpm` or `max_parallel_requests` cap on a deployment for the router to
  consult.
- So all three turbo groups stay single-deployment and stay out of
  `model_group_affinity_config`. What a turbo deployment is good at is one conversation
  that wants the fastest answer in the house, and that conversation wants the pin on
  that box anyway. `agent-turbo: []` in that map is the edit an operator reaches for
  first and the one this page refuses: it turns the box into a shareable lane and buys
  nothing but a refused request per wave.

### The bench tier: `bench`, `bench-1`, `bench-2`

- Two EVO-X2 boxes running `llama-server` on `EVOX2_1_OPENAI_URL` and
  `EVOX2_2_OPENAI_URL` (shipped `192.168.86.98:8080` and `192.168.86.45:8080`), each
  serving one GGUF at a 131072 window, with no key in front of it beyond the
  non-empty `EVOX2_n_API_KEY` the proxy needs to build the deployment.
- Measured 2026-12-06 against each box's own `/v1`: 24.5 tok/s and 15.6 tok/s, a real
  `tool_calls` array from both, `/health` 200 from both.
- `bench` is the pair, over `bench-llama-1` and `bench-llama-2`. `bench-1` and `bench-2`
  are each half of it - one deployment, one box - and are where `bench` falls back to.
- One model per box at a time, and either box may be down: these are the two machines a
  person hands a new GGUF, so treat liveness and the loaded model as things you read
  rather than remember.

#### Why `bench` lifts the pin and the two singles keep it

- `bench` is two deployments on two machines, which is the swarm lane's shape, so it
  takes the same key: `bench: []` in `model_group_affinity_config` replaces the affinity
  flags for that group alone and lets `least-busy` place each request on the box with
  fewer in flight. On a tier whose boxes are rebooted to change models, the lift is not
  a throughput nicety - it is what keeps one alias answering while one box is off.
- `bench-1` and `bench-2` are absent from that map, so each keeps the global
  `["session_affinity"]` - and with one deployment the pin decides nothing, exactly as
  it decides nothing on the four Arc rows. Keeping it costs them nothing and keeps each
  what it is for: the named box a fallback hop lands on. A lifted single would be no
  more than a second spelling of `bench`.
- Neither is a writer lane. `UNPINNED_LANES` in `scripts/subagent-check.sh:342` is the
  roster of fan-out lanes a *writer* may ride, and `bench` stays out of it on purpose:
  15 to 25 tok/s under a model that changes whenever someone reloads a systemd unit is
  not where a fleet of writers belongs.

#### Why `bench` is probed and every single is not

- A probe earns its keep only where the filter has somewhere to put the traffic. With
  two deployments, marking the dead box leaves the live one answering, which is the one
  case where a background check changes a route - and it is why `bench` carries no
  `disable_background_health_check` while every single-deployment group here does.
- A one-deployment group cannot be pulled out of rotation by that filter at all:
  dropping its only deployment empties the candidate list, which is the
  `router.py:14177` fail-open. So the probe buys no routing there, and it is not free -
  the same cycle cools what it marked (`proxy_server.py:4013`), and the cooldown list
  has no fail-open under this config because the bypass at `router.py:12774` needs a
  policy this file refuses to set.
- Which is the difference between a marked pair and a marked single: the pair merely
  reroutes, the single fails hard for `cooldown_time`, 60 s of "No deployments
  available" with no user request having failed. `agent-turbo`, `deep-chat`,
  `compaction-turbo`, `bench-1` and `bench-2` therefore carry `model_info.disable_background_health_check:
  true`, the mark the four Arc singletons already carry (`litellm/config.yaml:70`,
  `:79`, `:88`, `:672`).
- Nine opt-outs out of 41 deployments is also what keeps the sweep off nine real
  generations per cycle on boxes with no headroom to spare; the same reasoning as the
  Arc's `health_check_concurrency: 2`.

#### Why no bench alias names a model family

- llama.cpp answers from whichever GGUF is loaded and does not look at the model the
  request names: `model: "any-name-works"` returns 200 from those boxes, and the reply's
  own `model` field carries the id of what actually answered. Measured 2026-12-06 on
  both.
- The turbo box across the aisle does the opposite, which is the contrast that settles
  the rule: `Qwen3.8-27B-NVFP4` and `qwen3.8-27b-nvfp4` both answer 404 there and only
  `/models/Qwen3.8-27B-NVFP4` answers 200, so `agent-turbo` has to name the served id
  byte-for-byte. The bench boxes will not tell you a wrong id is wrong.
- So `bench`'s `model:` line reads `openai/evo-x2-bench`, a string no runtime reads, and
  the alias names the tier and the boxes instead. What those boxes may hold is a
  `MODEL_FILE` decision in the `llama-server` unit on each - any of
  `unsloth/Qwen4-35B-A3B-GGUF`, `unsloth/flint-v1.1-GGUF`,
  `unsloth/Inkling-2-Mini-GGUF`, `unsloth/Qwen3.6-35B-A3B-GGUF` - and it changes when a
  person changes it, with no proxy edit and no restart.
- A family-named alias would be a promise the proxy cannot keep: `bench-qwen` answering
  with Inkling after a swap, with 200 on the wire and nothing in the log to say so. The
  truth of what a bench box is running comes from the reply's `model` field, from
  `bazelisk run //scripts:bench -- status`, or from the bench card on
  [dashboard.md](dashboard.md) - not from the alias.
- The upside of that same behaviour is why the config may stay silent about it: a model
  swap on either box is a zero-config event for the proxy, precisely because nothing in
  `litellm/config.yaml` encodes which GGUF is loaded.

## Fallback: the Spark lanes to `coder`

- When every Spark box is down, `router_settings.fallbacks` degrades `agent` straight to
  `coder`, which is text-only.
- Chat stays usable while agent mode quietly loses its tools. That is the point of the
  hop, not an accident.
- Each thinking alias carries the same hop of its own - `agent-low: ["coder"]`, and the
  same for `agent-medium` and `agent-xhigh`. Groups are independent, so none of them
  inherits `agent`'s entry, and the five pinned lanes go down with the same boxes.

### The per-lane fallback chains

- `agent-swarm` degrades one step further: `agent-swarm: ["agent", "coder"]`. Health
  state, cooldowns and in-flight counters are per group, so its own three deployments can
  all be cooled while the same boxes are still healthy under `agent`; `agent` is tried
  first, where `least-busy` may still have a box to pick, and Arc `coder` stays the last
  resort it is for every other Spark lane. The chain is acyclic: agent-swarm -> agent ->
  coder, and `coder` declares no hop of its own.
- The two fan-out lanes degrade the way the swarm lane does, one step further than the
  pinned lanes, and each hops through the lane that bakes its own level:
  - `agent-explore: ["agent-low", "coder"]` and `agent-review: ["agent-xhigh", "coder"]`
    (`litellm/config.yaml`'s `router_settings.fallbacks`).
  - The extra step is worth taking for the same reason - these groups' own three
    deployments can all be cooling while the same boxes are healthy under the pinned alias,
    since health state and cooldowns are kept per group - and the hop is chosen so a parent
    that dispatched an explore child at `low` gets a `low` answer from the fallback rather
    than an `xhigh` it did not ask for.
  - Both chains are acyclic and end at `coder`: agent-explore -> agent-low -> coder,
    agent-review -> agent-xhigh -> coder, and neither fallback lane names a lane that hops
    back here.
- Each fast lane hops to the lane it is the twin of:
  `- agent-xhigh-fast: ["agent-xhigh", "coder"]` and
  `- agent-swarm-fast: ["agent-swarm", "coder"]`
  (`litellm/config.yaml`'s `router_settings.fallbacks`). Same boxes, same baked level,
  same pin behaviour, so a session that lost its own group keeps everything except that
  group's routing state. Both chains are acyclic and end at `coder` like every other
  here: agent-xhigh-fast -> agent-xhigh -> coder, agent-swarm-fast -> agent-swarm ->
  coder.
- `compaction-fast` degrades to a Spark rather than to another Arc alias -
  `- compaction-fast: ["agent-low", "coder"]`
  (`litellm/config.yaml`'s `router_settings.fallbacks`) - and that direction is the point.
  - `coder`, `coder-fast` and `compaction-fast` all answer from the one Ollama container
    on the Arc, so a hop between them is a hop to whatever is already down. `agent-low` is
    the quickest answer the fleet has, which is what a summary was after on this lane in
    the first place.
  - Acyclic: compaction-fast -> agent-low -> coder. It is one of the two chains here that
    a user never picks: it belongs to the group the callback can move traffic to when
    `EVO_T1_FAST_COMPACTION_TARGET` names it, not to an alias anyone types.
- The Spark summary target hops the same way -
  `- compaction-spark: ["agent-low", "coder"]`
  (`litellm/config.yaml`'s `router_settings.fallbacks`) - and for the same reason from
  the Spark side: a hop between the compaction groups is a hop to whatever is already
  down, while `agent-low` is the quickest answer the fleet has. Acyclic:
  compaction-spark -> agent-low -> coder.

- The two new tiers degrade inside their own hardware first, and that ordering is what
  each chain says:
  - `agent-turbo: ["agent", "coder"]`, `deep-chat: ["agent", "coder"]` and
    `compaction-turbo: ["agent-low", "coder"]` (`litellm/config.yaml`'s
    `router_settings.fallbacks`) - that tier is one box, so when it is down there is no
    second turbo deployment to try and the hop goes straight to the fleet, on the level
    the alias bakes: `agent` for both conversations, whatever level they bake, and
    `agent-low` for a summary, which is the same hop `compaction-fast` takes.
  - `bench: ["bench-1", "bench-2"]` - the two singles exist so that this chain has
    somewhere to go: the pair's own health filter can drop a dead box while the live one
    answers, and when the group itself is cooled both boxes are still named directly,
    one per group.
  - `bench-1` and `bench-2` declare no hop of their own, so neither can reach the other.
    Asking for box 1 by name and being answered by box 2 is exactly what naming it
    against.
  - Those singles also carry `disable_background_health_check`, so a hop that lands on
    one cannot be stranded by a probe the way the pair can; see
    [why `bench` is probed and every single is not](#why-bench-is-probed-and-every-single-is-not).
  - All four chains are acyclic and every target is a declared alias: agent-turbo ->
    agent -> coder, deep-chat -> agent -> coder, compaction-turbo -> agent-low -> coder,
    and bench -> bench-1 or bench-2, both of which stop there.

### History, caps, and what is deliberately absent

- It used to be a chain, `agent -> agent-fast -> coder`. `agent-fast` was a second alias
  for the same model on a second box with a lower output ceiling; one group of three equal
  deployments already covers every reachable box, so the chain collapsed to one acyclic
  hop.
- If a concurrency cap is ever reintroduced, its pairing is `fallbacks` plus
  `context_window_fallbacks`. Both, not one.
- There are no rpm, tpm or `max_parallel_requests` caps anywhere, on purpose. A cap parks
  requests behind an in-memory semaphore inside the proxy; without one, a fully offered
  box sheds load in its own scheduler.

## Reading the routing back

### The Agent backend card

- The dashboard's **Agent backend** card exists to surface exactly that failure.
- Its per-box widgets go to error state while `agent` still answers, because `agent`
  answers from the Arc while every Spark is down.
- The card and its per-box widgets read `AGENT_MODEL_URL` and `SPARKn_HEALTH_URL` from
  `.env`, and compose builds both from the box's `SPARKn_HOST` plus `SPARK_HTTP_PORT`,
  so a card follows the hostname you set once and they answer without a key.

### Which box answered

- The `x-litellm-model-id` response header names the deployment that answered.
- With a pin, it names the pinned box; without one, whichever box `least-busy` picked.
- The proxy's own `/health` lists every deployment, so trust it over the absence of
  boot errors.
- A wrong model id does not crash the proxy: 1.102.1 builds the Router with
  `ignore_invalid_deployments` forced to True, so a bad id drops that deployment at boot
  with one log line and later surfaces as "No deployments available".

### The measured burst

Measured on a harness boot of this config against the live Spark boxes, before
`session_affinity` existed.

- That 30-request burst was multi-session, fan-out-style traffic.
- It spread 12/10/8 across the three deployments and returned 30x 200.
- With no concurrency cap configured, the proxy neither queued nor shed inside itself,
  and a fully offered box absorbed the overflow in its own scheduler.
- A single conversation pinned to one box now keeps its streams on that box while it
  stays healthy - that is the behaviour the burst predates.

## Editing an alias

1. Edit `litellm/config.yaml`.
2. Restart the proxy on the stack you changed, so it re-reads that file.
3. Check that `SPARK_1_API_KEY`, `SPARK_2_API_KEY` and `SPARK_3_API_KEY` are still
   non-empty. An empty key fails every request inside the proxy, before it ever reaches
   the box.

### Restart the proxy first

Order matters when an alias is new rather than changed: the proxy reads
`litellm/config.yaml` at boot and a workspace renders its catalog from that file when it
starts, so restart the proxy first and boot the workspace after it.

A workspace older than the proxy asks for an alias the config does not have, and the
router answers "No deployments available" rather than falling back.

The rollback is one variable per lane, and
it does not need the proxy at all: `--var grok_subagents_lane=agent` re-pins the writers to
one box, and `--var grok_explore_lane=agent-low` and `--var grok_review_lane=agent` put each
reader role back on a pinned alias that every config version already carries. What the
writer re-pin costs a wave is [Pinning and wave width](#pinning-and-wave-width).

Neither stack runner has a `restart` subcommand (`up`, `down`, `status`, `logs`, `reset`
are the whole set), so the proxy restart stays a direct compose call. Stable stack:

```sh
docker compose -p evo-t1-coder-stack -f docker-compose.yml restart litellm
```

The dev sandbox takes the same restart with its own project name and env file:

```sh
docker compose -p evo-t1-dev --env-file dev-stack.env -f docker-compose.yml restart litellm
```

### Where an alias edit lands

- `scripts/coder-agents.sh` registers `agent` (the default, with `chat` standing in when
  the Spark lane is dark), `agent-low`/`agent-medium`/`agent-xhigh`, `agent-swarm`,
  `agent-turbo`, `deep-chat`, `bench`/`bench-1`/`bench-2`, and `chat` as the Coder Agents
  chat model configs, through `CODER_AGENTS_PROVIDER_URL` (default
  `http://litellm:4000/v1`) - eleven rows, the one roster `CHAT_MODEL_ROSTER` keeps
  (`scripts/coder-agents.sh:323`). `agent-swarm` is registerable but is never picked
  for an auxiliary lane pin: the control-plane chat agent is one conversation, and one
  conversation wants the pin. The compaction groups stay out of that roster deliberately
  (`scripts/coder-agents.sh:318-322`): they are the summarisation targets the router
  serves, so a picker row for either would advertise a chat nobody asks for.
- The two fan-out lanes are absent from that list on purpose. `agent-explore` and
  `agent-review` exist to be pinned by `[subagents.models]`, not chosen from a picker, so
  editing them moves a fleet role's traffic and leaves the Agents dropdowns alone.
- The two fast-compaction lanes are absent for a mechanical reason of the same kind: the
  hop keys on the summary instruction the Grok CLI appends, and the aibridge behind those
  dropdowns never sends one, so an Agents chat on `agent-xhigh-fast` is a chat on
  `agent-xhigh` under a longer name. They are a CLI and a workspace-form choice instead.
- A new alias is a client catalog entry as well as a proxy entry. Both
  `templates/*/main.tf` twins carry one `{value, name, description}` object per alias in
  `local.model_choices`, which is what the workspace create form offers for
  `grok_default_model`, and both `templates/*/grok-config.toml.tftpl` twins carry its
  `[model."<alias>"]` block. An alias the config has and the twins do not is an alias no
  workspace ever lists. `switchyard` is the one entry the main door does not serve: it
  is the switchyard front door's public group name, so the door and the model choice
  pair, and no row for it lives in `litellm/config.yaml`.
- The editor roster is the third copy of the name. `__evoT1StackModels` in both
  `templates/*/settings.json.tftpl` twins is the alias list Cline and Roo/Kilo are
  offered, and it holds the same fourteen `local.model_choices` offers, in the same
  order: `agent agent-low agent-medium agent-xhigh agent-xhigh-fast agent-swarm
  agent-swarm-fast agent-turbo bench bench-1 bench-2 coder coder-fast chat`.
  `agent-explore`, `agent-review` and `compaction-turbo` stay out of it exactly as they
  stay out of the create form - two exist to be pinned by `[subagents.models]` and the
  third is the compaction router's target, so none is a workspace's session choice. That
  pairing is what keeps the two pickers the same width; when only the form moved, a
  workspace offered fourteen models in Coder and ten in the editor. That seed is copied
  onto the per-owner `vscode-settings-<owner-id>` volume only while the file is absent -
  a roster that gains an id never reaches an owner whose `settings.json` already exists,
  so re-seeding means deleting that volume's file.
- A routing hook adds two artifacts beyond the alias itself.
  `litellm/compaction_router.py` is a payload file beside the config, bind-mounted
  single-file as `./litellm/compaction_router.py:/app/compaction_router.py:ro` - never a
  directory mount over `/app`, which would hide `config.yaml` - and it is live only while
  `litellm_settings.callbacks` names `compaction_router.proxy_handler_instance`, the
  instance rather than the class.
- Both of those live in `docker-compose.yml` and `litellm/config.yaml` respectively, so
  they restart differently: `restart litellm` re-reads the config file, while a new mount
  and the five `EVO_T1_FAST_COMPACTION*` keys need the container recreated with the same
  compose invocation and `up -d litellm`.
- So an alias edited or deleted in `litellm/config.yaml` moves in the Agents model
  dropdowns exactly as it does in the CLI.

## Why this shape

### IPEX-LLM over vanilla Ollama

- The IPEX-LLM runtime is Intel's XPU path (oneAPI / Level Zero) for the Arc stack.
- `OLLAMA_NUM_GPU=999` offloads every layer to the 140T, and the iGPU pulls its weights
  straight out of the 96 GB DDR5.
- Vanilla Ollama on an Intel iGPU is effectively CPU-bound, and several times slower on a
  32B coder model.
- `runners=[ipex_llm]` in the ollama logs is that GPU backend confirming itself.

### MoE over dense

- `qwen2.5-coder:32b` is treated here as a Mixture-of-Experts model: 32B-class quality
  with far fewer active parameters per token.
- On a memory-rich but bandwidth- and latency-constrained iGPU that is the sweet spot,
  because an equivalent dense model would move every parameter per token and run much
  slower at the same footprint.

### The one-front-door rule

- Workspaces see a stable OpenAI-compatible URL and stable alias names.
- So you can flip `coder` from the local Arc to a Spark box, or add a new alias, and no
  workspace setting has to change.
