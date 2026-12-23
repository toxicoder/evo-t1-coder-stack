---
title: Keeping a checkout's config current
description: What goes stale after a `git pull`, what `update-configs` refreshes, and what it deliberately will not touch.
tags: [env, config, update-configs, maintenance]
---

# Keeping a checkout's config current

**What's on this page**

- Quick actions: which `update-configs` mode to run, and when
- Which files go stale and why `git pull` cannot fix them
- The two passes of `update-configs`, and the flags that select one
- That env comments always refresh from the twin, even when values stay
- Where the command may run, and where it refuses to
- The long form of the `.env.sample` comments: GitHub external auth, Grok profile mode, public hosts, the Spark `agent` group
- The keys that fill the turbo and bench tiers, and the pairing that opts the compaction hop onto the fast box
- That the vault rewrites the managed keys before a bring-up interpolates them, and
  nothing else in the file

**What this enables**

- Bringing an old checkout back to a runnable state with one command
- Telling a ported env key apart from a value you set yourself and must keep

Two kinds of file go stale in this repo, and because neither of them is
checked in, `git pull` cannot fix either one for you. `update-configs` is the
one command that refreshes both, and it is written to be safe to run when you
are not looking closely at the diff.

These four sections are also the long form of the `.env.sample` comments that
point here: GitHub external auth, Grok profile mode, public hosts, and the
Spark `agent` model group. Where a topic page already owns a subject, this page
points at it instead of restating it.

## Quick actions

| Task | Command | When |
|---|---|---|
| Plan the env pass, write nothing | `bazelisk run //scripts:update-configs -- env --dry-run` | after every pull, before the real run |
| Refresh the env files from their twins | `bazelisk run //scripts:update-configs -- env` | after every pull |
| Refresh them where no TTY can prompt | `bazelisk run //scripts:update-configs -- env --non-interactive` | scripts and CI |
| Plan the workspace pass | `bazelisk run //scripts:update-configs -- workspace --dry-run` | before any reseed |
| Run both passes | `bazelisk run //scripts:update-configs -- all` | the full refresh |

The five commands in one block:

```sh
bazelisk run //scripts:update-configs -- env --dry-run
bazelisk run //scripts:update-configs -- env
bazelisk run //scripts:update-configs -- env --non-interactive
bazelisk run //scripts:update-configs -- workspace --dry-run
bazelisk run //scripts:update-configs -- all
```

Run it after you pull, not before: a pull is what changes the templates these
tools copy from. `bazelisk run` feeds the real checkout (`BUILD_WORKSPACE_DIRECTORY`),
not the runfiles copy, so the env pass rewrites the live `.env` beside
`docker-compose.yml`.

## What goes stale

**The env files.** `docker-compose.yml` builds its variable references in two steps:

- `${VAR}` inside `expose` expands during the shell phase, so compose never sees those
  variables and a changed value needs a rebuild
- an unset variable collapses to `127.0.0.1:57620:57620/tcp`, which fails to bind

So the host ports and addresses live in a key=value env file - `.env` for the stable
stack, `dev-stack.env` for the dev one - and each has a checked-in twin beside
it that carries the keys and explains them in the comment lines above.

A pull that renames, adds or retires a key silently changes what the stack runs on.

**The workspace config.** `~/.grok/AGENTS.md`, `~/.tmux.conf` and the `~/.coder`
and `~/.agents` seeds are materialised inside each workspace when it first boots
and are never revisited after that.

`~/.grok/config.toml` and the code-server `~/.local/share/code-server/User/settings.json`
are the two rendered files: each is that workspace's own, written from the template on every
start, so a temporary hand-edit there survives until that workspace restarts and reaches no
other workspace, while a re-push plus a restart re-renders it from the latest template.

The shared overlay `~/.shared/vscode/settings.json` is a rendered file too, but
the boot writes it only while absent, so the API keys an operator put there
survive every restart.

A re-pushed template only reaches workspaces
that have been **start**ed or **restart**ed since the push - **stop** and
**start** is what re-runs the provisioning script and therefore re-runs
`before_config`.

## The two passes

### The env pass

`env` reconciles one env file with its twin. It:

- keeps every value you have set
- fills a key the twin adds with the twin's default (or a reusable value already
  set in a sibling live file - `.env` filling `dev-stack.env`)
- moves a key the twin no longer declares into a commented trailer at the end of the
  file - parked, with its value and its explanation still readable, rather than deleted

Comment lines always come from the twin, even when every value stays as you
set it, so a pull that only rewrote an explanation still lands in `.env`. The
rewrite lands in a staging file and replaces the live file only at the end,
with mode `600` kept.

On a TTY the pass then walks every key that is new this pull or still a placeholder
(`change-me...`, `NOTSET`, `YOUR_LAN_IP`).

- An empty value whose example default is also empty is the intended value (LAN-only
  `STACK_PUBLIC_HOSTS`, a parked MCP flag) and is not asked again.
- Enter keeps a sibling's value or the example default.

A missing live file is created from the twin only after a `Y/n` confirm.
`--non-interactive` (and `--dry-run`) list those keys and write no answers. A
`summary:` line closes the pass.

### The other writer of the env files

One other writer touches the env files, and it is not this tool.

With `INFISICAL_ENABLED` on, `bazelisk run //scripts:dev-stack -- up`,
`bazelisk run //scripts:prod-stack -- up` and `bazelisk run //scripts:update-stack` each
pull the env file from the vault immediately before compose interpolates it, through
`infisical_pull` in `scripts/lib/infisical.sh`.

That pass **does** overwrite values you set, and only the twelve it manages: the keys
listed in `infisical/managed-secrets.txt`, which are the stack's service credentials.
Every other key in the file - the ports, the hosts, the naming parts, the URLs, the
feature flags - keeps what you set.

A managed key the vault does not hold, or holds empty, is left alone too, with one
`warning:` naming the key instead of a blanked line, and a failed export leaves the
file untouched so the bring-up runs on the credentials it already has.

