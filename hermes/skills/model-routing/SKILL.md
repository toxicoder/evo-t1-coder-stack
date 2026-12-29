---
name: model-routing
description: Pick the right LiteLLM model alias for the task and switch the Hermes model without touching secrets.
version: 1.0.0
license: MIT
platforms: [linux]
metadata:
  hermes:
    tags: [evo-t1, litellm, models, routing]
---

# model-routing

Use when the operator asks:

- which model to use
- why a model behaves oddly
- how to switch the assistant's model

## One door

LiteLLM is the sole model transport: `http://litellm:4000/v1`, authenticated with
`LITELLM_MASTER_KEY`. Hermes already points there. Everything below is an alias
behind that one base URL — never bypass it.

## Aliases

| Alias | Runs on | Tool calls | Use for |
| --- | --- | --- | --- |
| `agent` | Spark boxes, TensorFold `/v1` (3 deployments) | real `tool_calls` | the default; anything that runs tools |
| `agent-low` | same Spark boxes, own group, effort baked to `low` | real `tool_calls` | an explicit low thinking level |
| `agent-medium` | same Spark boxes, own group, effort baked to `medium` | real `tool_calls` | an explicit medium thinking level |
| `agent-xhigh` | same Spark boxes, own group, effort baked to `xhigh` | real `tool_calls` | an explicit xhigh level -- what `agent` already bakes |
| `agent-swarm` | same Spark boxes, own group, effort baked to `xhigh`, no session pin | real `tool_calls` | a fan-out that should spread over all three boxes at once |
| `agent-swarm-high` | same Spark boxes, own group, effort baked to `high`, no session pin | real `tool_calls` | not this session: a Grok Build fan-out one step below `agent-swarm`, for writers that have to reason but need not reach the review lane's depth |
| `agent-swarm-low` | same Spark boxes, own group, effort baked to `low`, no session pin | real `tool_calls` | not this session: a Grok Build fan-out of micro tasks -- one file, one function -- under an orchestrator deep enough to catch what a shallow child slips |
| `agent-xhigh-fast` | same Spark boxes, own group, effort baked to `xhigh` | real `tool_calls` | not this session: a Grok Build thread on xhigh whose summary the proxy answers on `compaction-spark` |
| `agent-swarm-fast` | same Spark boxes, own group, effort baked to `xhigh`, no session pin | real `tool_calls` | not this session: a Grok Build fan-out whose summary the proxy answers on `compaction-spark` |
| `agent-explore` | same Spark boxes, own group, effort baked to `low`, no session pin | real `tool_calls` | not this session: the read-only mapper lane of a Grok Build fleet |
| `agent-review` | same Spark boxes, own group, effort baked to `xhigh`, no session pin | real `tool_calls` | not this session: the independent-review lane of a Grok Build fleet |
| `compaction-spark` | same Spark boxes, own group, effort baked to `low`, no session pin | **plain text** | not this session: the Spark family's compaction group, the default target of a Spark lane that hops |
| `coder` | Arc, `qwen2.5-coder:32b` | **plain text** | chat about code, summarising diffs |
| `coder-fast` | Arc, `qwen2.5-coder:14b` | **plain text** | cheap and quick, same limit |
| `chat` | Arc, `qwen2.5:7b` | real `tool_calls` | agent work while the Sparks are down |
| `compaction-fast` | Arc, `qwen2.5-coder:14b` | **plain text** | not this session: the cross-family override -- naming it in `EVO_T1_FAST_COMPACTION_TARGET` sends every hopping lane to the Arc |
| `agent-turbo` | turbo box, vLLM `/v1` (1 deployment), effort baked to `xhigh` | real `tool_calls` | one conversation that wants the fast box: 2 concurrent streams, no published throughput -- the roughly 60 tok/s reading is the previous weights' |
| `deep-chat` | same turbo box, own group, effort baked to `medium` | real `tool_calls` | the same fast box at a medium shape: a conversation, not a fan-out, and it compacts on `compaction-turbo` |
| `compaction-turbo` | same turbo box, own group, no baked effort | **plain text** | not this session: the turbo family's compaction group, where `agent-turbo` and `deep-chat` compact by default |
| `bench` | the two bench boxes, llama.cpp `/v1` (2 deployments) | real `tool_calls` | trying a GGUF: whichever model each box has loaded right now |
| `bench-1` | bench box 1 only, llama.cpp `/v1` (1 deployment) | real `tool_calls` | the same, naming that box |
| `bench-2` | bench box 2 only, llama.cpp `/v1` (1 deployment) | real `tool_calls` | the same, naming the other box |

