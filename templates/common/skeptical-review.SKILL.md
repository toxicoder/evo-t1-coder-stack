---
name: skeptical-review
description: "Put one diff through a panel of independent reviewers whose job is to break it,
  not to bless it: take the author's claim as unverified, re-run the exact commands the
  producer said proved it, attack the change from three angles dispatched in one turn
  (requirements, proof, adversary), then report every requirement as kept or broken with the
  path and line that decides it. Use when asked to
  review a diff or a pull request skeptically, or to verify that delegated work works. Run
  as /skeptical-review <diff-spec-or-pr> [--focus <risk>]."
when-to-use: "Use before anything merges that someone else wrote, and always after a
  subagent reports its own work as done: a delegated result is a claim, not a fact."
argument-hint: "<diff-spec|pr-number> [--focus <risk>] [--json]"
compatibility: "Requires git and the repository's own gate. Uses Grok Build subagents
  (spawn_subagent) for the skeptic panel and for each skeptic's read-only mappers; adds no
  dependency."
metadata:
  author: "operator"
  short-description: "Independent review that re-runs the producer's own proof"
---

<!-- managed-by: evo-t1-coder-stack -- stack-seeded. To take this copy over, edit it and
     delete the `managed-by: evo-t1-coder-stack` marker line: a marker-free file is
     user-owned. Deleting it is undone -- the workspace boot writes the file again whenever
     it is absent. To hide the slash command, set `disabled = ["skeptical-review"]`
     under `[skills]` in `~/.grok/config.toml`. -->

# Skeptical review

## What this phase is

A panel of reviewers, each independent of the author, each trying to make the diff fail. This
phase is mandatory: nothing merges on the producer's word, and a review written by the person
who wrote the change is not a review.

This is the parent's runbook -- decomposition, dispatch
and the merge stay yours, and the writers you sent out have all landed by review time. A
depth-1 child may spawn `spawn_subagent` for read-only mappers only, and only when it ships
no file of its own.

Budget 12 to 25 of your own calls: the review's value is the commands it
ran, not the prose.

## How to run the blocks

Run every block below with `run_terminal_command` (Grok Build CLI) or `execute` (Coder
Agents chat agent); a command written inline in this body runs nothing on its own.

## Where this file lives

Two consumers, one file: the CLI reads `~/.agents/skills/<name>/SKILL.md`, and a copy under
`<repo_root>/.grok/skills/` is CLI-only because the Coder Agents chat agent reads only
`~/.coder/skills/<name>/SKILL.md`. Keep the pair; never ship one home alone.

## What you read, and which models

Read the diff, the tests, and the repo: everything a verdict needs is in the checkout, and
a review that searched the web for how this codebase behaves has not read the codebase.

A research lane is for a fact outside this repository.

Models are the local aliases only --
`agent`, `agent-low`, `agent-medium`, `agent-xhigh`, `agent-swarm`, `agent-explore`,
`agent-review` -- never a cloud id.

## Step 0 -- take the claim, not the conclusion (2 calls)

### Record the claim first

Write down what the change asserts before you read a line of it: the request in one
sentence, each acceptance criterion, and the `done:` command the producer quoted. That list
is what you will falsify; a review with no claim to check drifts into style commentary.

    git rev-parse --abbrev-ref HEAD
    git diff --stat <base>...HEAD

### A pull request

For a pull request, read the issue behind it with
`env -u GH_TOKEN -u GITHUB_TOKEN gh issue view <n> --comments` and quote its acceptance text
back: the report answers to the reporter's words, not the author's summary.

## Step 1 -- read what was actually written (up to 5 calls)

### Read the diff and the tests that cover it

Read the whole diff, then each changed file in context -- a diff hides the caller that no
longer matches the signature. Read the tests that cover it and ask what they would do if
the feature were broken: a test that passes with the change reverted proves nothing.

### Map the blast radius

Map the blast radius with one read-only child dispatched with `subagent_type: "explorer"` so it
rides `agent-explore`, the lane for pure mapping:

- who calls what changed
- which payloads and twins move with it
- which gate covers it

It answers with `path:line` or it did not read the file.

## Step 2 -- re-run the producer's own done commands (mandatory, 3 to 5 calls)

### Run them in your own shell

Run the exact command the producer reported, in your own shell, and compare its summary
line to the one the producer claimed. Do not read the producer's report before you run the
check, or you will read the conclusion into the evidence.

    <the repo's own fast test command>
    <the repo's own lint command>

Take those two from the repository under review -- its `AGENTS.md`, `README`, CI workflow,
Makefile, or build file -- not from the toolchain you happen to work in, and quote the summary
line you got. A run whose summary reports everything cached is a pass over unchanged inputs, so
use that repo's own no-cache flag (`--nocache_test_results` for Bazel) before you accept a
green you did not earn.

A claim you did not run is a claim you did not check. A delegated result is a claim: the
artifact is the file and the command's own output, and a review that trusts the producer's claim
instead of the artifact is not a review.

## Step 3 -- dispatch the skeptic panel (1 call per skeptic, one turn)

### Send the skeptics out together

The review is a wave, not a tail: the three angles go out together in one turn, parallel by
construction, so the phase costs the slowest angle rather than the sum of them. The run is not
done while any of them is still running -- a verdict filed with an angle still in flight is a
partial review reported as a whole one, and a panel is its three answers or it is nothing. The
default panel is three angles, each its own child dispatched with `subagent_type: "reviewer"`
so it rides `agent-review` -- the lane for the independent pass, where a writer wave would ride
`agent-swarm` and a mapper `agent-explore` -- and each owning no file, since a skeptic that
edited the diff cannot judge it:

- **requirements** -- every acceptance check of the change, each reported kept or broken.
- **proof** -- re-runs each producer's exact `done:` commands in its own shell and quotes what
  came back, rather than reading the report that claims they passed.
- **adversary** -- tries to break it: regressions in surrounding flows, empty and error
  states, flag-off paths.

### What each skeptic gets

Each skeptic gets the diff, the tests, and the acceptance list -- never the author's summary --
and one question, and the units of its angle, which it runs through read-only mappers of its
own -- one per unit of that angle - one per acceptance check, per `done:` command, per surface
family - three per angle as the floor, as many more as the tree budget leaves free; a serial
self-pass while the fleet has free streams is a refusal you earn with a sentence -- instead of
grinding the angle serially. It verifies what each
mapper reports and re-runs itself what comes back broken, and returns kept or broken per
criterion with `path:line` and the command that shows it. A delegated result is still a claim:
you re-run what a skeptic reports broken.

### How each angle runs

Each skeptic spawns read-only mappers of its own, named with `subagent_type: "explorer"` -- a
value from the seven seeded definitions, never a role left to the prompt text, because
`[subagents.models]` matches on that value and an unnamed spawn lands a `general-purpose` child
on that key's own pin -- and the skeptic that spawns them ships no file of its own. One per
unit of that angle - one per acceptance check, per `done:` command, per surface family - three
per angle as the floor, as many more as the tree budget leaves free; a serial self-pass while
the fleet has free streams is a refusal you earn with a sentence. An angle whose harness grants
`spawn_subagent` may spawn its unit mappers itself; an angle that does not - this build,
re-measured 2026-12-21 by probe session 01a29a1a-62c8-7890-a4a0-e31c061de033 - gets them from
the parent at depth 1 in the same turn as the panel: one per unit, each named with the angle it
serves. The angle owner verifies every claim a mapper reports.
Decide the panel's width at that point
against the whole tree: sum the in-flight `1 + spawns` over every task and keep that total at or
below the fleet's stream count. Do not remember that count: `fleet:` in the plan carries the
figure the `# fleet-width:` line beside `[subagents]` in the rendered profile holds, whose
per-box part `recipe_parallel` in `scripts/lib/spark_recipe.sh` reads off the recipe and whose
whole `bazelisk run //scripts:subagent-check` derives. Every depth-2 mapper holds one of the
fleet's streams, and the writers have all landed by review time, which is what makes the panel
cheap.

Keep those streams filled across the whole phase, not just at the dispatch: when a skeptic
lands, verify what it ran, record its verdict, and dispatch the next ready task into the slot
it left in that same turn -- the next angle of a panel wider than the wave you sent, or the
mapper an open finding still needs. Keep your own re-runs and the report for the gaps, and
only while every slot is already full; the fix itself is not yours to spend a slot on.

Ask the same checker the writers answered to, rather than remembering how wide the panel was
meant to be: `plan_check.py --ready` names the review tasks whose `needs:` are done and prints
`cost: <n> streams of <fleet>` beside them. The seats those free slots count off is the other
figure, and read it rather than assuming it: `[subagents] max_concurrent` in
`~/.grok/config.toml` is where it usually comes from, but the ceiling is whichever of that and
`[subagents] sampling_limit` binds first, so quote the number `bazelisk run
//scripts:subagent-check` prints as `note: slot ceiling = <n>, read off <key>` and name the key
that line read rather than naming a key yourself. Report the panel's width against both
ceilings --
the seats say how many skeptics this session holds at one instant and the streams say what the
boxes can answer at once -- and a panel that fills one while the other sits half empty is a
width to explain in the run, not a width to quote as saturation. That checker refuses a wave
narrower than the free slots at every level of the `needs:` graph, and it exempts this one by
construction -- a level
made only of `review:` tasks is narrow because each of those tasks needs every producer, so a
three-angle panel against a wide session clears the gate without a `narrow:` line. What the
exemption does not buy is a half crew: the panel still goes out three angles deep in one turn,
with none of them waiting on the next.

### Narrowing to one reviewer

The panel is the default and goes out at the width the session holds, read off
`bazelisk run //scripts:subagent-check` -- the `slot ceiling = <n>` line and its `-> the
width` verdict for the fleet's stream total -- never off a figure this session carries over.
One skeptic over all three angles is a narrower wave, so it owes a written reason, not a
preference: a single-file fix whose angles one head genuinely holds is a reason, and the
streams you free go where they pay, but "cheaper" on its own is not.

## Step 4 -- report kept and broken, each with its proof (1 call)

One block per requirement, in the author's order, each line carrying:

- the verdict
- the `path:line`
- the command with its result

Then the findings that block, ranked by whether they break the requirement or only the
style; only the first kind holds a merge.

Say plainly what you did not check and what you could not reproduce: an honest gap is
review, where a confident blank is how a broken change ships with a green review beside it.

## Step 5 -- hand it back, and do not fix it yourself (1 call)

Return the verdict to the owner of the failing area, never to another writer with a live
edit in the same paths, and never merge your own review. The author fixes and re-runs; you
re-run the failed command on the new state and say whether it moved.

If the review turns up real work across several files, that is `/ez-micro-plan` territory:
the fix goes through a plan and a fleet, with this panel as that plan's review wave.