With the flag off - the shipped default - that branch never runs and the file keeps
every value it has, and `bazelisk run //scripts:update-stack -- --dry-run` plans the
fetch and writes nothing.

[operate/secrets.md](operate/secrets.md) owns the vault, its inventory and its verbs.

### The workspace pass

`workspace` re-materialises the stack-owned config inside the targets you name.

#### The reseed set

The reseed set is the home-relative targets the templates seed.
`seed_seed_targets` in `scripts/lib/config_seed.sh` is the record, and
`bazelisk run //scripts:refresh-configs -- --dry-run --json` prints the set a run would
touch, target by target, without writing anything. This page deliberately does not copy the
list: it is long enough to rot the day a row is added. Among what it holds:

- `~/.tmux.conf`, `~/.grok/AGENTS.md`, `~/.coder/AGENTS.md`,
  `~/.agents/INSTRUCTIONS.md`, the two `grok-build-delegation/SKILL.md` copies
- the six `ez-learn`, `ez-skillify` and `ez-create-skill` `SKILL.md` copies
  (two homes each)
- the sixteen `ez-bazel-first`, `ez-strong-types`, `ez-trunk-based-repo` and
  `ez-micro-plan` copies (four `SKILL.md` and four python helpers, two homes each)
- the ten `builder-verifier`, `parallel-lanes`, `best-of-n`, `council-of-models` and
  `team-of-reviewers` `SKILL.md` copies (two homes each, from
  `templates/common/<stem>.SKILL.md`, the family laid by
  `templates/common/stack-patterns.sh.tftpl`)
- `~/.shared/vscode/settings.json` and code-server's per-workspace `User/settings.json`
- the four `~/.grok/workflows/*.js` modules, `~/.grok/notes-setup.sh`, and the two
  `~/.grok/bin` terminal launchers (as `exec:` rows, so they keep their execute bit)

The same rule applies as in `refresh-configs`: a file is replaced only while it
still carries its stack marker:

- the `managed-by: evo-t1-coder-stack` comment
- the `"__evoT1Stack": true` JSON key (settings files) or the `__evoT1Stack = true` TOML
  key (`~/.grok/config.toml`)

So a config you hand-edit in a terminal is your
file and this tool will not move it. `--force` overrides that, per run, and says
so.

#### The seeded skill commands

The six skill copies are the stack's three skill commands, each seeded at
`~/.coder/skills/<name>/SKILL.md` and twin-copied to its `~/.agents` twin:

- `/ez-learn`, which turns a session into durable memory (this stack's copy of the
  upstream `/flush`, `/dream`, `/remember` and `/memory` - the CLI's own commands, not
  skills: flush the conversation into a session log, dream those logs into organized
  memory, save one note, browse or manage the store. Three of the four are gated on a
  memory store that is off by default, so they stay hidden until one is configured)
- `/ez-skillify`, which captures the session that just worked
- `/ez-create-skill`, which scaffolds one from a description

The sixteen other skill copies are four more commands, seeded the same way into
the same two homes:

- `/ez-bazel-first`, `/ez-strong-types` and `/ez-trunk-based-repo`, which convert
  whatever repository the workspace is sitting in
- `/ez-micro-plan`, which cuts one change into micro tasks for a fleet of subagents
  and checks the cut before wave 1

Eight of those sixteen are the python helpers three of them run, under a `scripts/`
subdirectory of the same skill directory; a reseed recreates that directory when
a workspace lost it.

#### Taking a seeded copy over

To take a seeded copy over, edit it and
delete the `managed-by: evo-t1-coder-stack` marker line: a marker-free file is
user-owned, and the seeder leaves it alone unless you pass `--force`.

A deletion is undone - the workspace boot writes the file again whenever it is absent, and
`refresh-configs` re-seeds an absent target, so the next boot restores the stack's
copy.

To hide one of the slash commands, set `disabled = ["ez-learn"]` (or
`ez-skillify`, `ez-create-skill`, `ez-bazel-first`, `ez-strong-types`,
`ez-trunk-based-repo`, or `ez-micro-plan`) under `[skills]` in
`~/.grok/config.toml`.

An edited copy which keeps its marker is still rewritten
back to its `templates/common/ez-<name>.SKILL.md` (or, for the five pattern
skills, its `templates/common/<stem>.SKILL.md`) by this tool.

The pass also retires the two
`skills/learn/SKILL.md` paths this skill occupied before the rename, and only while
each still carries the stack marker, so a leftover copy cannot keep offering a `/learn` the
stack no longer maintains, and a file someone took over stays.

### The all pass

`all` runs `env` and then `workspace`.

## Flags

| Flag | Effect |
|---|---|
| `--dry-run` | print the plan, write nothing |
| `-i`, `--interactive` | stop and ask about every key that still needs a value (the default on a TTY) |
| `--non-interactive` | never prompt; list what would be asked |
| `--force` | reseed workspace files that carry none of the three markers |
| `--from <dir>` | read the payloads from that checkout instead of this one |
| `--home <dir>` | treat that host directory as a workspace `HOME` |
| `--container <name>` | address one container by name |

### Flag position

Every flag goes **after** the subcommand, so `update-configs --dry-run env` is a
usage error and prints the usage rather than guessing.

### A bare target is a container

A target named without a flag is a container, the same reading `refresh-configs`
gives a bare word, so these two lines address the same container:

```sh
bazelisk run //scripts:update-configs -- workspace coder-demo-main
bazelisk run //scripts:update-configs -- workspace --container coder-demo-main
```

Anything that carries a prefix other than `c:` (container) or `h:` (host
directory) is reported as unrecognized and counted in the closing summary's
skipped tally. A target never leaves the pass unheard.

### Prompting on a TTY

On a TTY the env pass asks by default (`-i`/`--interactive` is then a no-op;
`--non-interactive` turns it off).

For every key that is new this pull or still
`change-me...`/`NOTSET`/`YOUR_LAN_IP` it prints the explanation the twin carries
above that key and prompts for a value:

