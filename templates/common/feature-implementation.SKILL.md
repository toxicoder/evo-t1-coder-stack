---
name: feature-implementation
description: "Take one feature request from Plan Mode to a verified, PR-ready change with a
  fleet of subagents: map the surface with read-only explorers, hand the split to
  /ez-micro-plan, fan the writers out over the Spark boxes, then close with the mandatory
  wave: a panel of three independent skeptics -- requirements, proof, adversary -- beside
  the testers, all dispatched in one turn, each re-running the producers' own done
  commands before anything merges.
  Use when asked to implement a feature or turn an issue into a pull request. Run as
  /feature-implementation <request-or-issue-number> [--slots N]."
when-to-use: "Use when the request changes the tree rather than answering a question:
  several files, more than one kind of work, a gate that must stay green. Skip a single file."
argument-hint: "<request-or-issue> [--slots N] [--dry-run]"
compatibility: "Requires Grok Build subagents (spawn_subagent), git, and the ez-micro-plan
  skill, which owns the plan format and the dispatcher check."
metadata:
  author: "operator"
  short-description: "Map, plan, fan out, then independently review one feature"
---

<!-- managed-by: evo-t1-coder-stack -- stack-seeded. To take this copy over, edit it and
     delete the `managed-by: evo-t1-coder-stack` marker line: a marker-free file is
     user-owned. Deleting it is undone -- the workspace boot writes the file again whenever
     it is absent. To hide the slash command, set `disabled = ["feature-implementation"]`
     under `[skills]` in `~/.grok/config.toml`. -->

# Feature implementation

## What stays with the parent

The parent's runbook: you decompose, dispatch, merge, and verify, and the children do the
bulk reads and the edits. Decomposition, dispatch, the merge, and every writer stay with
you, so no phase below happens unless you cause it.

A depth-1 child may spawn `spawn_subagent` for read-only mappers only, and only when it ships no file of its own.

Planning is not restated here: the lanes, task blocks, context files, and the dispatcher
check belong to `/ez-micro-plan`.

## How to run the blocks

Run every block below with `run_terminal_command` (Grok Build CLI) or `execute` (Coder
Agents chat agent); a command written inline in this body runs nothing on its own.

## Where this file lives

Two consumers, one file: the CLI reads `~/.agents/skills/<name>/SKILL.md`, and a copy under
`<repo_root>/.grok/skills/` is CLI-only because the Coder Agents chat agent reads only
`~/.coder/skills/<name>/SKILL.md`. Keep the pair; never ship one home alone.

## Models, reading, and the call budget

Models are local aliases only -- `agent`, `agent-low`, `agent-medium`, `agent-xhigh`,
`agent-swarm`, `agent-explore`, `agent-review` -- and no cloud model id belongs in this stack.

The alias is the second half of a spawn, never the first: every `spawn_subagent` call names
`subagent_type`, whose enum is exactly the seven seeded definitions -- `architect`,
`documenter`, `explorer`, `implementer`, `reviewer`, `security-auditor`, `tester` -- because
that value is the key `[subagents.models]` matches on, so a role named only in the prompt
text leaves the child a `general-purpose` one riding that key's own pin. Take the value
from those seven and never from the alias list above: a definition name is never a `model`
value, a model alias is never a `subagent_type` value, and the two parameters are not
interchangeable.

Read the code, the tests, and the diff; a research lane is for a fact outside this repository.

Budget: 20 to 35 of your own calls plus the waves.

## Step 0 -- decide whether the fleet is worth it (2 calls)

A single file or one obvious edit: do it yourself and stop here, after reading your slot count and
saying what the fleet could not take. All three figures are read, never remembered: the slot count is
`[subagents] max_concurrent` in `~/.grok/config.toml`, the per-box stream figure is what
`recipe_parallel` in `scripts/lib/spark_recipe.sh` prints off the recipe the boxes are configured
from, and the fleet total is the `# fleet-width:` line the render writes beside `max_concurrent`,
which `bazelisk run //scripts:subagent-check` echoes.
A two-file change is not that edit: it is one wave, dispatched in a single turn, at the width the
ready set and the profile give it. That width is the ready set the `/ez-micro-plan` checker returns,
capped by the ceiling you just read -- `[subagents] max_concurrent` in `~/.grok/config.toml` -- and it
comes from nowhere else, never from a number this file could name. Two ready tasks return two children
and ten ready tasks return ten over that same ceiling: the two is what one small split works out to, an
illustration of the arithmetic, not a limit on a wave. A wave that comes back narrower than those free
slots is a split too coarse to dispatch: split it again rather than pad it with work nobody asked for.