Notes that matter:

- `agent` is one model group across three Spark boxes: session-pinned, then
  least-busy. With none reachable LiteLLM falls it back to `coder` — which cannot
  drive an agent loop, because Qwen2.5-Coder returns tool calls as text.
- So the working degraded mode is `chat`, not the fallback. If the Sparks are
  unreachable, say so and offer `chat`.
- The `Tool calls` column says what you may drive through the alias. The three
  compaction groups take one call shape each, a summary, and a summary carries
  no tools, so their rows read **plain text**. `compaction-turbo` keeps that
  cell as the prescription: the Turbo box answers tool calls through it too --
  measured 2026-12-11 through the live proxy, a tools-enabled request to
  `compaction-turbo` came back `finish_reason: tool_calls` with the tool call
  intact -- and the group's own declaration in `litellm/config.yaml` carries no
  tool flags, the declaration the cell records.

### Thinking levels and per-group routing

- The `agent-*` rows are thinking variants of `agent`: same model, same boxes, same
  tool calling, with the level baked into the alias. `agent` itself already bakes
  `xhigh`, so reach for one only when the operator asks for a specific level.

  The served model `qwen4-35b-a3b-nvfp4` takes `low`, `medium`, `high`
  and `xhigh`.
- Those groups are independent: least-busy and the session pin are computed per
  group, so a chat on `agent-medium` can sit on the same box as one on `agent`. The
  box still serves only its own `PARALLEL` streams in total, which is why nothing
  here gets a cap. `recipe_parallel` in `scripts/lib/spark_recipe.sh` prints that
  figure, read off the recipe `scripts/spark-configure.sh` writes onto each box.

### The swarm lane

- `agent-swarm` is the same model on the same three boxes, `xhigh` baked: only its
  routing state differs.

  It is one of the six groups the session pin does not cover (the other five are its
  fast twin below, the two fleet lanes, and `agent-swarm-high` and `agent-swarm-low`,
  the child side of the same split with only the baked level differing), so every
  request goes to least-busy and lands on whichever healthy box has the fewest
  requests in flight.
- That is why a fan-out uses it and a long thread does not: independent parallel
  work reaches every stream the fleet holds, where a pinned session only ever
  reaches the streams of the single box its conversation was pinned to. Neither
  figure is written down here: `bazelisk run //scripts:subagent-check` prints
  both widths - the fleet's stream total, which it names as the swarm
  deployments times the recipe's PARALLEL, and the one box's `PARALLEL` a pinned
  session is bounded by. It is a host line - this image has no bazelisk - so
  print it and hand it over.

  The price is stickiness — the next turn may prefill on a different box — so a single
  long conversation stays on `agent`, which keeps the pin.
- Its degradation hop differs as well: `agent-swarm` falls back to `agent` and only
  then to `coder`, where each sibling Spark lane hops straight to `coder`.

  Health state is per group, so the swarm's own three deployments can all be cooled
  while the same boxes stay healthy under `agent`.

  The working degraded mode is still `chat`, for the same reason as above.

### The fast lanes and their summary hop

- The two `*-fast` rows are each the lane it is named after: `agent-xhigh-fast` is
  `agent-xhigh` and `agent-swarm-fast` is `agent-swarm` - same three boxes, same baked
  `xhigh`, and each keeps the pin its parent has. The one thing either adds is what
  happens to the conversation summary.

  When a session on one of those two aliases sends the Grok CLI's summary request -
  either of the two asks the CLI appends, read in the turn that asks and never in the
  rulebook that rides every turn - the LiteLLM proxy re-targets that one call to a
  family-matched compaction group, `compaction-spark` for a Spark lane, before the router
  picks a box. Four lanes hop by default: those two plus `agent-turbo` and `deep-chat`,
  and each lands on the group its own family ships.

  Every other call of that conversation still runs where it ran.