- Enter keeps a reusable value already set in a sibling env file, or the example default.
- A key whose name carries `KEY`, `SECRET`, `TOKEN` or `PASSWORD` is echoed nowhere -
  the report says `set` or `empty` and the prompt does not echo what you type - so a
  screenful of this output is safe to paste into an issue.

With no terminal to prompt through the pass warns and leaves those keys alone, which is
why `--dry-run` / `--non-interactive` is the shape that belongs in a script or CI.

## Where to run it

`workspace` addresses docker, so run it from a **host** shell. A terminal inside a
workspace is not a host shell: the `docker` CLI there is only installed so you can
drive that workspace's own DinD sidecar, so `docker ps` answers empty and an empty
`docker ps` means "wrong vantage", not "stack down".

The pass now prints which
daemon it addressed and tells you to use a host shell, or to name the target:

```sh
bazelisk run //scripts:update-configs -- workspace --home ~/scratch/home
bazelisk run //scripts:update-configs -- workspace --container coder-demo-main
```

`--home` takes a host directory shaped like a workspace `HOME`, which is also how
you try a change on a scratch tree before pointing a live stack at it. See
[troubleshooting.md](troubleshooting.md) for the docker-vantage rules.

## What it will not do

- It never prints an env value that looks like a credential.
- It never drops a key your env file still sets; retired keys are commented out
  in place.
- It does not touch `~/.grok/config.toml`. That file is rendered *inside* the
  workspace, and it is a per-workspace file on that workspace's own home volume:

  - the model list, the session-affinity key, the `[ui]` theme and the `[ui]`
    approval mode belong to one workspace, so a copy pushed from the host would
    stamp this checkout's defaults over what that workspace's own create-form
    answers rendered - the approval mode is one of those answers
    (`grok_permission_mode`, default `always-approve`)
  - A **start/restart** re-renders it from this checkout, which is the only way a
    per-workspace value gets in, and the pass says so after it reseeds.

- `~/.shared/vscode/settings.json` is the one rendered target it does reseed, and
  it re-*renders* rather than copies: `${litellm_url}` and the `$${...}`
  dollar-brace unfoldings are rewritten, and that workspace's own `cline.apiKey`
  and `roo.openaiApiKey` are carried forward.

### The other two seeders