Otherwise read your real slot count once, and set up the branch, since it exists before the first
edit and children
never cut one (trunk-based, one logical change, `docs/branching.md`):

    grep -A4 '^\[subagents\]' ~/.grok/config.toml
    git rev-parse --abbrev-ref HEAD && git status --short

## Step 1 -- map the surface with read-only explorers (up to 5 of your own calls)

### One mapper per disjoint area

Spawn one `explore` child per disjoint area, naming `subagent_type: "explorer"`, for a
digest -- files that must change, files that must not, the pattern to copy, and the command
that proves it. Pure mapping is `agent-explore`, the low-effort lane; a map wave is the
cheapest thing you can put on it.

### Use the repo's own map verbs

Find the current repository's own map verbs before grepping -- the target, script, or index
that answers who reads a file and what must move with it -- and quote the command you found
and the line it printed. Where the repo has none, index the clone and read that:

    python3 ~/.agents/skills/ez-code-index/scripts/code_index.py --repo .

## Step 2 -- plan the split with /ez-micro-plan (parent only, on `agent`, 4 to 6 calls)

Write the repo-local plan with `/ez-micro-plan`, whose `plan_check.py --ready` refuses a
plan that cannot fill your slots; the plan and its context files stay yours alone. Where a
child drafts it rather than you writing it, that spawn names `subagent_type: "architect"` --
the planner family's key, on the pinned planner lane by design, because a planner re-reads
what it just read and its answer steers every wave after it.

### Pin every seam first

Pin every seam before a child consumes it -- the type, signature, interface, config key,
flag, path.

Where B consumes what A creates and the seam is unpinned, that is two waves, not one.

### Hotspots stay with the parent

Hotspots stay parent-owned:

- BUILD files
- registries
- lockfiles
- fixtures
- migrations
- docs two or more writers must touch

## Step 3 -- fan the implementers out (1 call per child, the whole wave in one turn)

### The lane rule

The lane rule, one number for the whole tree: any wave of two or more independent children rides
`agent-swarm`, the unpinned lane whose children spread over all the Spark boxes instead of queueing
behind one box's streams; only a single child keeps the `agent` pin, and you still launch it in one
turn. One writer per file, every path in exactly one `owns` set. Each writer goes out with
`subagent_type: "implementer"`, the key the writers' pin matches on; a wave that named its
roles only in the prompt text came back `general-purpose` on every child, which rides that
key's own entry in `[subagents.models]`: the pin on `general-purpose` is the one that routes it.

The lane is a width decision, not a preference: a session-pinned lane queues every child
behind that one box's per-box stream figure -- the `PARALLEL` the recipe writes, which
`recipe_parallel` in `scripts/lib/spark_recipe.sh` prints -- so the width that is useful
there is that figure and not `max_concurrent`, and only the unpinned `agent-swarm` lane
places a wave over every box. How often this machine fans out at all, and on which lanes, is
a store question the sanctioned reader answers -- run it and quote its `note: fan-out children:`
line, which reads `<n> of <total> sessions called spawn_subagent; child sessions on lanes:
<alias>=<count>[, ...][, +<k> more (<m> sessions)]; peak <p> of <slots> slots[; sweep widened
with <w> worktree child session[s]]`, counts child sessions rather than children, and
prints only when the store holds fan-out evidence at all, so silence means no run here ever
dispatched. Quote all of it: the mix names at most six aliases and its fold entry carries the
session count the suppressed ones hold, which is what tells you whether the lanes hidden from
the line matter, and the widening tail says the sweep folded in the children the store filed
under their worktrees, so a widened sweep is not read as a store that always held that many.
`peak <p>` is the widest fan-out this machine ever ran -- the largest number of recorded
child sessions live at the same instant anywhere the sweep read, store-wide, not per-parent,
because the store keeps no parent link for a child beyond `session_kind` -- and `<slots>` is
the `[subagents] max_concurrent`
figure `bazelisk run //scripts:subagent-check` prints, so a peak under the slots is capacity
the operator paid for and that run threw away. Never copy an integer out of that line into a
plan, because `<total>` counts only the sessions the sweep could judge at the moment you ask, and
because a peak records what some earlier session managed, which is no ceiling a later wave may
settle for. It measures no wave of yours either: `signals.json` keeps
`toolsUsed` de-duplicated, so a session shows that it spawned and never how many children
went out at once, which is why the width rule below is checked before the wave goes out.
Whatever the lane, the
wave is `min(slots, ready tasks)` wide, and a wave narrower than that is a dispatch
defect unless the checker's own `ready:` / `cost:` figures show the ready set or the
fleet's stream count bound it -- which never means padding the wave with work nobody
asked for.

