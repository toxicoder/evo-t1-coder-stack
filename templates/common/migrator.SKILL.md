---
name: migrator
description: "Land a dependency or API upgrade as one small, reversible change: find where the
  version really lives and cite it by path:line, read the upstream delta from a research lane
  rather than from memory, write the plan and the rollback before touching anything, fan the edits
  out over disjoint file sets, then let an independent skeptic re-run the gate and try the rollback.
  Use when asked to bump, upgrade, or migrate a dependency, or to adapt code to a changed API. Run
  as /migrator <dep>@<version>|<api-change>."
when-to-use: "Use when a pinned tool, library, or API must move to a new version, or when code must
  adapt to a changed upstream contract. Skip it for a defect -- that is /bug-hunt."
argument-hint: "<dep>@<version>|<api-change>"
compatibility: "Requires the repository's own gate; an image pin also needs the image build script
  and a no-cache rebuild. Uses Grok Build subagents (spawn_subagent) for the mapping, writing, and
  review lanes, and the stack's research lanes for the upstream delta; adds no dependency."
metadata:
  author: "operator"
  short-description: "Bump one version, prove it, and rehearse the rollback"
---

<!-- managed-by: evo-t1-coder-stack -- stack-seeded. To take this copy over, edit it and
     delete the `managed-by: evo-t1-coder-stack` marker line: a marker-free file is
     user-owned. Deleting it is undone -- the workspace boot writes the file again whenever
     it is absent. To hide the slash command, set `disabled = ["migrator"]`
     under `[skills]` in `~/.grok/config.toml`. -->

# Migrator

One version moves per run, plus the proof that it moves; the rename you also wanted belongs on
another branch.

This is the parent's runbook -- A depth-1 child may spawn `spawn_subagent`
for read-only mappers only, and only when it ships no file of its own,
so the writer fan-out is still yours.

Each block below runs only when you run it with `run_terminal_command` or `execute`.

Models are the local aliases this run uses -- `agent`, `agent-explore`, `agent-swarm`,
`agent-review` -- and no cloud id.

Budget 20 to 35 of your own calls plus the migrate wave, and never read `.env` or `.env.*`: a key's
shape comes from `.env.example` or the CLI that prints it.

## Phase 1 -- pin: where the version actually lives (read-only, `agent-explore`, 2 to 5 calls)

A version is rarely one number in one file. Send one read-only child per disjoint area,
dispatched with `subagent_type: "explorer"` -- a value from the seven seeded definitions, never a
role left to the prompt text -- on `agent-explore`, the lane for pure mapping, and take back
`path:line` for every place the old string appears:

- manifest
- lockfile
- base image tag
- the test that asserts it
- the doc that quotes it

Naming that value is the difference: the pin is matched on it alone, so a child this skill asks
for by role name alone is a `general-purpose` child on the `general-purpose` key's pin, whatever
lane you meant it to ride.

### Where the pin lives here

