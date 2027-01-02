---
title: Coder workspace templates
description: "Deep reference for `templates/workspace/` and `templates/devcontainer/`: what they build, how they get pushed, and what every variable means."
tags: [coder, templates, workspaces, terraform]
---

# Coder workspace templates

**What's on this page**

- What the two templates make, and when the `devcontainer` toggle matters
- How `push-template.sh` ships the source, and the same push by hand
- Every create-form field and template variable, with its default
- Autostop, TTLs, Docker-in-Docker, and the DinD sidecar failure modes
- Terminal and editor defaults inside the container, and workspace GitHub credentials
- The Infisical boot fetch: its two gates, its eight agent-env keys, and `~/.infisical/agent.env`

**What this enables**

- Choosing between the plain container and the devcontainer before you click create
- Reading a failed push or a stuck workspace against what the template actually does
- Changing a template variable without guessing which file owns it

Deep reference for `templates/workspace/` and `templates/devcontainer/`: what they build,
how they get pushed, what each template variable means, and how the create form and the
in-editor terminal and editor behave.

Related: [project-conventions.md](project-conventions.md) (shell and payload conventions),
[SECURITY.md](https://github.com/toxicoder/evo-t1-coder-stack/blob/main/SECURITY.md), and
[docs/grok-build-and-agents.md](grok-build-and-agents.md)
(the long prose on the tmux profiles and the Grok Build session).

## Quick actions

| Task | Command | When |
| --- | --- | --- |
| Push or retry the templates | `bazelisk run //scripts:push-template` | after any change under `templates/` that should reach workspaces; no argument pushes every template, a template name retries just that one |
| Create a workspace from a Git URL | `bazelisk run //scripts:new-workspace -- <git-url>` | one command answers which template and whether to build the dev container; `--dry-run` decides without creating anything |
| Refresh configs in the running containers | `bazelisk run //scripts:update-configs -- all` | after a stack or `.env` change that must reach running workspaces |
| Repair a denied clone or push | `bazelisk run //scripts:github-auth -- fix <repo-url>` | the answer to every `push would FAIL`; run `check` first to read the chain |

## What the two templates make

Two templates live under `templates/`, and a push covers both.

- `workspace` (`templates/workspace/`) is the plain dev container.
- `devcontainer` (`templates/devcontainer/`) is the DinD-backed one.
- `workspace` goes first, `devcontainer` last: a dependent template pushes last so a
  partial failure leaves the base template usable.
- `devcontainer` reuses `workspace`'s variables. `repo_url` exists in both; `dind` does
  not exist in `devcontainer`.
- Each template dir keeps its own independent copy of the `.tftpl` payloads
  (`startup.sh.tftpl`, `settings.json.tftpl`, `grok-config.toml.tftpl`). Change one twin,
  change the other.

### The `templates/common/` payloads

`templates/common/` exists once instead of twice, and both templates consume it.
`template_push_one` stages every file in this list beside the staged `main.tf`; a
missing one fails the push before the CLI runs.

Every `.tftpl` body in that directory, the `coder_script` resource that execs it, and what it seeds:

| Body | Resource | What it seeds |
| --- | --- | --- |
| `agents-seed.sh.tftpl` | `coder_script "agents_seed"` | `~/.grok/AGENTS.md` from `GROK_BUILD_AGENTS.md` |
| `stack-skills.sh.tftpl` | `coder_script "stack_skills"` | `/ez-learn`, `/ez-skillify`, `/ez-create-skill`, the `/reflect-and-evolve-repo` runbook + checklist |
| `reflect-seed.sh.tftpl` | `coder_script "reflect_and_evolve"` | the `reflect-and-evolve` runbook + its checklist |
| `reflect-sweeper-seed.sh.tftpl` | `coder_script "reflect_and_evolve_sweeper"` | the `session_signals.py` session sweeper |
| `stack-repo-skills.sh.tftpl` | `coder_script "stack_repo_skills"` | `/ez-bazel-first`, `/ez-strong-types`, `/ez-trunk-based-repo`, `/stack-repo-commands` + their python helpers |
| `trunk-refactor-seed.sh.tftpl` | `coder_script "trunk_refactor_command"` | `/trunk-refactor` |
| `ez-micro-plan-seed.sh.tftpl` | `coder_script "ez_micro_plan_command"` | the `/ez-micro-plan` dispatch planner |
| `ez-micro-plan-check-seed.sh.tftpl` | `coder_script "ez_micro_plan_check"` | the `plan_check.py` readiness checker |
| `stack-advisors.sh.tftpl` | `coder_script "stack_advisors"` | the four advisor skills, `/ez-code-index` + its helper, the `documenter` role |
| `stack-fleet.sh.tftpl` | `coder_script "stack_fleet"` | the fleet family: six role definitions, three persona overlays, the four fan-out checkpoint skills |
| `stack-patterns.sh.tftpl` | `coder_script "stack_patterns"` | the five multi-agent pattern skills |
| `stack-hooks.sh.tftpl` | `coder_script "stack_hooks"` | the hooks manifest, the four guards, the deny list |
| `stack-workflows.sh.tftpl` | `coder_script "stack_workflows"` | the `~/.grok/workflows/*.js` modules |
| `terminal-launchers.sh.tftpl` | `coder_script "terminal_launchers"` | `tmux.conf` + the two terminal launchers |
| `tz-setup.sh.tftpl` | `coder_script "tz_setup"` | the timezone resolver body |
| `code-server.sh.tftpl` | `coder_script "code_server"` | the inlined code-server fork |
| `gh-token-refresh.sh.tftpl` | `coder_script "gh_token_refresh"` | the GitHub-token refresh |
| `infisical-secrets.sh.tftpl` | `coder_script "infisical_secrets"` | the vault fetch body |
| `dind-bootstrap.sh.tftpl` | `coder_script "dind_bootstrap"` | the DinD wait guard (`devcontainer` twin only) |
| `settings.json.tftpl`, `grok-config.toml.tftpl` | not exec'd bodies | rendered into files; they take no `boot_log_lib` key |

#### Boot identity: rulebook, icon, notes, and terminal

- `GROK_BUILD_AGENTS.md` is the orchestration-protocol seed text that becomes every
  workspace's `~/.grok/AGENTS.md` (read with `file()`, chomped). It rides
  `coder_script.agents_seed` rather than the startup script, for the reason that section
  gives: it is the largest payload the twins inline.
- `vscode-alt.svg` is the editor icon (read with `filebase64()`). It stays small
  enough that the resulting `data:image/svg+xml;base64,...` URL fits Coder
  v2.39's `workspace_apps.icon` column (`varchar(256)`).
- `notes-setup.sh` is the library behind each clone's private `notes.md`. The
  startup script inlines it with `file()` the same way, writes it into
  `~/.grok/`, sources it, and calls `notes_materialize` per clone.

  - That call also seeds the ignore entries that keep the file uncommitted; see "What is
    shared" in `docs/grok-build-and-agents.md` for what it writes into git config.
  - Once every clone has been through it the same script calls `run_notes_watch`, which
    reaches `notes_sync_start` on the home owner's uid and leaves the container with one
    background watcher (`NOTES_SYNC_INTERVAL` seconds, 30 by default; one instance per
    container behind a `flock` on `$HOME/.notes-sync.lock`) copying each clone's notes back
    to the owner's notes volume between boots.

    - The workspace twin watches `$HOME/workspace`; the devcontainer twin passes its
      `$dc_dir`, because those clones sit on the `/srv/coder-devcontainers` bind.
- `tmux.conf`, `grok-build-terminal.sh` and `vscode-terminal-tmux.sh` are the tmux
  family: the fidelity config and the two terminal launchers that start the server which
  reads it. All three ride `coder_script "terminal_launchers"` with the shared body
  `templates/common/terminal-launchers.sh.tftpl` rather than the startup argument, which
  is the one execve that runs out of room: nothing at boot runs either launcher, the
  code-server terminal profile is their only consumer. The body seeds the config as its
  first stage, so no launcher can exist before the file `tmux` reads at server start.
  Neither launcher here-doc runs on sight:
  the body asks `launcher_wanted` of each path first, so a copy carrying any marker
  spelling is refreshed, a marker-free one is named once and kept exactly as found, and a
  file behind a symlink is refused out loud (see
  [Marker ownership of the seeded files](#marker-ownership-of-the-seeded-files)).
  The tmux seed asks the narrower question that file shipped with - absent, or carrying
  the prose marker. Helpers
  use `$folder` (not `$${folder}`) because `file()` contents are not re-interpolated.

#### The skill command seeds and the body that writes them

- `grok-build-delegation.SKILL.md` and `coder-agents.md` are the Coder Agents
  skill and instruction seeds (chomped `file()`).
- `ez-learn.SKILL.md`, `ez-skillify.SKILL.md` and `ez-create-skill.SKILL.md` are the
  stack's three skill commands:

  - `/ez-learn` writes memory files, reproducing the upstream memory family `/flush`,
    `/dream`, `/remember` and `/memory`;
  - `/ez-skillify` captures the session that just worked into a skill;
  - `/ez-create-skill` scaffolds one from what the operator describes.

  Skill authoring is those last two - `/ez-learn` stores facts, not procedures. They ride
  `coder_script.stack_skills` rather than the startup argument (see
  "The one-argument ceiling"), which writes each skill into
  `~/.coder/skills/<name>/SKILL.md` and twin-copies it to
  `~/.agents/skills/<name>/SKILL.md`, each on the reseed contract.

  Upstream there is no `/learn` and no `/skillify` to shadow: no published source names
  either one.

  - `/create-skill` is real, but only as a *bundled* platform skill whose catalog is
    fetched per identity/team behind an x.ai sign-in this stack does not have;
  - the memory family `/ez-learn` copies is no skill at all but the CLI's own `/flush`,
    `/dream` and `/memory` registry entries plus the pager's `/remember`, with the
    registry three gated on a memory store, which is off by default and never configured
    here.

  So these payloads are what make the three commands exist, and the `ez-` prefix is what
  keeps them clear of those upstream names.
- `stack-skills.sh.tftpl` is the `coder_script "stack_skills"` body that seeds that trio
  and the `/reflect-and-evolve-repo` runbook with the `references/checklist.md` it reads,
  rendered with `templatefile()` from the six `chomp(file())` entries `main.tf` passes it:
  `boot_log_lib`, `ez_learn_skill`, `ez_skillify_skill`, `ez_create_skill_skill`,
  `reflect_and_evolve_repo_skill` and `reflect_and_evolve_repo_checklist`.
  Its guard is `stack_seed_wanted()`, the reseed contract rather than an absent-only test:
  a path with nothing at it gets this boot's bytes, a copy still carrying
  `managed-by: evo-t1-coder-stack` is stack-owned and gets them again, and a marker-free copy
  is the operator's own and stays untouched. Each write it makes is named on the log, because
  that log is what an operator reads when a skill is missing.
- `reflect-and-evolve.SKILL.md`, `reflect-and-evolve.checklist.md` and
  `reflect-and-evolve.session_signals.py` are the reflection runbook, the evidence
  checklist it reads, and the python sweeper that ranks the sessions it reviews.
  The family rides two bodies, the way `/ez-micro-plan` and its readiness checker do.
  `reflect-seed.sh.tftpl` is the `coder_script "reflect_and_evolve"` body that seeds the
  runbook and its checklist, from three `chomp(file())` entries: `boot_log_lib`,
  `reflect_and_evolve_skill` and `reflect_and_evolve_checklist`.
  `reflect-sweeper-seed.sh.tftpl` is the `coder_script "reflect_and_evolve_sweeper"` body
  that seeds the sweeper, from two: `boot_log_lib` and
  `reflect_and_evolve_session_signals`. Each goes into
  `~/.coder/skills/reflect-and-evolve/` - as `SKILL.md`, as `scripts/session_signals.py`,
  as `references/checklist.md` - and is then `cp`'d as its twin into
  `~/.agents/skills/reflect-and-evolve/`, each on the reseed contract. Each of the two names
  itself in `boot_begin` - `reflection runbook`, `reflection sweeper` - and each runs its
  two stages the same way: the write into the coder home, then the `cp` twin. Each rides a body of its
  own rather than the one above for the reason that body exists at all: see "The
  one-argument ceiling".

  - The sweeper rides alone because it is the widest file in the family and the three
  payloads together no longer fit one argument. What the tree added is a resource, not a
  shorter file: a second ceiling, not a trim - the sweeper did not raise the wall, it bought
  a second one, the move `coder_script "ez_micro_plan_check"` made for the same reason.

  - Why the three are seeded at all: `/reflect-and-evolve` is a stack-written runbook with
  no upstream counterpart, the Coder Agents chat reads the `~/.coder` copy and the Grok
  Build CLI reads the `~/.agents` copy, and the two homes never dedupe each other. The
  twin is always a `cp` of the managed `~/.coder` copy, never a second inline body, or the
  two drift and first-match-wins dedupe decides which one the CLI actually runs.
  [grok-build-and-agents.md](grok-build-and-agents.md).

  - "Holds bytes" is part of that reseed contract, not a tightening of it, and the
  verdict on each of the six writes sits in a read-back rather than in silencing an error.
  The read-back asks for a regular file AND bytes, because `-s` alone is true for a
  directory (its `st_size` is the block size) and a target that pre-exists as a directory
  makes the `cat` die with "Is a directory" while no file exists. No bytes is absent
  either: a 0-byte file is what a boot killed mid-write leaves behind, and no operator
  authored the sweeper that way -- the runbook execs it and it answers nothing with exit 0.
  So each arm rewrites what it manages and leaves a copy that carries content exactly as
  it stands. Only the `mkdir` runs with its errors quieted; the `cat` keeps its stderr, so
  a write the home refused is on the boot log beside the `warning:` that counts it.

  - Each arm refuses a link ahead of those tests, because `-f`, `-s` and `cmp` all follow
  one: the guard would otherwise read a foreign file as the operator's own copy, or the
  `cat` would write the payload through the link and land it where none yet exists. A twin
  arm refuses the coder copy behind it in the same breath, because `cmp` follows a link
  exactly as `cp` does, so a twin written through one satisfies the read-back while the CLI
  home ends up running whatever the link names. Each refusal is one counted `error:` -- a
  body that refused a write it was asked to make has to close with that write failed.

  - Above the leaf, each stage walks its own managed path with `link_free` before anything
  is written: `$HOME/.coder`, its `skills` dir, and every directory below those, then the
  same under `$HOME/.agents`. The leaf arms cannot see a link sitting above their own last
  element, and `mkdir -p` walks straight through one, so a linked `~/.coder` or
  `~/.coder/skills` sent all six payloads to the far end of the link and the log still
  closed at `summary: 6 ok, 0 warnings, 0 failed`. The walk stops at `$HOME`, which this
  seed does not own either -- the same line `boot_ensure_dir` draws -- and it names the
  shallowest linked component, the way `first_linked_component` in
  `reflect-and-evolve.session_signals.py` names the one component the operator has to
  repair. It is `stack-advisors.sh.tftpl`'s shape too: that body leaves its whole family
  alone at a linked skill home, and each of the two bodies prints `boot_summary` and exits 0 ahead of the
  arms it can no longer honour. The stage-2 walk runs after the coder copies landed, so a
  link in the CLI home alone still leaves the chat home seeded.
  That `6 ok` is the one body this family rode before the split: the runbook body closes at
  `summary: 4 ok, 0 warnings, 0 failed` and the sweeper body at
  `summary: 2 ok, 0 warnings, 0 failed`, four writes and two, and each walks its own path
  ahead of its own arms.

  - That rationale lives here and not beside the guard because every comment in that body
  is a byte in the one argument the agent execs; see the measurement at the end of "Measured
  sizes of the composed bodies".
  That is true of each of the two bodies the family now rides, so the rationale for both
  guards sits here rather than twice over in two arguments.

#### The rulebook body and the repository-conversion family

- `agents-seed.sh.tftpl` is the `coder_script "agents_seed"` body that writes
  `~/.grok/AGENTS.md` from `GROK_BUILD_AGENTS.md`. Marker-aware rather than absent-only: a
  copy still carrying the stack marker is rewritten on every start, and one whose marker
  lines a person deleted stays theirs. `scripts/lib/config_seed.sh` names the same file and
  target for the host-side reseed.
- `ez-bazel-first.SKILL.md`, `ez-strong-types.SKILL.md` and `ez-trunk-based-repo.SKILL.md`
  are three of the stack's four repository-conversion commands, and they stand in for
  nothing upstream:

  - `/ez-bazel-first` puts every tracked file behind a target and budgets the `glob()`s
  - `/ez-strong-types` pins a strict checker profile per language and ratchets the
    broad-type census
  - `/ez-trunk-based-repo` turns environment branches into environments and unfinished
    work into flags.

  - The family's fourth member, `ez-micro-plan.SKILL.md`, converts nothing: it is the
  parent's dispatch protocol, the one that cuts a change into micro tasks a fleet of
  subagents can each finish alone.

  - It writes the dispatch plan to `.grok/plans/<slug>/plan.md` (Goal, Dispatch, Lanes,
  Tasks, Ledger, Not doing) with `ctx/` briefs and `results/` reports beside it, in the
  same shape the rulebook at `~/.grok/AGENTS.md` tells the parent to expect, and the plan
  tree is git-ignored by `templates/common/notes-setup.sh` beside the two scratch note
  names.

  - Unlike the authoring trio these are not single files: three of the four shell out to a
  python helper, so `ez-bazel-first` carries `ez-bazel-first.owned_files_check.py` and
  `ez-bazel-first.glob_budget.py`, `ez-strong-types` carries
  `ez-strong-types.type_baseline.py`, and `ez-micro-plan` carries
  `ez-micro-plan.plan_check.py`, each written to a `scripts/` subdirectory of the same
  skill directory.

  - The bodies name the `~/.agents` spelling of those helpers, which is why the twin copy is
  not optional.
- `stack-repo-skills.sh.tftpl` is the `coder_script "stack_repo_skills"` body that seeds
  that family (minus `/ez-micro-plan`, whose body sits beside it below) plus
  `/stack-repo-commands`, from eight `chomp(file())` entries in each twin: one `SKILL.md`
  per command, the three python helpers those carry, and `boot_log_lib`, written from seven
  heredocs. It is a second body rather than eight
  more heredocs in the first one for the reason this whole file keeps repeating: each
  `coder_script.script` is its own `execve` argument with its own ceiling, and a family
  that ships helpers grows faster than one that ships a `SKILL.md` each.

  - `origin/main` counted this map while `/ez-micro-plan` and its checker still sat inside
  it, so its version of the same bullet described the body as seeding
  that family, from ten `chomp(file())` entries: one `SKILL.md` per command, the four
  python helpers, the `stack-repo-commands` recipe sheet, and the boot log lib. It is a
  second body rather than nine
  more heredocs in the first one.
- `trunk-refactor.SKILL.md` is the `/trunk-refactor` command, the procedure form that
  converts a repository onto trunk-based development, and `trunk-refactor-seed.sh.tftpl`
  is its `coder_script "trunk_refactor_command"` body. It was the first command of that
  family to buy a body of its own: the four above already fill most of one argument, and
  adding a fifth `SKILL.md` to that map is what crossed the bound the first time. The
  `/ez-micro-plan` planner crossed it the same way, and seeds from
  `ez-micro-plan-seed.sh.tftpl` under `coder_script "ez_micro_plan_command"`, whose map
  passes two `chomp(file())` entries - the skill and `boot_log_lib` - into one heredoc.
  Its readiness checker crossed the bound again and rides
  `ez-micro-plan-check-seed.sh.tftpl` under `coder_script "ez_micro_plan_check"`, again
  two entries and one heredoc, which is why the checker did not simply join the body
  above it.

#### The advisor commands and their body

- `documenter.SKILL.md`, `performance-optimizer.SKILL.md`, `debugger.SKILL.md` and
  `migrator.SKILL.md` are the stack's four advisor commands (`/documenter`,
  `/performance-optimizer`, `/debugger`, `/migrator`), `ez-code-index.SKILL.md` is the fifth
  and ships its helper `ez-code-index.code_index.py` in a `scripts/` subdir of the same skill
  directory, and `documenter.AGENT.md` is the one role definition the `/documenter` skill
  dispatches. What each does and which lane each phase rides is
  [grok-build-and-agents.md](grok-build-and-agents.md#the-five-advisor-commands).
- `stack-advisors.sh.tftpl` is the `coder_script "stack_advisors"` body that seeds those seven
  payloads: each skill into `~/.coder/skills/<name>/` and its `cp` twin into
  `~/.agents/skills/<name>/`, with `documenter.md` written under `~/.grok/agents/` beside the
  skill that needs it so a start has the command and its role or has neither. Marker-aware
  on the same reseed contract as the skill bodies above, through that body's own `writable()`
  guard: a stack copy that drifted gets this boot's bytes again, and a marker-free copy is
  the operator's own and stays untouched.

#### The multi-agent pattern skills and their body

- `builder-verifier.SKILL.md`, `parallel-lanes.SKILL.md`, `best-of-n.SKILL.md`,
  `council-of-models.SKILL.md` and `team-of-reviewers.SKILL.md` are the stack's five
  multi-agent pattern commands, each one a skill of its own rather than a mode of another:

  - `/builder-verifier` splits the hand that writes a change from the hand that checks it:
    one context builds, then a fresh read-only verifier reads the result against the
    original request;
  - `/parallel-lanes` splits cleanly divisible work into parallel lanes, one writer per
    non-overlapping folder, then integrates the parts;
  - `/best-of-n` runs the identical task N times in parallel and merges the candidate a
    real scorer - tests, evals, benchmarks - picks;
  - `/council-of-models` puts one ambiguous decision through a council: independent
    proposals scored by fresh judges with the authoring identity hidden, the strongest
    elements merged rather than averaged;
  - `/team-of-reviewers` puts a finished change through parallel narrow-specialist
    read-only reviewers, then fixes and re-reviews until every role approves.
- `stack-patterns.sh.tftpl` is the `coder_script "stack_patterns"` body that seeds those
  five, under `display_name` "Seed the pattern skills" and `run_on_start = true`, from six
  `chomp(file())` entries in each twin: `boot_log_lib` plus one `SKILL.md` per command
  (`templates/workspace/main.tf:1225-1242`, `templates/devcontainer/main.tf:1268-1285`).
  Each command lands as `~/.coder/skills/<name>/SKILL.md` with its `cp` twin in
  `~/.agents/skills/<name>/SKILL.md`, and the body runs two stages the way every skill body
  here does: the five writes into the coder home, then the five `cp` twins, each write named
  on the log, because that log is what an operator reads when a skill is missing. Its guard
  is `stack_seed_wanted()`, the same function name and the same reseed contract
  `stack_skills` uses: absent gets this boot's bytes, a copy still carrying
  `managed-by: evo-t1-coder-stack` gets them again, and a marker-free copy or a symlink is
  named once and left alone. It rides a body of its own rather than joining `stack_skills`
  or `stack_advisors` for the reason that body exists at all: see "The one-argument
  ceiling".

#### Hooks, the MCP cache proxy, token refresh, and the vault fetch

- `hooks.evo-t1-hooks.json` is the hook manifest Grok Build reads at
  `~/.grok/hooks/evo-t1-hooks.json`, and five more files land under `hooks/bin/` beside it:
  the four handlers it names (`hooks.secret-guard.sh`, `hooks.dangerous-command-guard.sh`,
  `hooks.post-edit-format.sh`, `hooks.selective-test-runner.sh`) plus the
  `hooks.deny-patterns.txt` the command guard reads one ERE per line. The manifest has to stay
  parseable JSON, so its stack marker is the `"__evoT1Stack": true` key rather than a comment
  line.
- `stack-hooks.sh.tftpl` is the `coder_script "stack_hooks"` body that seeds that family, from
  six `chomp(file())` entries, on its own body for the usual ceiling reason.

  It is **marker-aware**, on the same reseed contract as the three skill bodies above: a
  copy still carrying the marker is rewritten on every start, because a guard that drifted
  from the seed silently changes what a session may run and what it may write.

  The four `.sh` files are written executable, with the payload's `#!` line kept on row 1,
  because the runner starts a relative command out of the manifest directly; the manifest
  and the deny list are data and carry no executable bit.

  What the four guards decide, and how an operator extends the deny list, is
  [grok-build-and-agents.md](grok-build-and-agents.md#hooks).
- `mcp-cache-proxy.json` is the context7 MCP cache-proxy blob the startup script
  writes, into `~/.grok/mcp-cache-proxy/config.json` and only while that file is absent
  (that path is per workspace, so each workspace warms its own SQLite cache). It
  names no secret: the empty `CONTEXT7_API_KEY` value is what tells `mcp-cache-proxy` to
  inherit `process.env`.
- `gh-token-refresh.sh.tftpl` is the shared GitHub-token refresh `coder_script`,
  rendered with `templatefile()` so `${github_auth_id}` and
  `${coder_github_app_install_url}` interpolate.
- `infisical-secrets.sh.tftpl` is the `coder_script "infisical_secrets"` body that fetches
  that workspace's own copy of the stack's credentials from the self-hosted vault on start
  (`templates/workspace/main.tf:965-980`).

  Its map is a single key, **`boot_log_lib`** (`templates/workspace/main.tf:977-979`): it
  declares no Terraform variable of its own, so the rendered text is identical for every
  workspace and carries no secret, because Coder stores a rendered `coder_script.script`
  as text on the server, and the one value it does take is the same library text
  everywhere. Everything else it needs arrives as an agent-env variable.

  The vault itself - its three services, the operator CLI, the managed key inventory and
  rotation - is [operate/secrets.md](operate/secrets.md); what the templates have to keep
  true about it is [The Infisical boot fetch](#the-infisical-boot-fetch).

#### What the staged copy does to the template dir

- Editing the common copy changes both templates; the staged copy overwrites any
  same-named file the template dir still carries.

### Presets

Presets collapse the create form to one click.

- `workspace`: **AI workspace** (golden image, the selected default), **Minimal shell**
  (bare `ubuntu:24.04`, for when the golden image is mid-rebuild), **AI workspace + DinD**
  (golden image plus a privileged Docker daemon).
- `devcontainer`: **Devcontainer default** (the template default) and **Plain clone**.
- Preset keys are parameter *names*; `display_name` is UI-only and would be ignored.

## How `push-template` works

`bazelisk run //scripts:push-template` runs `scripts/push-template.sh`.

1. It resolves the repo root from `BUILD_WORKSPACE_DIRECTORY` (the real checkout
   `bazelisk run` names) ahead of the runfiles copy, so `.env` and the template
   files are regular files rather than execroot symlinks.
2. It resolves the running stack on the Docker **daemon** by container label, never
   through a cwd-resolved compose project.
3. Per template it checks `main.tf` exists (otherwise "run this from the repo root") and
   notes a missing `.terraform.lock.hcl`.
4. It rejects a `coder_workspace_preset` description over Coder's 128-**byte** ceiling.
5. It rejects a `vscode-alt.svg` whose inlined data URL would exceed Coder's
   256-character `workspace_apps.icon` column.
6. It streams the source as a tar on stdin, with symlinks dereferenced into regular
   files. Coder's provisioner unpacks that archive into an empty workdir and does
   not follow host paths, so a stored runfiles symlink plans as "No configuration
   files".
7. It confirms an **active** version.
8. It re-sends the template's own description.
9. It re-pins **Autostop** to *Disabled*.

### What it does and does not do

- No `.terraform.lock.hcl` is committed under `templates/`. Each `main.tf` pins
  `coder/coder` `~> 2.18` and `kreuzwerker/docker` `~> 4.6` in `required_providers`; Coder
  pushes with a warning when no lockfile sits beside them. `coder_devcontainer` needs a
  server `>= 2.21`, which this stack runs (v2.39.7).
- `terraform init` on the server still talks to `registry.terraform.io` (and
  `registry.coder.com` for `devcontainer`'s `devcontainers_cli` module), even
  when a previous provider version is cached. The `coder` compose service
  forwards those lookups to `1.1.1.1` / `8.8.8.8` so a host whose only
  nameserver is Tailscale MagicDNS does not SERVFAIL the push. Recreate
  `coder` after pulling that compose change (`prod-stack up`) before pushing.
- `templates push` carries no description (`push` has no `--description` flag), so
  `templates edit --description` is the write. That text is the routing hint the Coder
  Agents chat reads when it picks a template to provision.
- Both the preset descriptions and the two routing hints fit the same 128-byte ceiling.
  `coder_parameter` descriptions are **not** capped (some run past 450 characters) and are
  not checked.
- A failed description edit and a failed autostop pin only add a note; neither blocks the
  template.
- A template whose push or verification failed is counted in the
  `N of M template(s) did not reach an active version` line and makes the run exit
  non-zero, while every other template still gets its push attempt.

### The one-argument ceiling

The agent runs `coder_agent.startup_script`, and every `coder_script.script`, as
`bash -c <body>`. The whole body therefore travels as **one** argument to `execve(2)`,
and Linux caps a single argument at `MAX_ARG_STRLEN`, 32 pages = 131072 bytes. Measured
on this host: an argument of 131071 bytes execs and one of 131072 fails with `E2BIG`.
Past the wall:

- the agent logs `fork/exec /bin/bash: argument list too long` with `exit_code=255` a few
  milliseconds in
- the home directory never seeds
- the workspace banner reads "A startup script has failed"

Coder puts no limit there and the plan reports no error, so the wall only announces
itself on a live recreate.

#### Which bytes make up the argument

The size that matters is not `startup.sh.tftpl`. `main.tf` composes the body from that
template plus every `templates/common/` payload it inlines, so any edit to the rulebook,
the skills, the notes seeder, or the Grok config moves the number.

That is how six commits crept from 104 KB to 130 KB and one documentation commit crossed
the wall at 135 KB.

Three things follow from the mechanism:

- **Each body is its own `execve`, so each gets its own ceiling.** Splitting a body into
  two `coder_script` resources relocates the wall; it does not raise it. On this server
  (v2.39) the start scripts fan out concurrently in an errgroup and `ready` is set only
  after all of them return, so splitting does not reduce a peak either.
  `coder_script_order` needs Coder `>= v2.39`.

  - This is the escape the stack now uses: the three skill payloads ride
  `coder_script.stack_skills` rather than the startup argument, because the devcontainer
  twin had 491 bytes of headroom left and three more inlined payloads could not fit there.

  - The same move later made room for the rulebook: `GROK_BUILD_AGENTS.md` is the largest
  payload the twins inline, and it left the startup argument for
  `coder_script.agents_seed` when that twin stood 196 bytes from the budget and one more
  instruction section could not land.

  - `grok-build-delegation.SKILL.md` still rides the startup argument - it predates the
  split, it fits, and its own tests pin it there.

  - The pattern-skills family took the same escape before it ever landed: its five
  `SKILL.md` payloads ship in `coder_script.stack_patterns` rather than joining
  `stack_skills` or `stack_advisors`, because five more payloads are five more kilobytes
  in whichever body takes them, every `coder_script.script` is its own `execve` argument
  measured against the same wall, and a body that carries only its own family keeps that
  family's growth out of every other body's argument.
- **A `#!` line does not help.** The body still becomes
  `execve(env, [env, bash, -c, body])`; the interpreter line is content inside the
  argument.
- **A payload interpolated twice travels twice.** `main.tf` names each key once, so a body
  whose `.tftpl` interpolates `${key}` on two lines carries those bytes twice while the
  argument map still shows a single entry, and a total read off the map alone under-counts
  by a whole payload. Stage 5 of the startup body did exactly that with the editor
  settings, and the workspace died with `fork/exec /bin/bash: argument list too long` a
  few milliseconds in. Both parsers now bill a keyed payload once per occurrence of its key
  in that body's own `.tftpl`, where an occurrence preceded by another `$` is `$${key}`,
  shell text inside the template rather than a terraform reference, so it bills nothing.
  Stage 5 inlines the payload once into a staged file: the shared destination cats that
  file, and the per-workspace destination merges the overlay into it and moves it into
  place.
  `//tests:bats_startup_script_size_test` refuses any exec'd body that inlines one payload
  twice, so the shape is red in review rather than dead on a live recreate.

#### How the push enforces the bound

`startup_size_guard` in `scripts/push-template.sh` enforces this before the CLI runs,
beside the icon and preset-description guards. It sums each body's composed bytes and
refuses the push past `STARTUP_SIZE_BOUND` (126976, which leaves 4 KiB, about one
documentation-sized commit, under the kernel's own limit). Its reader is
`scripts/lib/startup_size.awk`; `//tests:bats_startup_script_size_test` re-derives the
same totals with an independent parser and pins the two together, so a guard that starts
measuring something else goes red in review.

The guard also says the number while it is still a warning: a body within
`STARTUP_SIZE_WARN` (4096) of the bound prints its composed total and the bytes left,
because the distance to the budget is what a reviewer needs and a hard failure only
ever reports the crossing.

#### Measured sizes of the composed bodies

Measured on 2026-11-06 with the byte algorithm in `tests/bats/startup-script-size.bats`:

- the widest body at that reading was the devcontainer startup script, the workspace twin
  just behind it; which twin leads and how far each sits clear of the bound is what
  `awk -f scripts/lib/startup_size.awk` against that twin's own `main.tf` prints, and no
  total is copied here because both of those bodies still exist and still grow.
- Before the trio moved out that same devcontainer body measured 122389 with only 491
  clear, and `ez-learn.SKILL.md` plus its heredoc accounted for roughly 7 KB of it.
- The three payloads travelled into their own body, `coder_script.stack_skills`, which
  composed to 36847 bytes that day.
- The three payloads now travel in their own body, `coder_script.stack_skills`, and the
  same reader prints its total; none is kept here, because that body is where a further
  skill payload lands.

Measured again on 2026-11-09 after the repository-conversion family landed:
`coder_script.stack_repo_skills`, carrying three `SKILL.md` payloads and three python
helpers, composes to 60336 bytes, 62544 clear of the bound, and neither startup twin
moved.

Measured again on 2026-11-14 after the family's fourth member landed: that same body now
carries four `SKILL.md` payloads and four python helpers and composes to 91203 bytes,
31677 clear of the bound, and neither startup twin moved - which is the point of giving
a payload family its own `coder_script` instead of feeding it to `startup_script`.

Measured again on 2026-11-16 with the same reader
(`awk -f scripts/lib/startup_size.awk templates/workspace/main.tf`, bytes summed per body)
after the advisor and guard families landed: `coder_script.stack_advisors`, carrying four
advisor `SKILL.md` payloads, the `documenter` role, the code-index skill and its helper,
composes to 71032 bytes, and `coder_script.stack_hooks`, carrying the manifest, four
guards and the deny list, to 39399 - 51848 and 83481 clear of the bound respectively,
with neither startup twin touched.

Measured again on 2026-11-24, after `/trunk-refactor` joined the repository-command
family as its fifth member. That pushed `coder_script.stack_repo_skills` to 136684
bytes, past the 122880 budget, so the fifth member now seeds from its own
`trunk-refactor-seed.sh.tftpl` body under `coder_script.trunk_refactor_command`: the
family body is back to 113597 (9283 clear) and the new body composes to 30210 (92670
clear). This is the ceiling behaving as documented - the fifth payload did not raise
the wall, it bought a second one.

Measured again on 2026-11-30 with the same reader
(`awk -f scripts/lib/startup_size.awk templates/workspace/main.tf`, bytes summed per
body), after the reflection family left `coder_script.stack_skills` for its own
`reflect-seed.sh.tftpl` body under `coder_script.reflect_and_evolve`. With all five
single-agent skills in it, that shared body read 122846 bytes - 34 clear of the 122880
budget, the tightest margin any entry above records - and the reflection runbook was the
growth. Each body now stands alone: `coder_script.stack_skills` composes to 74566 (48314
clear) and `coder_script.reflect_and_evolve` to 56847 (66033 clear), and neither startup
twin moved. The bound did not move either; the family did, the way `/trunk-refactor` did
above.

Measured again on 2026-12-03 with the same reader, after the reflection body took one
symlink refusal per managed copy and one directory walk per stage:
`coder_script.reflect_and_evolve` composes to 122717 bytes, 163 clear of the budget - the
tightest body in the stack by a wide margin, because the sweeper payload alone is 69307 of
those bytes and the other two payloads are 21059 and 18752. The rationale for those guards
used to sit in that body's own comments; it sits in this file now, which is the only place
a comment costs nothing.

Measured again on 2026-12-01, after `/ez-micro-plan` left that family for a body of its own.
Its skill and helper had grown `coder_script.stack_repo_skills` past the 122880 budget, so
those two payloads now ride `coder_script.ez_micro_plan_command` in
`templates/workspace/main.tf` and `templates/devcontainer/main.tf` under `display_name`
"Seed the dispatch planner", and both twins compose each of the two bodies from the same
`templates/common/` copies. Same rule as the 2026-11-24 entry, tripped by this branch's own
growth: the family moved rather than the budget moving. No composed total is copied for
either body: those two payloads change with any edit to the skill or the checker, which
makes a hand-kept figure stale the moment it is written. Run
`scripts/lib/startup_size.awk` against the twin you mean - it bills a body by the
`path.module` files its own block inlines, so a twin is read through its own `main.tf` -
and `tests/bats/startup-script-size.bats` holds the bound without printing a number. Every
figure the entries above carry belongs to the day its own entry names, so re-measure before
quoting one.

Measured again on 2026-12-06 with the same reader, after the sweeper payload outgrew the
163 bytes of margin the 2026-12-03 entry records. The family now rides two bodies: the
`coder_script.reflect_and_evolve` above carries the runbook and its checklist, and a new
`coder_script.reflect_and_evolve_sweeper` carries the sweeper alone. Under this reader, on
this reading, the runbook body composes to 69466 bytes (53414 clear) and the sweeper body to
107190 (15690 clear), each identical in both twins because both `.tftpl` files and all three
payloads sit in `templates/common/`. Nothing was trimmed to
buy that: each merged payload is larger than the `origin/main` copy it grew from (the
sweeper from 69307, the runbook from 21059, the checklist from 18752), so the second
resource is what made room, exactly as the 2026-12-01 entry puts it - the family moved, the
budget did not. Those two totals are this reading's: the three payloads are the widest files
in the seed and still move, so the rule at the end of the entry above applies to them, and
`awk -f scripts/lib/startup_size.awk templates/workspace/main.tf` is what bills a body today.

Measured again on 2026-12-14 with the same reader, after the startup twins gained the
fleet-width sidecar write and the session-archive mount check: the workspace startup
body composes to 123086 bytes and the devcontainer twin to 123909. That reading also
carries the bound itself, which moved from 122880 to 126976 the same day - the reserve
under the wall shrank from 8 KiB to 4 KiB - because the growth it paid for was
functional boot behaviour rather than prose, and the figure swap is byte-neutral. The
twins sit 3890 and 3067 bytes clear of the new bound; the entries above keep the bound
of their own day.

#### Escape hatches when a body outgrows the bound

When a body really does need to grow past the budget, the options are:

- **Move the prose out.** Rationale belongs in this file, not in `startup.sh.tftpl`.
  Comments in the template are bytes in everybody's argument; here they cost nothing.
- **The case that took the first hatch, as the worked example.**
  `templates/common/reflect-seed.sh.tftpl` crossed the bound the day the reflection
  checklist gained its fleet-ceiling pairing, and its header comment came out rather than the
  budget moving. Two facts that header carried, kept here where they are free: the family
  rode a `coder_script` of its own because the two runbooks, the sweeper and the two
  checklists they shell out to no longer fit beside the authoring trio and the interpolated
  library inside one argument -- the same escape the rulebook took in
  `coder_script "agents_seed"`; and the one call that bills any body is
  `awk -f scripts/lib/startup_size.awk templates/workspace/main.tf | awk -F'\t' -v b=BODY
  '$1==b{print $2}' | sort -u | xargs -I{} sh -c 'cat templates/workspace/{} 2>/dev/null ||
  cat templates/common/{}' | wc -c`, naming the body in `b=` and the twin in both
  `templates/` paths, because a `.tftpl` handed to that reader yields no record at all.
  The family rides two bodies today: the sweeper, the widest file in it, holds
  `coder_script "reflect_and_evolve_sweeper"` of its own, and that is a second ceiling
  rather than a trim of the helper - the same move `coder_script "ez_micro_plan_check"`
  made, the same wall rather than a higher one.
- **Stage the payload as a file, not an argument.** The obvious resource does not
  exist: the OSS provider's `ResourcesMap` (`provider/provider.go`) registers
  `coder_agent`, `coder_agent_instance`, `coder_ai_task`, `coder_app`,
  `coder_metadata`, `coder_script`, `coder_env`, `coder_devcontainer` and
  `coder_external_agent`, and nothing else. `coder_file` was requested in
  `coder/coder#3055` and closed `not_planned` on 2022-09-23; a maintainer was still
  asking for it in 2025. Do not plan around it.
- **`coder_env` is the only provably-earlier file write.** The agent's
  `writeSecretFiles` (`agent.go`) runs before any start script, `MkdirAll 0700` then
  `WriteFile 0600`. It takes a string value, so it can carry a payload, and it writes
  into the agent's secret directory rather than anywhere you name.
- **`CODER_SCRIPT_DATA_DIR` is the per-script scratch the agent already hands you.**
  `agent/agentscripts/agentscripts.go` appends `CODER_SCRIPT_DATA_DIR` and
  `CODER_SCRIPT_BIN_DIR` to every script's environment, which is a writable place to
  assemble something across scripts.
- What is deliberately not done: bind-mounting `templates/` into the workspace so the
  script can `cat` a payload off the host, and fetching one over HTTP at boot. The first
  couples boot to a host path that a template push rewrites, and the second puts a
  network dependency on the path that creates the home directory.

### Argument handling

- No arguments pushes every template in `TEMPLATES_DEFAULT` order.
- Arguments are template *names*, and they select which names to push. A name that is not
  one of the known names is an error that lists the known names, so a typo cannot quietly
  do nothing.
- A repeated name is one push, not two, and the push order stays `TEMPLATES_DEFAULT`
  order whatever the argument order is. Naming `devcontainer` first cannot orphan it.
- It is also the manual path after you register an account, and the retry path for one
  template.

### Where it runs, and why

Everything Coder-facing runs **inside the coder container**, against
`http://127.0.0.1:3000`.

- That is the server's own plain listener (`CODER_HTTP_ADDRESS` binds `0.0.0.0:3000`
  inside the container), reached without crossing the reverse proxy, Authelia, or the WAN.
- `coder login` on the host must reach the API *before* it has a credential, and in
  public mode the only URL it will use is `CODER_ACCESS_URL`, which Authelia gates.
- Its first unauthenticated call (the first-user check) gets the HTML sign-in page back,
  and the CLI reports that as `unexpected non-JSON response "text/html; charset=utf-8"`.
- Loopback inside the container cannot be gated, so the push cannot fail that way.
- It runs the image's own `coder` binary, so client and server are the same build.
- No host `coder` CLI and no `coder login` are involved, and a stale host-side session
  cannot aim the push at some other deployment.

### Credentials

The script mints a short-lived token by inserting a row into the stack's own Postgres.

- Same trust model as `coder reset-password`, which also bypasses the API and talks to
  the database directly.
- The token is scoped to minutes (`CODER_PUSH_TOKEN_MINUTES`, default 10), deleted on the
  way out including on a failed or interrupted run, never printed, and minted **once** for
  the whole run however many templates it covers.
- Its scope has to be `coder:all` with `allow_list` `{*:*}`: a narrowed token fails the
  CLI's opening organization lookups, so least privilege is not available on v2.39.
- Template source travels as a tar on stdin (`coder templates push --directory -`), so
  nothing is copied into the container or its volumes.
- A push is also the only thing that *registers* a template: Coder stores the source as a
  Filestore row, not as files it scans on disk.
- The tar is built from a throwaway staging copy, not from the template dir itself.
  - `.terraform/` is excluded (pushing it would put the plan's provider binaries into the
    version's Filestore row)
  - symlinks are dumped as their targets (`tar -h`)
  - the `templates/common/` payloads are copied in beside `main.tf`

  A staged copy that still holds a symlink is refused before the CLI runs.
- Then, per template, it confirms an **active** template version. A push can exit 0 and
  still leave the template inactive if its Terraform run failed, which shows up as the
  template missing from the create dropdown.

### `.env` keys it reads

Nothing else about GitHub travels in a `--var`.

| Read from `.env` | Passed as | Condition |
| --- | --- | --- |
| `DEV_IMAGE` | `--var image=` | always; default `evo-t1-dev:latest` |
| `LITELLM_MASTER_KEY` | `--var litellm_key=` | only when the key is real, never the `change-me*` placeholder |
| `CODER_AGENT_URL` | `--var coder_agent_url=` | only when the key is present at all |
| `GROK_PROFILE_MODE` | `--var grok_profile_mode=` | when non-empty; the retired `GROK_PROFILE_SHARE` maps (`true` to `shared`, `false` to `private`) |
| `REPO_URL` | `--var repo_url=` | only when present and non-empty |
| `TZ` | `--var tz=` | only when present and non-empty; blank or absent passes nothing, so the template's `default = ""` stands and the provisioner follows the host's mounted `/etc/timezone`. Compose reads the same key off `env_file:` for the coder server's own clock, which is a separate decision |
| `GITHUB_MCP` | `--var github_mcp=false` | only when the value is `false` (the github MCP server is on by default; any other value pushes nothing and the template default stands) |
| `CONTEXT7_MCP` | `--var context7_mcp=false` | only when the value is `false` (the cached context7 MCP server is on by default; any other value pushes nothing and the template default stands) |
| `CONTEXT7_API_KEY` | `--var context7_api_key=...` | only when non-empty; the value is never logged |
| `SEARCH_MCP` | `--var search_mcp=false` | only when the value is `false` (the SearXNG MCP server is on by default and is the stack's search lane; any other value pushes nothing and the template default stands) |
| `STACK_SEARCH_PORT` | `--var searxng_url=http://host.docker.internal:<port>` | always; a blank or non-numeric value falls back to `8181` |
| `DRAWIO_MCP` | `--var drawio_mcp=false` | only when the value is `false` (the drawio MCP server is on by default and is the stack's diagram lane; any other value pushes nothing and the template default stands) |
| `DRAWIO_PORT` | `--var drawio_url=http://host.docker.internal:<port>` | always; a blank or non-numeric value falls back to `8185` |
| `INFISICAL_ENABLED` | `--var infisical_enabled=true` | only when truthy (`on`/`1`/`true`/`yes`); absent, blank or any other value passes nothing and each template's own `default = false` stands |
| `INFISICAL_PULL_ON_START` | `--var infisical_pull_on_start=true` | only when truthy **and** `INFISICAL_ENABLED` is truthy, because it is read inside that branch |
| `INFISICAL_PORT` | `--var infisical_url=http://host.docker.internal:<port>` | read inside the `INFISICAL_ENABLED` branch, so a vault-off push passes no URL at all; the value is composed rather than forwarded, and an unset, blank or non-numeric port falls back to the published `8182` |
| `INFISICAL_PROJECT_ID` | `--var infisical_project_id=...` | same reader and same condition |
| `INFISICAL_MACHINE_IDENTITY_ID` | `--var infisical_machine_identity_id=...` | same reader and same condition |
| `INFISICAL_UNIVERSAL_AUTH_CLIENT_ID` | `--var infisical_client_id=...` | same reader and same condition; the two names differ on purpose (see the bullet below) |
| `INFISICAL_UNIVERSAL_AUTH_CLIENT_SECRET` | `--var infisical_client_secret=...` | same; handled exactly as `context7_api_key` is, so the value reaches the CLI as an argument and appears in no log line, including the line that says it was passed |
| `INFISICAL_ENVIRONMENT` | `--var infisical_environment=...` | same reader and same condition |

#### The four MCP switches and their ports

- `GITHUB_MCP`, `CONTEXT7_MCP`, `SEARCH_MCP` and `DRAWIO_MCP` share one polarity: all four
  MCP blocks ship from the template default (`true`), so the only value worth setting is
  `false`, and `true`/unset/empty pushes nothing at all.
- The research lanes split by question type: a library, framework, CLI or
  setup question goes to `context7` (resolve the library id first, then query
  docs on that id), anything else on the web goes to the native `web_search`
  tool (the hosted `grok-web-search` model), with the `searxng` `search` tool
  as the self-hosted fallback, and a URL already in hand goes to `searxng`'s
  `fetch_content`. Native `web_fetch` is unavailable because that tool needs
  an egress proxy endpoint this stack does not run, so `SEARCH_MCP=false`
  drops the self-hosted lane and leaves the hosted `web_search` lane alone.
- A dev stack that moved the search port needs its own template push: `searxng_url`
  is derived from `STACK_SEARCH_PORT` as read from `.env`, so a push made while
  `dev-stack.env` carries `18181` still names `8181` unless the key is set in `.env`
  too. A workspace dials the host gateway, where the compose network does not help,
  so the port in the rendered `SEARXNG_URL` has to be the one actually published.
- The drawio port travels the same route: `drawio_url` is composed from `DRAWIO_PORT`
  (`scripts/push-template.sh:763-772`), the compose service publishes
  `"${DRAWIO_PORT:-8185}:8080"` (`docker-compose.yml:908-909`), and a blank or
  non-numeric value falls back to `8185` rather than being pushed verbatim. The
  host-gateway spelling is deliberate on both lanes: compose-internal `drawio:8080`
  does not resolve inside a workspace, so the rendered address has to name the port
  the host publishes.
- The drawio block carries no credential and no auth concept, and it sets two
  sentinels the other three lanes do not (`templates/workspace/grok-config.toml.tftpl:890-898`,
  byte-identical in the devcontainer twin): `DRAWIO_ICON_SERVICE_URL = "off"` resolves
  to null, which makes `search_shapes` skip the `icons.diagrams.net` call - the one
  outbound request the package makes that carries content, the query text itself -
  and `DRAWIO_BROWSER = "off"` suppresses the `xdg-open` spawn while
  `open_drawio_xml` still returns the full URL as its first line. The package never
  asks the instance for anything: it concatenates `DRAWIO_BASE_URL` into a link and
  hands that link to a browser, so the key steers where a diagram opens and stops no
  egress. The compiled-in default (`https://app.diagrams.net/`) is off the stack, which
  is why the LAN address is always supplied.
- Three destinations stay open on purpose and are not overridden: `viewer.diagrams.net`
  (the libavoid routing bundle, and `drawio-elk.min.js` on the first `postLayout: "elk"`),
  `cdn.jsdelivr.net` (the shape index `search_shapes` fetches on its first call), and the
  hardcoded `https://app.diagrams.net/` a `search_shapes` `image=` style can carry. The
  first two have no `off` sentinel, and a non-http value is read as a local file path the
  package does not ship, so pointing them at local files breaks those tools instead of
  closing the calls. There is no telemetry, no analytics, no update check and no
  phone-home anywhere in the package.

#### The clone and the agent URL

- `repo_url` prefills the Git repository field on both create forms. The Terraform
  default is still no clone (`workspace`) or the coder/coder demo (`devcontainer`).
  `.env.sample` sets `REPO_URL` to this stack's GitHub URL, so a normal push prefills
  `https://github.com/toxicoder/evo-t1-coder-stack.git` and **VS Code Web** opens
  `~/workspace/evo-t1-coder-stack`. A blank `REPO_URL=` line stays unpassed.
- There is no GitHub-token template variable, so no push ever carries a personal access
  token. See [GitHub credentials for a workspace](#github-credentials-for-a-workspace).
- `coder_agent_url` exists so agents keep dialing the local plain listener when
  `CODER_ACCESS_URL` is a public name.

#### The vault keys and their two gates

- The five values the boot reads the vault with are forwarded **whether or not the flag is
  on** (`scripts/push-template.sh:840-896`), so adopting the vault later is a re-push of one
  word rather than a re-config of five, and a stack that never adopted Infisical pushes none
  of them.

  None of the five is echoed either: a project id and a machine identity id both end up
  transcribed into whoever's CI log this output lands in, so the log line names only the
  key a value came from (`scripts/push-template.sh:848-850`).

  The sixth value, the instance URL, is the one a workspace cannot do without and the one
  this script composes rather than forwards, inside the flag gate
  (`scripts/push-template.sh:806-827`): `.env`'s `INFISICAL_URL` is the address the *host*
  dials, and a container handed that spelling reaches its own loopback, where nothing
  listens.
- Both gates are read with this script's own `env_get`, not with `infisical_enabled` from
  `scripts/lib/infisical.sh`: no push variable there reads the process environment, so a
  stray exported `INFISICAL_ENABLED` cannot change what gets pushed
  (`scripts/push-template.sh:798-801`).
- The name shift on the Universal Auth pair is deliberate: the templates name the variables
  after what the values *are* (`infisical_client_id`, `infisical_client_secret`), `.env`
  names its keys after how the Infisical CLI reads them
  (`INFISICAL_UNIVERSAL_AUTH_CLIENT_ID`, `..._SECRET`), and `bazelisk run //scripts:infisical
  -- check` is the reader that keeps the `.env` spelling honest
  (`scripts/push-template.sh:852-855`, `:875-880`, `:891-896`).
- The vault itself is not this page's subject: the three compose services, the operator CLI,
  the managed key inventory, the outage bounds and rotation are
  [operate/secrets.md](operate/secrets.md). What the templates do with what these keys
  forward is [The Infisical boot fetch](#the-infisical-boot-fetch).

### Knobs and skips

- `CODER_CONTAINER_SERVICE` (default `coder`), `CODER_DB_SERVICE` (default `db`),
  `CODER_CONTAINER_API_URL` (default `http://127.0.0.1:3000`), `CODER_PUSH_USER`,
  `CODER_PUSH_TOKEN_MINUTES`, `DOCKER_BIN`, `PROBE_TIMEOUT` (20s) and `VERIFY_TIMEOUT`
  (60s) are the overrides.
- A missing `docker`, `timeout`, `tar` or `openssl`, a stack that is not running, or no
  active Coder account is a *skip*: a one-line reason and exit 0. `bootstrap.sh` calls
  this script, and a fresh clone has none of those prerequisites yet.
- `SKIP_TEMPLATE_PUSH=1 bazelisk run //scripts:bootstrap` skips the step.
- A `DEV_IMAGE` that is not in the local image store is a note, not a stop: build it
  first with `bazelisk run //scripts:build-dev-image`.

## The same push, by hand

The supported push is `bazelisk run //scripts:push-template`: no arguments pushes every
template, a template name retries just that one, and the image tag comes from `DEV_IMAGE`
in `.env`. The raw equivalent below is what that script does internally - it streams the
same tar and makes the same CLI call the script makes for each template, execing into the
daemon's `coder` container by name.

### Why the raw form differs from the script

That form addresses the stack through `docker compose` instead, so it names the
project with `-p`. From the checkout root the folder name would have said the same thing.

The service appears twice by necessity: the first `coder` selects the compose service, the
second is the CLI binary inside it.

### The token, then the tar

Set a token first. `CODER_SESSION_TOKEN` is any token from the Coder **Tokens** page or
from `coder tokens create`.

```sh
export CODER_SESSION_TOKEN=<your-token>
```

Then push `workspace` (the repo is not mounted into the container, so the directory has to
travel as a tar):

```sh
tar -C templates/workspace --exclude=./.terraform -cf - . | \
  docker compose -p evo-t1-coder-stack -f docker-compose.yml exec -T -i \
    -e CODER_URL=http://127.0.0.1:3000 -e CODER_SESSION_TOKEN \
    coder coder templates push workspace --directory - --yes \
    --var image=evo-t1-dev:latest
```

- Use this shape for reference, or for pushing a tag `.env` does not carry.
- `coder templates` is the canonical name; `template` is its alias.
- The docker provider resolves `evo-t1-dev:latest` from the local image store and never
  attempts a registry pull, which is what keeps workspace creation working with no
  internet.

### Pinning autostop by hand

Autostop is metadata, not Terraform. Re-pin it with `templates edit` after a push made
from the checkout root, or on the dev stack swap `-p evo-t1-coder-stack` for
`-p evo-t1-dev --env-file dev-stack.env`.

Point the CLI at the in-container plain listener, with a token by name:

```sh
export CODER_URL=http://127.0.0.1:3000 CODER_SESSION_TOKEN=<your-token>
```

Then re-pin both values:

```sh
docker compose -p evo-t1-coder-stack -f docker-compose.yml exec -T \
  -e CODER_URL -e CODER_SESSION_TOKEN coder \
  coder templates edit workspace \
    --default-ttl 0 \
    --activity-bump 0
```

Check it in the Coder UI afterwards: **Default autostop** must read *Disabled* (0 h).

## Create-form fields

What a create form shows, in `workspace` order.

### The image, the daemon, and the repositories

1. **Workspace image** (`workspace_image`, dropdown, immutable). `--var image=` seeds its
   default and is also injected as its own option, so a custom tag still reaches the
   container while the form stays honest about what it is building.
2. **Docker-in-docker** (`dind`, Yes/No radio, immutable).
3. **Git repository** (`repo_url`, input, mutable). The Terraform default is empty
   (`workspace`) or the coder/coder demo (`devcontainer`); after a push that forwards
   `.env` `REPO_URL` (this stack's own repo in the sample) the form prefills that URL.
   Anything you type is cloned into the workspace on the next start.
4. **Git repositories (additional)** (`additional_repos`, textarea, mutable, default
   empty).
5. **Grok profile** (`grok_profile_mode`, dropdown, immutable, default `shared`):

   - `shared` puts that workspace's notes, memory and sessions on one per-owner volume
     each
   - `private` mounts no per-owner volume, so all three live on that workspace's own
     home volume and die with it

   `config.toml` is that workspace's own file in both modes, and switching needs a
   rebuild.
6. **Grok default model** (`grok_default_model`, dropdown, immutable, default `agent-turbo`).
   The alias that workspace's Grok sessions start on, rendered as `[models] default` in
   that workspace's `~/.grok/config.toml`. What the dropdown offers is
   `local.model_choices` in each twin (`templates/workspace/main.tf:79`,
   `templates/devcontainer/main.tf:396`), and each entry's `description` there is the one
   that alias's `[model.*]` block in the config twin carries, so the form says about a
   model what the rendered file says.
7. **Grok config extras** (`grok_config_extra`, textarea, mutable, default empty).
   Whatever you type is appended verbatim, under a comment header, to that workspace's
   rendered `~/.grok/config.toml`. That file is this workspace's own in either profile
   mode, so the extras reach it alone.
8. **Grok theme** (`grok_theme`, free-form, mutable, default `grokbuild`). Rendered as
   `[ui] theme` in that workspace's `~/.grok/config.toml`; the literal `auto` renders the
   CLI's `groknight`/`grokday` pair instead of a fixed theme. Each workspace keeps its own.

### The theme and the approval mode

9. **Editor colour theme** (`vscode_color_theme`, free-form, mutable, default
   `Default Dark Modern`). Written as `workbench.colorTheme` in that workspace's
   code-server User settings, where it wins over the shared editor-settings overlay.
10. **Grok approval mode** (`grok_permission_mode`, dropdown, mutable, default
    `always-approve`). How much that workspace's Grok sessions stop and ask before they
    act, rendered as `[ui] permission_mode` in that workspace's `~/.grok/config.toml`.
    The dropdown offers exactly four values:

    - `default` (the CLI's own policy, which does prompt)
    - `ask` (a tool call waits for a person)
    - `auto` (prompts less than `ask`)
    - `always-approve` (the product name for `bypassPermissions`; ordinary prompts are
      skipped, and the `deny` list and the `ask` rules on shell commands still hold).

    - What it
    relaxes is ordinary prompting only - the `[permission]` deny list the render ships
    still refuses the dotenv reads, the `Bash(rm -rf *)` form and the commit guards in
    every mode, and the `ask` list still waits for the operator on the sensitive shell
    commands it names. The allow list carries `"Bash(*)"` as its first entry, so
    ordinary shell work is approved by rule in every mode and a mode switch does not
    bring those prompts back: the four values decide what the mode prompts for, and the
    three lists decide what runs at all
    ([the ask seam and the deny/ask/allow precedence](#the-ask-seam-and-the-denyaskallow-precedence)).

    - `order = 10`, so it sorts after the editor theme rather than beside the two
    themes.

    - Each workspace keeps its own and a change applies on the next start.

    - Those
    four are what the `[ui] permission_mode` key documents, not the whole vocabulary the
    CLI speaks: its own `--permission-mode` flag spells more, so a mode outside this
    dropdown belongs in the `[ui]` block of `~/.grok/config.toml` by hand, and the next
    start replaces it with what this field says - and says so on the boot log, naming the
    value it dropped.

11. **Model front door** (`model_front_door`, dropdown, immutable, default `litellm`).
    Which proxy this workspace's model traffic addresses; the three doors (`litellm`,
    `switchyard`, `switchyard-api`) and the URLs they resolve to are the
    `model_front_door` row in the variables table below. The `switchyard` door serves
    one public group under the name `switchyard` and rewrites the model to the
    candidate its profile picks, so the create form's `switchyard` model entry pairs
    with it: pick the door and the model together. The field is fixed at create time
    (`templates/workspace/main.tf:385-412`, `templates/devcontainer/main.tf:193-220`);
    `order = 11`, so it sorts after the approval mode.

### The memory cap and the reservation

12. **Memory cap** (`workspace_memory_gib`, number input, mutable, default `32`). The hard
    ceiling on this workspace's RAM in gibibytes, and it is a cap and not a reservation: it
    lands as the container's cgroup `memory.max` limit, so a workspace below it shares the
    rest of the box with every other workspace and with the host's own services, and one
    that crosses it is OOM-killed. `32` is the default because this box carries 96 GiB and
    also runs the inference stack; lower it to keep a busy neighbour alive, raise it for a
    workspace that needs more than the default ceiling. Validated `1..256` GiB
    (`templates/workspace/coder.tf:376-384`), in both twins
    (`templates/workspace/main.tf:518-533`, `templates/devcontainer/main.tf:311-326`), and
    `order = 12` sorts it after the model front door. A ceiling is not a hold in the other
    direction either: three workspaces at the 32 GiB default can overcommit a 96 GiB box,
    because nothing reserves what the cap allows.
13. **Memory reservation** (`workspace_memory_reservation_gib`, number input, mutable,
    default `0`). How much of that workspace's RAM the kernel protects first, in gibibytes,
    and `0` - the default - dedicates nothing. Above `0` it lands as the container's cgroup
    `memory.low` limit: under memory pressure the kernel reclaims the unreserved containers
    first, so an idle workspace holding a reservation still keeps its share while the others
    give theirs up. That is best-effort protection and not a guarantee - Docker cannot reach
    the cgroup `memory.min` limit, so no value here promises dedicated RAM - and a reader
    who reads it as one will size the box wrong. Keep it under the cap, because a value at
    or above the cap is clamped to one gibibyte below it by the `min()` on the container
    attribute (`templates/workspace/main.tf:1913`); validated `0..256` GiB
    (`templates/workspace/coder.tf:386-394`), and `order = 13` sorts it after the cap.

### The `devcontainer` form's two questions

`devcontainer` asks two questions instead: **Git repository** and **Build repo's dev
container** (`use_devcontainer`, Yes/No, immutable), plus the same Grok, theme and memory
fields.

## Template variables

Template variables are pushed defaults; the create form can still override them per
workspace.

The four `grok_*_lane` knobs below are `--var` only, and each moves one role, so a single
role can be put back on the parent's pinned lane without moving the others - the rollback
an operator needs when a workspace is older than the LiteLLM config that registers its
alias (`templates/workspace/coder.tf:37-40`).

### Every variable, its default, and its notes

| Variable | Default | Notes |
| --- | --- | --- |
| `image` | `evo-t1-dev:latest` | Seeds the **Workspace image** dropdown default. In `devcontainer` it decides nothing about the toolchain inside the editor. |
| `litellm_url` | `http://host.docker.internal:4000/v1` | Reached through the Docker host gateway. |
| `litellm_key` | `""`, `sensitive` | Handed to the workspace as `LITELLM_API_KEY`. Sensitive: pass the LiteLLM master key when creating a workspace. |
| `model_front_door` | `litellm` | Picks the front door for the workspace's model traffic: a closed dropdown offering `litellm` (today's URL), `switchyard` (the plugin proxy) or `switchyard-api` (the API shim), and the choice selects the base URL the rendered `~/.grok/config.toml` and the editor settings carry as the LiteLLM endpoint. Fixed at create time, because the URLs it selects are rendered on start (`templates/workspace/main.tf:385-412`, `templates/devcontainer/main.tf:193-220`). |
| `switchyard_url` | `http://host.docker.internal:4001/v1` | Reached through the Docker host gateway: the base URL of the Switchyard plugin proxy, and what `model_front_door = switchyard` resolves to. |
| `switchyard_api_url` | `http://host.docker.internal:4002/v1` | Reached through the Docker host gateway: the base URL of the Switchyard API shim, and what `model_front_door = switchyard-api` resolves to. |
| `grok_default_model` | `agent-turbo` | One of the LiteLLM aliases. `agent-turbo` is the Turbo vLLM box - the lane the default session rides, with the Spark aliases carrying the subagent fan-out. `agent` is the tool-capable Spark lane (serving qwen4-35b-a3b-nvfp4, thinking `xhigh` by default, picker `low` / `medium` / `high` / `xhigh`); `agent-low` / `agent-medium` / `agent-xhigh` bake the level into the alias. |
| `grok_subagents_lane` | `agent-swarm` | The Grok catalog key the **writers** run on, rendered into `[subagents.models]` for exactly four keys: `general-purpose` (the built-in type a spawn gets when it names none) and the seeded writer definitions `implementer`, `documenter` and `tester`. It used to carry all three built-in types, which made the swarm lane a lie: the writers inherited the parent's pinned model and queued behind one box anyway. Each other role has a knob of its own now, so this one no longer moves the whole fleet by itself. A `--var` knob only, and the default ships the writers on the unpinned fleet lane, where the least-busy picker places a fan-out across all three boxes; `--var grok_subagents_lane=agent` is the rollback that puts them back on the same pinned lane as the parent session, whose useful width is that box's `PARALLEL` - the figure `recipe_parallel` in `scripts/lib/spark_recipe.sh` reads off the recipe `scripts/spark-configure.sh` writes, and `bazelisk run //scripts:subagent-check` prints. It chooses placement only; the fan-out width comes from `grok_subagent_max_concurrent`, and no lane knob moves it. Lane roster and rationale: [the fan-out seam](grok-build-and-agents.md#the-fan-out-seam). |
| `grok_explore_lane` | `agent-explore` | The Grok catalog key the read-only mappers run on: `[subagents.models]` for the built-in `explore` type and for the seeded `explorer` definition. `agent-explore` is the second Spark group with no LiteLLM session pin, thinking baked to `low`, so a wave of one-shot mappers is placed across all three boxes instead of queueing behind one box's streams - and the pin was never protecting anything here, because a mapper gets one turn and never re-reads its own prompt. `--var grok_explore_lane=agent-low` keeps `low` with the pin back on; `=agent` sends mapping work at the parent's full depth. A validation block keeps the value one bare catalog key (`templates/workspace/coder.tf:46-49`). |
| `grok_plan_lane` | `agent` | The Grok catalog key the planner runs on: `[subagents.models]` for the built-in `plan` type and for the seeded `architect` definition. The one role lane that ships **pinned**, deliberately - a planner is a single conversation that re-reads what it just read and whose answer steers every wave after it, so stickiness and depth both pay where spreading would only re-prefill the same history. `--var grok_plan_lane=agent-medium` trades depth for turnaround on a busy fleet; `agent-xhigh` is the other way. Same bare-key validation (`templates/workspace/coder.tf:56-59`). |
| `grok_review_lane` | `agent-review` | The Grok catalog key the skeptics run on: `[subagents.models]` for `reviewer` and `security-auditor`, the two seeded definitions the mandatory independent-review phase of a multi-file change runs as. `agent-review` bakes thinking to `xhigh` and lifts the session pin the way `agent-swarm` does, so a wave of reviewers spreads over the fleet. It is also the single seam for the cost of that phase: `--var grok_review_lane=agent-medium`, with the alias in `litellm/config.yaml` moved with it, makes every review cheaper without touching the writers, the mappers or the planner. Same bare-key validation (`templates/workspace/coder.tf:66-69`). |
| `grok_swarm_width` | `24` | The fleet's own ceiling, rendered as the `# fleet-width: 24` line directly above `max_concurrent` inside `[subagents]` (the `# fleet-width:` comment in `templates/workspace/grok-config.toml.tftpl`, fed by `grok_subagent_fleet_width = var.grok_swarm_width` beside `grok_fleet_note = var.grok_fleet_note` in `templates/workspace/main.tf`). A workspace gets this width only when it sets `grok_subagent_max_concurrent = null` on purpose, so the cap is 24 on every lane, pinned or unpinned. `default = 24` (`templates/workspace/coder.tf:75`), same 1..64 validation, and above the fleet's derived stream count a number deepens LiteLLM's queue rather than buying capacity (`templates/workspace/coder.tf:72-80`). The fleet is derived here rather than remembered: `recipe_parallel` in `scripts/lib/spark_recipe.sh` reads the per-box figure off the `keys="PARALLEL=<n> ...` line `scripts/spark-configure.sh` writes onto a box with `--apply`, that same script enumerates the box count (the `SPARKn_HOST` keys in `.env`, or `SPARK_HOSTS`), and `bazelisk run //scripts:subagent-check` multiplies the two and prints the product. A plain default rather than a lane-conditional number, because `[model."agent-swarm"]` ships ungated in `grok-config.toml.tftpl`, so a session whose default lane is pinned can still name it on any subagent, and a config sized at one box's `PARALLEL` would cap a swarm the operator had only to ask for. Shrinking a shared fleet is two knobs now: dropping this one moves that ceiling line alone, so set `grok_subagent_max_concurrent` with it, or the width outruns the fleet and the box refuses the extra streams with `NoRoom`. The derivation note and the boot's drift probe: the `grok_fleet_note` row below. |
| `grok_fleet_note` | `""` | The derivation note that rides the fleet's own ceiling: a plain `string` variable in both `coder.tf` twins, fed through `templates/workspace/main.tf` beside the existing `grok_subagent_fleet_width` feed. `bazelisk run //scripts:push-template` pushes it with the measured width as a pair - `--var grok_swarm_width=<boxes x PARALLEL>` beside `--var grok_fleet_note="<N> boxes x PARALLEL <M>"` - and only when the fleet figure is fully derived, the recipe reachable and measured rather than a fallback; when it is not, the push forwards neither and logs a note line, and the typed `grok_swarm_width` default stands. It is the parenthetical of the rendered ceiling line: empty leaves `# fleet-width: 24`, and a note renders `# fleet-width: 24 (3 boxes x PARALLEL 8)`. Each workspace boot then probes the live fleet after writing the profile, counting the live `agent-swarm-spark-` deployments against the box count baked in that parenthetical, and prints exactly one `warning: fleet moved since push: baked <w> (<note>), live <n> boxes - re-push the template and restart (host: bazelisk run //scripts:push-template)` line on drift; a match prints nothing, and an unreachable proxy, a missing key, or a missing note prints exactly one `note: fleet probe skipped (<reason>)` line. The probe is fail-open and never fails the boot, and `grok_subagent_max_concurrent` is never forwarded by any script, so the operator override stays an explicit push-time choice. |
| `grok_subagent_max_concurrent` | `24` | `[subagents] max_concurrent`: how many subagents one session may have in flight. The variable ships its own 24 outright (`default = 24` at `templates/workspace/coder.tf:85`), so the width is this variable's own number and tracks no other knob, and the cap is 24 on every lane. `null` is the opt-in that hands the width to `grok_swarm_width` above: `main.tf` renders it with no lane test anywhere in the expression (`templates/workspace/main.tf:685`). An explicit `--var` still overrides the shipped 24, and a validation keeps any explicit value between 1 and 64 (`templates/workspace/coder.tf:82-90`); past the fleet's derived stream count a number deepens LiteLLM's queue rather than buying capacity. It is a plain Terraform `variable`, not a `coder_parameter`: `--var` is a `coder templates push` flag alone (on Coder v2.39.7 `coder start --help` lists no `--var`), while `coder start --parameter`, `coder update --parameter` and the Variables tab act only on `coder_parameter` fields, so a `--parameter` line run against this knob binds nothing and still exits 0. The one route that moves it is a re-push carrying the value (`coder templates push <template> --directory templates/workspace --yes --var grok_subagent_max_concurrent=<n>` on the stack host, or `bazelisk run //scripts:push-template`, which forwards the fleet's own ceiling and never forwards this knob), then a build of the workspace on that template version and a restart, because the value is baked into the workspace's startup script at push time. Which template version a workspace runs is not visible from inside the container: that record lives in the Coder database, on the host. `bazelisk run //scripts:subagent-check` reads the pair and asks to be run again after the restart, because the number moving is the only proof the re-push had an effect; on a stack-managed profile a writer set whose every key names a session-pinned alias while the declared width sits past that box's `PARALLEL` is an `error:` (the failing line names the width, the reason, and the remedy `--var grok_subagents_lane=agent-swarm`), and the same finding on a profile no stack marker claims is a `warning:`. Stage 6 of `templates/workspace/startup.sh.tftpl` prints the same mismatch on the startup log (see [The config render and its two markers](#the-config-render-and-its-two-markers)). Overflow is held, not failed (`limit_behavior = "queue"`), so overshoot costs a subagent latency rather than its life, and `sampling_limit` is left unset because it defaults to `max_concurrent`; a managed profile that lost the `limit_behavior` line, or carries the other value of the pair, is a finding the depth phase reads. Set the number from what the check reports and keep it inside the box's streams; the fleet arithmetic lives in the `grok_swarm_width` row above. |
| `grok_subagent_max_depth` | `2` | `[subagents] max_depth`: how deep the subagent tree may go (`default = 2` at `templates/workspace/coder.tf:101`). `1` keeps nesting off - only the top-level session spawns - and that is the rollback. `2` is the shipped default: a child may spawn read-only mappers of its own, so a skeptic scopes out its own evidence and the parent skips a round trip. `3` is the operator's experiment ceiling. Nesting is bounded by the role definitions: only `reviewer`, `security-auditor`, `tester` and `documenter` name `spawn_subagent` in `tools`, so a depth-2 wave is read-only work and a mapper has no spawner to recurse with - each of those four fans out nothing but read-only mappers, and writes only its own deliverable. Every in-flight child holds one of the fleet's streams, and the total the fleet can admit is derived rather than quoted here: a parent sums `1 + spawns` over its in-flight tasks and keeps that total at or below the fleet's stream count - the `fleet:` figure a micro-plan states, which is a separate figure from the session's `slots` - and an over-admitted stream is refused by the box. `--var grok_subagent_max_depth=N` sets it for one workspace; same bounded-knob shape as the width above, and the same rendering pass. The key is never simply absent from a rendered profile, and the manual gives it two defaults by route - deep on one, one on the other, where a child never receives the spawn tool at all - so `bazelisk run //scripts:subagent-check` refuses a stack-managed profile that lost the line and warns on an `1` it did not render, which is the state where a skeptic pays the parent for every read (`templates/workspace/coder.tf:98-106`). |
| `docker_socket` | `""` | Optional Docker socket URI; empty means the provider default. |
| `coder_agent_url` | `http://host.docker.internal:3002` | The URL the agent dials. Kept on the local plain listener so a public `CODER_ACCESS_URL` does not hairpin agent traffic through the reverse proxy. Empty keeps the provider-rendered access URL. |
| `dind` | `false` | Turns on the per-workspace privileged daemon described below. Does not exist in `devcontainer`. |
| `workspace_memory_gib` | `32` | The **Memory cap** field's default, in gibibytes, validated `1..256`. Lands as the container's cgroup `memory.max`: a ceiling, not a reservation, so a workspace below it shares the box and one that crosses it is OOM-killed, and three workspaces at 32 can overcommit a 96 GiB box. Both template twins carry it. |
| `workspace_memory_reservation_gib` | `0` | The **Memory reservation** field's default, in gibibytes, validated `0..256`, and `0` dedicates nothing. Lands as the container's cgroup `memory.low`: best-effort protection under reclaim pressure rather than a guarantee - Docker cannot reach `memory.min` - and a value at or above the cap is clamped to one gibibyte below it. |
| `repo_url` | `""` in `workspace`, `https://github.com/coder/coder` in `devcontainer` (Terraform); `.env.sample` `REPO_URL` overrides both to this stack's GitHub URL | Prefills the **Git repository** field. Both templates clone that URL on the first start; a later start leaves a folder that already holds a `.git` alone. `REPO_URL` in `.env` overrides the default. The sample value is this stack's own repo so **VS Code Web** opens `~/workspace/evo-t1-coder-stack`. |
| `additional_repos` | `""` | The **Git repositories (additional)** textarea under the repository field. Extra URLs cloned into their own folder beside `repo_url`. |
| `tz` | `""` | Optional IANA zone name pinned for every workspace started from this template, e.g. `America/New_York`. Empty follows the host, because the coder server mounts the host's `/etc/timezone` read-only and the provisioner reads that file. `scripts/push-template.sh` forwards it from `TZ` in the stack's `.env` at push time, so changing it means re-pushing the templates; that same `.env` key is also what compose hands the coder server for its own clock. |
| `grok_profile_mode` | `shared` | `shared` mounts the owner's three Grok state volumes (`grok-notes-<owner-id>`, `grok-memory-<owner-id>`, `grok-sessions-<owner-id>`) at `~/.grok/notes`, `~/.grok/memory` and `~/.grok/sessions`, inside that workspace's own home volume; `private` mounts none of them and the workspace starts with an empty `~/.grok`. Also the default behind the per-workspace **Grok profile** dropdown; switching a live workspace between the two modes needs a rebuild. |
| `github_mcp` | `true` | Wires the `github` MCP HTTP server into Grok's rendered `config.toml`. Its `Authorization` header names `$GH_TOKEN` and nothing else, so no token value is ever part of a template variable. Set `GITHUB_MCP=false` and re-push to drop the block. |
| `context7_mcp` | `true` | Wires the cached `context7` MCP stdio server into Grok's rendered `config.toml`. The key is optional, so it ships without one. Set `CONTEXT7_MCP=false` and re-push to drop the block. |
| `context7_api_key` | `""`, `sensitive` | Handed to the workspace as `CONTEXT7_API_KEY`. The rendered file names the variable. |
| `drawio_mcp` | `true` | Wires the `drawio` MCP stdio server (`@drawio/mcp`) into Grok's rendered `config.toml`: the diagram lane, whose tools read, write and lay out `.drawio` XML, Mermaid and CSV. It carries no credential and no auth concept, so the gate decides the block and nothing else (`templates/workspace/coder.tf:273-277`, `templates/devcontainer/coder.tf:254-258`). Set `DRAWIO_MCP=false` and re-push to drop the block. |
| `drawio_url` | `http://host.docker.internal:8185` | The base URL the rendered block hands the lane as `DRAWIO_BASE_URL`. The package never fetches that address - it concatenates it into a link and hands the link to a browser - so the value steers where a diagram opens and stops no egress, and the compiled-in default (`https://app.diagrams.net/`) is off the stack (`templates/workspace/coder.tf:284-287`). `//scripts:push-template` composes it as `http://host.docker.internal:<DRAWIO_PORT>` rather than forwarding a key, the same route `searxng_url` takes (`scripts/push-template.sh:763-772`, `templates/workspace/main.tf:718-719`). |
| `grok_config_extra` | `""` | The **Grok config extras** textarea: free-form TOML appended verbatim, under a comment header, to that workspace's rendered `~/.grok/config.toml`. |
| `infisical_enabled` | `false` | The vault's switch, and the first of two gates. Off means the workspace cannot tell Infisical exists: no `INFISICAL_*` key in the agent env, no `coder_script.infisical_secrets` at all (`templates/workspace/main.tf:965-966`), no boot log line. Forwarded only as `--var infisical_enabled=true` for a truthy `.env` `INFISICAL_ENABLED` (`scripts/push-template.sh:802-804`), which is the deliberate inverse of `OBSERVABILITY_ENABLED` - that bundle ships on, so here an absent key is off (`scripts/push-template.sh:789-796`). All eight `infisical_*` variables exist in both twins (`templates/workspace/coder.tf:291-358`, `templates/devcontainer/coder.tf:273-340`). |
| `infisical_url` | `""` | Handed to the boot fetch as `INFISICAL_DOMAIN`: the base URL of the self-hosted instance, e.g. `http://host.docker.internal:8182`. The CLI dials Infisical Cloud when handed no domain, so an empty value disables the fetch rather than guessing one, and a self-hosted vault nobody names is a wrong-server bug (`templates/workspace/coder.tf:299-303`). `//scripts:push-template` composes the value as `http://host.docker.internal:<INFISICAL_PORT>` rather than forwarding `.env`'s `INFISICAL_URL`, because that key is the address the stack host dials and a workspace has to reach the host gateway instead (`scripts/push-template.sh:806-827`). |
| `infisical_project_id` | `""` | -> `INFISICAL_PROJECT_ID`. The project the export reads. Not a credential, but no read works without it, so an empty value disables the fetch the way an empty URL does (`templates/workspace/coder.tf:307-311`). |
| `infisical_machine_identity_id` | `""` | -> `INFISICAL_MACHINE_IDENTITY_ID`. The machine identity the boot authenticates as - the id, never the token. It has no slot in any CLI argv, since the client id/secret are the credential, so it gates the fetch and records which identity the stack means (`templates/common/infisical-secrets.sh.tftpl:28-31`). |
| `infisical_client_id` | `""` | -> `INFISICAL_UNIVERSAL_AUTH_CLIENT_ID`. The Universal Auth client id; **not** sensitive, because it identifies the identity but cannot authenticate alone. `.env` spells this key the way the Infisical CLI reads it, which is the one name pair here that differs (`scripts/push-template.sh:875-880`). |
| `infisical_client_secret` | `""`, `sensitive` | -> `INFISICAL_UNIVERSAL_AUTH_CLIENT_SECRET`. The push forwards the var only when non-empty, so an unset secret arrives as an empty value inside the enabled gate rather than an omitted key, and the boot body's six-name guard reads the empty value as vault-not-configured, prints one error line and exits 0 - the workspace boots without the vault (`templates/workspace/main.tf:853-856`, `scripts/push-template.sh:891-896`, `templates/common/infisical-secrets.sh.tftpl:32-38`). Never printed, and never interpolated into the body, which only names the variable (`templates/workspace/coder.tf:331-336`). |
| `infisical_environment` | `prod` | -> `INFISICAL_ENVIRONMENT`. Which Infisical environment the export reads; the CLI takes `--env` on every read, so a fork that keeps another environment slug has no default that fits it (`templates/workspace/coder.tf:338-345`). |
| `infisical_pull_on_start` | `false` | The second gate, under `infisical_enabled`, and it decides only whether a start *waits* on the vault. Forwarded only when both `.env` keys are truthy (`scripts/push-template.sh:802`, `:834-837`). Off leaves the script present but idle: one log line naming the gate and exit 0 (`templates/common/infisical-secrets.sh.tftpl:45-48`). Handed over as the string `"true"`/`"false"`, because a `coder_agent` env value has to be a string and the body compares it against a literal (`templates/workspace/main.tf:848-851`). |

### Notes on the two dropdowns that take a custom value

- That dropdown's list is `local.model_choices` in each twin, kept apart from the Grok
  catalog on purpose: the `[model.*]` blocks in
  `templates/workspace/grok-config.toml.tftpl` decide what a session may name with `-m`
  or `/model`, and this list decides only which of them a new workspace starts on. A new
  model tier therefore reaches a workspace in two moves - the `[model.*]` block makes it
  selectable in every session, and joining `local.model_choices` is what puts it in the
  form. A value outside that list still gets there through the **Custom** entry described
  below. The new tier's five selectable entries - `agent-turbo`, `deep-chat`, `bench`,
  `bench-1`, `bench-2`, the turbo pair at the 262144 and the bench trio at the 131072
  those boxes answer with - are in the catalog
  (`templates/workspace/grok-config.toml.tftpl:422`, `:465`, `:502`, `:519`, `:536`).
- The roster the create form serves is `agent`, `agent-low`, `agent-medium`, `agent-xhigh`,
  `agent-xhigh-fast`, `agent-swarm`, `agent-swarm-fast`, `agent-turbo`, `deep-chat`, `bench`,
  `bench-1`, `bench-2`, `coder`, `coder-fast`, `chat`, `switchyard`. That list is a
  hand-typed copy of the two local.model_choices blocks above, so tests/bats/docs-alias.bats
  reads it against both twins in each direction, and an entry that joins or leaves the form
  without moving this sentence fails there. Keep this bullet free of any other backticked
  token: the gate reads every backticked word in it as a served entry.
- Seven aliases the proxy declares are deliberately not options on that dropdown, so their
  absence above is not a gap: `agent-explore`, `agent-review`, `agent-swarm-high` and
  `agent-swarm-low` are parent-selected role lanes no one starts a workspace on - the last
  two are the writer lane at `high` and at `low`, picked with `--var grok_subagents_lane`
  rather than at the create form - and `compaction-turbo`, `compaction-spark` and
  `compaction-fast` are the router's compaction targets, chosen by
  `EVO_T1_FAST_COMPACTION_TARGET` rather than by a person.
- The two `-fast` entries are the Spark lane each is named after, unchanged, with one call
  moved: the proxy re-serves that session's conversation summary from the Spark group
  `compaction-spark`, the same model family the session arrived on, which is the whole
  difference, because the CLI has no compaction-model key of its own. The turbo lanes
  (`agent-turbo`, `deep-chat`) compact on `compaction-turbo` the same way, and a session
  on any other alias compacts as it always has.
- The provider requires a parameter default to be one of its options, which is why a
  custom `--var` value is injected as its own option instead of being dropped.
- A `github_mcp` of `true` with no GitHub account connected gives that workspace a server
  that fails its handshake once per session, because `$GH_TOKEN` is empty.
- A `context7_mcp` of `true` with an empty `context7_api_key` is *not* the same shape:
  the key is optional, the block renders either way, and the server handshakes and
  answers without one - no `Authorization` header goes out, so the lane runs at the
  public rate limit and private libraries are the only thing out of reach.
- That keyless block is the pushed default and what a fresh deploy gets, since nothing in git
  carries a key, and `bazelisk run //scripts:mcp-check` only warns about it.
- Park a lane deliberately with `GITHUB_MCP=false` / `CONTEXT7_MCP=false` /
  `DRAWIO_MCP=false` in `.env` (relayed by `push-template.sh`) or
  `--var github_mcp=false` / `--var context7_mcp=false` / `--var drawio_mcp=false` on
  the push; a block missing from a render that got neither of those is a defect, not a
  park.
- Fill the context7 key with `CONTEXT7_API_KEY` in `.env` plus a re-push when a
  session needs private libraries or a higher rate limit.

## Autostop and TTLs

Autostart, autostop and TTLs are template *metadata*, so they stay out of the Terraform
(where they would fight the UI) and travel on the CLI after pushing.

- **Autostop is disabled by default.**
- Coder reads the template's **Default autostop** (its default TTL) when it seeds a
  workspace. That field also decides whether the create form's **Enable Autostop**
  arrives ticked, and it ships at 24 h - which is how a workspace would otherwise start
  with a shutdown deadline nobody chose.
- A 0 default TTL leaves the checkbox unchecked and leaves `coder create` with nothing to
  inherit, so a workspace runs until its owner stops it.
- `--activity-bump` goes to `0` with it: a bump only extends a deadline, and with no
  deadline there is nothing to extend.
- `push-template.sh` re-sends both after every push, and `new-workspace.sh` names no
  `--stop-after`, so a script-made workspace gets no autostop deadline either.
- A workspace owner can still tick the box for one workspace: `allow_user_autostop`
  stays on, because CE cannot turn it off -- `--allow-user-autostop=false` is marked
  "can only be disabled in enterprise".
- Keep the other licensed flags out of the CE stack too.

  - `--failure-ttl` (Failure cleanup), `--dormancy-threshold` and
    `--dormancy-auto-deletion` are all marked "This licensed feature's default is 0h
    (off)" in `templates edit --help` on v2.39.7, and `--allow-user-autostart` works
    the same way.
  - Older notes also list `--inactivityTTL` among the rejected names; v2.39.7 has no
    flag of that name, and `--default-ttl` and `--activity-bump` are the closest.

Check it in the Coder UI: the template editor's **Default autostop** reads *Disabled*
(0 h), and a workspace's **Schedule** tab shows **Enable Autostop** unchecked.

## Docker-in-docker

Opt-in in `workspace` (the **Docker-in-docker** Yes/No question, preset *AI workspace +
DinD*, template variable `dind`). With the toggle off, `docker` in that workspace fails
the normal way rather than against a daemon that does not exist.

### What the toggle creates

With it on, per workspace:

- One privileged `docker:29.10.2-dind` sidecar on a bridge network private to that
  workspace (`coder-<wsid>-dind`, network alias `dind`).
- The workspace container attaches to **both** `bridge` and that private network; once a
  `networks_advanced` block appears the provider stops letting `network_mode` do the
  attaching, so `bridge` has to be listed explicitly.
- `DOCKER_HOST=tcp://dind:2375` is injected into the agent environment - absent when the
  toggle is off.
- `docker build`, `docker run` and `docker compose` then work inside the workspace. The
  *AI workspace + DinD* preset is the usual way to get this shape, since the client
  binaries ship only in the golden image.

### Details that matter

- The toggle is `mutable = false`: turning it on or off means a workspace **rebuild**,
  because a network, a volume and a second container appear or vanish. The preset makes
  that one click.
- Only the literal string `"true"` enables it; anything else reads as off.
- The daemon's `/var/lib/docker` lives on its own volume (`coder-<wsid>-dind-lib`), so a
  stop/start does not re-pull every image the builds used. It is not gated on
  `start_count`, so it survives a stop and is reused by the next start.
- `DOCKER_TLS_CERTDIR=` is deliberately **empty**, so the daemon serves plain
  `tcp://0.0.0.0:2375` with no TLS and no auth. (`DOCKER_TLS_CERTSIZE=0` does not do
  this: the daemon would listen on 2376 with TLS and the client fails against 2375.)
- Nothing is published to the host, and 2375 is reachable only from that workspace's own
  network - which is also why the network is not `internal`.

  An internal network gets no gateway route or NAT, so `host.docker.internal` would
  resolve and never answer, and the agent would strand. See
  [SECURITY.md](https://github.com/toxicoder/evo-t1-coder-stack/blob/main/SECURITY.md).
- The daemon image is resolved with `data "docker_image"`, which inspects the host store
  and **never pulls**, so `docker:29.10.2-dind` must already be there. Two callers arm the
  store ahead of that lookup: `bootstrap.sh` on a host boot, and the Preflight phase of
  `scripts/push-template.sh`, which reads the pinned tag out of every template the run is
  about to push and pulls whatever the host is missing. A tag bump therefore reaches the
  store on the next push instead of failing the `devcontainer` plan, which declares the
  image unconditionally. That pull is best-effort - a failure warns with the retry command
  and the push goes on - so a box with no route to a registry still wants the manual pull:

  ```sh
  docker pull docker:29.10.2-dind
  ```

- A missing image fails the workspace build at **plan** time, before anything is
  created, with `did not find docker image 'docker:29.10.2-dind'` - see
  [troubleshooting.md](troubleshooting.md).
- `cgroupns_mode = "private"` and `shm_size = 1024` (MB to the provider, so 1 GiB) are
  both load-bearing; the sidecar is torn down with the workspace because it is gated on
  `start_count` as well as on the toggle.
- `DOCKER_CLI_VERSION` in `images/dev/tool-versions.env` and the `docker:29.10.2-dind` tag
  in `templates/workspace/main.tf` and `templates/devcontainer/main.tf` are the same
  engine line (29.10.2). Bump all three together.

## The `devcontainer` template

That is the *AI workspace + DinD* shape, always on, plus a repository that brings its own
toolchain.

### Shape

- One workspace container from the golden image: launcher and clone target only. It still
  has to be the golden image, because that is what ships the Docker client the
  devcontainer flow talks through. The editor's real environment is whatever the repo
  builds, so `image` decides nothing about the toolchain inside it.
- An always-on privileged `docker:29.10.2-dind` sidecar on the per-workspace bridge
  network, with `DOCKER_HOST=tcp://dind:2375` injected **unconditionally** and
  `DOCKER_TLS_CERTDIR=` empty for the reasons above. `internal` stays false for the same
  one reason.
- `dind` is not a variable here. A devcontainer workspace without a daemon is nothing,
  and the plain-clone fallback still wants a daemon its `docker` commands can reach.
- One host bind, `/srv/coder-devcontainers/<workspace-id>`, mounted at that **identical**
  path in both containers.

### Why the shared bind path is load-bearing

- The devcontainer CLI always bind-mounts the workspace folder into the dev container it
  creates, and a bind source is resolved by the daemon that *runs* that container - here
  the sidecar, not the workspace's.
- So the clone must exist at the same path inside the sidecar too, or it dies with
  `bind source path does not exist`.
- Named volumes cannot substitute: a volume is a daemon-local object and does not cross
  to the sidecar's daemon.
- Docker creates the missing host directory itself (root-owned) and `startup.sh.tftpl`
  chowns it.
- Inside a built dev container the same folder appears under `/workspaces/<repo-name>`,
  the devcontainer CLI's default mount target and where the dev-container editor opens.
- `main.tf` therefore spells the editor's `folder` per hosting environment
  (`local.editor_folder`): `/workspaces/<repo-name>` inside the dev container,
  `/srv/coder-devcontainers/<workspace-id>/<repo-name>` on the plain container, and
  `/home/coder` when no repository was named.
- One host-side path for all three would open the editor on a folder that exists nowhere
  the editor runs, and VS Code answers that with
  `Workspace does not exist. Please select another workspace to open.`

### The two questions

- **Git repository** (`repo_url`) is mutable: switching repository is a re-clone plus a
  devcontainer build, not a new topology the way `workspace`'s DinD toggle is.
- **Build repo's dev container** (`use_devcontainer`, default `true`) is immutable:
  building a dev container or not is a different topology. With Yes the editor lives in
  the dev container; with No, in the plain container.
- A repository that ships no `devcontainer.json` gets no dev container and hence no
  editor with the toggle on. The toggle - or
  `bazelisk run //scripts:new-workspace -- <git-url>`, which reads the repository and
  picks for you - is how that case is meant to be handled.

### Clone and build

- `startup.sh.tftpl` clones the repository onto that bind in **both** toggle modes.
- With the toggle on, `coder_devcontainer.repo` then builds the repo's own
  `.devcontainer/devcontainer.json` on the sidecar through the Coder agent
  (`@devcontainers/cli` is installed into the parent workspace container by a
  `run_on_start` module, and the golden image does not ship it).
- That exposes the dev container as a sub-agent with its own terminal and apps, and the
  in-browser editor attaches to *that* sub-agent, so the editor runs inside the dev
  container where the cloned repo's toolchain lives.
- With the toggle off - or on a repo that carries no `devcontainer.json`, where the build
  has nothing to build - the editor attaches to the plain workspace agent instead, opened
  on the same clone path.
- Either way `folder` is the clone, so code-server and its terminal profiles land on the
  repository, and the **Web Terminal** button `cd`s there too.
- No `config_path` is set, so the CLI discovers the file the way VS Code does, and a repo
  using the other legal locations behaves the same.
- `coder_script.dind_bootstrap` is an ordering guard, not a starter: it waits up to 120s
  (180s cap) for the sidecar to answer `docker version`, because the agent runs its
  `run_on_start` scripts before it creates the dev containers.

### What it reuses, and the trust warning

- The mount covers the workspace container only; a dev container built on the sidecar
  keeps its own home either way.
- It carries its own copies of `startup.sh.tftpl`, `settings.json.tftpl` and
  `grok-config.toml.tftpl`, so the tmux-default terminal and LiteLLM wiring above apply
  to it too.
- **Treat the repository as untrusted code.** Everything it builds runs on a privileged
  daemon on this box, so a Dockerfile in that repo is root-equivalent on the stack host.
  The create form's own description says so, and only repositories you trust belong in
  the field.

## From a git URL: `bazelisk run //scripts:new-workspace`

`bazelisk run //scripts:new-workspace -- <git-url> [name]` answers the two questions
above for you: which template, and whether to build the dev container.

The `--` ends Bazel's own flags, so a URL that begins with a dash still reaches the
script. Every fence below is one complete command.

Dry run (decision only, creates nothing):

```sh
bazelisk run //scripts:new-workspace -- --dry-run https://github.com/foo/bar.git
```

Create the workspace it picks:

```sh
bazelisk run //scripts:new-workspace -- https://github.com/foo/bar.git
```

Force the `workspace` template:

```sh
bazelisk run //scripts:new-workspace -- --plain git@git.example.com:org/private.git
```

### What it decides

- It shallow-clones (`--depth 1 --no-checkout --single-branch`) into a temporary
  directory, from the host, and lists the tracked files.
- It looks for a dev container in `.devcontainer/`, `.github/devcontainers/`, or a
  `devcontainer.json`/`devcontainer.yml` anywhere in the tree.
- A tracked `.devcontainer/contributor-env` outranks every other signal: the probe is a
  **miss** even when the same clone also tracks `.devcontainer/devcontainer.json`.

  That is how this repo keeps its own Coder workspaces on `workspace` - the `.devcontainer/` it
  ships is the contributor one for a laptop and CI, not a nested toolchain to rebuild
  inside the workspace's own DinD sidecar (see
  [contribute/devcontainer.md](contribute/devcontainer.md)).

  Application repositories do not carry the sentinel, so their dev containers stay a hit.
- Found means `devcontainer`; not found means `workspace`. A probe that fails **entirely**
  is also a `workspace` answer, with a warning.
- The clone is a plain `git clone` from the host, so it consults the host's own git
  credentials. A private repository therefore needs a grant covering it **on the machine
  you run this from**.
- It then assembles `coder create` with the template's parameters:

  - `repo_url=<url>` always
  - `use_devcontainer=false` whenever `devcontainer` was chosen but no dev container was
    found (forced with `--devcontainer` onto a repo that has none, or a probe that could
    not check the repo - the cases where leaving the toggle at its default would build
    nothing anyway)
  - `dind=true` on `--dind`
  - `additional_repos=<list>` whenever `--additional-repos` named at least one extra URL
- It names no `--stop-after`, so a script-made workspace gets no autostop deadline.
- It either runs the command (`--no-wait`; watch with `coder ls` / `coder logs <name>`)
  or, with no usable `coder` login, prints the same command to run by hand and exits 0.
- `--devcontainer` forces the devcontainer template and `--template <name>` overrides the
  template choice outright.
- A workspace name can follow the URL. Coder names start with a letter (40 characters
  max); the derived default is the repository leaf.
- It never mints, reads, or stores a token - unlike `push-template.sh`, which mints its
  own because a template push has no other credential path. With `CODER_SESSION_TOKEN`
  set but `CODER_URL` unset it refuses to guess, and an empty token is a *not yet* state
  rather than an error.

## Inside the workspace container

Each template creates one Docker container per workspace.

### The volumes it mounts

Extra named volumes are chowned to the home owner by `startup.sh.tftpl` - the first four
at its start, the archive by its own stage - because Docker creates an empty named volume
as `root:root` 755 and the agent runs as `coder`:

- `vscode-settings-<owner-id>` at `~/.shared/vscode`
- in shared mode the three state volumes `grok-notes-<owner-id>` at `~/.grok/notes`,
  `grok-memory-<owner-id>` at `~/.grok/memory` and `grok-sessions-<owner-id>` at
  `~/.grok/sessions`
- the host-wide `grok-session-archive` at `/var/lib/grok-session-archive`

The archive volume sits outside `~/.grok` on purpose and is read by nothing in the
workspace: see
[the out-of-band session archive](grok-build-and-agents.md#the-out-of-band-session-archive).

### The image and the container it runs as

- Image from `images/dev/Dockerfile` (overridable with the `image` variable) carrying:
  Node 22 + 24, Python 3.12 + 3.11, Go 1.27, Bazelisk/buildifier,
  Terraform/tflint/terragrunt, protoc and its Go plugins, kubectl/helm/kubeconform,
  shfmt/shellcheck/bats/ruff/mypy/prettier, the Coder CLI, and the pinned Grok Build CLI
  at `/usr/local/bin/grok`.
- The Docker **client** toolchain only (`docker`, `docker buildx`, `docker compose` as
  CLI plugins under `/usr/local/lib/docker/cli-plugins`). No daemon: the build asserts
  `dockerd`, `containerd`, `runc` and `docker-proxy` are absent.
- The five offline MCP servers ship in the image, but the rendered config declares none
  of them by default, so a workspace needs no network to start a session.
- A persistent per-workspace home volume (`coder-<wsid>-home`).
- `host.docker.internal` mapped to `host-gateway`, so workspaces reach the Coder server
  and LiteLLM.
- `startup_script_behavior = "blocking"`, so a workspace only reports *ready* once the
  toolchain is genuinely staged - no opening an editor mid-install.
- `connection_timeout = 300`.

### What the startup script does, in order

The container's clock is not a stage of this body: `coder_script "tz_setup"` settles it,
from the shared body `templates/common/tz-setup.sh.tftpl`, because the startup argument is
the one `execve` that runs out of room (see
[The one-argument ceiling](#the-one-argument-ceiling)). The body writes the `tz_probe`
payload (`templates/common/tz.sh`, inlined by `main.tf`) to a temp path, runs it with `sh`,
and takes one IANA name from it - the `TZ` the agent env injects first, then the timezone
file, then the localtime link - writes that name to `/etc/timezone`, repoints
`/etc/localtime` at the matching file under the zoneinfo tree, and exports `TZ`.

The `TZ` that env injects is resolved by the provisioner, which runs inside the coder
server's own container, from the two sources that line can actually read:

```hcl
TZ = coalesce(var.tz, try(trimspace(file("/etc/timezone")), ""), "Etc/UTC")
```

`var.tz` is a declared template variable (`variable "tz"`, alongside the other
parameters in that twin's `coder.tf`), not a lookup of anyone's environment: Terraform has
no `env()` function, and HCL cannot read the coder container's environment at all.
That `TZ` in the stack's `.env` has two readers, and each one answers for its own clock.
`scripts/push-template.sh` reads it at push time and forwards it as `--var tz`, so the pin
is baked into the template version and changing it means re-pushing the templates. Compose
reads the same key for the server: the `coder` service declares `env_file:`
(`docker-compose.yml:96`), and its `TZ: ~` (`docker-compose.yml:165`) takes the value from
the environment compose was handed, `.env` included, so `docker compose config` prints
`TZ: Europe/Berlin` under `coder` when that file says so and `TZ: null` when nothing does.
Set the key and both clocks move; unset it and both follow the host.
Empty, and the line falls back to `file("/etc/timezone")`. That read is why
`docker-compose.yml` still bind-mounts the host's `/etc/timezone` and `/etc/localtime` into
that container read-only: the bind is what makes the read answer the machine under the
container. Without it the provisioner would answer the *coder image's* own baked default and
every workspace would inherit it.

The `TZ: ~` null on that service is still deliberate, because the reader it feeds cannot
tolerate an empty value: the server itself is Go, and Go reads a **present-and-empty** `TZ`
as UTC and ignores `/etc/localtime` outright (`time.initLocal`: `$TZ="" means use UTC`). It
decides the coder server's own clock and nothing else - a workspace no longer inherits it,
since the agent env above reads `var.tz` and then the mounted file.

A null takes its value from the environment compose was handed, `.env` included, and drops
the key entirely when nothing set it. Unset, and the server sees no `TZ` at all: Go loads
the mounted `/etc/localtime` and prints the host's own clock. Set, and one IANA name answers
the server. A `TZ: ${TZ:-}` default, or an `.env` carrying a bare `TZ=`, is the failure mode
that shape avoids - compose resolves either of them to a present-and-empty value and the
server quietly runs on UTC while the host runs somewhere else. `.env.example` therefore ships
the key commented out rather than empty, and `tests/bats/workspace-tz.bats` pins the null,
the two binds, and the `coalesce` chain.

**A host that ships no `/etc/timezone`.** That file is a Debian-derivative convention, and
current releases retire it rather than ship it: a Fedora, Arch, or alpine-based host carries
only `/etc/localtime`, and Ubuntu 26.04's tzdata deletes it outright - lines 18-22 of
`/var/lib/dpkg/info/tzdata.postinst` remove it with "Removing now unused /etc/timezone.",
behind the gate at `:57-72` that fires on an upgrade from Debian trixie or older, from
Ubuntu 25.10 "questing" or older, or from tzdata earlier than 2025c-2. Nothing writes it
back on that release: not the postinst, not `tzdata.config`, and not
`dpkg-reconfigure tzdata`, which runs the postinst as `configure <version>`
(`/usr/sbin/dpkg-reconfigure:111-112`) and so rewrites only the `/etc/localtime` symlink.
A current LTS host can lack the path while that link stays healthy.

Both binds use the long syntax with `bind: {create_host_path: false}` instead of the
`KEY:TARGET:ro` short form precisely for those hosts, because the short form auto-creates a
source the host does not have as a root-owned **directory** - at the container target, where
`file("/etc/timezone")` then reads a directory and fails, and on the host, where it survives
`docker compose down` and misleads anything that later reads the host clock off that path.
Refusing is still the better half of that trade: the seam below moves the bind's *source*
and never relaxes the check.

What the bring-up adds is the answer for the one case that refusal could not serve - a host
with no such file that does know its own zone. `bazelisk run //scripts:prod-stack -- up` and
its `dev-stack` twin call `host_timezone_bind_source` (`scripts/lib/host_state.sh`) ahead of
the clock check, and when `/etc/timezone` is simply absent they write a one-line stand-in
holding that zone and export `STACK_TIMEZONE_SOURCE`, which the bind then reads through
`source: ${STACK_TIMEZONE_SOURCE:-/etc/timezone}`. The zone is the operator's
`TZ=<zone>` pin from the env file when it names one - the same string compose hands that
service as `TZ` moments later, so the file and the environment agree - and otherwise the
name read off the `/etc/localtime` symlink. The container target is identical either way, so
neither the resolver above nor `tz_setup` can tell the two sources apart. The stand-in is
named `timezone` and sits under `$HOST_TIMEZONE_FALLBACK_DIR`, else
`${XDG_STATE_HOME%/}/evo-t1-coder-stack` when `XDG_STATE_HOME` is set, else
`~/.local/state/evo-t1-coder-stack`, and is written to a temp name and moved into place so a
half-written zone never reaches a reader that trusts one line. `TZ` in `.env` therefore does
help a host missing the file: it is what the stand-in is written from, so the pin answers
both the zone and the missing source.

What still refuses is what a stand-in would only hide, and it refuses loudly. A path held by
the root-owned directory the old short form left there, a `/etc/localtime` whose target is
gone, and a host that can name no zone at all are each left for a human with sudo to clear -
an empty stand-in would move the UTC bug inside the container, the one outcome this seam
exists to prevent. `host_clock_files_report` (`scripts/lib/host_state.sh`) says which of the
three it is before compose runs and prints the host remedy: the `tee` line below for the
missing file, and `sudo timedatectl set-timezone Area/City` where the link is the broken
half, because that command refuses a zone it cannot resolve and so cannot leave behind the
dangling `/etc/localtime` glibc answers UTC for. It is also the fix for a host whose own
clock is wrong: it repoints `/etc/localtime`, and on this release writes nothing else. The
same `tee` is the optional way to retire the stand-in - once the real file exists the runner
exports nothing and the bind goes back to the host path:

```sh
printf '%s\n' Area/City | sudo tee /etc/timezone >/dev/null
```

A hand-run `docker compose up`, with no runner in front of it and `STACK_TIMEZONE_SOURCE`
unset, still binds the real `/etc/timezone` and still takes the daemon's own refusal -
`bind source path does not exist: /etc/timezone`, and no directory created at either end.
The daemon is the backstop for anyone who bypasses the runners, which is why
`create_host_path: false` is kept rather than traded for a source compose invents.

Setting `TZ` in `.env` reaches both readers at once: compose hands it to the coder
server, which sets its own clock from it, and re-pushing the templates bakes the same
name into every workspace started afterwards. Neither rescues a missing file, because
the bind is checked before the container starts.

`try()` in the resolver stays as the guard for the file that exists but answers empty:
`trimspace` makes that `""`, `coalesce` skips it, and the read falls through to `Etc/UTC`.

Coder starts every `run_on_start` body in one concurrent errgroup and sets *ready* only
once all of them return, so moving the stage out of the startup body cost no ordering: the
clock is settled before the workspace is ready, and before any terminal or shell the agent
opens reads it. It never fails the boot: an image with no tzdata, or an `/etc` this user
cannot write, is one `boot_warn` line, because all the boot bodies share one 1 MiB agent
log. The probe reads its three paths from the environment, which is how
`tests/bats/workspace-tz.bats` aims it at a scratch tree.

1. Installs `tmux` if it is missing. The `~/.tmux.conf` seed is not here: step 4 names
   the body that writes it.
2. Ensures the **Grok Build CLI** is on PATH. The golden image ships it, so the
   `https://x.ai/cli/install.sh` download runs only where `grok` is missing from PATH -
   the `ubuntu:24.04` image option, or a home volume that never received the CLI.
3. Puts `~/.grok/bin` on PATH (login shells and that process), and appends the one-line
   reader that sources `~/.infisical/agent.env` under `set -a` into `~/.bashrc` - the reader
   is what makes the vault fetch worth doing at all
   (see [The Infisical boot fetch](#the-infisical-boot-fetch)).
4. The `~/.tmux.conf` seed and the two terminal-profile tmux helpers are written by their
   own `coder_script "terminal_launchers"` body, which runs after this one returns (see
   below). The seed is that body's first stage, ahead of both helpers.

   Nothing at boot executes either helper -- the code-server terminal profile is
   the only consumer -- so landing them a step later costs an operator nothing, and each
   body names itself in the start log. The default one gives each visible terminal its
   own pane: it re-joins a folder's session only while nothing is attached to it, and
   otherwise opens a numbered sibling.
5. Seeds the Coder Agents context files, then the shared code-server User settings, only
   for files that are absent.
6. Renders `~/.grok/config.toml` (the four gated MCP servers ship by default; the five
   offline stdio ones are not declared).
7. **Clones a non-empty Git repository field** into `/home/coder/workspace/<repo-name>`
   (in `devcontainer`, onto the `/srv/coder-devcontainers/<workspace-id>` bind).

   The script creates that folder first (`mkdir -p` plus a chown to the workspace user) so
   the editor's wait loop can see it, then clones into it.

   This is idempotent, runs as
   the workspace user so their git credentials are consulted, and refuses to touch an
   existing non-empty non-git folder there. An empty pre-created target still clones.
8. **Starts the out-of-band session archive mirror** (boot stage 9). It chowns
   `/var/lib/grok-session-archive` to the home owner, folds the container hostname into a
   safe leaf name under `workspaces/`, then leaves a backgrounded loop that `rsync`s
   `~/.grok/sessions/` into that leaf every 180 seconds, without `--delete`, for the life
   of the container.

   `flock -n` keeps it to one loop per leaf across repeated starts.

   Best-effort and invisible to the CLI: nothing in the workspace reads the volume back,
   and the hooks deny list refuses an agent command that names it. See
   [the out-of-band session archive](grok-build-and-agents.md#the-out-of-band-session-archive).

The repository leaf is derived the same way in `main.tf` and in `startup.sh.tftpl`:
split on `/`, drop empty segments, take the last, drop a trailing `.git`, map every
character outside `[A-Za-z0-9._-]` to `-`, and fall back to `repo` when that leaves no
leading alphanumeric.

Both derivations must agree, or the editor and the terminal helpers point at a folder that
was never cloned.

### Why the stages sit where they do

The order above is not incidental; each line is a constraint the script has to keep.

#### The tmux seed and the clipboard route

- `~/.tmux.conf` is seeded *before* the two terminal helpers, by the same
  `coder_script` body, as that body's first stage -- so a helper cannot exist until the
  config is on disk. `tmux` reads that file once
  at server start and every terminal (plus an SSH client that reattaches) shares that one
  server, so seeding after the first `tmux new-session -A` could run would leave that
  session unconfigured for the whole boot.

  - `mouse off` is what keeps every click with
  the terminal client: tmux requests no mouse reporting, so a drag is the client's own
  highlight, the settings seed's `copyOnSelection` puts it on the machine clipboard,
  and right-click and middle-click paste it back.

  - Measured on the shipped tmux 3.4, an
  attach with `mouse on` writes `ESC[?1000h`, `ESC[?1002h` and `ESC[?1006h` to the
  client and an attach with it off writes none of them.

  - tmux keeps no clipboard of its
  own next to that: the copy-mode copies, the prefix paste `]`, the buffer picker `=`
  and the root-table middle-click paste are unbound, and `Prefix m` is only the switch
  that hands the wheel to tmux for a long scroll and hands it back.

  - `set-clipboard on` stays for the one copy route that is
  not tmux's own - an app inside a pane (vim's `+` register, anything that emits
  OSC 52) drives the machine clipboard through it, which is what a native terminal
  hands that app - and a client that blocks OSC 52 (iTerm2 by default) gets nothing at
  all, because there is no tmux buffer left to fall back to.

  - `allow-passthrough` ships on, at the value `grok doctor fix dcs-passthrough`
  writes. What that option carries is the DCS-wrapped kind alone: a pane app's own
  sequences in tmux's `ESC Ptmux;` form, which the server forwards to the attached
  client only with this option on - what tmux's own FAQ has required since 3.3 - and
  hands to every attached client when it is on, which is the class that turns into
  garbage on screen when a client downstream stops draining. That is the price of the
  two sequences Grok wraps in that form itself, the OSC 11 background query that picks
  the theme and the OSC 7501 program-status report
  (`~/.grok/docs/user-guide/05-configuration.md:485`, `06-theming.md:100`); tmux 3.4
  defaults the option to off, so an unseeded server is what loses them. The OSC 52
  copy needs none of it (measured on the shipped tmux 3.4: that escape reaches a
  read-only client with passthrough off). `Prefix p` switches it off for the one
  window whose app really emits its own sequences, and
  `tmux show-options -gw allow-passthrough` reads the value the seed ships -
  `tmux show-options -w allow-passthrough` reads what that one window settled on.

  - The browser build of VS
  Code drops that escape as well
  ([microsoft/vscode#318254](https://github.com/microsoft/vscode/issues/318254)), so a
  pane app's OSC 52 copy is silent in the tab and lands over ssh from a real terminal
  app, while the operator's own copy in the tab is the plain drag.

  - `history-limit 100000` is priced, not guessed. Measured on the shipped tmux 3.4
  with one saturated pane: 50000 lines of 120-column output holds the server at 193 MB,
  100000 at 381 MB, and the same 100000 lines of plain 80-column output costs 60 MB.
  tmux applies the number to panes created from then on, so an existing pane keeps the
  limit it was born with (tmux(1)) and a new pane or a `tmux kill-server` is what takes
  a raise.

  - `status-interval` is the server's own periodic work: each tick re-expands the status
  line and runs the redraw pass for every attached client, the ones that stopped
  draining included. This tmux ships it at 15. Measured on the shipped tmux 3.4 with one
  attached client on a pane that writes nothing, over 16 seconds the stock status line
  took the same 1102 bytes at 1 and at 60, while the same client on a status line that
  changes every second took 6102 bytes at 1 against 1352 at 60. The stock `status-right`
  is `%H:%M %d-%b-%y`, so 3 of the stock 4 ticks a minute re-expand a string that cannot
  have changed; 60 is the finest step that string can show. The scope flag matters and
  only `-g` works: the same number written `set -s status-interval` is dropped at config
  load (measured -- the server keeps the stock 15 and reads nothing back), and a live
  server takes the value on `tmux source-file ~/.tmux.conf`.

  - `set-titles off` is a pin rather than a change: measured on a scratch server booted
  with `-f /dev/null`, off is what this build already defaults to, and the seed states
  it in the file the operator reads. One fewer string is pushed at every client each
  time a pane's title moves.

  - `escape-time 10` is upstream's 3.5 default (CHANGES), chosen over the 0 that vim
  guides recommend. Measured on this build: `Esc`, 300 ms, `q` fires `M-q` at 500 and
  not at 10, while 0 splits an Esc from the character behind it whenever a throttled
  background tab delivers the two more than 10 ms apart. It is a server option, so
  `tmux source-file ~/.tmux.conf` moves it for live panes.

  - No option in the 3.4 set bounds a client that stops draining: `client_output`,
  `client_buffer` and `client_last_activity` all expand to nothing on this build, and the
  two pruning options are unusable here. Measured on a scratch server,
  `destroy-unattached on` (which accepts only `off` and `on`; `dead` comes back
  `unknown value`) destroys the session the moment its last client detaches, taking
  everything running in it, and `exit-unattached` drops the server the same way -- the
  opposite of what both launchers need, since a closed tab leaves its session unattached
  for the next tab to rejoin. The stale-client sweep in the two launcher payloads is what
  reaps a client like this; see
  [grok-build-and-agents.md](grok-build-and-agents.md).

#### The clone, the chown, and the best-effort tail

- The clone folder is created before git runs, and before the `coder_script.code_server`
  script's own `mkdir`: the editor starts in parallel with the startup script, and an
  empty tree is a folder VS Code can open while the clone is still writing.

  An empty
  directory is also what `git clone` accepts, so pre-creating it does not change what gets
  cloned - the emptiness guard still refuses a folder holding anything.
- `notes_materialize` runs *before* the recursive chown of a fresh clone: the notes file
  and the `.git/info/exclude` write are the stack's to make, and the chown afterwards
  settles their ownership.
- The chown of `~/.grok` and `~/.shared` runs a second time at the end of the script,
  because the CLI installer and the seeds above may have created files as root when the
  agent ran as root.
- `run_notes` and `run_notes_watch` follow the clone's identity rule rather than the
  agent's uid, because that stage writes into the workspace home and runs
  `git config --global`: run as root it would rename a root-owned `~/.gitconfig` over the
  workspace user's and leave `notes.md` unreadable on an already-cloned folder.
- The watcher left at the end is what makes notes survive a recreate that lands *between*
  edits. The boot-time sync runs once, so anything written later lived solely inside that
  container, which is how a whole workspace's notes went missing on a recreate.
- Every stage from the Coder Agents seeds onward is best-effort: an offline first boot has
  to leave a working terminal, and a repository that will not clone has to leave a
  workspace someone can fix, so nothing there may abort the script.

  In `devcontainer` a
  missing or half-cloned folder is not silent either: `coder_devcontainer` fails on its own
  with a visible error naming the folder it looked in, and the clone stage warns first when
  a clone arrives with no devcontainer configuration in it.

### The Grok Build CLI probe, the download, and the installer stub

- The install check is `command -v grok`, not `[ -x ~/.grok/bin/grok ]`: the golden image
  bakes the CLI into `/usr/local/bin`, so on a golden-image boot the probe answers yes and
  nothing downloads. The download exists for the **Minimal shell** (`ubuntu:24.04`) preset
  and for a home volume that never received a CLI.
- It is bounded and retried on purpose: one unbounded attempt burned a whole start on a
  single stalled connection to x.ai (`curl: (28) SSL connection timeout`) and still booted
  the workspace without a CLI.
- `GROK_FRESH_INSTALL` records that an install *completed* this boot - the second
  `command -v` probe inside the install branch is what sets it, so a failed download leaves
  the flag at `0`.

  The installer writes its own `~/.grok/config.toml` (a
  `[cli] installer = ...` stub) that is indistinguishable from a user's config, so the
  config stage may treat that stub as stack-owned only on a completed install: a download
  that failed must never wipe a user-owned config in its place. Without that flag a
  brand-new workspace would be left with an unconfigured CLI, because the stub carries
  neither stack marker and the file already exists.

### Marker ownership of the seeded files

A seeded copy whose marker is gone is user-owned and the stage re-runs harmlessly; the rest
are rewritten when they drift. Ownership is decided by a marker - never by mtime and never
by first boot. Each of them takes the same
three answers: a path with nothing at it is this build's to write, a copy carrying any of
the marker spellings is refreshed, and a marker-free copy is named once and left byte for
byte:

- `~/.tmux.conf` and `~/.grok/AGENTS.md` are rewritten while the
  `managed-by: evo-t1-coder-stack` line is present; editing the file away from the marker
  hands it to the user for good, and each prints one warning line when it is marker-free.
- Each of the two launchers under `~/.grok/bin` is asked the same question before its own
  here-doc (`launcher_wanted` in `templates/common/terminal-launchers.sh.tftpl`), and all
  three spellings are probed - the comment, the JSON key, the TOML key - because a payload
  this repo manages may have been seeded under any one of them. An operator sees the
  refusal rather than a rewrite: one `note:` naming the file as the operator's own, and
  one `warning:` when the path or the directory above it is a symlink, which `cat` would
  otherwise write straight through. The consequence to expect is a tab that keeps exiting
  127 on a file nothing will write again, because an absent path is the one case that is
  always written: delete the launcher to hand it back to the stack.
- The four `~/.grok/workflows/*.js` modules each carry their own
  `// managed-by: evo-t1-coder-stack` line, and they have to carry it themselves. The
  reseed list stages a `file:` row verbatim out of
  `templates/common/<name>.workflow.js`, so while the marker lived only in the boot body's
  after-the-write backstop, one `bazelisk run //scripts:refresh-configs` landed a
  marker-free module and every run after it - the boot's own guard included, which reads
  the marker on disk - called that workflow the operator's and skipped it for good, leaving
  the picker offering a copy nothing would ever update.

Those launchers and the workflow modules are rows in the reseed list
`scripts/lib/config_seed.sh` prints, under the same marker rule, so
`bazelisk run //scripts:refresh-configs` brings a stack-owned copy back without a
workspace restart.

#### The hooks family, and why it is stricter

- The guard family under `~/.grok/hooks/` follows the same rule for a sharper reason.

  The manifest and the five files under `hooks/bin/` are rewritten on every start while they carry
  the marker - the `"__evoT1Stack": true` key in the JSON, the only spelling that leaves it
  parseable, and the `managed-by: evo-t1-coder-stack` comment in the four scripts and the deny
  list.

  A hook decides what a session may run and what it may write, so a copy that drifted
  from the seed is a silent behaviour change, while a stale `SKILL.md` misleads one run;
  that difference is what makes this family the stricter of the two. The
  skills ride that same reseed contract (the advisors' twelve copies and their
  `~/.grok/agents/documenter.md` included), and a drifted guard is the worse of the two
  failures. Each write ends by
  appending the marker line if the payload lost its own, so a rewritten file never becomes
  unrecognisable as stack-owned on the next boot.

#### The config render and its two markers

- `~/.grok/config.toml` is re-rendered when it is absent, when
  `GROK_FRESH_INSTALL` is set, or while *either* marker is present: the `managed-by`
  comment or the top-level `__evoT1Stack = true` key.
- That render is also what puts the fleet's own ceiling inside the file, as
  `# fleet-width: 24` directly above `max_concurrent` in `[subagents]`
  (`templates/workspace/grok-config.toml.tftpl:565-570`, fed from `var.grok_swarm_width` at
  `templates/workspace/main.tf:690`), while `max_concurrent` carries the width variable's
  own shipped 24 - two variables, so a `--var` that narrows the width never erases the
  number the fleet was sized at.

  - Stage 6 reads the pair the moment the render
  lands: right after `boot_ok "config.toml re-materialized with the stack markers"`
  (`templates/workspace/startup.sh.tftpl:265`) it compares them and, when the width is the
  narrower of the two, prints one `note:` line naming the gap through `boot_note`
  (`templates/common/boot-log.lib.sh:51`, the verb that carries no counter), pointing at
  [the rendered width is below fleet-width](troubleshooting.md#the-rendered-width-is-below-fleet-width).

  - `bazelisk run //scripts:subagent-check` is the same comparison for a shell, and the same
  two numbers answer it: a profile whose marker the operator removed gets neither the line
  nor the note, because both are products of this render.
- The key is what makes the rule hold. The CLI's own settings writer (`grok mcp add` and
  friends) deletes every comment line, so a comment-only marker can vanish with nobody
  touching the file.
- The config file usually already exists, because an earlier start of this workspace
  wrote it, so the marker rather than first boot is what decides.

#### The ask seam and the deny/ask/allow precedence

- The allow half of the policy is one line: `"Bash(*)"` is the first entry
  of the `allow` list in both twins
  (`templates/workspace/grok-config.toml.tftpl:981`, the devcontainer
  twin's copy at `:983`), so ordinary shell work - builds, tests, the git
  verbs, `cd` and `echo` chains - is approved by rule rather than by a
  mode. Permission rules are step 2 of the CLI's authorization pipeline and
  the permission mode is step 5
  (`~/.grok/docs/user-guide/22-permissions-and-safety.md:130-143`), so an
  allow match answers the call before any mode gets to prompt: the grant
  holds in every mode, in a subagent session, and in a headless run
  (`grok -p`), which has nobody to ask. Switching the approval mode back
  does not bring those prompts back with it.
- An ask rule on a shell command prompts even under always-approve - that
  is the human-in-the-loop seam: routine commands run, and the sensitive
  ones - trunk pushes, hard resets, branch and remote-ref deletion,
  merges, sudo, volume destruction - wait for the operator on both
  routes, an unattended session declined without ending its turn.
  Other, non-shell ask rules do not prompt under always-approve.
  deny outranks ask, and ask outranks allow, in every mode, so the new line
  answers nothing the three lists have already decided. The dangerous set
  is not in the allow list: it stayed in the deny list, the ask list, and
  the hook guards, and none of the three moved with the relaxation.
- `git push` is the case the allow line changes most. It is on the CLI's
  built-in dangerous list, which prompts even when a remembered prefix
  covers it, and an explicit `allow` rule in configuration does approve it
  (`~/.grok/docs/user-guide/22-permissions-and-safety.md:408`), so a
  feature-branch push is approved by the rule in every mode. What the lists
  still gate is unchanged: the trunk push forms and `git push --delete` sit
  in ask (`templates/workspace/grok-config.toml.tftpl:964-966`), the five
  force forms in deny (`:954-958`), and `git reset --hard` and
  `git branch -D` in ask (`:961`, `:963`). The same line is what approves
  the other built-in dangerous verbs where no list names them - `chmod`,
  `chown`, an `rm` that is not the denied `-rf` form
  (`templates/workspace/grok-config.toml.tftpl:892`) - so the lists are
  the whole of the gate that remains.
- The lists gate the spelling they carry, and the spellings they do not
  carry now ride `Bash(*)` in the prompting modes: a trailing flag after
  the branch name (`git push origin main --tags`), a prefix the anchored
  globs and the hook EREs miss (`git -C <repo> push --force`;
  `templates/common/hooks.deny-patterns.txt:94-95` require `git push`
  adjacency and a whitespace-or-end terminator), `git push --all` or
  `git push origin HEAD`, shell egress (`curl`, `wget`, `ssh`, `scp`, `nc`
  carry no entry or hook), and a write that edits the agent's own
  permission config (`sed -i` on `~/.grok/config.toml` is named by no
  list, and the CLI's always-prompt rule for permission-file writes
  (`~/.grok/docs/user-guide/22-permissions-and-safety.md:106`) sits behind
  the rule match in the pipeline). Under the shipped always-approve
  default these already ran unprompted, so the delta is the three
  prompting modes. Trunk and force pushes stay forbidden by the rulebook
  (`docs/branching.md`) and the hook guards; the permission layer gates
  the spelled dangerous set, not every spelling of it.
- The relaxation is a rule rather than a mode change because of what the
  waits turned out to be: every real permission wait across the 30 newest
  sessions in this workspace's store was routine work - `cd <repo> && git
  rev-parse`, `bazelisk test`, `grep`, `echo` - and none of them matched
  the ask list, so mode-based prompting was the whole of the wait and the
  lists were never the reason for it.
- Both `grok-config.toml.tftpl` twins carry the rule as data and one comment
  line above `[permission]` that points here, so the reasoning stays out of
  the argument [the one byte gate](#the-one-argument-ceiling) weighs.

#### Rationale the startup twins no longer carry

The startup twins carry the what; the why of the comments they no longer hold
lives here, so [the one byte gate](#the-one-argument-ceiling) never weighs
reasoning against code.

- The fleet-width sidecar: the CLI strips every comment from `config.toml` at
  session start, so the echo can vanish from every out-of-boot reader; boot
  parks the same figure in a sibling the CLI never touches, in the same comment
  form, so `subagent-check` can still price the width against this render's
  fleet. It is written whenever the echo line is present, so the reader falls
  back to it only where the echo is gone.
- The width repair: `sub_narrow` means the file's own width sits below the
  ceiling the same render echoes, so the value outlived its template. The
  rewrite goes through a temp file, so a boot that cannot finish leaves the
  file it was given intact, and the awk's header normalization is copied from
  `sub_prog` so both select one table.
- The fleet drift probe: it compares the box count the rendered `fleet-width`
  line bakes into its parenthetical against the deployments LiteLLM serves
  now: a push that moved boxes without re-pushing the template leaves the
  rendered width stale, and this is the one boot line that says so. Fail-open
  throughout - a missing key, a missing config, a missing parenthetical, or any
  curl or parse failure prints one skip note and returns clean; the probe never
  fails a boot. The live count reads `/v1/model/info`, the one endpoint that
  carries deployment identities (each deployment's `model_info.id`; the
  group-level `/model_group/info` answers groups and carries none of them), and
  counts the served deployments whose identity contains `agent-swarm-spark-`.
- The vault hook's own comment and the writer-lane advisory's were dropped
  without a copy here: this file already carries both - the vault hook in
  [What a successful fetch writes](#what-a-successful-fetch-writes) and
  [Re-emitting the export](#re-emitting-the-export), the writer lane in
  [The startup lane advisories](#the-startup-lane-advisories) above.

#### Rationale the grok-config twins no longer carry

The two `grok-config.toml.tftpl` twins ride `startup_script`'s `templatefile()` block, so
every comment line in them is a byte of the exec'd argument. [The one byte gate](#the-one-argument-ceiling)
therefore holds prose that only explains a block, and this section is where it lands.

- The `agent-swarm` block's comment used to restate the lane in full: three Spark boxes,
  the same baked xhigh and tool calling as `agent`, the empty `model_group_affinity_config`
  flag list that leaves the group unpinned, `least-busy` placing each request on the box
  with the fewest in flight, one workspace-wide `x-litellm-session-id` collapsing a pinned
  lane onto that one box's `PARALLEL` streams, the stickiness price that sends a long single
  thread back to `agent`, and the warning that a blank `x-litellm-session-id` is not an
  opt-out at the pinned tag - it would give every swarm request the same pin.
  docs/litellm-routing.md, "The swarm lane: `agent-swarm`", carries all of it, including
  "The one key that lifts the pin", so the twin keeps the mechanism and the warning and
  drops the derivation.
- The `agent-swarm-high` and `agent-swarm-low` comments each ran to four lines. Both are
  `agent-swarm` with the thinking level baked in LiteLLM instead of carried per request,
  the pin still lifted, on the same three boxes: `high` is the writer child lane, deep
  enough for a child that has to reason and below the skeptic's extra high so a wide fleet
  does not spend the review lane's budget, and `low` is the leaf lane for a micro task -
  one file, one function, an edit stated in one sentence - which does not need the
  orchestrator's depth and slows the whole wave down when it burns it. The alias table in
  docs/litellm-routing.md names both rows; the twins now name each lane once.
- The `[subagents.models]` placement comment ran to eighteen lines. Its facts are
  docs/litellm-routing.md, "Where the lane variables live": the four writer keys
  (`general-purpose`, `implementer`, `documenter`, `tester`) ride `grok_subagents_lane`,
  whose shipped default is the unpinned `agent-swarm` lane, so a wave of writers is placed
  over every reachable Spark box; rolling that `--var` back to a session-pinned alias caps
  the useful width at that one box's streams and deepens its queue instead of buying
  capacity; the fleet's width is the reachable box count times the `PARALLEL=` key of
  `scripts/spark-configure.sh`, derived by `recipe_parallel` in
  `scripts/lib/spark_recipe.sh`, and is never typed into the config - the `# fleet-width:`
  echo renders it and `bazelisk run //scripts:subagent-check` recomputes it; and the
  mapper, planner and skeptic pairs ride their own `--var`s, so no single knob moves the
  whole fleet.

  One fact of that comment lives in neither routing doc, so it is recorded here: the
  fan-out obligation sits on top of the pins. A wave's width is `min(slots, ready tasks)`,
  a narrower wave needs a written `narrow:` reason, and a writer left on a session-pinned
  lane must ride the pin-lifted fan-out alias `agent-swarm` instead. The parent lane
  `agent-turbo` is the single warm-prefix box and is not a child lane: no shipped default
  places one on it.

#### The startup lane advisories

The two `note:` lines stage 6 prints about the fan-out width and the writer lane are
sliced and driven by `tests/bats/workspace.bats`, so their opening comment lines stay in
`startup.sh.tftpl`. The reasoning behind them lives here instead of in the startup
argument, which [one byte gate](#the-one-argument-ceiling) holds to 126976 bytes.

- The fleet-width comparison runs inside `awk` on purpose: bash's integer test prints an
  error and lets the condition fall through on a value too large for it, and a startup log
  has no business carrying that. The scoping and the tolerances match `profile_table` in
  `scripts/subagent-check.sh`, which is the CLI's copy of this check.
- The writer-lane advisory is the same `is_unpinned_lane` test that CLI runs, over the pins
  this render just wrote. The pin itself lives in LiteLLM's config, which is not on this
  path, so the pin-lifted aliases are that CLI's `UNPINNED_LANES` list while the alias
  printed is read from the file, never copied here. No per-box figure either: the recipe
  carrying `PARALLEL` is unreachable from a boot body, so this names one box's streams and
  leaves the number to the CLI. The lifted set is a padded string read with `index()`:
  mawk 1.3.4 cannot match a split-created key with `in`.
- Two guards in the clone chain carry their own reason for being there, out of the same
  argument: the clone directory is made before git runs, and before `coder_script.code_server`'s
  own mkdir, because the editor starts in parallel and opens an empty tree while the clone is
  still writing, and `git clone` accepts empty, so the guard there still rules.
- And the preflight is loud and non-fatal on purpose: the devcontainer build reports the same
  problem a second time, and the workspace still boots for someone to fix it.

#### What the re-render carries over

- Re-rendering carries over the tables the CLI owns instead of wiping them: `[cli]` holds
  `cli.installer`, which picks the CLI's update path; `[ui]` carries over the keys the
  operator added; `[marketplace]` is CLI settings the stack never owns; and `[privacy]`
  carries the operator's telemetry opt-out across the re-renders.

  - The `[ui]` carry-over is filtered, not copied: the render owns `theme` and
  `permission_mode` in that table, so the startup drops those keys - the alternation
  `(theme|auto_dark_theme|auto_light_theme|ui_theme|permission_mode)` at
  `templates/workspace/startup.sh.tftpl:235` - from what it carries across.

  - The strip is what makes the render's answer the only one in the file: an operator's
  `permission_mode` left beside the render's own line gives one `[ui]` table two identical
  keys, which is invalid TOML.

  - So the create form's **Grok approval mode** is
  the seam for that key, and an approval mode hand-written into the file does not
  survive a re-render, while every other `[ui]` key the operator set still does.

  - The drop
  leaves a trace, but only when it matters. The body compares the dropped value
  against the `permission_mode` the render itself is about to write and prints
  one `warning:` line naming the dropped value only when the two differ
  (`templates/workspace/startup.sh.tftpl:242`). The equal case is the common
  one: the file carried what the render was going to write anyway, so the
  replacement loses nothing, and the boot stays silent. The differing case is
  how a workspace starts prompting, or stops prompting, with nobody able to say
  why, and `boot_warn` counts that line into the closing summary
  (`templates/common/boot-log.lib.sh:45`) so an operator can read what was lost.
- The unmanaged case is announced rather than silent, because the render is the only place
  a workspace's model catalog and MCP lanes are ever written.
- `~/.grok/notes-setup.sh` is the exception to the absent-only rule: it is stack-owned code
  and the copy in this workspace has to be the one this template shipped, so it
  is rewritten every start. It is a row in the reseed list
  `scripts/lib/config_seed.sh` prints, so a host tree or a workspace that missed a boot
  gets the same bytes from `bazelisk run //scripts:refresh-configs` with no restart.

  It is written beside its target and `mv`'d in - and `chmod
  0644`'d first, because `mktemp` makes 0600 and `mv` keeps that mode - so the rename is the
  first moment the file exists for anyone to source, and a process that starts seconds
  later never reads a half-written library.

### The per-owner grok state volumes

Only three directories under `~/.grok` are shared, and that decides several of the
rules above.

- In `shared` mode (the default `grok_profile_mode`) the container mounts three of the
  owner's Docker volumes read-write, nested inside that workspace's own `/home/coder`
  volume: `grok-notes-<owner-id>` at `~/.grok/notes`, `grok-memory-<owner-id>` at
  `~/.grok/memory` and `grok-sessions-<owner-id>` at `~/.grok/sessions`.

  Those three
  trees are then the same files every other workspace this owner has reads and writes,
  and they survive a rebuild.
- Everything else under `~/.grok` - `config.toml` above all - is a regular file on this
  workspace's own home volume.

  Each start re-renders `config.toml` for this workspace
  alone, so its default model (or, in `devcontainer`, its model alias), its theme and
  its config extras are its own, and a hand edit there lasts until that one workspace
  restarts.
- The whole-profile volume this template used to mount over all of `~/.grok`,
  `grok-profile-<owner-id>`, is still mounted in `shared` mode, but **read-only** and at
  `~/.grok-legacy`, only so the first start after the split can hoist its `notes/`,
  `memory/` and `sessions/` across (`notes_hoist_legacy` in
  `templates/common/notes-setup.sh`).

  Nothing reads it afterwards, and a later `chore:`
  removes that mount.
- `private` mounts no per-owner volume at all: the three state directories then live on
  this workspace's own home volume too, so they are its own and die with it.
- In `devcontainer` the mounts are on the workspace container only. A dev container the repo
  builds on the sidecar keeps its own home and its own `~/.grok`, which is why the live
  `notes-setup.sh` there is a regular file reached through the clone bind rather than a
  link into `~/.grok`, and why a built dev container sees neither the settings volume nor
  the shared editor overlay.
- The Coder Agents seeds under `~/.coder` and `~/.agents` are not on those mounts: they live
  on the workspace's own home volume, and that stage neither needs nor disturbs it.

### Stale editor swap files

The swap file's own persistence turns a killed editor into a permanent nuisance. Open
`vim ~/.grok/config.toml`, stop the workspace with the editor still up, and the agent's
process tree dies while the swap file stays on the home volume.

The next `vim` on that name stops with `E325: ATTENTION` and a question about a
session whose container has been gone for days, and because "(E)dit anyway" leaves the
swap in place and mints `.swo`, `.swn`, `.swm` beside it, an operator who keeps answering
the prompt ends up with four of them and a prompt that never goes away.

#### Why the sweep lives in that body

The boot clears them, from `grok_sweep_config_swaps` in
`templates/common/agents-seed.sh.tftpl`.

It runs there rather than in `startup.sh.tftpl`
because that argument sits under this repo's own byte gate:
`tests/bats/startup-script-size.bats` holds every exec'd body to 126976 bytes, 4 KiB under
the kernel's measured 131072 one-argument ceiling (see
[The one-argument ceiling](#the-one-argument-ceiling)), and the startup body is the one that
runs out first. How much room is left in it is a measurement, not a figure to keep -
`scripts/lib/startup_size.awk` against that twin's own `main.tf` prints it, and the
`devcontainer` twin, which inlines more than its sibling, is the one to ask.

It also runs there because
that body is already where a stack-owned file under `~/.grok` is refreshed against its
marker.

It does not lean on running after
the `startup_script`: a `coder_script` runs in no promised order with it
(`templates/workspace/coder.tf:356`), so the argument is the marker itself.

A
`config.toml` that still carries the marker is one every start replaces from
`grok-config.toml.tftpl`, whichever of the two runs first, so what an orphaned swap holds
is doomed either way.

#### What makes the step safe

What makes the step safe is that it destroys nothing it cannot prove. Neither of its two
checks establishes that a writer is gone. vim writes the swap once about four seconds after
a change and then stays quiet while you read, so a live session idling over the file looks
like a crashed one; and each workspace runs in its own PID namespace, so the `/proc` scan
sees this container's descriptors only, which leaves a sibling workspace holding the same
file open on the shared volume invisible from here.

So an orphan is moved into
`~/.grok/stale-swaps/` under a name the sweep gives itself, and stays recoverable with
`vim -r` for a month. The archived copy is re-dated to the moment it was set down: `mv`
carries the swap's own mtime, and a workspace stopped for six weeks leaves a swap older
than the retention, which that same boot would otherwise archive and prune in one breath.

A wrong call is one `ls` from undone.

- It only runs when `config.toml` still carries a stack marker, either spelling of it, by
  the same contract as
  [Marker ownership of the seeded files](#marker-ownership-of-the-seeded-files). A config
  that lost its marker is the operator's file, swap and all.

  The usual way one loses the
  marker is `grok mcp add` rewriting the file, and the remedy there is
  `bazelisk run //scripts:seed-dev-env -- --force`.
- A swap written within the last hour stays. The hour is a courtesy toward a session that
  may still be open in a sibling container, which is exactly what the archive is for.
- A swap some process in this container still holds open stays, read straight off
  `/proc/*/fd` and compared by exact path. Comparing it as a glob would let one bracket in
  `$HOME` hide a live holder.
- Every path that cannot decide leaves the file where it is and says nothing:

  - a `find` or `basename` that is missing or errors
  - a `readlink` that cannot answer (the body runs it
    and checks the result instead of just looking for the binary, since an empty answer
    reads exactly as "no descriptor points here")
  - a `/proc` with nothing to scan
  - an archive directory that cannot be made
  - an archive name already taken
  - a `mv` that is refused

  The E325 prompt then waits for a person, which is a visible nuisance with no
  data behind it, while a wrong deletion is quiet and has data behind it.
- Only vim's own `.sw?` suffix on that one name is a candidate, and a symlink at that name
  is left alone, since archiving a link would move the name and strand the bytes behind it.
  So `.notes.md.swp` and a `.config.toml.newswp` are never touched. Each move is announced
  on the body's log with the archived path in it, because the name carries a suffix nobody
  can guess.
- The prune matches the `sweep-`-prefixed names this function gives itself, at one level of
  `~/.grok/stale-swaps/` and no deeper, so a person who reads this page and parks a file in
  that directory keeps it.

#### The blind spot the design accepts

The blind spot the design accepts is a holder this process cannot see in `/proc` at all: a
sibling container's vim, which the PID namespace hides, or a process whose `/proc/<pid>/fd`
is unreadable from here. Its buffer and the archived bytes both survive, and the move is
reversible for a month; what goes missing is the E325 prompt that would have warned the
next person to open the file.

That window is narrow, it sits on a file every start
overwrites anyway, and it is why the sweep stops at one name here.

#### Do not hand-edit that file

This is not an invitation to hand-edit the file. `config.toml` is re-rendered from
`grok-config.toml.tftpl` on every start of this workspace, so an edit a person makes
there is overwritten by the next boot and touches no other workspace. The keys
a person actually wants are template variables: `grok_subagent_max_concurrent`,
`grok_subagent_max_depth` and `grok_subagents_lane` for the fan-out
([the fan-out seam](grok-build-and-agents.md#the-fan-out-seam)), and `grok_config_extra`
for anything the managed block does not set.

Change the seed or push the variable, then
restart; `bazelisk run //scripts:seed-dev-env -- --force` re-materializes the file from
this checkout when the intent really is to rewrite it.

### The Coder Agents seeds and their agents-tree twins

- The chat agent discovers its context through its *default* paths (verified against the
  v2.36.6 agent binary and its `agentcontextconfig` source) (re-prove on v2.39.7 at
  bring-up): the instruction file
  `AGENTS.md` under `~/.coder`, skills under `~/.coder/skills`, and a working-dir-relative
  `.agents/skills`, which here resolves to `/home/coder/.agents/skills` - the same folder
  the Grok Build CLI looks in.
- Neither `main.tf` sets `CODER_AGENT_EXP_SKILLS_DIRS` or the
  `CODER_AGENT_EXP_INSTRUCTIONS_*` keys: those *replace* the default lists rather than
  appending, and the seeded copies already sit where the unmodified defaults point. Chat
  itself is on by default in 2.39.7 - no experiment name and no entitlement gates it.
- Each file also gets a twin in the `~/.agents` tree, because the `execute`-lane delegation
  this stack teaches starts `grok -p` inside the workspace and that CLI reads the
  `~/.agents` convention. The chat agent would only ever take the `~/.coder` copies - skill
  dedupe is first-match-wins, home scope before working-dir paths - so one agent never
  loads a skill twice; the twins exist for the CLI, not as a second source for chat.
- A twin is copied only while absent, and only from the managed `~/.coder` copy, so a
  hand-placed file in `~/.agents` is never overwritten and the dedupe keeps exactly one
  live source. The CLI-side spelling of the instruction file keeps the `INSTRUCTIONS.md`
  name because that is the name the `~/.agents` convention was seeded under.
- In `devcontainer`, working-dir resolution has a second case: with the dev-container
  toggle off the agent's working dir is `/home/coder`, exactly as in `workspace`; with it
  on, the dev container's own working dir is the cloned folder under
  `/srv/coder-devcontainers/...`, and that folder ships no skill tree, so the `~/.coder`
  copies remain the live source either way.
- In a `SKILL.md` the marker sits *after* the `---` frontmatter: the skill parser needs
  `---` on line 1 and silently drops a skill whose first line is anything else. In an
  injected instruction file the marker is pure provenance, because injected content has its
  HTML comments stripped anyway. The stage is best-effort: a read-only or missing `$HOME`
  changes nothing observable.

#### The `/ez-learn` seed and the bundled catalog

- `/ez-learn` is seeded on the same reseed contract as its three siblings because nothing
  here supplies the
  command: no published source ships an upstream `/learn` at all, and the built-in memory
  family it copies is gated behind a memory store that is off by default, so those names
  stay hidden.

  - The bundle is a separate thing, and a real one: the CLI extracts
  platform skills such as `create-skill` into `~/.grok/bundled/`, read back with
  `SkillScope::Bundled`, and that catalog is fetched per identity/team behind an x.ai
  sign-in this stack deliberately does not have - LiteLLM is the only transport - so the
  directory is never created and none of those skills ever lands.

  - Writing the file is what
  makes each command exist, and it is seeded under the `ez-` name, which exists to stay
  clear of the upstream ones.

  - The same stage deletes a leftover `skills/learn/SKILL.md` from
  before the rename, but only while it still carries the stack marker; a marker-free one is
  user-owned and stays. Deleting a seeded copy never keeps your own - the boot writes it
  back - so only dropping that marker does.

### The boot log each body prints

Every exec'd body narrates itself, so a workspace start reads as a staged run rather than a
wall of file copies. The verbs are `scripts/lib/common.sh`'s own words - `== section ==`,
`-> phase`, `ok:`, `warning:`, `note:`, `error:`, and a closing `summary:` - so one
vocabulary covers the host CLIs and the workspace boot.

#### One library, handed to every body

- The verbs live in one payload, `templates/common/boot-log.lib.sh`, and both twins hand it
  to every exec'd body as the `boot_log_lib` key of that body's `templatefile()` map: the
  startup body plus eighteen `coder_script`s in `workspace`
  (`templates/workspace/main.tf:634-635`), and nineteen in the `devcontainer` twin, which
  adds one body, `dind-bootstrap.sh.tftpl`.

  The two bodies nothing execs, `settings.json.tftpl` and
  `grok-config.toml.tftpl`, take no such key.
- A body takes the library as one bare line under its `set -u`. Terraform does not
  re-interpolate a map value, so the library's own dollar-brace shell text lands verbatim -
  no here-doc, no temp file, no second copy to drift. That is also why the escape rule below
  is absolute rather than a style preference: Terraform reads an interpolation token wherever
  it sits, a `.tftpl` comment included, so no comment in one of these files may spell one.

#### The verbs and the shapes they print

- The shapes, verbatim from `templates/common/boot-log.lib.sh:22-63`:

```text
== <body>: start ==                                boot_begin <body> <stages>
== <body>: stage i/N: <title> == (+Ns)              boot_stage <i> <title>
-> <phase> (+Ns)                                   boot_phase <text>
ok: <text>                                         boot_ok <text>
warning: <text>                                    boot_warn <text>
note: <text>                                       boot_note <text>
error: <text>                                      boot_err <text>   (stderr)
summary: N ok, W warnings, F failed (+Ns, <body>)   boot_summary
```

#### A writable directory under `$HOME`

- The one precondition a body cannot inherit from another body is a writable directory
  under `$HOME`. The three per-owner Grok volumes mount *under* `~/.grok`, and the Docker
  daemon creates a bind mount's target path as `root:root`, so `~/.grok` arrives
  root-owned on any boot where those mount points are new.

  - The startup script chowns it
  back to the home owner, and nothing orders that before a sibling body: the start
  scripts fan out in one errgroup, startup script included, which is the same
  `script_count=10` burst [The one-argument ceiling](#the-one-argument-ceiling) counts.

  - So a body that writes under `~/.grok` calls `boot_ensure_dir <dir>`
  (`templates/common/boot-log.lib.sh:65-140`) rather than a bare `mkdir -p`. It creates
  the directory and takes back the ownership of each component of it that is not this
  boot's to write, walking from `$HOME` down, stopping below `$HOME` itself, and never
  recursing into the mounted volumes that sit beside the target.

  - It returns 1 and prints
  `error:` when the directory stays unwritable, which is what lets a body refuse its own
  `ok:`.

  - `templates/common/terminal-launchers.sh.tftpl` is the case that earned it: a
  launcher that never landed is a code-server tab that dies with `exit code: 127`, and
  the body closed at `summary: 2 ok, 0 warnings, 0 failed` while writing nothing. The
  bodies that seed the two skill homes under `~/.coder` and `~/.agents` still `mkdir -p`
  directly - neither is a bind-mount parent, so nothing arrives there owned by root.
- Each body opens with its own `== <body>: start ==` and, on every path that got that far, its
  final act is `boot_summary`, so all of one agent's bodies share a single log and stay
  tellable apart by the name in those two lines (`boot_begin`'s first argument, echoed again in
  the `summary:`). `note:` is the only verb nothing counts, which is how a gated-off body
  reads: notes, then `summary: 0 ok, 0 warnings, 0 failed`.

#### The 1 MiB log budget

- The bound every body is written against: one agent's whole log stream - `startup_script`
  and every `coder_script` on it together - is 1 MiB. It is a Postgres check,
  `CONSTRAINT max_logs_length CHECK ((logs_length <= 1048576))` on `workspace_agents`
  ([dump.sql, v2.39.7](https://github.com/coder/coder/blob/v2.39.7/coderd/database/dump.sql#L4071)),
  and `workspace_agents` is the only table in that schema that carries agent logs at all, so
  a script's lines draw on the same budget as the startup script's.

  - The agent's uploader
  holds the same number as a constant
  ([`codersdk/agentsdk/logs.go`](https://github.com/coder/coder/blob/v2.39.7/codersdk/agentsdk/logs.go),
  `maxBytesQueued = 1048576`) and counts it across every log source at once, returning before
  it appends when the queue is full: the lines you lose are the NEWEST ones, and once the
  server answers `LogLimitExceeded: true` the uploader drops everything still queued.

  - Hence
  the about-40-lines-per-body rule, and hence a command with a stream of its own is aimed at
  a file rather than at the log - the editor launch redirects to `/tmp/code-server.log`
  (`templates/workspace/code-server.sh.tftpl:67`) while the narration says the same thing in
  one `boot_phase` line.
- Nothing on the template side raises that budget, so do not re-add an argument for it.
  `coder_agent` in the provider this stack pins (`~> 2.18`, locked 2.18.0 in
  `templates/workspace/.terraform.lock.hcl`) has no log-size argument: `terraform plan`
  answers `An argument named "log_buffer_size" is not expected here.`

  The agent-side constant
  is not read from the environment either - its own comment records the number as "taken from
  dump.sql `max_logs_length` constraint". Where to read the log and what a truncated one
  means is
  [troubleshooting.md](troubleshooting.md#how-do-i-read-the-workspace-start-log---the-body-header-the-last-stage-line-and-the-truncated-tail).

### Startup script templatefile rules

#### The bodies and their braced escapes

- Every script the template renders is a `templatefile()` body: the agent's
  `startup_script` (`startup.sh.tftpl`), one body per `coder_script` -
  `agents-seed.sh.tftpl`, `code-server.sh.tftpl`, `ez-micro-plan-check-seed.sh.tftpl`,
  `ez-micro-plan-seed.sh.tftpl`, `gh-token-refresh.sh.tftpl`, `infisical-secrets.sh.tftpl`,
  `reflect-seed.sh.tftpl`, `reflect-sweeper-seed.sh.tftpl`, `stack-advisors.sh.tftpl`,
  `stack-fleet.sh.tftpl`, `stack-hooks.sh.tftpl`, `stack-patterns.sh.tftpl`,
  `stack-repo-skills.sh.tftpl`, `stack-skills.sh.tftpl`, `stack-workflows.sh.tftpl`,
  `terminal-launchers.sh.tftpl`, `trunk-refactor-seed.sh.tftpl` and `tz-setup.sh.tftpl` in
  `workspace`, plus `dind-bootstrap.sh.tftpl` in the devcontainer twin - and the two bodies
  nothing execs, `settings.json.tftpl` and `grok-config.toml.tftpl`.

  - Every braced shell expansion in one has to be written `$${name}`; the one-dollar braced
  form is swallowed as an interpolation, in a comment or a `for` loop as readily as in a
  command. The unbraced form (`$name`) needs no escape.

  - `infisical-secrets.sh.tftpl` is the sparsest body: its map is the single `boot_log_lib`
  key (`templates/workspace/main.tf:977-979`), so apart from the one line that takes it every
  braced expansion in it is shell text, none of it interpolates, and the rendered bytes are
  the same for every workspace.

#### What may interpolate

- Only the variables `main.tf` passes interpolate. The `workspace` startup script gets
  eleven: `boot_log_lib`, `grok_config`, `notes_setup`,
  `grok_build_delegation_skill`, `coder_agents`,
  `mcp_cache_proxy`, `repo_url`, `additional_repos`, `vscode_settings`,
  `infisical_hook`, `grok_permission_mode`.

  The `devcontainer` twin adds `dc_dir` and `build_devcontainer`.

  The `tmux_conf` feed is not among them: `main.tf` hands that payload to
  `coder_script "terminal_launchers"` instead, so its bytes are billed to that body's
  execve and not to this one.

  The payloads of the other families are not among them:

  - `ez_learn_skill`, `ez_skillify_skill`, `ez_create_skill_skill`,
    `reflect_and_evolve_repo_skill` and `reflect_and_evolve_repo_checklist` belong to the
    `coder_script.stack_skills` map
  - `reflect_and_evolve_skill` and `reflect_and_evolve_checklist` belong to the
    `coder_script.reflect_and_evolve` map, and
    `reflect_and_evolve_session_signals` to the
    `coder_script.reflect_and_evolve_sweeper` map
  - `tz_probe` to `coder_script.tz_setup`
  - `grok_build_agents` to `coder_script.agents_seed`
  - the fleet's thirteen to `coder_script.stack_fleet`
  - the advisors' seven (`documenter_skill`, `documenter_agent`,
    `performance_optimizer_skill`, `debugger_skill`, `migrator_skill`,
    `ez_code_index_skill`, `ez_code_index_py`) to `coder_script.stack_advisors`
  - the guards' six (`evo_t1_hooks_json`, `secret_guard_sh`,
    `dangerous_command_guard_sh`, `post_edit_format_sh`, `selective_test_runner_sh`,
    `deny_patterns_txt`) to `coder_script.stack_hooks`.

  Each of those `chomp(file())` calls sits inside its own block
  rather than behind a `local.`, because a size reader credits a payload by the
  `chomp(file("${path.module}/name"))` literal it can see in the body's own block, and
  follows a `local.` exactly one hop (`scripts/lib/startup_size.awk`, invariants).
- The list above is checked, not trusted: `//tests:bats_tftpl_interpolation_test` pulls the
  keys of the `workspace` `startup_script` map out of the checker's own reading of
  `main.tf` and diffs them against the names this page lists.

  The same suite reads every
  `templatefile()` call in both twins, takes the keys each map declares and the names each
  body interpolates, and fails on either direction of drift. Run the checker directly to
  see the offending body and line:
  `python3 scripts/lib/tftpl_interpolation.py templates --strict`.
- That is why the `.git` suffix is stripped with `sed` rather than the shorter
  `${leaf%.git}`: a braced expansion would add an interpolation `main.tf` does not pass.

#### How values arrive

- The repository URLs arrive as rendered literals and are read through a *quoted* heredoc,
  so no shell quoting has to survive and the value is only ever expanded as data. An empty
  Git repository field means a home-directory workspace, so the whole clone stage is
  skipped rather than attempted with an empty URL.
- `~/.grok/config.toml` is emitted from a quoted heredoc for the same reason: a
  `Bearer $${GH_TOKEN}` line the config template emits travels through as literal text
  instead of being expanded there, and the CLI expands it from the agent environment. The
  same holds for the `CONTEXT7_API_KEY` reference.
- `grok_config` arrives already rendered from `grok-config.toml.tftpl`. Its boolean keys
  `github_mcp`, `search_mcp`, `context7_mcp` and `drawio_mcp` only decide whether their
  `[mcp_servers.*]` block appears, and no credential byte is part of that decision;
  `search_url` and `drawio_url` supply the URLs the searxng and drawio blocks carry, and
  the workspace affinity key is a per-workspace routing hint (a workspace UUID, not a
  secret).

### Cloning as the workspace user

- `clone_owner` is whichever user the workspace really belongs to: the owner of `$HOME`
  when the agent runs as root, otherwise whoever is running the script. It decides both the
  chown target and whose git credentials the clone consults.
- The parent folder (`/home/coder/workspace`, or the `/srv/coder-devcontainers/<wsid>` bind
  in `devcontainer`) is chowned before git runs, and *non-recursively*: other clones live
  alongside this one and are not ours to take over. The clone folder itself is chowned too,
  or a root agent leaves it root-owned and the clone dies writing `.git` inside it.
- git never runs as root, so the credentials it consults - a helper, `~/.git-credentials`,
  ssh keys - are the workspace user's.

  `HOME` is passed explicitly through `env` because
  `runuser` keeps the invoker's environment; a root agent would otherwise hand git `/root`
  and miss those files entirely. An empty prefix means "run git directly", which is correct
  for a non-root agent and for a root agent with no derivable workspace user.
- A folder that already holds a `.git` is left alone: re-fetching is the user's call,
  because a pull there could conflict mid-edit or fail on a dirty tree, and either way the
  workspace would start on code nobody chose.
- A failed clone is loud and non-fatal. The workspace still boots, an empty editor folder
  is fixable from a terminal, git removes its own partial clone on failure, and nothing in
  the script deletes a folder that may hold someone's work.

### MCP command reachability advisory

- Every `[mcp_servers.*]` block the render writes names its binary by the absolute path the
  golden image bakes (`/opt/npm-global/bin/...`), so the config and the image are two
  artifacts that have to agree - and they do not always. A workspace running an image built
  before that binary was added boots with a lane that can never start, and the CLI only
  says so in its own MCP log.
- The stage reads the *rendered* file, pulls every `command = "..."` value out of it, and
  names the ones that are not executable files, in the same startup log that wrote the
  config. `sed` keeps only a double-quoted value and a TOML path carries no spaces, so an
  empty entry there is an odd line rather than a missing binary.
- It is advisory only: one warning line per missing path, never a failed start, so the call
  swallows whatever status the function returns.

### Dev-container preflight

- It runs after the clone because it is about what the clone holds, and it also runs on a
  re-start that cloned nothing, because the devcontainer build re-runs then too.
- The six paths it probes are the ones `@devcontainers/cli` looks in: `devcontainer.json`
  and `devcontainer.yml` at the root, under `.devcontainer/`, and under
  `.github/devcontainers/`.
- Nothing here changes what the build does. With the toggle on, a clone carrying no
  devcontainer configuration fails the build either way, and the editor hangs off the dev
  container, so no dev container also means no editor and no in-container terminal; the
  warning is only early notice in the same log the clone warnings use.

  With the toggle off the same miss is expected and the editor opens the clone directly.

### The Infisical boot fetch

What the vault is, how to adopt it, and how to rotate a key in it is
[operate/secrets.md](operate/secrets.md). This is only what the two templates do about it.

#### The two gates

- Two gates, both `default = false`: `infisical_enabled` decides whether the vault is part
  of the workspace at all, `infisical_pull_on_start` only whether a start waits on it
  (`templates/workspace/coder.tf:291-358`).

  Neither is inferred from absence the way
  `OBSERVABILITY_ENABLED` is: that bundle ships on and an explicit `false` drops it, while
  here an absent key is off, and `push-template.sh` therefore passes no `--var` at all
  rather than passing `false` (`scripts/push-template.sh:789-796`).
- With the first gate off the `coder_script` is not merely idle - its `count` is `0`, so the
  template renders no script, no boot log line, and no `INFISICAL_*` agent-env key, and a
  workspace whose stack never adopted Infisical cannot tell the difference
  (`templates/workspace/main.tf:908-921`). With the first on and the second off the resource
  exists and does nothing but name its gate (`templates/common/infisical-secrets.sh.tftpl:45-48`).
- Every credential rides the **agent environment** rather than the script body, for the
  reason every credential in `main.tf` rides it: Coder stores a rendered
  `coder_script.script` as text on the server, so a value interpolated into one would sit in
  Coder's database in plain sight, while an agent-env value is rendered per start and never
  written to disk (`templates/workspace/main.tf:838-842`).

  The body accordingly declares no
  Terraform variable of its own - its `templatefile()` map is the single `boot_log_lib` key
  - and the seven keys the
  `env = merge({...})` block hands it are its whole interface
  (`templates/workspace/main.tf:843-857`, `:934-936`).

#### The body's steps, in order

- The body runs in this order, and every step that cannot proceed prints what it needs and
  exits 0:

  1. no `infisical` binary in the image (`templates/common/infisical-secrets.sh.tftpl:15` -
     the golden image bakes the pinned release, so that is an image older than
     `INFISICAL_CLI_VERSION`)
  2. the six-name not-configured guard (`:32-38`)
  3. the `INFISICAL_PULL_ON_START` gate (`:45-48`)
  4. no `HOME` to write into (`:51-55`)
  5. the Universal Auth login as the machine identity (`:82-87`)
  6. the dotenv export into a `mktemp` dump (`:64`, `:90`)
  7. the publish (`:270`)

  Both temp files die in the `EXIT` trap whatever happens between the `mktemp` and the
  `mv` (`:66-71`).
- A CLI error is scrubbed before it is printed. The CLI can echo the bearer token back in an
  error line, and that line lands in the workspace's script log, so both the token and the
  client secret are replaced with `<token>` / `<secret>` on their way to stderr
  (`templates/common/infisical-secrets.sh.tftpl:92-99`).

#### What a successful fetch writes

- `~/.infisical/agent.env` is what a successful fetch produces: mode `0600` inside a `0700`
  `~/.infisical` (`templates/common/infisical-secrets.sh.tftpl:56-59`, `:117`, `:270-271`), written by nobody
  else, staged as `~/.infisical/.agent.env.XXXXXX` in that same directory and `mv`'d in, so
  a reader never sees a half-written file - the same write-then-rename discipline
  `~/.grok/notes-setup.sh` uses above.

  Its one reader is `~/.bashrc`, which sources it under
  `set -a` (`templates/workspace/startup.sh.tftpl:74-78`), and that login shell is what every
  terminal, tmux pane and command in the workspace inherits from. The file sits on the
  workspace's own home volume (`templates/common/infisical-secrets.sh.tftpl:111-114`), where every shell
  that workspace runs can read it.

#### Re-emitting the export

- Nothing is copied out of the export line by line: each value is taken apart and re-emitted
  as `export KEY='value'` under quoting with no escape hatch, because the CLI's own dotenv
  writer leaves an embedded single quote raw, which makes its output either unsources or
  runnable (`templates/common/infisical-secrets.sh.tftpl:124-130`, `:242`). That is what makes the
  `.bashrc` source above safe, and it is why the reader and the publish step are one pair:
  sourcing is safe only because of what the writer does, so read the publish step of
  `templates/common/infisical-secrets.sh.tftpl` and
  [operate/secrets.md](operate/secrets.md) before changing either side.
- Every `INFISICAL_` name is filtered out of that file, and that filter is the load-bearing
  line (`templates/common/infisical-secrets.sh.tftpl:205`): the vault's own address and
  Universal Auth pair are plausible keys in the very project being exported, and they must
  not be republished as workspace environment through a file, when the agent environment is
  the place Coder renders them per start (`:111-112`).

  The log line that follows reports a key
  *count*, never a value, and counts what the publish loop actually wrote (`:272-276`).
- The `[ -f ... ]` test for that file lives **inside** the appended `.bashrc` line rather
  than around it, because the startup script and the fetch are two `coder_script`s with no
  promised order (`coder_script_order` needs Coder >= v2.39, see
  [The one-argument ceiling](#the-one-argument-ceiling)): a first boot whose startup script
  wins the race still ends up with a working hook, and the leading `grep -qs` keeps a later
  start from appending the block twice (`templates/workspace/startup.sh.tftpl:74-78`).

#### Best-effort, and bounded

- The fetch is best-effort and cannot fail a workspace start. `timeout = 120`
  (`templates/workspace/main.tf:932`) bounds the realistic slow case, a vault container
  still coming up, and every failure path - a refused login, an export that came back empty,
  an `mv` that did not land - prints one line, exits 0, and leaves the boot running on
  whatever `agent.env` the previous start wrote
  (`templates/common/infisical-secrets.sh.tftpl:84-87`, `:92-99`, `:277-279`).

  [operate/secrets.md](operate/secrets.md) states the same bound from the other side.

#### Changing the body

- To change the body, edit `templates/common/infisical-secrets.sh.tftpl` and re-materialise
  it with `bazelisk run //scripts:push-template`. It is not one of the twins:
  `scripts/lib/template-push.sh:274-277` stages the common copy beside each `main.tf` and
  overwrites any same-named file a template dir still carries, and what a running workspace
  holds is Coder's Filestore row for its template version, which the next push replaces too.
  Nothing here is fixed from inside a workspace.

### Editor, terminal, and the metadata tiles

- `display_apps` gives: the **VS Code Desktop** helper (a locally installed VS Code /
  Cursor / Windsurf plus the `coder.coder-remote` extension), port forwarding, and the
  SSH helper.
- A separate in-browser **code-server** editor is Coder's VS Code fork (no local VS
  Code), labelled **VS Code Web** with `order = 5` so it sorts before GitHub reauth (7)
  and Install GitHub App (8) and reads apart from the **VS Code Desktop** helper. It is
  the only app in the bar the agent still proxies.
- A custom **Web Terminal** command-app at `order = 6` takes the terminal slot. Custom
  apps are ordered among themselves; static helper buttons have no `order` or `icon` knob
  in this Coder release and are not reorderable.
- A **GitHub reauth** external app (`order = 7`, `/icon/github.svg`) opens Coder's
  `/external-auth/<id>` page in a slim window on the user's Coder session: connect, or
  **Reauthenticate** when the account is already linked.

  It stays on the main agent so
  a failed clone (or a `devcontainer` subagent that never starts) still leaves the
  button on the workspace page. Device-flow login is not the App install: with the
  injected App (id `github`) that page prints "You must install the GitHub App to
  clone private repositories" as unlinked plaintext, because Coder omits
  `AppInstallURL` on the default provider.
- An **Install GitHub App** external app (`order = 8`, same icon, opens in a tab)
  is the clickable install path for that default App:
  `https://github.com/apps/coder/installations/new`. It is declared only while
  `github_auth_id` is `github`. After installing, grant the private repos the
  workspace clones, then restart so `GH_TOKEN` remints.
- Memory (90 percent) and disk (85 percent, `/home/coder`) usage gauges, six resource
  metadata tiles sampled every 30s - four `coder stat` calls (`cpu --host`,
  `mem --host`, `disk --path /home/coder`, `cpu --host`) and two awk one-liners for swap
  and load average.
- Those four are the whole bar.

  The proxy address reaches the operator as the `litellm`
  item on the `workspace_info` tile below (`value = local.litellm_url`, the
  proxy the `model_front_door` choice picks; the default keeps today's URL),
  a read-out rather than a proxied app, so health-checking the proxy is
  `curl http://host.docker.internal:4000/health/liveliness` on the stack host.
- `coder_metadata.workspace_info` shows the image, the cloned repository (in `workspace`,
  or `none` when the Git repository field is empty), the LiteLLM URL, the default Grok
  model, whether DinD is `on (tcp://dind:2375)` or `off`, and - redacted - which key is
  wired in.

  A misconfigured workspace is therefore visible in the UI without shell
  access. `devcontainer` adds a `devcontainer folder` tile and always reads
  `on (tcp://dind:2375)` for Docker-in-docker.

### The inlined code-server fork

- Neither template installs code-server through the Registry. Each `main.tf` carries an
  inlined fork (`coder_script.code_server` + `coder_app.code_server`) because that
  upstream module hardcodes `/icon/code.svg` and has no icon input. The script body
  lives in a sibling `code-server.sh.tftpl` and is rendered with `templatefile()`
  (workspace: `{ editor_folder, code_server_version }`; devcontainer: that plus
  `settings_b64`). Do not wrap that `templatefile()` in `chomp()`.

#### The pinned release

- Both twins pin the editor release in one `code_server_version` local in their own
  `main.tf`, and the script hands that value to the upstream installer as
  `--version`. Without the flag `https://code-server.dev/install.sh` follows
  `latest`, so a release nobody reviewed would reach every new workspace with no
  commit in this repo - the same reason the Registry module was forked out. The two
  locals carry the same value and `//tests:bats_coder_apps_test` fails a drift.

  To
  bump: read `https://github.com/coder/code-server/releases`, edit both locals,
  `bazelisk test //tests:bats_coder_apps_test`, `bazelisk run //scripts:push-template`,
  then restart the workspaces. The pin is a template value and deliberately stays out
  of `images/dev/tool-versions.env`, where every key has to be an `images/dev/Dockerfile`
  `ARG` and this tool ships in no image at all.

#### The workspace fork: the install guard and the launch

- The `workspace` fork installs code-server **only when the pinned release is
  missing** from `/home/coder/.local/share/code-server`, and starts it with
  `--auth none --port 13337 --app-name "VS Code Web" --ignore-last-opened <folder>`,
  passing no settings payload.

  - The guard tests
  `/home/coder/.local/share/code-server/lib/code-server-<version>/bin/code-server`,
  the directory the installer unpacks, because `bin/code-server` beside it is a
  symlink to whatever release was installed last: a guard on that symlink would keep
  a warm volume running its first release after a bump.

  - A bump therefore re-downloads
  on the next start and leaves the previous release under `lib/`; removing that old
  directory by hand is what reclaims the space.

  - Before that launch it `mkdir -p`s the
  folder and, when the folder is not `/home/coder`, waits up to 60 s for
  `<folder>/.git` so a first-start
  clone and the editor no longer race.

  - That wait loop increments with
  `waited=$((waited + 1))` (one dollar) inside the tftpl: `templatefile()` interpolates
  `${...}` and leaves `$((` alone. `$$((` would expand `$$` to the PID. `coder_agent.dir` stays unset: the agent would
  chdir there before `startup.sh`, and a missing clone folder would fail the agent.

  - The
  editor's settings are a per-start merge: the boot
  (`templates/workspace/startup.sh.tftpl`) writes `~/.local/share/code-server/User/settings.json`
  as a real file from this workspace's render, then layers the per-owner
  `vscode-settings-<owner-id>` seed (`~/.shared/vscode/settings.json`, where an
  operator's API keys live) over it, then re-asserts `workbench.colorTheme` from the
  render last so the seed cannot veto this workspace's own theme.

#### The devcontainer fork, and the app URL

- The `devcontainer` fork has no persistent prefix to reuse - both toggle modes rebuild
  the container that hosts the editor - so it installs the pinned release fresh under
  `/tmp/code-server` on every start, and bakes the settings seed as base64 into `settings_b64` (empty when the
  toggle is off, so the shell skips the merge). The DinD wait lives in
  `templates/devcontainer/dind-bootstrap.sh.tftpl`.
- Both twins' `coder_app` opens on `http://localhost:13337/?folder=<urlencoded>`. The
  `coder_app` resource in `coder/coder` `~> 2.18` has no `folder` argument, so the
  folder rides in the URL, in the Web Terminal's `command`, and as a positional
  argument to the code-server binary with `--ignore-last-opened` (path-based apps
  drop the query string, and without that flag the last restored workspace wins).
- `coder_app` resources are not gated on `start_count`. `coder/preview` warns
  `Unexpanded count argument on block coder_app.*` when they are: that value is
  not expanded at workspace-create preview. Scripts, metadata and the container
  stay gated.
- The `devcontainer` editor cannot set `agent_id` with
  `local.use_dc ? coder_devcontainer.repo[0].subagent_id : coder_agent.main.id`.

  `coder_devcontainer.repo` is also gated on `start_count`, so the stop / template-import
  ephemeral plan has an empty tuple even with the toggle on (the default), and that
  ternary then fails with `Invalid index` / `empty
  tuple`.

  `local.code_server_agent_id` is
  `concat(coder_devcontainer.repo[*].subagent_id, [coder_agent.main.id])[0]`: the
  sub-agent when that resource exists, the parent agent on the stopped page.

  The start-gated `coder_script.code_server` uses the same local.

#### The icon and its 256-byte column

- The custom icon `templates/common/vscode-alt.svg` travels as a
  `data:image/svg+xml;base64` data URL read from `templates/common/`. Coder serves icons
  only from its bundled `/icon/*` set or from a full `https`/`data` URL, and that icon is
  not bundled. `workspace_apps.icon` is `varchar(256)` on Coder v2.39, so the SVG is a
  compact ribbon whose data URL fits that column; a larger file fails `templates push`
  with `pq: value too long for type character varying(256)`. `push-template` rejects
  that locally, before the CLI runs.

### Editor settings seed

- `settings.json.tftpl` is copied once, the first time `~/.shared/vscode/settings.json`
  is missing, onto the per-owner volume `vscode-settings-<owner-id>`, where it stays as
  the overlay below. Startup chowns that volume (and the three `~/.grok` state volumes)
  to the home owner before the write: an empty Docker named volume is `root:root` 755, and the agent runs
  as `coder`.

  A failed write logs a warning instead of running `jq`/`python`
  against a file that was never created.
- code-server's User settings file, `~/.local/share/code-server/User/settings.json`, is
  a real file on this workspace's own home volume. Each start writes it in three passes:

  1. the per-workspace render (which carries `workbench.colorTheme` from the **Editor
     colour theme** field)
  2. every key from that shared overlay on top so an API key entered once stays
  3. the theme re-asserted last so the overlay can never veto this workspace's own theme

  The write is atomic: the render lands in a staged file in the home
  (`.staged-editor-settings.<pid>.tmp`), the overlay is merged into it there, and the
  result is `mv`'d into place.
- A symlink you made yourself at that path is left alone and named on stdout: the stack
  creates no symlink, and it never replaces one.
- A built dev container sees neither the volume nor that overlay, so it is the one place
  the seed is baked rather than layered.
- The code-server module is deliberately given no settings map in plain mode: its merge
  runs on every start and would `mv` over the file the boot just layered, dropping the
  overlay's keys. (`devcontainer` passes the seed to the module only in the mode where
  the merge is wanted, and bakes it as `settings_b64` for the built container.)
- The seed in git carries no API key. Cline and Roo read their key out of `settings.json`
  and have no `env_key` field, so when `LITELLM_API_KEY` is set the startup script injects
  it into the seed once (`jq`, falling back to `python3`) and nowhere else.
- `subdomain = false` everywhere: there is no `CODER_WILDCARD_ACCESS_URL` on this box, so
  the editor is proxied on the path-based access URL.
- The seed also carries a client-load tuning block, in two tiers, so the tier that
  changes how the editor looks can be reverted without the invisible tier:

  - Tier 1, no visible change, cuts browser-side load:
    `workbench.editor.limit.enabled` true, `workbench.editor.limit.value` 20,
    `workbench.editor.limit.excludeDirty` true - each open editor view is a full
    client-side DOM plus layout cost in the browser, so the cap holds open views at
    20 and a dirty editor is never auto-closed.
    `editor.accessibilitySupport` "off" - auto-detection in a browser can enable the
    screen-reader accessibility tree with no screen reader present.
    `editor.unicodeHighlight.ambiguousCharacters` false - stops the per-line
    ambiguous-unicode scan; zero-width-character highlighting stays on.
    `files.watcherExclude` gains `**/bazel-*/**` - the bazel output dirs (bazel-bin,
    bazel-out, bazel-testlogs, bazel-workspace) are symlinks onto a volatile output
    base, and watching them during builds produces thousands of file events (server
    CPU, websocket traffic, client tree redraws).
    `search.exclude` gains `**/node_modules` - restoring the upstream default the
    override had dropped - and `**/bazel-*/**`.
  - Tier 2, visible tradeoffs, committed on its own so an operator can revert just
    these:
    `editor.stickyScroll.enabled` false - the sticky header rows were per-editor
    rendering cost.
    `editor.bracketPairColorization.enabled` false and
    `editor.guides.bracketPairs` false - bracket color and guide rendering cost.
    `git.decorations.enabled` false - the M/A letters in the explorer and their
    update churn; the status bar branch readout is unaffected.
- Client-load review outcome: the seed installs zero extensions (per-workspace
  manual installs from Open VSX are the only source); the terminal and tmux layers
  were reviewed and left as-is on purpose - scrollback 2000, `gpuAcceleration` auto,
  persistent sessions off, the stale-client sweep, the measured tmux seed.

## Terminal and editor defaults

Template-side facts only; the long prose lives in
[docs/grok-build-and-agents.md](grok-build-and-agents.md).

- `terminal.integrated.defaultProfile.linux` is `"tmux"`. The automation profile stays
  `/bin/bash`, so build/tasks commands never wait on tmux. Plain `bash` and **Grok
  Build** stay available as extra profiles.

### The two launcher helpers

- Two helpers serve `~/.grok/bin`, both `chmod +x`: `vscode-terminal-tmux` (the default
  profile) and `grok-build-terminal`. Each start writes an absent one and refreshes one
  still carrying the stack marker; a copy whose marker lines a person deleted is named once
  in the start log and left alone, so a tab that exits 127 afterwards is running their
  file, not a seed that failed. The two profiles in `settings.json` exec exactly those
  paths, so the seed body reads both files back and prints `error:` naming the
  `exit code: 127` a tab gets when one did not land, or landed without its execute bit,
  rather than closing green. The missing-file cause and its remedy are in
  [troubleshooting.md](troubleshooting.md#the-terminal-process-binbash--lc-exec-homegrokbinvscode-terminal-tmux-terminated-with-exit-code-127---the-launcher-was-never-written).
  Both are rows in the reseed list, and as `exec:` rows rather than `file:` rows: the mode
  travels with the payload, because a launcher that lands `644` exits 127 on every tab, and
  `bazelisk run //scripts:refresh-configs -- --container coder-<owner>-<ws>` is what
  re-materializes a stack-owned copy into a running container.
- `vscode-terminal-tmux` keeps `vscode-<folder>-<hash>` as its base session name. It
  re-joins one of that folder's sessions while no client is attached to it, oldest
  first (the closed-tab rejoin: an unattached session is reused even while sibling
  terminals are live); it takes the next numbered sibling, `vscode-<folder>-<hash>-2`,
  `-3`, ... only when every session of the folder already has a client.

  With no
  `tmux` on PATH it falls back to a plain login shell.
  Before it reads who is attached it detaches any client on those sessions that has
  reported no activity for over 6 hours (`EVO_TMUX_STALE_AFTER`, in seconds): a tab
  whose browser side went away can leave its client attached and draining nothing,
  and one such client is enough to keep a free session looking busy forever.

  Because the profile runs inside a session rather than in the tab's own process,
  closing a tab detaches the client and leaves whatever was running alive.
- `grok-build-terminal` keeps its own session, `grok-build-<folder>-<hash>`, keyed off
  the repository root found with `git rev-parse --show-toplevel` (or the terminal's own
  `$PWD` outside a clone) and runs `grok --cwd <that root>` inside it.

  It is the
  always-reattach case on purpose: every tab of the clone watches the one agent run.
  The session is created detached and attached in a second call, so the tab that
  brings the server up never takes a running agent down with it, and it makes the same
  stale-client sweep its sibling does.

  With no `tmux` on PATH, and on any create or
  attach it cannot complete, it hands the tab a plain login shell.
- The seed also pins `terminal.integrated.cwd` and `terminal.integrated.splitCwd` to the
  opened folder, adds a `terminal.integrated.env.linux` block, and carries a
  `commandsToSkipShell` list - all described in the sibling doc.

## Cloning more than one repository

- One repository per workspace is the default, and that is what `repo_url` and the
  **Git repository** field mean: one URL, cloned into one folder.
- That folder is what code-server, the Web Terminal button and the Grok Build session
  open on. Inside a dev container, code-server sees that same folder under its mount
  target, `/workspaces/<repo-name>`.
- Keep it that way unless a workspace genuinely needs two trees open at once.

### The `--additional-repos` escape hatch

`--additional-repos` is the opt-in escape hatch for the service-and-the-library-it-uses
case. It takes a comma-separated list (`"url1,url2"`), one URL per line works too, and
the spaces around each entry are trimmed.

It joins the list into one `additional_repos`
parameter, so `"a , b"` and `"a\nb"` both arrive in the template as `a,b`.

Without the flag the script passes exactly the parameters it used to pass, and the create
form's **Git repositories (additional)** textarea stays empty.

```sh
bazelisk run //scripts:new-workspace -- --additional-repos "https://github.com/foo/lib.git,https://github.com/foo/tool.git" https://github.com/foo/bar.git
```

- The extras are cloned **beside** the primary repository, into sibling folders, by the
  same clone-once rule (a folder that already holds a `.git` is left alone on later
  starts, never pulled on).
- `workspace` keeps the clone tree under `/home/coder/workspace/<repo-name>`;
  `devcontainer` keeps it under `/srv/coder-devcontainers/<workspace-id>/<repo-name>`.
- An extra folder never becomes the folder the tools open on: the editor, the Web
  Terminal button and the tmux helpers all stay on the primary clone.
- A private extra repository still has to be GRANTED to the connected GitHub account, or
  its clone is refused, just like the primary one.
- `--dry-run` prints the list under `also:` before it creates anything, so the decision
  is readable first.

## GitHub credentials for a workspace

GitHub credentials arrive by one path only: opt-in, and HTTPS-only. This is the canonical
page for that path: where the token comes from, the order git consults it in, and the four
commands that read or repair it. The troubleshooting entries link here rather than
repeating it.

### Where the token comes from

- An `ssh://` or `git@` URL reaches nothing here - this stack provisions no SSH keys.
- The path is Coder's external-auth broker. With no `coder.env`, Coder CE injects
  a GitHub App whose id is `github`, and both templates declare that id by
  default.

  A custom OAuth app lives in `coder.env` (beside `docker-compose.yml`);
  `push-template.sh` forwards `CODER_EXTERNAL_AUTH_0_ID` so the templates declare
  the same id. Link that provider to **both** templates.
- Fill every `CODER_EXTERNAL_AUTH_0_*` key or omit them all. A defined-but-empty key
  crash-loops the server, which is why these keys live in `coder.env` and not in `.env`.
- Then connect your GitHub account. On a running workspace, click **GitHub reauth** on
  the agent bar (Coder v2.39's `/external-auth/<id>` page; use **Reauthenticate** if the
  page says you are already authenticated). First-time connect also works from the
  workspace create/update form and from Settings -> Tokens / external auth.

  - Device-flow
  login is not enough for private repos: install Coder's GitHub App with **Install
  GitHub App** on the same bar (or open
  [github.com/apps/coder/installations/new](https://github.com/apps/coder/installations/new)),
  grant those repositories, then restart.

  - An empty
  [github.com/settings/apps](https://github.com/settings/apps) page is not a misconfiguration:
  with `auth_type=client_secret` Coder has no App to install, and Coder's built-in GitHub
  App only earns a page there once it is installed on the account.

  - Until something is
  installed and granted, that page simply has nothing to **Configure**, and the credential
  the provider mints still authenticates - it just cannot write to a private repository.
- Each workspace's agent injects a `GIT_ASKPASS` helper pointing at the `coder` binary it
  stages, alongside the `GH_TOKEN`/`GITHUB_TOKEN` pair in the agent environment. Some
  builds of that binary answer every prompt with `unrecognized subcommand`, so the stack
  depends on the helper below rather than on askpass, and `check` prints a note line when
  that askpass answers nothing.
- Nothing long-lived lives in any file, env or template: the rendered `config.toml`
  names `GH_TOKEN` and nothing else, and the pair stops at the workspace container's edge
  (a dev container built on the sidecar is not handed either key).
- One connection covers every workspace, and `gh auth status` inside a workspace is how
  you check it landed. Ask it with the pair cleared - `env -u GH_TOKEN -u GITHUB_TOKEN gh
  auth status` - because gh reports the env pair in preference to the store.

### The credential ladder, in git's consult order

git never reads `GH_TOKEN` itself: it asks its credential helpers in order and sends the
**first** answer. That order is what decides what github.com sees, and the first slot that
answers wins outright - everything under it exists but a real push never reaches it, which
is the whole difference between a credential that works and a push that works.

#### The five slots, in order

1. The credential helper configured for `https://github.com`. Both template twins seed
   `~/.gitconfig` at startup, for `github.com` and `gist.github.com` alike:

   ```text
   $ git config --get-all credential.https://github.com.helper

   !env -u GH_TOKEN -u GITHUB_TOKEN -u GH_ENTERPRISE_TOKEN -u GITHUB_ENTERPRISE_TOKEN /usr/local/bin/gh auth git-credential
   ```

   The blank first value is git's reset marker: it drops any helper inherited from a
   lower-precedence config file, and git takes the **last** value it finds for that host.

   The startup seed rewrites both keys every start (idempotent), and `github-auth fix`
   installs the same form, leaving a helper that already ignores the pair alone. This
   helper is the slot that wins, and the clearing is the subject of the paragraph below.
2. `GIT_ASKPASS`, when no helper answers. Where the staged binary is alive it mints on
   demand; where it answers `unrecognized subcommand` git gets no answer at all and falls
   through to prompting, which is where `could not read Username` comes from.
3. The `GH_TOKEN`/`GITHUB_TOKEN` pair - reached through the helper, because
   `gh auth git-credential` echoes either name whenever one is set.

   A helper that does not
   clear the pair therefore answers with the injected copy and never asks the store: that
   is the shadow, and it is why a hand-edited helper or a hand-rolled askpass script is the
   wrong instrument (see
   [the push-denied entry](troubleshooting.md#private-repo-clone-or-push-denied-while-a-credential-is-present---the-grant-not-the-format)).
4. The gh auth store (`~/.config/gh`, 0600): the one copy on disk, maintained by
   `gh_token_refresh`. Reachable only past a helper that clears the pair.
5. A live `coder external-auth access-token <id>` mint, on demand. Not a helper: it is
   what `github-auth fix` calls, and what a workspace shell can call, whenever a token has
   to be certainly fresh.

**Why the env pair goes stale.** Coder injects `GH_TOKEN`/`GITHUB_TOKEN` into the agent
environment when the workspace starts.

That is a GitHub App user-to-server token, it
expires about an hour later, and the injected copy is never refreshed for the life of the
workspace: `gh_token_refresh` re-mints on start and every 20 minutes into the gh auth store
and the gitconfig helper, never into the environment, and no process can rewrite another
process's environment anyway.

So for most of a workspace's life the helper echoes a dead
token, github.com answers `remote: Invalid username or token. Password authentication is
not supported for Git operations.`, and the healthy store beside it is never asked.

`gh`
consults the same pair before its own store, so inside that workspace `gh` needs
`env -u GH_TOKEN -u GITHUB_TOKEN gh <args>` for the whole of its life; `git` needs no
prefix once the helper is the env-proof form above, which is what `fix` installs.

**Refresh, and reconnect.** `coder external-auth access-token` is the live path when the
store goes stale: it re-mints on demand and answers with a live token, or with the
re-authentication URL and exit 1; with no connected account the refresh script prints its
one note (pointing at **GitHub reauth**, and at **Install GitHub App** when the injected
App is in use) and exits 0, and mints nothing.

After a reconnect, restart the workspace (or
wait for the next `gh_token_refresh`) so the injected pair and the store match the new
grant.

The refresh script unsets `GH_TOKEN`/`GITHUB_TOKEN` before
`gh auth login --with-token`, because gh refuses stdin while those names are set.

**A token that authenticates still has to be granted.** A credential that was never
GRANTED the repository fails clone and push, and reads prove nothing about write: a private
repository hidden from the credential answers 403 or 404 on both lanes, and a public one
answers a read probe with 200 for any authenticated caller, so a read-only credential
passes a read test while every write to that repo is denied.

`check` therefore asks the
write question directly: one GET of `<repo>.git/info/refs?service=git-receive-pack`, the
endpoint `git push` itself negotiates through.

### The four commands

Every one prints slot names, credential kinds and verdicts, and none of them prints a
token. Repo convention: `bazelisk run //scripts:github-auth -- <subcommand> ...`.

#### Reading the chain, and repairing it

- `bazelisk run //scripts:github-auth -- check [container] [repo-url] [--source=<slot>]` -
  read-only. Inside a workspace or the contributor devcontainer it runs SELF mode with no
  docker and prints `self:` lines for this environment's own chain; on the stack host it
  enumerates the labeled workspace containers, or probes a named container alone.
  `--source=chain|env|gh|mint` names one slot (chain is the default), and flags may go
  before or after the positionals.

  The last line is `push would WORK` or
  `push would FAIL`, keyed to the credential git would really send, and check exits
  non-zero on FAIL.

  The verdicts are PUSH-READY (200 advertising refs), REFUSED-GRANT
  (403, it authenticates and every write is denied), NOT VISIBLE (404, hidden or absent),
  REJECTED (401, the credential itself is refused, as an expired mint is), or no useful
  answer (offline).
- `bazelisk run //scripts:github-auth -- fix [container] [repo-url]` - THE ONE COMMAND,
  and the answer to every `push would FAIL` line. Inside a workspace it repairs that
  workspace; on the host a named container repairs that one workspace, and no container is
  refused there because it names the blast radius. It mints a live token through Coder
  external-auth, writes the gh auth store, points git's `github.com` and `gist.github.com`
  credential helper at that store through a form that clears the env pair first, then
  re-runs the write probe and prints the verdict again, so it proves itself. Idempotent.

  When nothing can be minted AND the store is empty its line begins `HANDOFF` and names the
  three clicks the human owes it.

#### Installing a pasted PAT, and the full usage

- `bazelisk run //scripts:github-auth -- auth <container> [-]` - STACK HOST ONLY (it
  drives `docker exec`). Installs a pasted PAT on stdin into that one workspace, then
  re-installs the env-proof helper that `gh auth setup-git` would otherwise overwrite.
  Legitimate only once `check` has already answered REFUSED-GRANT, NOT VISIBLE or REJECTED:
  the repo rule is that a workspace's credential comes from the External Auth provider, so
  no verdict short of those justifies a pasted token.

  It REPLACES the per-start minted
  credential, the next `gh_token_refresh` rewrites the store while an account is connected,
  and `gh auth logout` or a rebuild clears it - treat it as a stand-in and rotate or remove
  it in GitHub -> Settings -> Applications when the work ends.

  The PAT arrives on stdin only
  (the `-` form, or the hidden prompt): argv is readable through `ps` and keeps the token in
  shell history.
- `bazelisk run //scripts:github-auth -- -h` - full usage: the verdict kinds, both argument
  orders, both modes and the fix contract.

The lines `check` prints are documented with the failures they explain, in
[troubleshooting.md](troubleshooting.md#private-repo-clone-or-push-denied-while-a-credential-is-present---the-grant-not-the-format):
`git would send this credential (source: ...)`, `NO GitHub credential ...`,
`[shadowed: ...]`, `push would WORK` / `push would FAIL`, and the dead-`GIT_ASKPASS` note.

`gh` refusing a healthy store is its own entry there, at
[`gh` answers `Bad credentials`](troubleshooting.md#gh-answers-bad-credentials---the-stale-env-pair-not-the-store),
and a workspace with no `gh` binary at
[`gh: command not found`](troubleshooting.md#gh-command-not-found-inside-a-workspace---the-helper-needs-gh).