- The family map is the shipped default and it is structural: the Spark lanes compact on
  `compaction-spark`, the two turbo lanes on `compaction-turbo`, and a lane the map holds
  no entry for - the Arc and bench groups - has no default target at all and stays where
  it was sent. `EVO_T1_FAST_COMPACTION_TARGET` overrides the whole map when it names a
  group, which is the one way to send every hopping lane to one box; by default no summary
  crosses families.
- There is nothing to set beside it: the Grok CLI has no compaction-model setting, so
  picking one of those four aliases is the whole opt-in. A session on `agent`, `agent-xhigh`
  or `agent-swarm` is not one of the four, so it compacts on its own Spark exactly as it
  always has.
- The hop has one guard, and it picks a tier. A summary whose estimated input is over
  `EVO_T1_FAST_COMPACTION_INPUT_LIMIT` (default 24000) goes to `agent-low` - a Spark
  group, so it keeps the 262144-token window a full-size summary needs, at thinking baked
  `low` rather than the level the lane bakes - instead of being handed to a group too
  small to read it.

  A slow summary beats a summary of half the conversation.

  The guard is a ceiling the proxy may lower and never raise: the target group's own
  `max_input_tokens` in `litellm/config.yaml` caps it - a group that declares none leaves
  the key whole, and the proxy logs one line about it - so raising that key cannot park a
  summary inside a model too small to read it.

  Blank `EVO_T1_FAST_COMPACTION_SPARK_TARGET` and an oversized summary stays where it
  arrived, at the lane's own thinking level.
- Their degradation hops follow their parents, and each summary group carries its own:

  - `agent-xhigh-fast` -> `agent-xhigh` -> `coder`
  - `agent-swarm-fast` -> `agent-swarm` -> `coder`
  - `compaction-spark` -> `agent-low` -> `coder`
  - `compaction-fast` -> `agent-low` -> `coder`

  The two summary chains are deliberate: `agent-low` is the quickest answer the fleet has,
  and for `compaction-fast` it is also the only direction off a box that is already down -
  `coder`, `coder-fast` and `chat` all sit on the Arc box that group shares.

### The fleet lanes

- The two fan-out rows above are for a Grok Build fleet, not for this session: Hermes
  itself stays on `agent`, because a chat is one long conversation and that is exactly what
  the pin is for. Each serves a child that answers once, so there is no warm prefix for a
  pin to protect and the lift costs nothing here.

  The reader gets `low`, because mapping work is a lookup it returns as a digest; the
  skeptic gets `xhigh`, the level `agent` itself carries, because it is the check that what
  landed is actually true and it opens the files it judges rather than trusting the diff it
  was handed.

  Their degradation hop differs from the swarm's as well: each hops through the lane that
  bakes its own level before Arc (`agent-explore` -> `agent-low` -> `coder`,
  `agent-review` -> `agent-xhigh` -> `coder`), so a fleet that dispatched a reader at `low`
  gets a `low` answer back.

### The turbo box and the two bench boxes

- `agent-turbo` is one vLLM box, not a fleet. It always emits a `reasoning` field. The
  previous weights answered at roughly 60 tok/s on one stream -- faster than any Spark --
  and the checkpoint it serves now, `Qwen4-35B-A3B-NVFP4`, publishes no throughput; the
  launcher defaults the box to 2 concurrent streams (`--max-num-seqs 2`), so it is a box
  for a conversation or two.

  A fan-out still goes to `agent-swarm`: a third request to this box queues behind the
  first two rather than spreading. And the level it bakes is a shape rather than a dial --
  the previous weights measured 59.8 / 59.8 / 59.6 tok/s at `low` / `medium` / `xhigh`,
  and what a baked level does on the checkpoint served now is unmeasured: the launcher
  wires no per-request thinking control, `--reasoning-parser qwen4` being a launch flag
  and its scripts carrying no `enable_thinking`, no `chat_template_kwargs` and no
  `reasoning_effort` -- an absence in the launcher, not proof the endpoint rejects the
  field, and the same weight family answers `high` per request on the Spark boxes -- so
  `agent-turbo` is the row that bakes `xhigh` and `deep-chat` the one that bakes `medium`.
