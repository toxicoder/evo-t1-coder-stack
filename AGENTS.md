# evo-t1-coder-stack

Compose stack for GMKtec EVO-T1: Coder + LiteLLM + IPEX-LLM Ollama + Kasm + Homepage + Hermes. Operator docs in README.md. Hermes host assistant in docs/hermes.md. Shell conventions in docs/project-conventions.md. Branching in docs/branching.md.

## Where you run

### What you address from a workspace

You are usually editing this repo *from inside one of the workspaces it deploys*, not
from the stack host. `CODER_WORKSPACE_ID` set means you are in a Coder workspace
container (and, on the `devcontainer` template, inside a dev container built on that
workspace's own DinD sidecar). Assume all of this until you prove otherwise:

- `docker` addresses that sidecar daemon (`DOCKER_HOST=tcp://dind:2375`) or nothing,
  never the daemon running Coder/LiteLLM/Ollama/Kasm. An empty `docker ps` here is
  normal; it does not mean the stack is down.

- Whole-stack commands (`dev-stack`, `refresh-configs`, `storage-clean`, `pull-models`,
  `search-check`, `spark-verify`) work on the stack host or on the fleet, not on this
  workspace, so run them in a host shell.

  `search-check` probes `http://127.0.0.1:8181` by default and reads `$SEARXNG_URL` first;
  the agent env inside a workspace carries `SEARXNG_URL` (default
  `http://host.docker.internal:8181`), so a workspace-side probe needs no `--url`.

- GitHub auth has one entry point and one bounded procedure; see **GitHub auth** below.
  `github-auth check` works from either place:

  - on the host it enumerates the labeled workspace containers via docker, or probes a
    named container;
  - inside a workspace it runs SELF mode with no docker and no `DOCKER_HOST`, probing this
    environment's own credential chain and printing one `self:` line per credential.

  Pass only the repo URL there; a named container is refused with a pointer to the host
  shell.

- `host.docker.internal` and `172.17.0.1` are the stack host:

  - `:4000` LiteLLM
  - `:4001` switchyard, a routing front door (off by default; `SWITCHYARD_ENABLED`)
  - `:4002` switchyard-api, a routing front door (off by default; `SWITCHYARD_API_ENABLED`)
  - `:1234` PAIR, a routing front door (off by default; `PAIR_ENABLED`, host networking)
  - `:3002` the Coder agent tunnel
  - `:8181` SearXNG
  - `:9120` Hermes Webapp (LAN listener; the public name rides the router on `:8080`;
    the host assistant, not a workspace agent).

### Files and configuration you do not own

- The host's dotenv file is unreadable from a workspace (`**/.env` and `**/.env.*`
  are denied to the agent, and the deny has no exception for a benign read).

  Ask the CLI that owns the value instead - `dev-stack -- status`, `bootstrap -- --check`,
  `update-configs`, `refresh-configs` - or read `.env.example` for the key's shape.

- The `~/.grok` you see here shares STATE, not configuration.

  - In `shared` mode `~/.grok/notes`, `~/.grok/memory` and `~/.grok/sessions` each ride
    their own per-owner volume (`grok-notes-<owner-id>`, `grok-memory-<owner-id>`,
    `grok-sessions-<owner-id>`) and match across that owner's workspaces, while
    `~/.grok/config.toml` is a real file on this workspace's own home volume, rendered from
    the template on start, so a hand edit to it lasts until that one workspace restarts and
    touches no other workspace.

  - In `private` mode there is no per-owner mount at all and all three directories are that
    workspace's alone.

  - The old whole-profile volume `grok-profile-<owner-id>` comes back read-only at
    `~/.grok-legacy` purely for the one-time hoist of those three directories; a later
    `chore:` removes it.

  - A file carrying the stack marker (`managed-by: evo-t1-coder-stack`, the
    `"__evoT1Stack": true` JSON key, or the `__evoT1Stack = true` TOML key in
    `~/.grok/config.toml`) is stack-owned: change the seed in this repo and re-materialize
    it, never the copy that lives in a workspace.

  - `~/.grok/notes-setup.sh` and `~/.grok/notes/` (the canonical scratch file is
    `~/.grok/notes/<host/owner/repo>/notes.md`, one directory per clone) are both
    stack-owned and rewritten on every start; that start also sets `core.excludesFile` to
    `~/.grok/notes/exclude` when you never set it, which is why `notes.md`,
    `.scratch-notes.md` and `.grok/plans/` (the `ez-micro-plan` dispatch plan, its `ctx/`
    briefs and its `results/` reports) are ignored in every repo here.