Fill every seat before wave 1 goes out, and read the width off the checker rather than judging
it by eye: `plan_check.py --ready` prints each wave's task count against the slot count it
resolved. A wave that leaves seats free is a split too coarse, so it goes out only with
the written reason that checker refuses it without -- `narrow: <reason>` on each task or on the
wave, or `narrow waves ok:` at plan level -- and the reason is a fact about the ready set or the
dependency graph, never a preference for fewer, fatter children.

That width is a standing rule, not a first-wave rule: when a child lands, verify it, record
it, and dispatch the next ready task into the slot it left in that same turn, so the fleet
never sits half empty while a ready task waits for a wave you meant to send later. Refill
it from a fresh `plan_check.py --ready` run, never the list you read before wave 1: the
checker recomputes the ready set and the `cost:` figure from the `## Ledger` states each
time you ask, so only the re-run sees what that landing unblocked. Keep your own merges and
hotspot edits for the gaps, and only while every slot is already full.

The empty seat is a miss even when nothing is ready: a slot idle while a `needs:`
dependency is still in flight is the same capacity thrown away, and it is the one a
dependency-ordered plan hits most, so carry a standing reserve written into the plan
before wave 1 -- independent read-only audit tasks, a census of the surfaces the change
ships, a check that every quoted figure still matches what the program prints, a
re-measure of a number some earlier task quoted without measuring. Put one of them in the
freed seat the moment a waiter blocks the next wave; read-only is what keeps the reserve
out of the conflict gate and off the paths a live writer holds.

Read the pins before that wave goes out, which is this step's first action and is done
once per session: `grep -A14 '^\[subagents.models\]' ~/.grok/config.toml`, or
`bazelisk run //scripts:subagent-check`, whose lanes phase reads the writers' alias in
`[subagents.models]` and decides whether it is pin-lifted (the fleet's streams are the
width) or session-pinned, in which case one box's `PARALLEL` is. Record that alias in the
plan's `## Dispatch` note beside the lane you think you are on, because this workspace's
render, not `grok_subagents_lane`'s shipped default, is what places your children.

Where the pins name a session-pinned alias, the width that is useful is that box's
`PARALLEL`, not `max_concurrent`: say so in the run, stop widening past it, and treat
moving the lane as the fix -- the `grok_subagents_lane` create-form parameter, whose
default is the unpinned swarm lane -- never shrinking the wave, and never blaming the
plan's split for a wall the render built. Keep that claim honest about what it is: a
placement fact about the render, separate from the width rule `plan_check.py --ready`
enforces and separate from the tree budget, so a wave can satisfy both of those and still
queue behind one box. When `bazelisk run //scripts:subagent-check` reports the writers
riding a session-pinned lane, a wide wave names the pin-lifted fan-out alias
`agent-swarm` on each child rather than accept the one-box cap, because the pin keeps
every child queued on one box while only the unpinned alias lets the least-busy picker
spread a wave over the fleet.

### The seven parts of a child prompt

Each prompt carries the seven parts and nothing else:

- the role line
- the task id with its one-line summary
- `owns`
- the `reads` paths
- the pinned seams copied verbatim
- the `done` command
- the `report` path
- stop and report on any file outside `owns`

## Step 4 -- the tester and the skeptic panel are mandatory, not a courtesy (1 call per member, the whole wave in one turn)

### Never merge on the producer's report

A delegated result is a claim, not a fact: never merge on the producer's own report, and
never let the producer review its own work. The closing wave is a panel of three independent
skeptics beside the testers, and every member of it goes out in the same turn: one angle at a
time pays three serial waits for one verdict, so the wave costs the slowest check rather than
the sum of them.

The skeptics go out as `subagent_type: "reviewer"` and ride `agent-review`, the skeptic lane
for the independent pass; a tester goes out as `subagent_type: "tester"` and runs
`agent-swarm` when several independent checks are pending and `agent` otherwise.