- `deep-chat` is that same box, that same served id and that same window as `agent-turbo`,
  with `medium` baked: the dense conversational row, for a conversation that wants the
  fast box without asking for the xhigh shape. It is one of the four lanes that compact,
  and it compacts on `compaction-turbo` like its parent.
- `compaction-turbo` is that same box kept as a summariser, with no baked effort. It is
  the turbo family's compaction group: a session on `agent-turbo` or `deep-chat` hands its
  one summary call here by default, and naming `compaction-turbo` in
  `EVO_T1_FAST_COMPACTION_TARGET` overrides the family map for every hopping lane -- the
  two `*-fast` ones included, which then leave Spark for this box -- paired with
  `EVO_T1_FAST_COMPACTION_INPUT_LIMIT=98304`. The shipped default of that guard stays
  `24000`. The two lanes that hop here by default run their conversation on this box
  already, so the ordinary cost is one short call; what to watch for is a conversation
  already on `agent-turbo` when a summary arrives, because the box holds 2 concurrent
  streams and the two then sit on that box together, making the summary slow rather than
  cheap. The rule is the guard's: the router forks at the smaller of that key and the
  declared window of whichever group the fork names, so what a limit has to leave is room
  for the summary reply - `98304` of the turbo's 262144 leaves 163840 for it, and `24000`
  of the Arc's 32768 leaves 8768.
- The two bench boxes are llama.cpp, and they ignore the model id you send: one GGUF per
  box is loaded at a time, that model answers whatever you ask for, and the reply's
  `model` field carries its real name. A swap is therefore zero-config here -- and it is
  why no alias above names a model family: the alias cannot tell you what you are
  talking to.

  `bazelisk run //scripts:bench -- status`, or the homepage card, is what answers that
  question. Both are host lines -- this image has no bazelisk -- so print it there and
  hand it over. A box may also simply be down, so read one of those before you trust an
  answer's speed.
- Reach for `bench` unless you need a particular box: it is the group with both
  deployments, so the health filter drops the dead box and keeps the live one.
  `bench-1` and `bench-2` pin one box each and declare no hop, which makes them the
  names for "this box", not a way to stay up.

  Neither is a fleet lane. At 15-25 tok/s with a model that changes under it, a bench
  box is for trying a GGUF, and a writer wave belongs on `agent-swarm`.
- Their degradation hops:

  - `agent-turbo` -> `agent` -> `coder`
  - `deep-chat` -> `agent` -> `coder`
  - `compaction-turbo` -> `agent-low` -> `coder`
  - `bench` -> `bench-1` -> `bench-2`

  So a turbo request the box cannot answer is answered by the Spark fleet at the level
  `agent` bakes, and a bench request that fails walks the two boxes and stops:
  `bench-1`, `bench-2` and `coder` declare no hop of their own.

### Context caps

- `coder` / `coder-fast` cap at 32k context; `agent` is much larger.

## Switching the model

### The three verbs

Three verbs change the model, and which one you have depends on whether a session is
already running:

```sh
hermes config get model.default
hermes config set model.default chat    # or: agent, agent-medium, agent-swarm
```

- A session already open: type `/model <alias>`. That is the switch for the rest of
  that conversation.
- No session yet: pass `--model <alias>` on the command line.
  `//scripts:hermes-shell -- -m <alias>` is the stack's form of it: the CLI forwards
  the value into the container as `HERMES_MODEL`.
- Across every session: `hermes config set model.default <alias>`, the same key the
  `get` above reads. Say the alias out loud before you set it, and read it back with
  `hermes config get model.default`.

  `model.model` is the legacy spelling of that value: the loader copies it to `default`
  only when `default` is absent, then drops it, and a persisted `/model` writes
  `default:` - so after one in-session switch `hermes config set model.model <alias>`
  prints a success line and changes nothing, and `hermes config get model.model` answers
  "Config key not set" even when a model is set.