### Bazel and the contributor container

- Bazel behaves the same here, so `//:test-fast`, `//:lint` and
  `bazelisk run //scripts:<stem>` all still run.

- `EVO_T1_DEVCONTAINER=1` instead of `CODER_WORKSPACE_ID` means the **contributor** dev
  container (laptop or the CI image built from `images/dev/`), not a Coder workspace:

  - same golden image, `github-auth check` runs SELF there too, and
    `bazelisk run //scripts:test-in-image --` is the host ingress that docker-runs the gate
    in `evo-t1-dev:latest`.
  - Coder workspaces of *this* repo still stay on the `workspace` template -
    `.devcontainer/contributor-env` makes `new-workspace`'s probe a miss, so never copy that
    sentinel into another repo.
  - `scripts/setup-host.sh` remains the stack-host bootstrap only.

- - -

## Agent fleet

### Model lanes

Local lanes only, every one of them an alias in `litellm/config.yaml` over the three Spark
boxes, the Arc, or the Turbo vLLM box:

| Lane | Notes |
| - | - |
| `agent-turbo` | (the Turbo vLLM box, roughly one stream: the default session lane, `grok_default_model` in both templates - the orchestrator conversation keeps its warm prefix there while the subagent waves ride the Spark lanes) |
| `deep-chat` | (the same Turbo vLLM box at a baked medium thinking level: the dense conversational alias) |
| `agent` | (xhigh, session-pinned) |
| `agent-low` / `agent-medium` / `agent-xhigh` | (that group at a baked thinking level) |
| `agent-swarm` | (xhigh, pin lifted: the fan-out lane) |
| `agent-swarm-high` / `agent-swarm-low` | (the fan-out lane at a baked high / low thinking level, pin lifted: a subagent fleet that thinks below its orchestrator, picked with `--var grok_subagents_lane`) |

plus the two role lanes:

| Lane | Notes |
| - | - |
| `agent-explore` | (low, pin lifted: mapping and evidence) |
| `agent-review` | (xhigh, pin lifted: the mandatory independent-review phase) |

The two `-fast` aliases, `agent-xhigh-fast` and `agent-swarm-fast`, are their namesake lane
deployment for deployment; the compaction family map they ride - `compaction-spark` for the
Spark lanes, `compaction-turbo` for the turbo lanes, `EVO_T1_FAST_COMPACTION_TARGET`
overriding both - is the seed's **Role** section
(`templates/common/GROK_BUILD_AGENTS.md`).

They are operator-selected session models, so nothing pins a subagent role to them. No cloud
model id belongs anywhere in this repo. Alias detail and the routing arithmetic:
`docs/litellm-routing.md`.

The subagent width tracks the live fleet: the `# fleet-width:` line beside `max_concurrent`
is push-derived - `bazelisk run //scripts:push-template` forwards the measured width (boxes
x PARALLEL) with its derivation note as a pair, only when the recipe is reachable so the
figure is measured, and otherwise forwards neither and the typed default stands, with both
width knobs validated 1..64 in both template twins. Each workspace boot probes the live
fleet after writing the profile and prints exactly one warning line when the render outlives
the fleet - the baked box count against the live one - naming the re-push that re-measures
it, and exactly one skip line when the probe cannot run.

#### Pinning and wave width

The parent conversation stays on `agent-turbo`: pinned, roughly one stream at a time,
keeping its warm prefix there. Writers and the other fan-out roles ride the unpinned
lanes - `agent-swarm` for the writers, `agent-explore` for the mappers, `agent-review`
for the skeptics - so a wave spreads over every box its alias places. A session-pinned
writer lane caps the useful width at that one box's `PARALLEL` streams: read the pins
with `bazelisk run //scripts:subagent-check` and lift the pin (`agent-swarm`) for any
wave of two or more children. Rollback: `--var grok_subagents_lane=agent` re-pins the
writers to one box; the unpinned default is the normal path.

### The seeded rulebook, roles, and skills

The rulebook a workspace boots with is the seed `templates/common/GROK_BUILD_AGENTS.md`,
rewritten into `~/.grok/AGENTS.md` on every start while it carries the stack marker. This
file is repo operator documentation; the seed is the source of truth for agent behaviour.