Inside a running container the same targets are `refresh-configs`'s job too: same reseed set, same marker rule, `--json` for a machine-readable
answer, and `--litellm-url <url>` for a stack environment that publishes
LiteLLM on a port other than 4000 (the reseeded `settings.json` then still
names that stack's own model transport).

A third tool covers the same set on a host home rather than a container:
`bazelisk run //scripts:seed-dev-env -- --home <dir>` materialises it into a laptop or
CI home, and it takes the fan-out knobs from the environment while it renders the config:

- `GROK_SUBAGENTS_LANE` names the lane the writers ride
- `GROK_SUBAGENT_MAX_CONCURRENT` the width
- `GROK_SUBAGENT_MAX_DEPTH` the nesting depth (the `grok_subagent_max_depth` template
  variable)
- `GROK_EXPLORE_LANE`, `GROK_PLAN_LANE` and `GROK_REVIEW_LANE` the aliases the
  reader, the planner and the skeptic ride
- `GROK_THEME` (default `grokbuild`) the `[ui]` theme name
- `GROK_PERMISSION_MODE` (default `always-approve`) the `[ui]` approval mode - the
  same choice the create form makes with `grok_permission_mode`, over the same accepted
  set (`default`, `ask`, `auto`, `always-approve`)

#### The width, the fleet ceiling, and the depth

`GROK_SUBAGENT_MAX_CONCURRENT` defaults to the
literal 24 that `grok_subagent_max_concurrent` ships (its own `default` in
`templates/workspace/coder.tf`) and the template renders into
`[subagents] max_concurrent`, on every lane rather than one number per lane.
The fleet that number is priced against is read here rather than remembered:
`recipe_parallel` in `scripts/lib/spark_recipe.sh` answers the `PARALLEL` one box
serves, off the `keys="PARALLEL=<n> ...` line `scripts/spark-configure.sh` writes,
and `bazelisk run //scripts:subagent-check` multiplies that by the deployments the
swarm alias places a fan-out over and prints the product with its verdict.

A pinned lane only ever keeps one box's streams busy, so an
operator who pins everything sets `GROK_SUBAGENT_MAX_CONCURRENT` by hand.

`GROK_SWARM_WIDTH` is the fleet's own ceiling, and here it feeds only the
`# fleet-width:` line the seeder renders beside `max_concurrent` - the same line
the templates render from `grok_swarm_width`, so the two agree because that
variable and `grok_subagent_max_concurrent` each ship their own `default` of 24 in
`templates/workspace/coder.tf`, not because the seeder falls back to the fleet.

Dropping
`GROK_SWARM_WIDTH` alone now moves that ceiling line and leaves the home at the
width it shipped, so set `GROK_SUBAGENT_MAX_CONCURRENT` with it. Worked as an
example, with numbers that belong to the example alone: a home left 24 wide over a
fleet narrowed to 10 streams sends spawns past what the boxes hold, and the box
refuses those with `NoRoom`. Which two numbers your profile and your fleet actually
carry is the question `bazelisk run //scripts:subagent-check` reads and answers.

The depth default is 2, which
lets a child spawn read-only mappers of its own, and the seeder holds the value to 1..3,
with 1 putting nesting back off (`scripts/seed-dev-env.sh:187-197`).

#### A value the seeder cannot use

A value the seeder cannot use is refused with
a `note:` line naming the key, and the derived default goes in, so a typo lands as output
you read rather than as an unusable key in the rendered `~/.grok/config.toml`. It cannot
use:

- a lane that is not a bare model id
- a width that is not a count or sits past 64
- a depth that is not a count or sits past 3
- an approval mode outside `default` / `ask` / `auto` / `always-approve`

[grok-build-and-agents.md](grok-build-and-agents.md) covers the profile
volume and what seeds on first boot.

## GitHub external auth and coder.env

`.env.sample` deliberately carries no GitHub credential of any kind, so the env
pass has nothing to reconcile here: the twin declares no `CODER_EXTERNAL_AUTH_0_*`
key and `update-configs` will never add one. Those keys belong in `coder.env`
beside `docker-compose.yml` (gitignored), which is not a file this tool touches.

### An empty key is still a configured provider

**A defined-but-empty key crash-loops the server.** Any `CODER_EXTERNAL_AUTH_0_*`
counts as a configured provider even when its value is empty, and an empty key
makes `coder server` exit at boot with `external auth provider "" doesn't have a
valid id` - which the compose restart policy turns into a crash loop.

Do not set
only `CODER_EXTERNAL_AUTH_0_APP_INSTALL_URL` either: it suppresses the injected
App like any other key in the set.

A custom GitHub App belongs in `coder.env`
fully filled, including
`APP_INSTALL_URL=https://github.com/apps/<slug>/installations/new`.

### The usual case: no coder.env

**Leave `coder.env` absent for the usual case.** Coder CE injects its own GitHub
App (provider id `github`, device flow) and both templates declare that id by
default, so `bazelisk run //scripts:push-template` works with no extra file.
Workspace owners connect GitHub under Settings -> Tokens / external auth.

### A custom GitHub OAuth app

**Create `coder.env` only for a *custom* GitHub OAuth app**, and fill EVERY key -
`ID` names the provider and `TYPE` says what kind it is. Restart coder to apply
the file.

```dotenv
CODER_EXTERNAL_AUTH_0_ID=primary-github
CODER_EXTERNAL_AUTH_0_TYPE=github
CODER_EXTERNAL_AUTH_0_CLIENT_ID=<GitHub OAuth App client id>
CODER_EXTERNAL_AUTH_0_CLIENT_SECRET=<GitHub OAuth App client secret>
CODER_EXTERNAL_AUTH_0_REVOKE_URL=https://github.com/settings/connections/applications/<client id>
#CODER_EXTERNAL_AUTH_0_REGEX=github\.com
```

- `CODER_EXTERNAL_AUTH_0_REGEX` is only for telling providers or hosts apart;
  omitted, it matches every `github.com` remote.
- `push-template.sh` reads `CODER_EXTERNAL_AUTH_0_ID` from `coder.env` and
  forwards it as `--var github_auth_id=` so the templates declare the same id.
  Changing the id orphans existing GitHub account links.
- Then connect your GitHub account in Coder (Settings -> Tokens / external auth)
  and link the same provider to **both** workspace templates (Templates -> edit
  -> External Auth).
- The callback URL on the GitHub side is
  `<CODER_ACCESS_URL>/external-auth/<id>/callback` - `github` for the injected
  App, `primary-github` for the sample app above.

### Installing the Coder GitHub App

**Device-flow login is not the App install.** Private repos need the Coder GitHub
App installed from
[github.com/apps/coder/installations/new](https://github.com/apps/coder/installations/new)
(the workspace "Install GitHub App" button), then a restart so `GH_TOKEN` remints.

The grant must include the repos you clone, or a connected credential authenticates
and is still 403.

### The token in the agent environment

**How the token reaches a workspace.** It arrives as `GH_TOKEN` and `GITHUB_TOKEN`
in the agent environment, and that pair is a snapshot: Coder mints it when the
workspace starts and never refreshes it, so it expires about an hour later while
the workspace keeps running.

The template's `gh_token_refresh` coder_script
re-mints on start and every 20 minutes (`0 */20 * * * *`) into the **gh auth store**,
which is the copy that stays live. git asks its credential helper, and the
stack's helper reads the store through a form that clears the stale pair first,
so push follows the store and not the frozen environment.

Check it with
`bazelisk run //scripts:github-auth -- check <repo-url>` - pass the repository,
because without it the doctor lists credentials and never asks the write
question.

`bazelisk run //scripts:github-auth -- fix <repo-url>` repairs a
workspace that cannot push.

[coder-templates.md](coder-templates.md#github-credentials-for-a-workspace) owns
the template-side detail.

### A PAT installed per workspace

**Never a static PAT in `.env`.** `.env.sample` used to carry a `GITHUB_TOKEN=`
line holding a long-lived fine-grained PAT, which `push-template.sh` forwarded to
both templates as a template variable, into every workspace's environment.

That path is gone: there is no such template variable and no such key in the twin.

A workspace's GitHub credential comes from the External Auth provider alone, so an
owner who connected nothing has no GitHub credential anywhere - and the only way
to add one by hand is per workspace, after `check` has answered `REFUSED-GRANT`,
`NOT VISIBLE` or `REJECTED` (a passing read is not that answer):

```sh
bazelisk run //scripts:github-auth -- auth <container> - < PAT
```

That pipes a PAT straight into that container's `gh` credential store - no `.env`
edit, no template push - and `gh auth logout` inside the container, or a rebuild,
removes it. The repositories a token can reach are whatever that GitHub app
installation was granted.

## Grok profile mode

`GROK_PROFILE_MODE` in the twin is the default for the template variable
`grok_profile_mode`, which the create form also shows per workspace as the **Grok
profile** dropdown.

Read once per push, so changing the default here needs
`bazelisk run //scripts:push-template`. Overriding it for one workspace happens on
that dropdown and needs a rebuild, like `dind`.

- `shared` (the default): every workspace of a user mounts three of that user's
  volumes nested inside `/home/coder` - `grok-notes-<owner-id>` at `~/.grok/notes`,
  `grok-memory-<owner-id>` at `~/.grok/memory`, `grok-sessions-<owner-id>` at
  `~/.grok/sessions` - so the notes, the memory and the sessions are one set of state
  that account's workspaces share, and they survive a rebuild.

  - `config.toml` is not
    part of the share: each workspace renders its own on every start, so this
    workspace's model, theme and extras are its own and no sibling's boot overwrites
    them.

- `private`: no per-owner volume at all. Notes, memory and sessions then live on that
  workspace's own home volume, differ per workspace, and die with the workspace;
  `config.toml` is per workspace either way.
- A workspace moving `shared` -> `private` starts on whatever those three directories
  already hold on its own home volume: nothing is copied and the owner's volumes are
  left alone.

Switching either way is a **rebuild**, not a stop/start, because the nested mount
is decided when the workspace is built.

[grok-build-and-agents.md](grok-build-and-agents.md) covers what the state volumes
hold and what seeds on first boot; the `workspace` pass above never
reseeds `~/.grok/config.toml` for exactly that reason.

## Public hosts and the dashboard

`STACK_PUBLIC_HOSTS` is the one switch, and it has three states:

- Empty keeps everything below LAN-only and every derived `STACK_*_URL` stays empty.
- `auto` composes the ten names from the naming parts - `STACK_DOMAIN_BASE`,
  `STACK_SUBDOMAIN_SUFFIX`,
  `STACK_ENV_LABEL` and the per-service `STACK_*_NAME` prefixes, all documented in
  `.env.sample`.
- A comma-separated list is the hand-pin: those names are used verbatim.

### Rules for the entries

- Entries are DNS names, not URLs: no scheme, no port, no path. The entry with no
  prefix is the dashboard.
- Each service name is **one label** under the zone and carries its prefix with a
  **HYPHEN**: a wildcard certificate covers exactly one label, so the dotted
  two-label form has no certificate at the public edge.
- Under `auto` the parts are the source of truth and `STACK_PUBLIC_HOSTS` is output
  only: bootstrap writes the resolved list back and records the intent in
  `STACK_PUBLIC_HOSTS_MODE=auto`, so a later run re-composes and a list edited by hand
  in `STACK_PUBLIC_HOSTS` is ignored. Bootstrap prints a `note:` naming the key to
  clear when that happens.

### What the names feed

- `bootstrap.sh` derives `STACK_DASHBOARD_URL` / `STACK_CODER_URL` /
  `STACK_KASM_URL` / `STACK_LITELLM_URL` / `STACK_HERMES_URL` / `STACK_GRAFANA_URL` /
  `STACK_INFISICAL_URL` from the prefix on each entry (`coder-` / `kasm-` / `litellm-` /
  `hermes-` / `grafana-` / `infisical-`, dotted form still
  recognised) and upgrades `CODER_ACCESS_URL` to the coder name, so Coder builds
  workspace links on a secure context with a real certificate.
- Compose sets
  `HERMES_WEBAPP_PUBLIC_URL` from `STACK_HERMES_URL` (the Webapp's Host and
  Origin).
- The names also go into `HOMEPAGE_ALLOWED_HOSTS` (compose appends this raw value)
  and into the Coder certificate's subjectAltName.

### The Traefik on the other box

- The Traefik on the other box owns TLS for those names and must forward plain
  HTTP to this box's router container **with the original Host header intact** -
  `STACK_ROUTER_CONF` names the conf that container mounts (`proxy/router.gen.conf`,
  rendered by bootstrap from `proxy/router.conf.template`, or the checked-in
  `proxy/router.conf` while the key is empty), and it picks the service from
  `$http_host` on `STACK_PROXY_HTTP_PORT` (default 8080). A rewritten Host comes back
  as `421`.

  The rendered conf is not a bootstrap-only artifact either:
  `bazelisk run //scripts:update-stack` re-renders `proxy/router.gen.conf` when a pull
  changed a `proxy/` path or when the conf on disk has drifted in structure from what
  `proxy/router.conf.template` renders now - the re-check weighs structure with public
  names aside, so a naming change alone leaves a healthy conf alone - and then
  force-recreates the services those paths feed - `router` for the conf it mounts.
  Compose mounts that conf as ONE read-only file, and the renderer replaces it with
  `mv -f`, so the replaced file is invisible to the running container until it is
  recreated; a plain restart never picks it up.

  - That box needs one file, and the paste-ready version of it - one `loadBalancer`
    at `:8080`, a router per name, Authelia on every name except LiteLLM, and the
    long-lived timeouts - is
    [public-access.md#traefik-configuration](public-access.md#traefik-configuration).

### Applying the rename

Set the parts in `.env`, and in `dev-stack.env` too when a dev stack runs beside
the stable one, then re-run `bazelisk run //scripts:bootstrap` and recreate the
stack you switched.

That one command is the whole rename: it re-renders the router's
vhost table and rewrites the derived URLs, so a hostname is no longer an edit split
across `proxy/router.conf`, `scripts/bootstrap.sh` and `docker-compose.yml`.

The re-render is also on the deploy path. A pull that touched
`proxy/router.conf.template` is applied by `bazelisk run //scripts:update-stack`: it
re-renders the conf compose mounts and recreates `router`. So is a pull that touched
nothing under `proxy/` but left the mounted conf's structure drifted from the template -
the drift re-check re-renders and recreates on its own, weighing structure with public
names aside, which is what heals a conf that went stale before a later pull would have
touched `proxy/` again. A pull that touched
the checked-in `proxy/router.conf` while `STACK_ROUTER_CONF` is empty needs no
re-render, because git already moved those bytes, and `update-stack` still recreates
`router` so the new names reach the running container from the pull instead of waiting
for a bootstrap. The derived URLs are still bootstrap's - `update-stack` does not run
`scripts/bootstrap.sh`.

A `hermes-*` or `hermes.*` entry is part of that list:
bootstrap writes `STACK_HERMES_URL`, and the LAN `:9120` listener stays either
way. Leave the hermes name out and the Homepage card keeps the LAN URL.

[public-access.md](public-access.md) owns the naming rule, the measured
`ERR_SSL_VERSION_OR_CIPHER_MISMATCH` on the dotted form, the request path and the
checks to run on the Traefik box.

## Spark agent model group

### The keys that fill the group

The `agent` model group is three deployments behind one LiteLLM alias, one per
Spark box - all serving qwen4-35b-a3b-nvfp4 - and these are the keys that fill it:

| Key | Default | What it does |
|---|---|---|
| `SPARKn_HOST` | shipped placeholder, does not resolve | where each box is named - once. docker-compose.yml composes every Spark URL from it plus the port below, so a box that gets a new DHCP name or a static IP is edited in this one place and the LiteLLM deployments, the dashboard's per-box cards, and the host list `//scripts:spark-verify` / `//scripts:spark-configure` probe all move together. The shipped placeholders do not resolve on purpose: leave a box you do not run empty and its alias and its card both report down |
| `SPARK_HTTP_PORT` | `8888` | the port every box of the recipe answers on - TensorFold's `/v1` and `/health`, for the `agent` lane and the cards |
| `SPARKn_OPENAI_URL` | kept commented in the twin | the OpenAI-compatible `/v1` endpoint; an override: set it when that box answers somewhere the host plus port cannot express (https behind a reverse proxy, two boxes on one host). A value set there wins outright, and that box's dashboard card does not follow it - name the same host in `SPARKn_HEALTH_URL` too. A workspace pins its session to one healthy `/v1` box; fresh session-id-less traffic fans out by `least-busy`, shortest in-flight queue first |
| `SPARK_n_API_KEY` | placeholder `local-spark` | the bearer token for each endpoint. TensorFold is vLLM-lineage, so treat it like vLLM/SGLang: any non-empty string is accepted unless the server was started with `--api-key`, in which case set the REAL key per box. Empty is not a working value - LiteLLM v1.114.2 fails every request at client construction (`AuthenticationError`, before reaching the box) and `agent` falls back to `coder`. The placeholder `local-spark` is not a secret and is ignored by a keyless backend |
| `SPARKn_HEALTH_URL` | kept commented in the twin | feeds the dashboard's per-box Spark cards - one widget per box, so no card assumes one "usual" box. Compose builds each from `SPARKn_HOST` plus `SPARK_HTTP_PORT`; nothing but the dashboard reads them |
| `AGENT_MODEL_URL` | box 2 - same `SPARK2_HOST`, same `SPARK_HTTP_PORT` | the single `/v1/models` URL the "Agent backend" card uses for both its browser link and its status probe. All three boxes serve the same model id, so point it at any reachable one when you want the card to follow a particular box; the per-box health keys are what tell you which one answered |

### When no Spark host is set

With no `SPARKn_HOST` and no `SPARKn_OPENAI_URL` set, compose takes the host from
`STACK_LAN_HOST`, which is at least a machine this stack owns: `agent` stays
defined but unusable and LiteLLM falls back to `coder`, the Arc alias.

That
fallback is what the "Agent backend" card exists to catch - Grok Build, Cline and
Roo need structured tool calls, which the Arc IPEX-LLM Ollama returns as plain text
for the Qwen2.5-Coder weights.

[litellm-routing.md](litellm-routing.md) owns the alias
table, the picker, the pin, and the measured tool-call limitation (including which
aliases do emit real calls).

### The fast-compaction hop

**The fast-compaction hop has five keys of its own.** On the four lanes
`EVO_T1_FAST_COMPACTION_LANES` names by default - `agent-xhigh-fast`,
`agent-swarm-fast`, `agent-turbo` and `deep-chat` - the proxy callback
`litellm/compaction_router.py` recognises the CLI's conversation-summary call and
re-serves it from somewhere cheaper than the level it arrived at, in one of two tiers:

- the compaction group of the arriving lane's own family for a summary small enough for
  that group's window - `compaction-spark` on the Spark lanes, `compaction-turbo` on the
  two turbo lanes
- the Spark group `agent-low` for one too big for it

A summary needs no extra-high thinking, which is what
the Spark lane charges for it, and it never crosses families by default: each family
answers its own summaries, so a Spark conversation is not summarised on the Arc and a
turbo conversation is not moved off the box it is already on.

The Grok Build CLI has no compaction-model
setting, so nothing in a client config points that call anywhere and the hop can
only live in the proxy - with the flag off, all four lanes behave exactly like the
lanes they are named after.

All five are read in that one module and set in the compose
litellm service, the three that read a blank as unset as `${KEY:-default}` and the
two tier targets as `${KEY-default}` so a blanked target stays blank, which is how
a tier is parked - and, since `_TARGET` ships blank, how the family map is left to
decide. A dotenv line overrides each one.

[litellm-routing.md](litellm-routing.md) owns the mechanism.

#### The five keys

| Key | Default | What it does |
|---|---|---|
| `EVO_T1_FAST_COMPACTION` | on | the kill switch: `0`, `false`, `off` or `no` stop the hop outright, and a value that is none of those nor `1`, `true`, `on`, `yes` leaves it off too, with one warning line naming what was read |
| `EVO_T1_FAST_COMPACTION_LANES` | `agent-xhigh-fast,agent-swarm-fast,agent-turbo,deep-chat` | names the model groups that may hop - name one of them to narrow the hop to that lane alone. The four shipped lanes are the two Spark `*-fast` pair and the two turbo rows; naming a lane is what arms its summary call, and the family map below is what decides where that call goes |
| `EVO_T1_FAST_COMPACTION_TARGET` | empty | the tier a summary under the guard is moved to, and empty - the shipped value - is not "nowhere": it leaves the choice to the family map, so Spark lanes compact on `compaction-spark` and the two turbo lanes on `compaction-turbo`. A set value overrides the whole map and sends every default lane, Spark and turbo alike, to the one group named |
| `EVO_T1_FAST_COMPACTION_INPUT_LIMIT` | `24000` | the guard, and it picks a tier rather than ending the hop: it is the line between the family target and `EVO_T1_FAST_COMPACTION_SPARK_TARGET`, a summary at or under it is answered by the group its own family ships, and one above it is not. The guard is a ceiling the module may lower and never raise: the target group's own `max_input_tokens` in `litellm/config.yaml` caps it, and a value set above that window forks to `_SPARK_TARGET` anyway with one warning line naming both numbers |
| `EVO_T1_FAST_COMPACTION_SPARK_TARGET` | `agent-low` | where a summary above the guard goes instead: a Spark group, so it carries the 262144-token window a full-size summary needs, at thinking baked `low` rather than `xhigh`. Blank it, or name the lane the call arrived on, and an oversized summary stays where it is - the pre-hop behaviour |

The detail the cells cannot carry:

- A lane the map holds no entry for - the Arc and bench groups - has no default
  target and stays where it was sent, which is the pre-hop behaviour for those lanes.
- `compaction-fast`, the Arc's own summariser, is reachable only through a set
  `_TARGET`: it is the old cross-family policy of every summary going to the Arc.
- Naming `compaction-turbo` as that override sends all four default lanes to the
  vLLM box instead of the Spark boxes, and it has to be set beside the guard - see
  [Opting the compaction hop onto the fast box](#opting-the-compaction-hop-onto-the-fast-box).
- A model answers inside the window it declares and Ollama clamps an over-long
  input instead of refusing it, so a summary above the guard estimate is never
  handed over to be quietly truncated.
- The windows the cap works against: `compaction-spark` and `compaction-turbo`
  both declare 262144, and the Arc's `compaction-fast` declares 32768.
- A group that declares no window leaves the guard whole, and the module logs one
  line saying the fork runs on this key alone.

### The guard and the client threshold

**Read the guard beside the client threshold: that pairing picks the tier.** All four
default lanes declare a `context_window` of 262144, and the shipped `[session]` block sets
`auto_compact_threshold_percent` to 70, so a session reaches its auto-compaction at about
183,500 tokens on either family - over the shipped guard either way, so the family target
is not what reads that call and it goes to `EVO_T1_FAST_COMPACTION_SPARK_TARGET` instead.

`agent-low` is what makes that work cheaper
than the lane it arrived on: the 262144-token window stays and the baked thinking goes,
which is the cost the hop exists to stop paying. On a Spark lane that is `xhigh` turned
down on the same boxes the conversation was already on; on a turbo lane it is the summary
leaving the vLLM box for a Spark. That is a routing choice with its own trade, not a
free win - the summary still runs somewhere, at a thinking level turned down.

The family target is what a smaller summary reaches, or what a raised guard lets through:
`compaction-spark` for a Spark lane, `compaction-turbo` for a turbo one.

Neither tier has a timing of its own yet: the hop has not served a summary on a running
stack, so the only numbers attached to this feature are the 107 s to 1915 s and 18-of-36
figures for the Spark lane before it existed, both swept out of the session logs in
[troubleshooting.md](troubleshooting.md).

`bazelisk test //tests:bats_litellm_config_test`
pins the config and the compose passthrough, and `docs/troubleshooting.md` names the one log
line that shows the hop firing.

### Opting the compaction hop onto the fast box

The hop that [The fast-compaction hop](#the-fast-compaction-hop) documents already serves
a turbo lane's summary from `compaction-turbo` and a Spark lane's from `compaction-spark`.
What is left to opt into is the other move: every default lane - the two Spark `*-fast`
pair included - answered on the vLLM box. That is two keys, and they are set together or
not at all:

```sh
EVO_T1_FAST_COMPACTION_TARGET=compaction-turbo
EVO_T1_FAST_COMPACTION_INPUT_LIMIT=98304
```

Nothing else moves. `EVO_T1_FAST_COMPACTION` stays on, `_LANES` still names the four
default lanes, and `_SPARK_TARGET` still catches everything over the guard. What moves is
the family map: naming a group overrides it for every default lane, so the two `*-fast`
lanes leave Spark for this box, and the Arc's `compaction-fast` stops being reachable at
all. The shipped default is empty / `24000`; the two lines above are the opt-in, and the
default stays. Roll back by blanking `_TARGET` and returning the guard to `24000`.

One thing does move, and it is worth knowing before you set it: `compaction-turbo` and
`agent-turbo` are the same vLLM process, and that box admits two concurrent streams by
default (`--max-num-seqs 2` at `scripts/launch-vllm.sh:67` of
`github.com/toxicoder/proxmox-lxc-qwen-rtx5090`). The two lanes that hop here by default
run their conversation on that box already, so what you can get is a summary arriving while
a conversation already occupies `agent-turbo`: the pair is the box's whole default capacity,
and the summary competes for it instead of landing on an idle box, so it comes back slow
rather than cheap. Leave the family map in place, or aim this hop at a Spark group, on a
box you keep busy.

**The pairing exists to protect one rule: whichever group the fork names, the limit has
to leave that group room to answer.**

- The reason is the reason the guard exists at all. Neither LiteLLM nor the backend
  checks a request against the target's window before the call, so an input past it
  comes back answered from a clamped reading rather than raising
  (`litellm/compaction_router.py:292-297`), and a truncated summary is worse than the
  slow one it replaced.
- The module caps the guard at the target group's own declared `max_input_tokens` and
  can only lower it, never raise it (`litellm/compaction_router.py:498-523`,
  `:464-478`). `compaction-turbo` declares 262144, so a limit above that forks to
  `_SPARK_TARGET` with one warning line naming both numbers. That cap catches a
  mistake; the margin below it is the part you choose.
- What to choose: the room a summary reply needs on top of the history it summarises.
  Every figure the stack ships reserves room for that reply inside the window it is clamped
  against - `24000` of the family targets' windows (262144 on both `compaction-spark`
  and `compaction-turbo`), `98304` of the turbo's 262,144 leaves 163,840 under the
  override above, and `24000` of the Arc's 32768 leaves 8768 tokens when `_TARGET` names
  `compaction-fast` - and the effective ceiling is only ever the smaller of the key and
  the declared window. Raise the key and the reserve is what you give up; push it past the
  window and the cap catches you with one warning line, which is why the pairing can be
  safe at a figure a bare fraction-of-window rule would have refused.
- Set `_TARGET` to a group that declares no window and the guard runs whole on this key
  alone, with one log line saying so - the same hazard the Arc tier carries, so name a
  group that declares its window.

## Turbo and bench model groups

Two tiers sit beside Spark: one vLLM box that answers far faster than a Spark box can,
and two llama.cpp boxes that answer with whatever model someone last loaded onto them.
Six aliases sit over them - `agent-turbo`, `deep-chat`, `compaction-turbo`, `bench`,
`bench-1`, `bench-2` - and these are the keys that fill them.

### The keys that fill the tiers

**The turbo box:**

| Key | Default | What it does |
|---|---|---|
| `TURBO_HOST` + `TURBO_PORT` | a real shipped default; port `8000` | name the vLLM box - once. Compose builds the LiteLLM endpoint, the health probe, and the dashboard's turbo card from this pair plus the three keys below, so a box that gets a new DHCP name or a static IP is edited in this one place and everything that reads it moves together. Both carry a real shipped default rather than a placeholder, so there is nothing to blank here; change them only when that box is somewhere else |
| `TURBO_OPENAI_URL` | `http://${TURBO_HOST}:${TURBO_PORT}/v1` | the OpenAI-compatible endpoint LiteLLM sends to; an override, written in the `${VAR:-default}` colon form, so a blanked line means "use the host and the port". A value set there wins outright and the dashboard card does not follow it - name the same box in `TURBO_HEALTH_URL` too. The path matters on this box: `/models` without `/v1` answers 404, so the URL has to carry the `/v1` |
| `TURBO_API_KEY` | `local-turbo` | the bearer token. The box is vLLM-lineage and runs keyless, so any non-empty string is accepted unless it was started with `--api-key`, in which case set the REAL key. Empty is not a working value - LiteLLM v1.114.2 fails every request at client construction (`AuthenticationError`, before the box is reached) and the alias takes its fallback: `agent-turbo` and `deep-chat` to `agent` then `coder`, `compaction-turbo` to `agent-low` then `coder`. The placeholder is not a secret and a keyless backend ignores it |
| `TURBO_URL` | `http://${TURBO_HOST}:${TURBO_PORT}` | the box root the dashboard's turbo card links to. It carries no path: the card appends `/v1/models` to it, so an operator who fronts the box with https sets this key alone |
| `TURBO_HEALTH_URL` | `http://${TURBO_HOST}:${TURBO_PORT}/health` | feeds the dashboard's turbo card; nothing but the card reads it |

**The two bench boxes:**

| Key | Default | What it does |
|---|---|---|
| `EVOX2_1_HOST`, `EVOX2_2_HOST` | - | name the two llama.cpp boxes - once each |
| `EVOX2_PORT` | `8080` | the port both answer on. Compose, the per-box dashboard cards, and `//scripts:bench` all read that trio. Each box loads one model at a time and either one may be down; that is the normal state this tier is built around, not a fault to chase |
| `EVOX2_n_OPENAI_URL` | `http://${EVOX2_n_HOST}:${EVOX2_PORT}/v1` | each box's `/v1` endpoint, in the same `${VAR:-default}` colon form |
| `EVOX2_n_API_KEY` | `local-bench` | each box's bearer token. `llama-server` runs with no api key, so any non-empty string works. Empty fails the way it does on the turbo box: at client construction, before anything reaches the box |
| `EVOX2_URL` | `http://${EVOX2_1_HOST}:${EVOX2_PORT}` | the box root the bench card links to, and it names box 1 alone: the card's widget appends `/v1/models` to it, while box 2's card is health-only and so has no link to retarget |
| `EVOX2_n_HEALTH_URL` | `http://${EVOX2_n_HOST}:${EVOX2_PORT}/health` | feeds the cards and `//scripts:bench` |

`bazelisk run //scripts:bench -- status` probes all three boxes at once, which is the
fastest way to tell a key that is wrong apart from a box that is simply down.

### What each tier answers like

The two tiers differ in one way an operator has to know before selecting an alias, and
it is a property of the backend rather than of this config:

- The turbo box **validates** the served model id. Only the exact
  `/models/Qwen4-35B-A3B-NVFP4` is the id the box serves, so that string is spelled out
  in `litellm/config.yaml` and a rename on the box is a config edit, not a restart. The
  id is the box's own rather than this config's: it is the model the launcher of
  `github.com/toxicoder/proxmox-lxc-qwen-rtx5090` serves, leading `/models/` included.
  Measured 2026-12-06 on the weights that box served then, `Qwen3.8-27B-NVFP4`, that id
  without its `/models/` path and a lower-cased copy of it both answered 404 while the
  served id verbatim answered 200. On those same weights the box emitted a `reasoning`
  field on every answer and took about one stream at a time; the concurrency it runs at
  now is two streams by default (`--max-num-seqs 2` at `scripts/launch-vllm.sh:67`), and
  no throughput figure exists for the checkpoint it serves today.
- Both bench boxes **ignore** the requested model id: `model: "any-name-works"`
  returns 200 from whichever GGUF is loaded, and the reply's `model` field carries the
  real id.

  - That is what makes swapping a model a zero-config event here - change
    `MODEL_FILE`/`CONTEXT` in the box's `llama-server` systemd unit and
    `systemctl restart llama-server` - and it is why no `bench*` alias may name a
    model family: a family-named alias could silently answer with a different model.

Measured on 2026-12-06 from this workspace against each box's own `/v1`: 59.8 tok/s on
turbo, 24.5 on bench box 1, 15.6 on bench box 2 - the two bench boxes at their 131072-token
windows - each emitting real tool calls. The turbo half is a measurement of
`Qwen3.8-27B-NVFP4`, the weights that box served that day; upstream publishes no
throughput for the `Qwen4-35B-A3B-NVFP4` it serves now, so no figure for it exists.

[litellm-routing.md](litellm-routing.md) owns the alias table, the picker, and why the
turbo box never joins a fan-out lane.
