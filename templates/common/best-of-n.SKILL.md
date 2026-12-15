---
name: best-of-n
description: "Run the identical task N times in parallel, each run in its own worktree, and
  pick the winner with a real scorer instead of taste: every run gets the same prompt, the
  same eval command scores every result, and the highest-scoring candidate is the one that
  gets merged. Use when asked for the best possible version of a task and a real automatic
  scorer exists -- tests, evals, benchmarks. Run as /best-of-n <task> [--n <count>]."
when-to-use: "Use when a task has many plausible solutions and an automatic check can tell
  the best from the rest: the gains diminish without a scorer, and with no scorer at all
  Step 0 routes the task elsewhere."
argument-hint: "<task> [--n <count>]"
compatibility: "Requires git and the repository's own gate. Uses Grok Build subagents
  (spawn_subagent) for the N parallel runs and the repository's own eval suite as the
  selector; adds no dependency."
metadata:
  author: "operator"
  short-description: "Run the same task N times, score with a real eval, merge the winner"
---

<!-- managed-by: evo-t1-coder-stack -- stack-seeded. To take this copy over, edit it and
     delete the `managed-by: evo-t1-coder-stack` marker line: a marker-free file is
     user-owned. Deleting it is undone -- the workspace boot writes the file again whenever
     it is absent. To hide the slash command, set `disabled = ["best-of-n"]`
     under `[skills]` in `~/.grok/config.toml`. -->

# Best of N

## What this pattern is

One task, N parallel attempts, one winner chosen by a scorer that cannot be argued with.
Every run gets the identical prompt verbatim, every run works in its own worktree, and the
same automatic eval scores every result: tests that pass or fail, an eval harness with a
number, a benchmark against a threshold. The winner is the highest score, not the most
confident prose.

The gains scale with how real the scorer is. A suite that can tell a correct answer from a
plausible one makes N attempts genuinely better than one; a scorer that only measures style
makes N attempts a coin flip with extra steps. The pattern is strongest when automatic
checks exist, and its gains diminish sharply without them.

## The eval is the selector

When a real eval exists, the eval decides: no majority vote among the runs, no model scoring
one run's prose against another's as the primary choice, and no human eyeball override of a
score the suite produced. Model-based comparison is `/council-of-models`' move -- independent
proposals, fresh judges with identities hidden -- and `/team-of-reviewers` is the specialist
pass when the task is one result put through review rather than N of them put through a
contest. The artifact this pattern ships is a score table; a preference is not.

This is the parent's runbook -- the dispatch, the scoring, and the merge stay yours. A
depth-1 child may spawn `spawn_subagent` for read-only mappers only, and only when it ships
no file of its own.

## How to run the blocks

Run every block below with `run_terminal_command` (Grok Build CLI) or `execute` (Coder
Agents chat agent); a command written inline in this body runs nothing on its own.

## Two consumers, one file

The CLI reads `~/.agents/skills/<name>/SKILL.md`, and a copy under `<repo_root>/.grok/skills/`
is CLI-only because the Coder Agents chat agent reads only `~/.coder/skills/<name>/SKILL.md`.
Keep the pair; never ship one home alone.

## Models, lanes, and the call budget

Every run is a writer, and each spawn names a `subagent_type` -- `implementer` in this
fleet's definitions -- because `[subagents.models]` matches on that value alone, and a run
asked for by role name in the prompt text only lands a `general-purpose` child on that key's
own pin. Any wave of two or more independent children rides `agent-swarm`, which spreads the
runs across every Spark box. Models are the local aliases only: `agent`, `agent-low`,
`agent-medium`, `agent-xhigh`, `agent-swarm`, `agent-explore`, `agent-review`. No cloud id.
Budget 10 to 20 of your own calls plus the wave: the phase's value is the score table and the
winning diff, not the narration.

## Step 0 -- confirm a scorer exists before you spend the wave (2 calls)

### Name the scorer

Read the repository the task lives in and find the check that would decide the winner: the
test suite that covers it, an eval harness, a benchmark with a numeric target, a lint or
format gate that fails on the wrong shape. Write the scoring command down before any run is
dispatched -- the same command scores every candidate, or the table means nothing.

    <the repo's own eval, test, or benchmark command>

### No scorer is a finding, not a default

When no automatic scorer exists, do not run N attempts and pick by eye: that is the contest
this skill refuses to hold without a judge. Route the task to `/council-of-models` --
independent proposals scored by fresh judges with identities hidden -- or to
`/team-of-reviewers` when what the task needs is one result put through specialist review,
and say which one you routed to and why.

## Step 1 -- dispatch N identical runs in one turn (1 call per run, one turn)

### The prompt is identical, verbatim

N is a handful of runs -- enough to sample the solution space, not so many that scoring
dominates -- and its ceiling is the width the session allows, which you read rather than
remember: `bazelisk run //scripts:subagent-check` prints the slot ceiling and the fleet's
stream total, and N stays at or below both. Send the whole wave in one turn, each run a
`subagent_type: "implementer"` child, so the phase costs the slowest run rather than the
sum of them. Every run gets the same task prompt byte
for byte -- same acceptance criteria, same definition of done, same scoring command named in
Step 0 -- because the variance between runs must come from the model, not from prompt drift.

### Each run owns its own worktree

Give each run its own git worktree, isolated from the main checkout and from the other runs,
so the N attempts never collide and a losing run cannot contaminate the winner's tree. Do not
let a run read another run's output: the runs are independent samples, and the score table is
where they first meet. Kill a run that has produced nothing by its budget instead of waiting
for it, and record the kill in the score table as a zero rather than dropping the row -- a
missing row is a score you never earned.

## Step 2 -- score every result with the same command (mandatory, 3 to 5 calls)

### Run the eval, once per candidate

Run the scoring command you named in Step 0 against each worktree's result, in the same
environment, and record the number. Quote each run's summary line the way the repo's own gate
prints it. Pick the highest-scoring candidate; when the top scores tie or the margin is
inside the eval's own noise, report the top candidates with their scores and let the owner
choose rather than breaking the tie with taste.

### The table is the artifact

Ship the score table -- run, worktree path, score, summary line -- as the phase's record. It
is what the merge decision reads, and what a later reviewer can re-run.

## Step 3 -- keep the winner, prune the losers (1 to 2 calls)

Remove every losing worktree and prune the registry, so the tree the next wave reads holds
one candidate, not N:

    git worktree remove <losing-worktree-path>
    git worktree prune

The winning worktree stays until its changes land: removing it before the merge destroys the
one result you scored.

## Step 4 -- hand the winner back to the owning flow (1 call)

The merge is not this skill's to perform: the winning run's changes land through the owning
flow's own path -- its gate, its reviewer, its commit -- and you re-run the scoring command on
the merged state to confirm the score survived. A winner that spans two or more files is
`/ez-micro-plan` territory: the merge goes through a plan and a fleet, checked by
`/skeptical-review`, whose reviewer re-runs your `done:` command rather than believing it. If
the winning score is below what the scorer accepts as passing, say so plainly and report the
table as a finding: N failed attempts are evidence the task needs a different approach, not a
reason to relax the scorer.