The rest of the suite the same boot seeds is `templates/common/*.AGENT.md` (seven role
definitions: the fleet's six plus the advisor's `documenter`) and
`templates/common/*.PERSONA.toml` (three overlays) into `~/.grok/agents/` and
`~/.grok/personas/`, and `templates/common/*.SKILL.md` into `~/.coder/skills/` with a `cp`
twin in `~/.agents/skills/`. Twenty-eight skill seeds ship that way: twenty-four through the
nine seed bodies (the five `stack-*.sh.tftpl` bodies, which lay twenty of those between
them, plus `reflect-seed.sh.tftpl`, `trunk-refactor-seed.sh.tftpl`,
`ez-micro-plan-seed.sh.tftpl` and `noca-ops-seed.sh.tftpl`, one each),
`grok-build-delegation.SKILL.md` and `drawio-diagrams.SKILL.md` through the `config_seed`
manifest, and the two repo-tier seeds `ez-bazel-first` and `stack-repo-commands`, which
`stack-repo-skills.sh.tftpl` lays inside the repository it converts rather than in a home
tree. Each is written by one body or by that manifest, and each rides the reseed contract -
absent gets this
boot's bytes, a copy still carrying `managed-by: evo-t1-coder-stack` gets them again, a
marker-free copy is left alone - and twenty-six of the twenty-eight are
named a second time in the `config_seed` manifest beside the bodies that write them -- that
list is not a second author, it is the same bytes for a host tree or a workspace that missed
a boot. The per-body list sits
under **Template payloads and their twins**. Change the seed in this repo and re-materialize
it, never the copy that lives in a workspace.

Which lane each role rides is rendered from the `grok_subagents_lane`, `grok_explore_lane`,
`grok_plan_lane` and `grok_review_lane` template variables, and the checkpoints a fleet run
has to clear are the skill trio:

- `ez-micro-plan` (plan, lanes, dispatch check)
- `feature-implementation` (Plan Mode to verified change)
- `skeptical-review` (the independent pass every multi-file change ends with)

- - -

## GitHub auth

Read this before you touch a credential. Across 222 past sessions in this workspace 29 hit
a GitHub auth error and the worst burned about 30 turns rediscovering one cause. It is
almost never the grant.

The stale injected pair, `bazelisk run //scripts:github-auth -- check <repo-url>` and its
verdicts, `bazelisk run //scripts:github-auth -- fix <repo-url>`, the `HANDOFF` line, the
`env -u GH_TOKEN -u GITHUB_TOKEN gh ...` prefix, the never-do list, and the sanctioned
pasted PAT are the seed's **GitHub auth** section
(`templates/common/GROK_BUILD_AGENTS.md`), which states them in full. The repo-specific
parts:

- `push would WORK`: auth is not your problem. Stop reading credentials and go re-read the
  git or gh error you actually got.
- `fix` mints a live token through Coder external-auth, writes the gh auth store, points
  git's helper at that store so a stale pair cannot shadow it, and re-proves the verdict.
- Still failing after the one retry: stop, and report the verdict lines you got.
- git sends the first answer its helpers give: the stack's `!gh auth git-credential` echoes
  the injected pair, while the store beside it stays healthy because `gh_token_refresh`
  re-mints it every 20 minutes.
- Full usage: `bazelisk run //scripts:github-auth -- -h`. The measured background and the
  per-verdict remedies live in `docs/troubleshooting.md`.

- - -

## Commands

Prefer Bazelisk. Make is a shim.

### The gate

| Purpose | Command |
| - | - |
| test: | `bazelisk test //:test-fast` |
| one suite: | `bazelisk test //tests:bats_<stem>_test` (dashes -> underscores) |
| lint: | `bazelisk test //:lint --test_tag_filters=manual` |
| fmt: | `bazelisk run //:fix` |
| gate: | `bazelisk run //:validate` |
| full gate (what pre-push and CI run): | `bazelisk test //:test-all` |

- gate on demand: `bazelisk run //scripts:pre-commit -- [--all|--image]`
- install the commit/push hooks once: `bazelisk run //scripts:install-hooks -- [--check|--uninstall]`

### Coverage and script targets

| Purpose | Command |
| - | - |
| coverage: | `bazelisk test //tests:shell_coverage` (every production shell function executed), `//tests:py_coverage` (Python statements+branches), `//docs-site:unit_coverage` (docs-site functions) |
| scripts: | `bazelisk run //scripts:<stem> -- <args>` (keep dashes) |