### The alias has to be declared

All three take a pickable alias from the table above - every row but `compaction-fast`,
which no row declares and the picker never offers, for the reason given below.
`compaction-spark` and `deep-chat` are declared like the rest, so a Hermes surface - the
picker, a typed `/model <alias>`, `hermes config set model.default` - names either one
directly. And the alias has to be *declared* for any of them to land.

That is what the seed's `providers:` block in `hermes/config.yaml` is for: Hermes routes
a typed `/model <alias>` to the provider row that declares that id, and leaves a name no
row declares on the current provider as an unknown hidden model.

So when an alias "does nothing", the declaration is the first thing to check - an alias
the proxy serves that no row lists is routable at LiteLLM and invisible to the picker.
The gate in `tests/bats/hermes-config.bats` fails when the two lists drift.

### Re-seeding is a host action

That block arrives with the volume, though: the seeder copies the seed only when the
file is absent, so a container seeded before it existed has no rows at all and every
alias lands in that hidden case.

Re-seeding is a host action, not one you can take from in here: hand the operator the
`hermes-doctor` `diff` check, which names that drift and prints the
`hermes-bootstrap --force` line that fixes it.

### The route is a separate setting

The other switch is the route, and it is a separate setting from the model.
`--provider <row>` and `hermes config set model.provider <row>` choose which
`providers:` row answers - its base URL, its key, its API mode - and they differ in
whether the model travels with it.

The CLI flag takes the row's `default_model` along, with `-m/--model <alias>` overriding
that:

- `--provider arc-chat` sends `chat`
- `arc-coder` sends `coder`
- `arc-coder-fast` sends `coder-fast`
- `litellm` sends `agent`

The config key is gated on no such flag: `hermes config set model.provider <row>` moves
the route alone, and the request keeps sending what the `model:` block holds.

Those rows all share one endpoint, so the picker folds them into a single `litellm` entry
listing every alias they declare, and the Arc rows stay reachable as `--provider` routes
and typed `/model` names rather than picker rows of their own.

So a route move is not always a model move: with the flag it is both, and through the
config key neither.

### The hidden alias

`compaction-fast` is the one alias the proxy serves that no row declares, so the picker
never offers it. It is the Arc summariser the hop reaches only when
`EVO_T1_FAST_COMPACTION_TARGET` names it - by default a Spark lane compacts on
`compaction-spark` and a turbo lane on `compaction-turbo` - and it carries no tool
support; the seed keeps `discover_models: false` so Hermes never adopts it off the
proxy's own model list.

That is a hide rather than a wall. Typing it lands in the unknown-hidden-model case
above, which Hermes *accepts*: the turn goes out with `model: compaction-fast` and the
proxy serves that alias like any other.

So keep the name out of what you type and out of what you tell an agent to reach for -
nothing blocks it for you.

Never write a key into `config.yaml` — `api_key` stays `${LITELLM_MASTER_KEY}`,
expanded from the environment.

## Do not

- Do not add rpm/tpm caps anywhere. No per-deployment limits — routing policy is
  `litellm/config.yaml` and nothing else.
- Do not call Ollama on `:11434` from here. It is unpublished on the Arc on
  purpose; LiteLLM reaches it over the compose network.
- Do not hand-edit `litellm/config.yaml` from this container to fix a model: that
  file is bind-mounted from the checkout, so edit it in git and recreate the
  `litellm` service.
- For a web lookup use the `web_search` tool: the seed pins `web.search_backend` to
  `searxng` and turns both keyless switches off, so the query goes to this stack's own
  instance and nowhere else.

  `web_extract` is left unconfigured on purpose, so a page fetch fails on the box rather
  than dialing an extractor.

  To see exactly what the instance returns, ask it directly:
  `curl -s "http://searxng:8181/search?q=<terms>&format=json"`.

  Do not add a vendor key or a `web.backend` for a third party to make an extract work -
  that is the operator's call, and it has a privacy cost worth naming first.