### What each member gets and re-runs

Each member owns no file -- a skeptic that edited the diff cannot judge it -- and gets the
diff, the tests, and the acceptance list rather than the author's summary, and re-runs the
producer's own `done:` command rather than trusting its report. The panel is three
independent skeptics, one angle each, the three `/skeptical-review` runs:

- **requirements** -- every acceptance check of the change, each reported kept or broken.
- **proof** -- re-runs each producer's own `done:` command rather than reading its report.
- **adversary** -- tries to break it: regressions in surrounding flows, edge states,
  flag-off paths.

Each skeptic runs its angle through read-only mappers of its own -- one per unit of that angle -
one per acceptance check, per `done:` command, per surface family - three per angle as the
floor, as many more as the tree budget leaves free; a serial self-pass while the fleet has free
streams is a refusal you earn with a sentence -- each spawned as `subagent_type: "explorer"` on
`agent-explore`. An angle whose harness grants `spawn_subagent` may spawn its unit mappers
itself; an angle that does not - this build, re-measured 2026-12-21 by probe session
01a29a1a-62c8-7890-a4a0-e31c061de033 - gets them from the parent at depth 1 in the same turn as
the panel: one per unit, each named with the angle it serves. The angle owner verifies every
claim a mapper reports. A change too small for a three-member panel is
Step 0's own edit, not a narrowed panel: once this wave runs it runs with three skeptics, and
decomposition, the merge, and the gate stay yours either way.

### The documentation stage is a stage too

A change that ships documentation sends that documentation out the same way as the code:
`subagent_type: "documenter"` on the writer lane, one writer per doc file, in its own wave,
one wave before the panel - the doc task needs the code writers landed to read the final
diff, and the panel needs the doc task landed to read the prose, so the two never share a
turn - each doc file in exactly one `owns` set disjoint from the code paths the writers held.
The doc task carries its own `done` command - the page builds, and the commands it names run -
and the panel's requirements angle reads the landed prose against the change. A doc file two
or more writers must touch stays a parent hotspot, which is the conflict gate's own answer;
a page that belongs to one change belongs to one `documenter`.

### How wide the panel may go

Decide that width here, against the whole tree: sum the in-flight `1 + spawns` over every task
and keep that total at or below the fleet's stream count -- the `fleet:` line in the plan, which
carries the `# fleet-width:` figure the render writes beside `max_concurrent` and which
`bazelisk run //scripts:subagent-check` echoes; no file here remembers it. That total is a
separate number from `slots`, which is `[subagents] max_concurrent` and caps your own children in
flight. The panel
is where nesting is cheapest -- the writers have all landed by review time, so those streams
are free. Every finding cites `path:line`; an uncited finding is an opinion and does not block
a merge.

### Run the gate in your own shell

Then run the gate in your own shell, so the green you quote is yours. Discover the current
repository's own gate first -- its `AGENTS.md`, `README`, CI workflow, Makefile, or build file
names it -- and run the fast test command and the lint command it declares, pasting both
exactly as that repo states them. A target carried over from another repository is not this
repo's gate:

    <the repo's own fast test command>
    <the repo's own lint command>

## Step 5 -- merge, hotspots, and the derived artifacts (parent only, 3 to 5 calls)

### Integrate and regenerate

You integrate and resolve; children never merge, rebase, or touch a branch. Apply the
hotspot edits you held back, then regenerate the derived artifacts once, after the merge --
codegen, lockfiles, snapshots, and migrations are parent-side steps, never a child task.

### Re-run the gate before the pull request

Re-run the repo's fast gate after the merge, then one uncached pass over its full gate -- the
wider command the repo names beside the fast one, with its CI job as the authority on which
that is -- before the pull request; a tree left broken costs every later child its `done`
check, so fix it before dispatching again.

## Step 6 -- close it out (2 to 4 calls)

Stage by path, commit each unit as it lands, and push once when the change is ready for
review. Then watch the branch's `ci` runs - the rulebook's **Watch the CI after it opens**
bullet is the standing order - fix failures as fix commits on the same branch, and stop short
of the merge, which is the user's act. Every acceptance criterion is answered with a command
you ran and its result, not a line quoted from a child.
Durable facts go to `~/.grok/notes/<host>/<owner>/<repo>/notes.md`
(the `ez-learn` skill), not into the plan. No secret, token, or `.env` value is staged,
committed, or pasted into the pull request.