### Stack and workspace CLIs

- dev stack: `bazelisk run //scripts:dev-stack -- up|down|status|logs|reset`
- prod (stable) stack: `bazelisk run //scripts:prod-stack -- up|down|status|logs|reset`

| Purpose | Command |
| - | - |
| pull + deploy in one step (host shell; `--dry-run` to plan): | `bazelisk run //scripts:update-stack` |
| new workspace: | `bazelisk run //scripts:new-workspace -- --dry-run <git-url>` |
| new repository from the scaffold (host shell; `--dry-run` to render locally only): | `bazelisk run //scripts:new-repo -- --dry-run <name> [--lane <lane>]` (the scaffold offers the lane ids; the run prints what is available) |
| MCP lanes: | `bazelisk run //scripts:mcp-check` (declared lanes, `command=` binaries, lane credentials, and each server's handshake; runs inside a workspace or on the host) |
| NOCA computer-use lane: | `bazelisk run //scripts:noca-check` (read-only sweep of install, gateway, router, LiteLLM wiring, MCP, and VM targets; skips cleanly when `noca` is absent; `--print-wiring` emits the LiteLLM wiring without `noca` on PATH) |

### Cleanup, config, and the container

- branch cleanup (run it before you delete anything, and after a merge round):
  `bazelisk run //scripts:branch-hygiene -- [--repo DIR] [--remote NAME] [--max-age DAYS] [--strict] [--fetch] [--plan]`
  - the machine check for `docs/branching.md`: an environment-named branch is an
  error, a merged-but-undeleted or past-lifetime branch a warning, each printed with
  its tip SHA because that is the record a deletion has to leave behind. It reports
  and never deletes;

  - `--plan` prints the commands for a human to run
  - `--fetch` (the run's only write: `git remote update --prune` over the selected
    remotes, touching this checkout's remote-tracking refs and no branch on the remote)
    is what makes the remote rows current before you act on them.

- config refresh: `bazelisk run //scripts:update-configs -- env|workspace|all`
  (`workspace` addresses docker, and inside a workspace the CLI only reaches that
  workspace's own DinD sidecar - run it in a host shell or name `--container`/`--home`)

| Purpose | Command |
| - | - |
| contributor seed (laptop/CI home, devcontainer postCreate): | `bazelisk run //scripts:seed-dev-env -- [--home DIR] [--litellm-url URL] [--context7-mcp] [--devcontainer] [--force] [--dry-run]` (`--context7-mcp` keeps the `[mcp_servers.context7]` block even with no `CONTEXT7_API_KEY` in the environment, which is what the contributor devcontainer passes so a laptop home matches what a workspace gets) |
| gate inside the golden image, from a host that is not the contributor container: | `bazelisk run //scripts:test-in-image --` |

- contributor container self-config (the Bazel cache seam, the home seed, the git hooks, the
  detached warm-up): `bash .devcontainer/library-scripts/configure.sh create|start|status`
  (`--dry-run` to plan). The Dev Containers `postCreateCommand`/`postStartCommand` run it; a
  contributor runs it by hand only to re-plan after editing the config, or to read `status`
  when a warm-up is the suspect (`/tmp/evo-t1-warmup.status`).

### Running a script from the shell

`scripts/setup-host.sh` is the only script run from shell, and only on the stack host (installs
Bazelisk; `--repair` recovers leftover runfiles so `bazelisk run` can start, and on Linux installs
public DNS so host `git pull` still resolves
github.com).

The one exception is `.devcontainer/library-scripts/configure.sh`, run by the Dev Containers hooks
inside the contributor container, where no Bazel build exists yet to run it. Everywhere else the
toolchain comes from the golden image. Everything else is a Bazel
target.

### What done means

Done means `//:test-fast` + lint green - inside the contributor container or
`evo-t1-dev:latest` (`//scripts:test-in-image`); a native Darwin run is convenience only.

A Bazel summary reading `Executed 0 out of N tests: N tests pass.` is a cached pass over
unchanged inputs, which is a real pass: take one uncached pass
(`bazelisk test //:test-fast --nocache_test_results`) before you open a PR rather than
re-running the gate on a hunch.

Stack changes must be verified on the dev stack first.

- - -

## Read the graph before you grep

The BUILD files are the machine-readable record of who reads what, and
`//tests:bats_bazel_deps_test` fails when that record drifts from the sources. So a
structural question here already has a ground truth, and `bazelisk query` answers it in
under a second. Derive it instead of re-deriving it with a recursive grep or a pile of
BUILD reads:

| Question | Command |
| - | - |
| which tests to run for what you touched: | `bazelisk run //scripts:bazel-map -- scope --untracked` (or `-- tests-for <path>...`) |
| is this new payload file visible to the gates at all: | `bazelisk run //scripts:bazel-map -- owners <path>`, and `-- unlisted <dir>` for a directory that may never have joined `//:stack_data` |
| what a target actually reads (its declared runfiles): | `bazelisk run //scripts:bazel-map -- files <target>` |
| the twin that has to move with a template payload file: | `bazelisk run //scripts:bazel-map -- twins <path>` |
| a target name you are not sure of: | `bazelisk run //scripts:bazel-map -- targets <spec>`. A guessed label costs a wasted `ERROR: no such target` turn; the query costs none. |

### Scoping the run

`--json` routes the prose to stderr, so stdout is a bare label list you can hand to
`bazelisk test`. Scoping the run is the point: keep the full `//:test-fast` for the one
uncached pass before the PR, and iterate on the derived list.

For anything the verbs do not cover (predicates, `somepath`, `intersect`, the caveat that an
empty query is not proof that nothing depends on a file) see
`docs/contribute/navigate-with-bazel.md`.

- - -

## Structure

### Scripts and libraries

- `scripts/*.sh` - operator CLIs; `scripts/lib/*.sh` - sourced helpers (do not copy log/die helpers). Python programs live in `scripts/lib/*.py`, awk programs in `scripts/lib/*.awk`, and POSIX remote probes in `scripts/lib/probes/`. Import them (`source`, `python3 file.py`, `awk -f`, `cat` + `sh -c` / `ssh`); do not embed a second language in the caller.

- Operator CLIs source `scripts/lib/common.sh` and print `== section ==`, `-> phase`, `ok:`, `warning:`, `note:`, `error:`, and a closing `summary: N ok, W warnings, F failed`. CLIs without `--json` unset `JSON_MODE` after source.

### Template payloads and their twins

- `templates/workspace/` and `templates/devcontainer/` keep independent `.tftpl` payload copies
(edit both twins when changing one). `coder_script` bodies are sibling `.tftpl` files rendered with
`templatefile()`.

- `templates/common/` exists once instead and both templates consume it:

  - `GROK_BUILD_AGENTS.md` with its `agents-seed.sh.tftpl` body (the
    `coder_script "agents_seed"` that writes `~/.grok/AGENTS.md`, which keeps the rulebook out
    of the startup argument's byte budget)
  - `vscode-alt.svg`, `notes-setup.sh`, `tmux.conf`, `grok-build-terminal.sh`,
    `vscode-terminal-tmux.sh`
  - The twenty-eight skill seeds are the `templates/common/*.SKILL.md` files. Twenty-four are
    laid by one body into `$HOME/.coder/skills/<name>/SKILL.md` with a `cp` twin in
    `$HOME/.agents/skills/`, each on the reseed contract, and the same twenty-four are named
    again in the
    `config_seed` manifest so a host tree or a missed boot reaches the same bytes; the
    remaining four are `grok-build-delegation` and `drawio-diagrams` (manifest only) and the
    two repo-tier
    seeds the next body below lays inside a converted repository:

    | Seed body | What it lays |
    | - | - |
    | `stack-skills.sh.tftpl` | (the `coder_script "stack_skills"` body) -- the single-agent procedures over the operator's own session and notes data: `ez-learn.SKILL.md`, `ez-skillify.SKILL.md`, `ez-create-skill.SKILL.md`, and `reflect-and-evolve-repo.SKILL.md` with its checklist companion into a `references/` subdir of the same skill directory |
    | `stack-repo-skills.sh.tftpl` | (the `coder_script "stack_repo_skills"` body) -- the repository-conversion procedures: `ez-bazel-first.SKILL.md` with its `ez-bazel-first.owned_files_check.py` and `ez-bazel-first.glob_budget.py` helpers, `stack-repo-commands.SKILL.md`, `ez-strong-types.SKILL.md` with its `ez-strong-types.type_baseline.py` helper, and `ez-trunk-based-repo.SKILL.md`. Each helper sits in a `scripts/` subdir of its own skill directory. The first two of those land repo-local, not in a skill home: both are built from `$evo_t1_repo` at `templates/common/stack-repo-skills.sh.tftpl:119` and `:197`, so a reader who greps only `$HOME/.coder/skills` gets the wrong inventory of this family |
    | `stack-fleet.sh.tftpl`, | the body that also seeds the six role definitions and the three persona overlays -- the fan-out checkpoints: `feature-implementation.SKILL.md`, `skeptical-review.SKILL.md`, `security-audit.SKILL.md`, `bug-hunt.SKILL.md` |
    | `stack-advisors.sh.tftpl`, | the body that also seeds the `documenter` role -- the advisor runbooks: `documenter.SKILL.md`, `performance-optimizer.SKILL.md`, `debugger.SKILL.md`, `migrator.SKILL.md`, and `ez-code-index.SKILL.md` with its `ez-code-index.code_index.py` helper |
    | `stack-patterns.sh.tftpl` | (the `coder_script "stack_patterns"` body) -- the five pattern skills: `builder-verifier.SKILL.md`, `parallel-lanes.SKILL.md`, `best-of-n.SKILL.md`, `council-of-models.SKILL.md`, and `team-of-reviewers.SKILL.md` |
    | `reflect-seed.sh.tftpl` | (the `coder_script "reflect_and_evolve"` body) -- the reflection runbook on its own, `reflect-and-evolve.SKILL.md`, with the working checklist into `references/` (`templates/common/reflect-seed.sh.tftpl:60`) |
    | `reflect-sweeper-seed.sh.tftpl` | (the `coder_script "reflect_and_evolve_sweeper"` body) -- the family's session sweeper, `session_signals.py` into a `scripts/` subdir of the same skill directory (`templates/common/reflect-sweeper-seed.sh.tftpl:43`), on its own for the one-argument ceiling its header gives: the sweeper is wide enough that all three payloads compose past the bound a single exec'd body holds to |
    | `trunk-refactor-seed.sh.tftpl` | (the `coder_script "trunk_refactor_command"` body, declared by that resource name in `templates/workspace/main.tf`) -- `/trunk-refactor`, the repository-conversion procedure, on its own for the one-argument ceiling its header gives |
    | `ez-micro-plan-seed.sh.tftpl` | (the `coder_script "ez_micro_plan_command"` body, display_name "Seed the dispatch planner") -- `/ez-micro-plan`, the dispatch planner's own `ez-micro-plan.SKILL.md`, from one `chomp(file())` entry of that body's map into a quoted here-doc, marker-aware in both homes. Its `ez-micro-plan.plan_check.py` helper, into a `scripts/` subdir of the same skill directory, rides the sibling `ez-micro-plan-check-seed.sh.tftpl` (the `coder_script "ez_micro_plan_check"` body, display_name "Seed the dispatch readiness checker"), which takes that one `chomp(file())` entry and nothing else. Both left `stack-repo-skills.sh.tftpl` for the usual ceiling reason: the agent execs each `coder_script.script` as one argument, so a second resource buys a second ceiling under the 131072-byte single-argument limit, and those two payloads had pushed the repository-skills body past the 126976-byte budget `//tests:bats_startup_script_size_test` weighs every body against. |
    | `noca-ops-seed.sh.tftpl` | (the `coder_script "noca_ops_command"` body) -- the NOCA computer-use runbook, `noca-ops.SKILL.md`, interpolated from that body's map into both skill homes |
    | not a body: `grok-build-delegation.SKILL.md`, | which the `config_seed` manifest in `scripts/lib/config_seed.sh` writes into both skill homes beside the other config seeds |
    | not a body: `drawio-diagrams.SKILL.md`, | laid the same way, by the `config_seed` manifest alone: the devcontainer twin carries within a couple of hundred bytes of the 126976-byte startup budget `//tests:bats_startup_script_size_test` weighs every body against, so a second seed body could not have carried it |

  - `coder-agents.md`, `mcp-cache-proxy.json`, and `gh-token-refresh.sh.tftpl`
  - `infisical-secrets.sh.tftpl` (the `coder_script "infisical_secrets"` body that fetches the
    workspace's credentials at boot)

  The push stages all of them beside each staged `main.tf`; pushing without any one of them fails
  early by design. The SVG must produce a data URL of at most 256 characters
  (`workspace_apps.icon` is varchar(256) on Coder
  v2.39).

### Tests and the contributor container

- `tests/bats/` - hermetic Bats; stubs in `tests/bats/tool_stubs/`.

- `.devcontainer/` is the contributor entry point and is maintained *with* the project, not
  beside it.

  - `devcontainer.json` builds `images/dev/` directly (no overlay Dockerfile, no
    `features`, no `persistentHome`) and `cacheFrom`s the image CI publishes, so bumping a pin
    in `images/dev/tool-versions.env` is the dependency update and needs no container edit; a
    new *gate* tool goes into the image plus its pin, a contributor-only convenience goes into
    `library-scripts/configure.sh`, and nothing contributor-only goes into the image (it is
    shared with Coder workspaces and CI).
  - The editor lint and format pins in
    `customizations.vscode` (`shellcheck.executablePath` + `shellcheck.customArgs`,
    `shellformat.path` + `shellformat.flag`) carry the gate's own flags and must belong
    to an extension the config installs - `bashIde.*` configures a different shellcheck
    extension and is inert.
  - the `mounts` volumes and the block `configure.sh` writes into `~/.bazelrc` move together on
    the shared `EVO_T1_BAZEL_CACHE_ROOT` - that pairing is the build-efficiency seam, since
    Bazel's disk, repository and output caches live in named volumes while `$HOME` dies with
    the container.
  - a new top-level directory of shell joins the
    `lints/run_shellcheck.sh` / `lints/run_shfmt.sh` / `fix.sh` scan sets and `lints/BUILD.bazel`
    (`.devcontainer` is already in all four).
  - `//:devcontainer` ships the whole directory, and
    `bazelisk test //tests:bats_contributor_devcontainer_test` reads the JSON as data, reads the
    lint flags out of the two runners instead of repeating them, and drives `configure.sh`
    against a fixture, so a renamed mount target, a missing `EVO_T1_DEVCONTAINER` marker, or a
    lint pin that drifted from the gate is a failing test rather than a cold cache on someone's
    laptop.

  Keep `contributor-env` tracked.

### Mounted payloads and public names

- `searxng/settings.yml`, `homepage/**`, `hermes/**`, `proxy/*.conf` - payloads bind-mounted
read-only (`hermes/config.yaml` and `SOUL.md` are seeded into the named volume; `hermes/skills/` is
mounted ro at
`/opt/stack-skills`).

- `proxy/certs/` is `.bazelignored` (bootstrap issues those on the host).

- Public names are composed by `scripts/lib/domain.sh` from `STACK_DOMAIN_BASE` /
  `STACK_SUBDOMAIN_SUFFIX` / `STACK_ENV_LABEL` / the `*_NAME` keys:

  - `proxy/router.conf.template` is the source
  - `proxy/router.conf` is its render under the example zone
  - `bootstrap` writes `proxy/router.gen.conf` (gitignored, and excluded from `//:stack_data` by
    glob `exclude`, since `.bazelignore` only covers directories) selected by `STACK_ROUTER_CONF`

  Edit the naming parts, never a rendered conf.

- A new top-level payload directory is invisible to `test-fast` and `lint` until it is
  added to `//:stack_data` (a new `scripts/*.sh` needs no filegroup edit - the
  `shell_sources` glob picks it up, and it instead needs a key in `_SCRIPT_LIBS` or
  `_SCRIPT_PAYLOAD` in `scripts/BUILD.bazel`, or `//scripts` fails analysis rather than
  quietly inheriting the world; `//scripts:doc_sources` is the union of those sources).

- `//:validate` parses YAML under `homepage/config/*.yaml`, `litellm/config.yaml`,
  `hermes/config.yaml`, and `searxng/settings.yml`.

### Workspace state and editor configuration

- Workspace `~/.grok` is per-workspace configuration plus shared state:

  - `shared` mode (the default) mounts three per-owner volumes at `~/.grok/notes`,
    `~/.grok/memory` and `~/.grok/sessions`, and mounts the old whole-profile volume
    `grok-profile-<owner-id>` read-only at `~/.grok-legacy` for the one-time hoist only;
    `private` mode mounts none of them.
  - `config.toml` is that workspace's own file, rendered on start, with

    - `[ui] theme` from the `grok_theme` create-form parameter (the contributor seed takes
      the same choice as the `GROK_THEME` environment variable)
    - `[ui] permission_mode` from the `grok_permission_mode` create-form parameter (the seed
      takes it as `GROK_PERMISSION_MODE`, defaulting to `always-approve`)

  - code-server's `~/.local/share/code-server/User/settings.json` is a real file too,
    rendered per workspace with `workbench.colorTheme` from `vscode_color_theme` and the
    shared `~/.shared/vscode/settings.json` layered over it as an overlay, the theme
    re-asserted last.

### The project scaffold

- The project scaffold `scripts/new-repo.sh` renders is its own repository (`toxicoder/ezrepo`
  by default; `--template-url` / `$EZREPO_URL` point elsewhere) and is vendored nowhere here.

  - The CLI shallow-clones it into a scratch dir, overlays only the lanes the operator named,
    and strips the scaffold's own paths (`.template-lanes/`, `.self-check/`, `.git`), so a new
    language lane is a change to that repository alone: lane ids are discovered from the
    clone, never listed here.
  - The seven `__PROJECT_*__` tokens are named once, in `NEW_REPO_TOKENS`; the
    scaffold may use any subset, and a token outside the set survives rendering into the new
    repository.
  - The scaffold's own invariants are pinned by its `.self-check/` suite; this repo's
    `tests/bats/new-repo.bats` pins the renderer against the canned tree in
    `tests/bats/fixtures/ezrepo-template/`.
  - The `New project` preset in both template twins, plus
    `--task`, is the hand-off that turns a render into a workspace.

### Runtime and model transport

- Runtime is `docker compose`. Do not add Kubernetes.

- LiteLLM is the sole model transport. Never re-add per-deployment rpm/tpm caps.

  GitHub auth is only Coder External Auth (id `github` by default, or
  `CODER_EXTERNAL_AUTH_0_ID` from coder.env): no static token or PAT in a template, an env
  file, a remote URL, or a commit.

  The one sanctioned credential is a pasted PAT in a single workspace's gh store, installed
  by `github-auth auth` from the stack host, and only after `check` has answered
  `REFUSED-GRANT`, `NOT VISIBLE` or `REJECTED`.

- - -

## Working rules

- Agent behaviour, the branch / commit / push discipline, and the GitHub auth procedure are
  the seed's job (`templates/common/GROK_BUILD_AGENTS.md`, sections **Git, Commits, and Pull
  Requests** and **GitHub auth**); this file states the repo's own rules only.
- Prefer small focused changes. Default one repository per workspace.
- Prefer Bazel targets over direct script execution.
- Never introduce a static GitHub token into the stack; the single exception, the
  per-workspace PAT that `github-auth auth` installs after `check` proved the minted
  credential cannot write, is the seed's **GitHub auth** section's sanctioned credential.

- - -

## Tests

Ship tests with the shell they cover.

- New function needs a `# @function` block and an asserting Bats test.
  `//tests:shell_inventory` and `//tests:doc_coverage` enforce this.
- No `eval`.
- Prefer `"${var}"`, `[[ ]]`, `$(...)`.

- - -

## Branching

Trunk-based: `main` is the only long-lived branch. Commits: `feat:`, `fix:`, `docs:`, `test:`, `chore:`, `ci:`, `refactor:` + imperative summary.
The branch / commit / push discipline - branch before the first edit, one commit per unit with
its own check green, the push waiting for the pull request - is the seed's **Git, Commits, and
Pull Requests** section (`templates/common/GROK_BUILD_AGENTS.md`).

Non-negotiables, in this repo and in any repo this agent converts:

- `development` / `staging` / `production` are environments (GitHub Environments, compose
  project names + env files, namespaces, overlays, inventory groups), never git branches.
- Work branches are short-lived, cut from the tip of `main`, merged by PR, deleted on merge.
- Incomplete work lands on `main` behind a flag that defaults off - env var, compose profile,
  `config/flags.yaml`, template parameter, in that order. No flag service unless asked.
- Promotion is the same commit/tag applied to another environment; nothing is rebuilt per
  environment.
- Never force-push, never rewrite a shared branch, never delete a remote branch without
  confirmation, and record each proposed deletion's tip SHA.
- Converting a repo to this model is `/trunk-refactor`
  (`templates/common/trunk-refactor.SKILL.md`, seeded by
  `coder_script "trunk_refactor_command"` from `templates/common/trunk-refactor-seed.sh.tftpl`
  and reachable here through the
  `.grok/skills/trunk-refactor/SKILL.md` symlink); the prose version is
  `docs/workflows/trunk-feature-flags-refactor.md`, and `docs/branching.md` stays the rule of
  record.
