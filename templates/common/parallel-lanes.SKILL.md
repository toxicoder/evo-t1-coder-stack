---
name: parallel-lanes
description: "Split cleanly divisible work into parallel lanes, one writer per non-overlapping
  folder, each constrained to edit only its own paths and each running in its own worktree where
  possible, then integrate the parts and prove they work together: parallel overlapping edits
  hurt success rates while independent parts benefit strongly, so the lanes are disjoint by
  construction before anything is dispatched. Use when a task breaks into folders or areas that
  can be edited at once without stepping on each other. Run as /parallel-lanes
  <task-or-change> [--lanes <folder,folder>]."
when-to-use: "Use when a change divides into independent areas -- frontend, backend, docs,
  tests -- that can be edited at once; skip it for tightly sequential work, small bugfixes, or
  anything hard to split cleanly, where a single thread wins."
argument-hint: "<task-or-change> [--lanes <folder,folder>]"
compatibility: "Requires git and the repository's own gate. Uses Grok Build subagents
  (spawn_subagent) for the writer lanes; adds no dependency."
metadata:
  author: "operator"
  short-description: "Disjoint folders to parallel writers, then integrate and verify"
---

<!-- managed-by: evo-t1-coder-stack -- stack-seeded. To take this copy over, edit it and
     delete the `managed-by: evo-t1-coder-stack` marker line: a marker-free file is
     user-owned. Deleting it is undone -- the workspace boot writes the file again whenever
     it is absent. To hide the slash command, set `disabled = ["parallel-lanes"]`
     under `[skills]` in `~/.grok/config.toml`. -->

# Parallel lanes

## What this phase is

Cleanly divisible work goes out as parallel lanes, one writer per non-overlapping folder, each
owning a disjoint path set. The win is real but narrow: independent parts benefit strongly from
parallel editing, while parallel overlapping edits hurt success rates, so the lanes must be
disjoint before a single writer is dispatched.

This is the parent's runbook -- the split, the ownership gate, the dispatch, and the merge stay
yours, and every writer you sent out has landed by integration time. A depth-1 child may spawn
`spawn_subagent` for read-only mappers only, and only when it ships no file of its own.

Budget 10 to 20 of your own calls plus the writer wave: the value is the disjoint split and the
integration check, not the prose.

## How to run the blocks

Run every block below with `run_terminal_command` (Grok Build CLI) or `execute` (Coder Agents
chat agent); a command written inline in this body runs nothing on its own.

## Two consumers, one file

The CLI reads `~/.agents/skills/<name>/SKILL.md`, and a copy under `<repo_root>/.grok/skills/`
is CLI-only because the Coder Agents chat agent reads only `~/.coder/skills/<name>/SKILL.md`.
Keep the pair; never ship one home alone.

## Models, and the lane the writers ride

Models are the local aliases only: `agent`, `agent-low`, `agent-medium`, `agent-xhigh`,
`agent-swarm`, `agent-explore`, `agent-review`. No cloud id. A wave of two or more independent
writers rides the fan-out lane `agent-swarm`, which spreads them across every Spark box; a single
writer is the one case that stays on `agent`.

## Step 0 -- check the work splits cleanly, or stay on one thread (1 to 2 calls)

### The gate before the fan-out

Before you dispatch anything, ask whether the work is cleanly divisible. Avoid this phase for
tightly sequential work, small bugfixes, or anything hard to split cleanly: a single thread wins
there, and a lane split forced onto sequential work only adds coordination cost. If the areas
interleave or share more than a file, do the change in one thread and stop.

### When one thread is the right answer

A single-file fix, a small bugfix, a refactor whose steps depend on each other, or a change that
cannot be cut along folder lines all stay on one thread. The lanes are a tool for divisible work,
not a default; fanning out work that is not divisible is how a clean change turns into a merge
conflict.

## Step 1 -- map the lanes before you spawn anything (2 to 4 calls)

### One lane, one disjoint path set

Analyze the task and identify clean folder or ownership boundaries -- `web/`, `api/`, `docs/`,
`tests/`, and the like -- and give every path to exactly one lane. Overlapping globs are a
collision: reslice until the sets are exclusive, and count unprovable overlap as conflict.

### The shared files stay put

Barrel and index re-exports, route and plugin registries, dependency-injection containers, schemas
and migrations, lockfiles, shared config, i18n catalogs, and shared fixtures or snapshots are
hotspots: keep them with you, the parent, or with one designated lane, never with two. A file two
writers both need is serialized and parent-owned.

### The ownership gate is /ez-micro-plan's machinery

When the split needs a plan -- more than a few lanes, dependencies between them, or a review wave
-- hand the dispatch shape to `/ez-micro-plan`, whose checker refuses two live tasks sharing a
path, a dependency cycle, and a wave wider than the fleet. This skill performs the split; that
skill carries the gate that proves it disjoint.

## Step 2 -- dispatch one writer per lane, in one turn (1 call per lane)

### Spawn the lanes together

Spawn one general-purpose subagent per lane, in its own worktree where possible, each dispatched
with `subagent_type: "general-purpose"` and constrained in its prompt:

    Edit only files under <folder>. Do not touch other lanes.

Send the whole wave in one turn, parallel by construction, so the phase costs the slowest lane
rather than the sum of them. Name the `subagent_type` on every spawn: the pin is matched on that
value alone, so a writer asked for by role name in the prompt text alone lands as a
`general-purpose` child on that key's own pin.

### What each writer gets

Each writer gets its owns set, the files NOT to touch, the pinned seams it must match, the pattern
to copy, its definition of done, and its report path -- plus the standing instruction to stop and
report rather than touch a file outside its set.

### Fill the wave to the printed ceiling

Fill the wave to the `slot ceiling = <n>` figure `bazelisk run //scripts:subagent-check` prints,
and spread it over the fleet only as far as the fleet's own stream total reaches, the figure that
same check prints on its width verdict. Do not remember either count: read them off the command,
never off a figure this session carried over, and report a wave that came in short with its width
and the reason rather than shipping it silently as full.

## Step 3 -- hold the width, then integrate (up to 5 calls)

### Monitor while the lanes run

Poll each lane before you build on its answer, and kill a lane that wedges instead of waiting for
it. When a lane lands, verify what it wrote, record its result, and refill the freed slot in that
same turn -- the next ready task, never a copy launched into a failed slot. A delegated result is
a claim: read the artifact the writer actually wrote, not the report that says it finished.

### Integrate the parts

After all lanes finish, run an integration check, or dispatch a short read-only verifier, that the
parts work together: the tree builds, the suites that cover the touched areas pass, and the seams
between lanes line up. A lane split is only done when the whole, assembled change is green -- the
per-lane greens are not the gate.

## Step 4 -- hand it back (1 to 2 calls)

Return the assembled change to the owner of any failing area, never to another writer with a live
edit in the same paths, and never merge your own work. The fix goes back through a lane and a
re-run, and you re-run the failed command on the new state.

A multi-file change ends with the mandatory independent review: `/skeptical-review` runs a panel
that re-runs your `done:` commands rather than believing them. The plan, the dispatch, and the
merge that carried this change are `/ez-micro-plan` territory, and the branch, commit, and push
discipline around it stays the parent's.