Discover this repository's own pin before you edit anything -- `git ls-files | grep -Ei
'versions\.env|tool-versions|Dockerfile|lock|package\.json|Makefile'` -- and the CI step that
re-checks it, then name every place the old number repeats, each with its `path:line`:

- a pin mirrored elsewhere (a `Dockerfile` `ARG` default, a generated manifest) fails a drift test
  rather than warning, so read that test before the bump
- a helper that derives URLs, checksums, or image tags from the same keys strands CI on a rename;
  `git grep -n "<old version>"` over the tracked tree is what finds it

`evo-t1-coder-stack` is one answer to this step, not the answer for every repo: there the pin is
`images/dev/tool-versions.env` mirrored by `ARG` defaults in `images/dev/Dockerfile`, and the image
test at `tests/bats/image.bats:25` is what refuses the drift. Bumping the pin files may be the whole
dependency update: check whether a dev container or CI image `cacheFrom`s or builds from them,
because that decides whether anything else has to move.

## Phase 2 -- the delta, from a lane and not from memory (1 to 3 calls)

Read what upstream actually changed:

- the notes for every version you are skipping
- the deprecations since removed
- the minimum runtime the release demands

Use a research lane -- context7 for an API
surface, resolved to a library id first, or searxng `search` / `fetch_content` for a release note.

A current fact carries its source URL or is labelled unverified; an unverified delta stops a major
bump, and a labelled patch or minor may proceed with that label carried into the report.

## Phase 3 -- plan before you touch anything (mandatory)

A migration is exactly the case Plan Mode exists for. Write the plan ahead of the first edit:

- the files from Phase 1
- the order they move in
- the rollback
- the one command that proves the upgrade

Five files or one wave of writers is `/ez-micro-plan` territory -- `.grok/plans/<slug>/`,
with `plan_check.py --ready` green before wave 1.

Run the proving command on the untouched tree
first, so the baseline is quoted; a red baseline is `/bug-hunt`.

Write the rollback as a command.

## Phase 4 -- migrate: one writer per disjoint file set (`agent-swarm`)

Fan out only after the conflict gate: the exact file set known, one writer per file, no overlapping
globs, no new shared symbols. Any wave of two or more independent writers rides `agent-swarm`,
which spreads it over every Spark box up to the `cost:` figure `plan_check.py --ready` prints --
that figure prices the boxes, not the seats, so the wave itself is `min(slots, ready tasks)`
wide: `ready tasks` is the ready set that same run returns and `slots` is the ceiling capping
it, `[subagents] max_concurrent` in `~/.grok/config.toml`, printed by the stack's
`//scripts:subagent-check` check; only a single writer runs on `agent`, in one turn. Quote both
figures to whoever asks how wide the wave is -- the seat ceiling above, and the fleet width the
same check derives, the `# fleet-width:` line the render writes beside `[subagents]` in the
profile, whose per-box part `recipe_parallel` in `scripts/lib/spark_recipe.sh` reads off the
recipe -- because a wave priced on one of them is priced against the wrong wall: the seats cap how
many children this session holds and the streams cap what the boxes can answer at once. Each
writer gets its owns list, a must-not-touch list, the old and new version strings, a literal done
command.

### What each writer gets, and what stays with you

Hotspots stay with the parent:

- lockfiles
- generated artifacts
- snapshots
- a barrel or registry
- migration order
- the pin pair this repo mirrors, which moves as one unit (in `evo-t1-coder-stack`:
  `tool-versions.env` plus `Dockerfile`)

Bump only; take the call-site changes the new API forces and leave the rest for the next branch.

Then rehearse the rollback before you build on the new pin:

    git diff main...HEAD > /tmp/pin.patch && git apply -R /tmp/pin.patch
    <the proving command>                            # must pass on the old pin too
    git apply /tmp/pin.patch && git status --short   # clean again

## Phase 5 -- skeptic (independent, `agent-review`)

Hand the change to a reviewer that wrote none of it, with the base ref, the plan, and the commands,
and require it to run them in its own shell rather than read your report, and to repeat the rollback
trio itself. It reports each claim kept or broken with `path:line` -- the rule the Delegation
section of `templates/common/GROK_BUILD_AGENTS.md` states: nothing merges on the writer's own word.

## Hard rules

- One upgrade per branch; never bump and refactor in the same change, because a bump that also
  renames cannot be reverted alone and no reviewer can tell which line caused the failure.
- The rollback is rehearsed, not assumed: an untested rollback is a hope with a commit attached.
- Never introduce a new dependency to fix an old one without saying so -- plan, commit body, PR --
  and why the existing toolchain cannot do it.
- A pin that cannot be reproduced from a clean image is a failure: after the bump run this repo's own
  format step, its own lint step, then a no-cache rebuild -- discover both from the nearest
  `BUILD.bazel` (`bazelisk query 'kind(test, //...:all)'`), the `scripts` map in `package.json`, the
  `Makefile`'s target list, or the job steps in `.github/workflows`.
- Pure ASCII in everything you write, the diff, the plan, and the commit message included.

## Done means

Each line is a command someone ran and quoted, not an adjective you asserted. No quoted proving run,
no merge; rollback unexercised, no merge.

    # pin: git diff --stat main...HEAD names only the pin files, whose diff is the only version
    #      change in the tree
    # prove: the one command from Phase 3, its output pasted verbatim into the pull request
    <the repo's own gate command, cache disabled>    # discovered per Hard rules; output quoted
    <the repo's own lint command>                    # same discovery
    # skeptic on agent-review: re-ran both gates and the rollback; every claim kept or broken
    # rollback: the reverse patch ran once, the proving command passed, status is clean
