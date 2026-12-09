---
name: ez-micro-plan
description: "Divide one piece of multi-file work into micro tasks a fleet of subagents can
  each finish on its own, and drive the fan-out from a written plan: a repo-local plan
  document with lanes, dependency-ordered single-deliverable tasks, layered context files,
  and a dispatcher check that refuses an opening wave which left producers it could have
  shipped behind, or shipped every producer with a fat task holding seats idle, and
  refuses any later wave narrower than the session's subagent slots -- unless the plan
  records why that wave is thin. Use when asked to
  micro-plan work, plan a fan-out or a swarm run, split work for subagents, or maximize
  subagent concurrency. Run as /ez-micro-plan [goal-or-task-list]."
when-to-use: "Use when the change touches roughly five or more files, spans more than one
  kind of work, or needs two or more dispatch waves - and especially when the session runs
  on the unpinned swarm lane, where idle subagent slots are capacity thrown away. Skip it
  for a single file, a rename, a formatting pass, or one obvious edit."
argument-hint: "[goal] [--slots N] [--dry-run]"
compatibility: "Requires Grok Build subagents (spawn_subagent) and python3 for the plan
  check. Reads [subagents] max_concurrent from ~/.grok/config.toml."
metadata:
  author: "operator"
  short-description: "Micro-task plan and fan-out dispatcher for subagent fleets"
---

<!-- managed-by: evo-t1-coder-stack -- stack-seeded. To take this copy over, edit it and
     delete the `managed-by: evo-t1-coder-stack` marker line: a marker-free file is
     user-owned. Deleting it is undone -- the workspace boot writes the file again whenever
     it is absent. To hide the slash command, set `disabled = ["ez-micro-plan"]` under `[skills]`
     in `~/.grok/config.toml`. -->

# Micro-task plan and fan-out

This is the parent's protocol. Children never plan: they receive one micro task, do it,
and report.

The plan exists so a child can start with everything it needs and nothing it does not,
and so the parent can hand a ready task to any free slot without re-deriving anything.

Four rules carry the design:

1. One task is one deliverable one reviewer can check alone, in about 15 tool calls.
2. Every fact a child needs is either in a context file it is told to read or in its
   prompt. Never both, and never a file it was not told about.
3. No slot stays empty while a ready task exists. Concurrency is the point.
4. The plan is a work artifact, not the record: results live in the tree, durable facts
   go to the notes file, and the plan directory stays out of git.

The plan document is separate from Grok Build's own `/plan`: that one is
`~/.grok/sessions/<cwd>/<session-id>/plan.md`, is the Plan Mode preview, and disappears
with the session.

This plan is repo-local at `.grok/plans/<slug>/plan.md`, is written in Act mode, and is
what both the parent and every child read from.

Budget: 15 to 30 of your own tool calls to plan, dispatch, and merge a 20-task change. A
plan that needs 60 calls of authoring was the wrong plan.

## Step 0 -- is this worth a plan (2 calls)

Write the plan when the change touches about five or more files, spans more than one kind
of work (source plus tests plus docs, say), or needs two or more waves. Below that, skip the
plan document, not the fleet: still cut one file per child, name `subagent_type` on each
spawn, and send the wave in one turn, up to the slots you read, because authoring a plan
costs more than it saves while a child does not.
A three-file change is three children, not one parent working at width 1.

### The real slot count

Read your real slot count once, here, and never guess it again -- run the stack's check:

    bazelisk run //scripts:subagent-check

Its `-> the ceiling` phase prints `slot ceiling = <n>`, the cap a spawn actually queues
behind; the same run prints the depth in its `-> the depth` phase (`--json` key
`max_depth`) and the fleet's stream total on its `-> the width` verdict (`--json` key
`fleet_width_derived`), so one command settles every figure a wave is sized on and judges
each of them. The profile caps a session twice, through `[subagents] max_concurrent` and
`[subagents] sampling_limit`, and that run prices the verdict on the smaller --
`sampling_limit` follows `max_concurrent` when unset -- and names the key it read the
figure off, so no key comparison is yours to make. Keep
`grep -A4 '^\[subagents\]' ~/.grok/config.toml` as the named fallback for the one case the
check cannot settle: it reads that file and judges it rather than proving the file landed,
so reach for the raw keys only when the profile itself is the suspect -- a file no stack
marker claims, or a render that seems not to have arrived. The checker reads that same
profile itself, so leave `slots:` out of `## Dispatch`
and the plan inherits the width this session really has. Write `slots:` only to plan
deliberately narrower, and say why: a number copied by hand is the one that goes stale
when the template variable moves. A plan wider than the session is refused outright,
because that wave could never dispatch.

Every wave is then `min(slots, ready tasks)` wide, and that width is a gate rather than
advice. `limit_behavior = "queue"` in that same block holds the overflow instead of
failing it, so nothing at runtime complains and the capacity is simply gone; the only
voice is `plan_check.py`, and its opening rule is two refusals rather than one. Wave 1 is
measured against the plan's own producer count capped by the slots, with the `review:`
panel counted on neither side -- a skeptic waits on every producer, so counting it on
either side would refuse the panel the review phase makes mandatory. The first refusal is
work that waited on nothing and stayed behind: `` wave 1 is <n> tasks wide against <slots>
slots; the fleet idles, so split the coarse tasks further, or say why in `narrow waves
ok:` ``. When the wave took the fleet down to its last stream with seats still free, the
same refusal drops the split and names the waiver instead, because no finer cut can buy a
stream the boxes do not hold. The second is a wave that shipped every producer the plan
holds with seats still empty and a task in it owning more files than a micro task carries:
`` wave 1 is <n> tasks wide against <slots> slots with every producer shipped, and <ids>
own more than the <cap> files a micro task carries; split the fat task one file per child
and the seats fill, or say why in `## Waiver` with the `instrument:` that says the fleet
was already busy `` -- `<cap>` is the checker's `OWNS_SOFT_MAX`, and one file per task is
how the seats fill. A plan whose whole producer
count sits below the slots is not refused once every producer it holds has gone out:
nothing in it can fill the fleet, and refusing it asks a parent to invent a task to look
busy, so its widths only print, on stderr, as `ready: <n> | wave: <w> | slots: <s>` beside
`cost: <n> streams of <fleet>` for the dispatch note to quote. A wave
past the first answers `` wave <n> is <w> tasks wide against <slots> slots; the
fleet idles, so split the coarse tasks further, or say why in `narrow:` ``` -- an error,
not a warning -- and `plan_check.py` computes every figure in it: `<n>` is that wave's
depth in the `needs:` graph plus one, `<w>` is the tasks it dispatches, and `<slots>` is
the count of free seats, taken from the profile as the smaller of `[subagents]
max_concurrent` and `[subagents] sampling_limit`. Every wave still prices itself with
`cost: <n> streams of <fleet>`, printed
with digits. Two waivers reach the same rule and both need a sentence: `narrow: <why>` on
one task's block clears that wave alone, `narrow waves ok: <why>` in `## Dispatch` clears
every wave, and a bare `narrow:` names no reason and clears nothing. Only three things
bound a wave below that width without one -- the fleet's stream count, a ready set
genuinely smaller than `slots`, or a plan whose whole producer count sits below the
slots -- and the check in Step 4 prints all three. Filling slots
never justifies inventing work: a narrow wave over a genuinely small ready set is the
correct wave, and a filler task costs a review as dearly as a task anyone asked for.

### The lane is a config decision

The writer types ship on the unpinned `agent-swarm` lane by default, so a workspace that
passed no `--var` already spreads a fan-out over every Spark box.

If this one instead reports a pinned Spark lane, someone rolled it back with
`--var grok_subagents_lane=agent`, and the fix is to put that lane back rather than to
plan a smaller wave. When `bazelisk run //scripts:subagent-check` reports the writers
riding a session-pinned lane, a wide wave names the pin-lifted fan-out alias
`agent-swarm` on each child rather than accept the one-box cap, because the pin keeps
every child queued on one box while only the unpinned alias lets the least-busy picker
spread a wave over the fleet. `docs/litellm-routing.md` explains the trade.

What that rollback costs a fleet is a store question, and the store holds no answer worth
writing down: the reflection family's session sweeper prints how many sessions here ever
fanned out and which lanes they rode, and its `<total>` counts only the sessions the sweep
could judge at the moment you ask -- it printed three different numbers in this repository
while this paragraph was being written, and a directory it skipped or a session aged out of
the window cannot hold the dispatch rate down. Quote its `note: fan-out children:` line into
the plan when you have it -- it reads `<n> of <total> sessions called spawn_subagent; child
sessions on lanes: <alias>=<count>[, ...][, +<k> more (<m> sessions)]; peak <p> of <slots> slots[;
sweep widened with <w> worktree child session[s]]`, it counts child sessions rather than
children, and it prints only when the store holds fan-out evidence at all, so silence means
no run here ever dispatched. Each optional part is a finding: the mix names at most six
aliases and its fold entry states how many sessions the suppressed ones hold, so a reader
can judge the lanes the line left out; `peak <p>` against `<slots>` is the widest fan-out
this machine ever ran set against its own ceiling, so a peak under the slots is capacity
the operator paid for and that run threw away; and the widening tail states how many
children the sweep gained by folding in the directories its isolated children were filed
under. Never copy an integer out of it, and never let a count you cannot re-print
decide your wave. `bazelisk run //scripts:subagent-check` is the one that answers the lane
question for the session you are in, and it is the one to read before wave 1.

Nor can the store say how wide a wave was: `signals.json` keeps `toolsUsed` already
de-duplicated, so a session shows that it spawned and never how many children went out at
once -- which is why the width rule below lives in this checker and not in a report read
afterwards. What does not move is the mechanism: a pinned lane queues every child behind
that one box's `PARALLEL` -- the figure `recipe_parallel` in `scripts/lib/spark_recipe.sh`
reads off the `keys="PARALLEL=<n> ...` line `scripts/spark-configure.sh` writes, the one
authority for it -- so the useful width stops at that figure less the streams already held,
however high `max_concurrent` sits: a parent that intends to fan out puts the
unpinned lane back and keeps the wave wide, and a deep queue on a pinned lane is that
signal, never a reason to plan a narrower wave.

That knob moves the writer types only: `grok_explore_lane`, `grok_plan_lane` and
`grok_review_lane` route the mappers, the planner and the skeptics, so a wave of readers
or a review pass can be put on its own alias without touching the writers.

`[subagents.models]` is the seam that routes a subagent type to a lane, and the guide
documents it applying whatever the parent's own model is, so the lane is a config
decision. The type it matches on is the `subagent_type` value your spawn passes -- one of
the seven definitions the tool takes: `architect`, `documenter`, `explorer`, `implementer`,
`reviewer`, `security-auditor`, `tester`. A role named only in the prompt text routes
nothing, because that child is a `general-purpose` one riding whatever pin `general-purpose`
holds, which on a session-pinned writer lane is the parent's own queue however wide you
made the wave. Name `subagent_type` on every spawn.

The spawn call's `model` argument names one child's model, and the guide leaves how it
ranks against that pin open, so change the pin when you want the lane itself to move, and
never put a definition name there: it belongs in `subagent_type` alone.

## Step 1 -- map the change surface before you split anything (up to 5 calls)

You cannot scope tasks from a guess. Enumerate what must change and what might:

    git ls-files | grep -Ei '<pattern>' | head -50

Use the repo's own map verbs where it has them -- the build-graph or index command that answers
who reads a file and what moves with it -- and write the exact command you found into
`ctx/L0.md`, so every child quotes the same one. With none, index the clone:

    python3 ~/.agents/skills/ez-code-index/scripts/code_index.py --repo .

When the surface is bigger than five calls, spawn one mapper per disjoint area -- each
`spawn_subagent` naming `subagent_type: "explorer"`, the mapper's own definition -- and have
it answer:

- files that must change
- files that must not
- the pattern to copy
- the command that proves it.

Its answer becomes a lane brief in Step 3, not a blob in your context.

## Step 2 -- write the plan (parent only)

### Plan directory layout

Create `.grok/plans/<slug>/plan.md` with `ctx/` and `results/` beside it. The layout is
fixed because the check parses it:

    .grok/plans/<slug>/
      plan.md              the parent's document; children never read it
      ctx/L0.md            the contract: every child reads this one file
      ctx/L1-<lane>.md     one brief per lane; that lane's children read it
      ctx/L2-T<nn>.md      a task brief, only when L0 plus L1 cannot start the task
      results/T<nn>.md     written by the child, read by the parent

### The plan skeleton

Skeleton (keep the headings; the check keys on them). Every `done:` is the current repository's
own command for that file -- discover it from the repo's gate and quote it verbatim; never carry
a build target in from another repository:

    # Micro-plan: <slug>
    <!-- ez-micro-plan v1 -->

    ## Goal
    <one sentence on the change and the state it leaves the tree in>
    - A1: <acceptance criterion> -- check: `<command>`
    - A2: <acceptance criterion> -- check: `<command>`

    ## Dispatch
    - lane: agent-swarm
    - writers lane: agent-swarm
    - cap source: [subagents] max_concurrent -- slots: left out on purpose, so the
      plan inherits the width the session's config gives rather than a copied number
    - fleet: <the stream count the # fleet-width: line beside [subagents] gives>
    - review: T08, T09, T10
    - narrow waves ok:
    - parent keeps: BUILD.bazel, docs/index.ts, package-lock.json
    - between waves: run the lane's own test target; keep the tree buildable

    ## Lanes
    | lane | owns | role | brief | notes |
    |---|---|---|---|---|
    | src-core | scripts/lib/search.sh | implementer | ctx/L1-src-core.md | |
    | tests | tests/bats/search.bats | tester | ctx/L1-tests.md | |
    | map | - | reviewer | ctx/L1-map.md | a spawner; its mappers ride explorer |

    ## Tasks
    ### T01 -- add the lane resolver to scripts/lib/search.sh
    - lane: src-core
    - role: implementer
    - owns: scripts/lib/search.sh
    - reads: L0, L1-src-core
    - needs: none
    - calls: 12
    - done: `<the repo gate command that covers scripts/lib/search.sh>`
    - report: results/T01.md

    ### T02 -- map the search surface with three read-only mappers
    - lane: map
    - role: reviewer
    - owns: -
    - spawns: 3
    - reads: L0, L1-map
    - needs: none
    - calls: 6
    - done: ctx/L1-map.md names every file the src-core lane owns
    - report: results/T02.md

    ## Ledger
    | task | state | wave | slot | result | verified |
    |---|---|---|---|---|---|
    | T01 | ready | - | - | - | no |
    | T02 | ready | - | - | - | no |

    ## Not doing
    - <what a reviewer might expect and will not find>

### Task block keys

Every task block carries all nine lines, exactly those keys, and may add a tenth, the
optional `spawns:`, naming how many read-only mappers that child fans out itself.

A task that spawns owns `-`: a spawner ships nothing and pays a stream for each child, so
the checker refuses a spawner that also lists files. A no-file task under one of the four
writer keys is reported for the same reason, and of the seven definitions only `tester`,
`reviewer`, `security-auditor`, and `documenter` name `spawn_subagent` in their tools, so
a no-file spawner rides one of the two read-only ones, `reviewer` or `security-auditor`,
and its mappers ride `explorer` either way.

- `role` is the value that spawn's `subagent_type` carries, and that value -- not the role
  you name in the child's prompt -- is the key `[subagents.models]` matches on, so it is
  what decides the lane the child rides. Take it from the seven definitions the tool takes
  (`implementer`, `tester`, `documenter` for the writers, `explorer` for a mapper,
  `architect` for a planner, `reviewer` or `security-auditor` for a skeptic); the checker
  also accepts the three built-ins it has always taken (`general-purpose`, `explore`,
  `plan`). A spawn that names no `subagent_type` is a `general-purpose` spawn, so a block
  that stops at that name leaves the child on `general-purpose`'s own pin, which is the
  parent's lane.
- `owns` is a comma list or `-` for a read-only task.
- `reads` names context files (`L0`, `L1-<lane>`, `L2-T<nn>`) and nothing else; the repo
  files a task edits are in `owns`, and any file it reads to copy a pattern is named in
  `reads` with a line range (`src/lib/spark.sh:40-75`).
- `needs` is `none` or a comma list of task ids that must be done first.
- `done` is one command or one inspectable artifact.
- `report` is that task's own result path.

### The review panel and the fleet ceiling

#### The review panel

In `## Dispatch`, `review:` names the review panel: a comma list of skeptics
(`review: T08, T09, T10`) dispatched together in one turn once every producer has
landed. It is not optional for a change that ships files: where any task block's `owns`
is anything but `-`, the checker refuses a plan that names no panel, because the
mandatory independent review is the phase a plan must not be able to forget and no flag
on the checker's command line turns it back on. A plan whose tasks all read is the one
shape that may leave the key out, and takes a warning for it. Which three angles you
name is your choice; that there are three is not -- the checker refuses a `review:`
naming fewer than three distinct skeptics, since a plan with a single skeptic has not
planned a review, it has asked the producer's own question again. Give each of the three
its own attack angle:

- requirements (every acceptance check kept or broken)
- proof (re-runs the producers' own `done:` commands)
- adversary (regressions, edge states, flag-off paths).

Each of the three owns no file, needs every task that owns one, and is spawned naming its
skeptic `subagent_type` -- `reviewer` or `security-auditor` -- because the pin that puts a
skeptic on the review lane is matched on that value alone. Each review task is one angle,
and it carries `spawns:` for the mappers that angle runs -- one per unit of the angle -- so
the checker prices the panel's own tree against the fleet with every other `1 + spawns`.

The check enforces the same contract on each id once you write the key: every reviewer
owns nothing and needs every task that owns a file. The key's absence is a finding of its
own, and its severity follows what the plan ships -- an error over a plan with any
file-owning task, a warning only over one where every task reads.

#### Recording the lane the render gave you

`writers lane:` is a third optional `## Dispatch` key, and it records a fact rather than
setting one: the alias `[subagents.models]` actually pins the writer roles to. Read it
once per session with `grep -A14 '^\[subagents.models\]' ~/.grok/config.toml`, or run
`bazelisk run //scripts:subagent-check` for the verdict, and write down what it says. The
stack's shipped default is the unpinned `agent-swarm`, but a workspace rendered with the
rollback pins every writer to the parent's own session lane, and there one box's
`PARALLEL` is your useful width however high `slots` sits. The key is where the run
reports that render, and where a lane you intended stops being the lane you got -- and
it is no longer only a report: the checker reads those pins out of the same profile it
takes the slot count from, and holds the plan to them. A value that contradicts the pins
is an error -- with the writer roles it compared named for `<roles>` --
`Dispatch declares writers lane: <X> but this session pins <roles> to <Y>`. Leaving the
key out of a plan that has writer tasks is a warning beginning
`Dispatch names no writers lane:`, and that warning names the parameter to turn: `--var
grok_subagents_lane`. So write the key: an absent `slots:` is inherited in silence,
because a width is something the check fills from `[subagents]`, while this key is the
plan's own statement of the render it was written under, and the skeleton ships it filled
for exactly that reason.

Two shapes answer nothing, and both are correct: a profile whose `[subagents.models]`
block pins no writer role -- the laptop seed, and every plan written before this key
existed -- and a plan whose tasks all read, which has no writers lane to record. A writer
role that block never names is not asked about either: it rides the parent's own model,
and no value in the plan can agree or argue with it. Fill the key from what those pins
say, never from the lane you meant to pass, and read the value off the profile rather than
from memory. Where the writer roles split over more than one alias no value you write can
be right: the error names every role and alias it compared, so move the pin with `--var
grok_subagents_lane` rather than editing the plan to match.

#### Waiving a narrow wave

`narrow waves ok:` is the other optional `## Dispatch` key, and it is a sentence, not a
switch: `narrow waves ok: the tests lane is one file, so its level is one task deep`. It
clears the width rule for every wave in the plan, so write the real reason a wave is thin
and leave the key out when you do not have one -- a wave you narrowed to avoid splitting a
coarse task is the wave the rule is for. One wave's reason belongs on that wave: `narrow:
<why>` on its task block clears that wave alone. The skeleton above ships the Dispatch key
with no value, and a bare `narrow:` or an empty value names no reason and waives nothing:
the waiver is the sentence, not the key. A later wave narrower than the session's slots is
refused without one, and wave 1 is refused without one in both of its shapes -- work that
waited on nothing and stayed behind, or a wave that shipped every producer with a task in
it holding more files than a micro task carries -- because a fleet that idles on a
dispatch is the split's fault, and a reason you already wrote should not have to be
written twice. The one narrow wave that stands without a waiver is a plan that shipped
every producer it holds while its whole producer count sat below the seats: nothing in it
can fill the fleet, so the checker prints that width instead of refusing it.

The fat wave answers to a stricter form, because it is the one under-fan the plan alone
proves and the author of the fat task is the author of the sentence excusing it. A named
`## Waiver` section is the only thing it hears, and it carries two keys read the way
`## Dispatch` reads `slots:` and `fleet:`:

    ## Waiver

    - narrow waves ok: the change is one generated client, and its four files move together
    - instrument: cost-line

`instrument:` names the measurement that says the fleet was already busy, and the only
names that answer are ones a command prints: `cost-line` for the `cost: <n> streams of
<fleet>` line `--ready` prints, `ready-line` for the `ready: | wave: | slots:` line beside
it, `subagent-check` for the ceiling `bazelisk run //scripts:subagent-check` prints, and
`subagents-table` for the `[subagents]` block of the rendered profile. A reason without an
instrument, an instrument outside that list, or the same two lines dropped into a
paragraph or a `### Waiver` block under `## Tasks` all read as no waiver at all: the
waiver is a key in a named section, and a reviewer has to be able to re-run the figure it
leans on. A fat task's own `narrow:` line cannot excuse its own tail either -- the child
that took the empty seats is not the one that writes the note saying that was fine -- so
put the reason on the section, or on a task in that wave that is not fat.

#### The fleet ceiling

`fleet:` in the same block is the tree's model-stream ceiling, which `slots:` does not
cover. Write the fleet total the render gave this session: the `# fleet-width:` line it
puts beside `[subagents]` in `~/.grok/config.toml`, or the same figure
`bazelisk run //scripts:subagent-check` derives from it. That total is the per-box stream
figure times the boxes the writers' alias places -- the per-box figure is the one
`recipe_parallel` in `scripts/lib/spark_recipe.sh` reads, and no prose restates it here.
Leave the key out and the check bills the tree against its own default, which is the
fallback for a plan written where no render answered, not a number to copy.

## Step 3 -- layer the context, and keep it thin

Each layer answers one question, has a size cap, and is written by exactly one party.

| layer | answers | written by | read by | cap |
|---|---|---|---|---|
| prompt | this task, now | parent | one child | 40 lines |
| `ctx/L0.md` | what is being built, and the rules | parent | every child | 80 lines |
| `ctx/L1-<lane>.md` | this lane's file map and the pattern to copy | parent, grown from child reports | that lane's children | 40 lines |
| `ctx/L2-T<nn>.md` | the one fact only this task needs | parent, just in time | one child | 20 lines |
| `results/T<nn>.md` | what happened, what was found | child | parent | 12 lines |

### What L0 carries

L0 is the shared cache and it is frozen before wave 1:

- goal in three lines
- the vocabulary table
- every seam a task invents that another task consumes (a signature, a config key, a
  flag name, a token, a path) written verbatim
- the paths a child must not touch
- the commands that prove the goal
- the one way to drive this repository's test runner, written in the form that counts
  failures: capture the run to a file once, then count with the matcher that runner
  actually prints. Bats prints `not ok ` at the start of a failing line, so the failure
  count is `grep -cE '^not ok '`. A matcher you invented yourself matches nothing and
  prints a clean tally for a red suite, which is the worst output a fleet can produce:
  every child reads green and the parent merges red.
- the one way to take a verdict off a gate that runs in the background: the gate's own exit
  code, captured before any follow-on command and re-raised as the run's own status. A run
  reports the status of the command it ends with, so one ending in `tail` or `grep` --
  `bazelisk test ... > log 2>&1; tail log` -- exits 0 on a red suite and its completion
  notice says the gate passed, and a capture ending in `echo` reports 0 just as surely.
  Close the command on the code it captured, `... > log 2>&1; rc=$?; echo "GATE_EXIT=$rc" >>
  log; exit "$rc"`, then read the log, never the notice.
- where a child's scratch may go, and the rule that a `>` redirect never aims at a path
  the child has not just looked at. A symlink or a tracked file on the receiving end is
  truncated in place before the child learns it aimed wrong, and the budget the child
  spends restoring it is budget that never reached its own deliverable.
- the git rule for a child in a checkout a fleet shares: it runs no git mutation, and a
  restore is never the recovery step for its own edit. An uncommitted edit wiped by a
  `git checkout --` is gone, and a gate that ran while the file was unpatched prints a
  confident verdict about bytes nobody wrote. Recovery is a copy of the edit under the
  scratch directory, re-applied and hashed on both sides of the long run.

Anything two children both need belongs here; anything one child needs belongs in L2 or
its prompt.

A change to L0 after dispatch is a re-dispatch event, not an edit: children already
running read the old copy.

### L1 grows between waves

Write L1 per lane from the Step 1 answers, and grow it between waves.

When two children independently rediscover the same fact, that fact goes into L1 before
the next wave is dispatched, so no third child pays for it again.

That promotion is the whole caching mechanism: children never write shared files, and the
parent is the only writer.

### L2 keeps L0 at 80 lines

L2 exists so L0 stays 80 lines. If you find L0 growing past the cap, move the detail down.

### The seven prompt parts

The prompt carries seven parts and nothing else:

- the role line
- the task id plus its one line summary
- `owns`
- the `reads` paths
- the pinned seams the task touches (copied from L0, not re-summarized)
- `done`
- the `report` path

Add the two standing instructions:

- stop and report instead of touching a file outside `owns`
- do not read `plan.md`, the Ledger, or another task's result

### The fixed report fields

Child report, fixed fields, so you can read six lines instead of a transcript:

    task: T07
    state: done | blocked | failed
    wrote: <paths actually written>
    checked: `<command>` -> pass | fail (<one line of tail>)
    found: <one-line fact worth promoting, or none>
    needs: <file outside owns, or contract change, or none>
    next: <the one thing the parent should do>

## Step 4 -- size every task, then prove the plan dispatches

### Size every task

A task is micro when all of these hold. Split it when any of them fail:

- one deliverable, and one report line for it;
- three or fewer files in `owns`, from one directory family;
- 15 tool calls or fewer, counting the reads a child needs to get oriented;
- it starts from at most three context files;
- one `done` command a reviewer can run;
- no other ready task shares a path with it;
- it never waits on a live task, only on finished ones.

Two structural habits do most of the work:

- A test file is its own task next to its source task, never folded into it: that is one
  free slot and one clean review.
- A fact several children would each go and look up gets a `map` lane of `explorer` tasks
  that land in wave 0 and write lane briefs, so the writers start warm.

### Hotspots stay with you

- registries
- barrel and index re-exports
- BUILD files
- lockfiles
- shared fixtures and seeds
- schemas and migrations
- i18n catalogs
- docs indexes

List them under `parent keeps:` and schedule them yourself between waves.

### Run the check before you dispatch

Run the check before you dispatch, and fix what it names:

    python3 ~/.agents/skills/ez-micro-plan/scripts/plan_check.py \
      .grok/plans/<slug>/plan.md --ready

Inside a checkout that carries `templates/common/ez-micro-plan.plan_check.py`, run THAT
copy, because the one under `~/.agents/skills` is whatever the workspace booted with and
a rule landed after that boot is invisible to the gate deciding your wave -- every run
opens stderr with `note: checker <path> (<n> lines)`, and names the checkout's copy when
it is not the file that answered.

It errors on:

- a task missing a key
- two task blocks that share an id, which would make the Ledger row ambiguous and let one
  task's `done` answer for its twin
- two ready tasks sharing a path
- a dependency cycle or unknown id
- a Ledger row whose state the checker does not know -- the six it accepts are `ready`,
  `running`, `done`, `failed`, `blocked`, `skipped`, and a row that says otherwise is
  treated as unstarted while the run reads as healthy
- a lane or context file that does not exist
- a `writers lane:` that contradicts the session's `[subagents.models]` pins:
  `Dispatch declares writers lane: <X> but this session pins <roles> to <Y>`. Leaving
  the key out of a plan with writer tasks is warned, not refused, with
  `Dispatch names no writers lane:` -- it is an optional key, and a missing one is a gap
  in the record, not a wave that could never dispatch
- a task with no `done` check
- a `calls` budget over 25
- a `spawns` that is not a number or that ships a file of its own
- a spawner whose children do not fit `fleet`
- an opening wave that leaves `slots` seats empty because one child's fan-out will not fit
  the streams still free: `wave 1 costs <n> streams against a fleet of <fleet>; a spawner
  pays for its children, so narrow the fan-out`. The same ceiling holds over the tree once
  anything runs -- the wave plus what the Ledger holds `running` may not pass `fleet:`. An
  opening wave of one-stream children that only spends the fleet is not refused: that wave
  is cut off at the last stream the fleet holds and `cost:` reads `<fleet> streams of
  <fleet>`, which is the boxes used up rather than a split left coarse
- a reviewer that owns a file or skips a producer
- a `review:` that names fewer than the three panel angles, which is the review phase
  shrinking to one opinion instead of three
- a plan that ships files and names no `review:` panel at all: the mandatory independent
  review is not a key a plan may forget
- a task that names one of the four writer keys and owns no file, warned rather than
  refused as `T<nn> is <role> but owns no file; the writer roles ride grok_subagents_lane,
  so a read pays a writer's placement`: that child takes a writer's seat and a writer's
  placement to do a read, so a mapper belongs on `explorer` and a planner on `architect`
- producers that waited on nothing and stayed behind, at the head of the run or anywhere in
  the `needs:` graph: wave 1 is measured against the plan's own producer count capped by
  the slots, with the `review:` panel counted on neither side, and answers `wave 1 is <n>
  tasks wide against <m> slots; the fleet idles, so split the coarse tasks further, or say
  why in narrow waves ok:`; a later wave `wave <n> is <w> tasks wide against <slots> slots;
  the fleet idles, so split the coarse tasks further, or say why in narrow:` -- the width
  rule binds every wave, so an idle fleet is refused
  rather than noted, and the plan answers with a finer split or with the wave's reason
- a first wave that shipped every producer the plan holds into fewer seats than the session
  has while a task in it owned more files than a micro task carries: `wave 1 is <n> tasks
  wide against <m> slots with every producer shipped, and <ids> own more than the <cap>
  files a micro task carries; split the fat task one file per child and the seats fill, or
  say why in `## Waiver` with the `instrument:` that says the fleet was already busy --
  there the small plan is not the defect and the fat task in
  it is, and one file per task is how the seats fill
- a plan that still holds open work with nothing ready and nothing running, warned rather
  than refused because a `failed` producer is a legitimate Ledger row -- but a stranded
  tail means the review panel never goes out, and it reads as `0 errors, 0 warnings`
  unless the checker says so

The width rule stays silent where the narrowness is correct rather than sloppy, and the
checker keeps six such exits: a level at or past the deepest one that holds real work,
since only skeptics wait behind it and its width is the plan's size; a level holding fewer
than two dispatchable producers, which is a chain rather than a split, and the `review:`
panel alone, which is narrow by construction because its task needs every producer; a
level where every task is already thin -- one file, a micro call budget, no children of its
own -- so no split is left that could put another child on the fleet; a level whose wave
fills every seat nobody is already holding, where only the free slots count, since blaming a
level for the seats its own earlier dispatch is standing on is not the split's fault; a wave
that took the fleet down to its last stream with slots still free where every child in it
already costs a single stream, which is the fleet being used and not a split left coarse --
note the condition: a wave that holds a spawner is still the plan's to fix, because
splitting that spawner into two thinner tasks puts more children on the same streams; and
any wave whose reason the plan recorded -- `narrow waves ok: <why>` in `## Dispatch` for
the whole plan, or `narrow: <why>` on the wave's own task. `<why>` has to be a
reason: the checker folds `none`, `n/a`, `na`, `tbd`, `todo`, `-`, `--`, `0`, `false`, `no`,
`nil`, `null`, `x` and an empty value, in any case, down to no waiver at all, because `0`,
`false` and `no` are what an author types to mean the opposite of waived, and a rule that
read them as a reason would waive the plan for exactly that author. The opening wave adds
one exit the level rule has no use for, and it is the small plan: a plan whose whole
producer count sits below the slots is not refused once it shipped every producer it
holds, because nothing in it can fill the fleet. Nothing here asks you to manufacture
tasks to look busy.

It prints the ready set on `--ready`, which is the wave to spawn, and what that wave pays,
on stderr: `ready: <n> | wave: <w> | slots: <s> | slots source: <src> | session slots: <c>
(<path>)` and `cost: <n> streams of <fleet>`. The source token says whose number `slots`
is: `cli` for `--slots`, `plan` for the plan's own `slots:` where the profile answered
nothing, `plan+config` for that same claim beside a profile that did answer, `config` for
the inherited `[subagents]` width, and `default` for the shipped one. `session slots:` is
the count that profile gave, or the default with `no width read` after the path where it
named neither key. The cost prices the whole tree -- the wave plus everything a `running`
Ledger row still holds in flight -- so a wave dispatched beside a live depth-2 spawner is
measured at the load it really puts on the boxes, and once anything is running the line
carries its split too:
`cost: 6 streams of <fleet> (3 streams in the wave + 3 streams already running)` - the wave and the
streams still in flight are the figures that line adds, and the fleet side is whatever
`fleet:` in the plan carries, never a number you remember. Both lines
belong in the dispatch note; see Step 5.

Under `--json` the same figures ride in the object as `ready_count`, `wave`, `cost`,
`wave_streams`, `in_flight`, `fleet`, `slots_source` and `slots_configured`, and
`--ready --json` prints the object first with the bare ids after it, so a caller that wants
only one of the two asks for one flag.

## Step 5 -- dispatch: keep every slot busy

1. Take the ready set from `--ready`, capped at `slots`, and price it in streams before
   you spawn:
   - Read both stderr lines and quote them into that wave's dispatch note: `ready: <n> |
     wave: <w> | slots: <s> | slots source: <src> | session slots: <c> (<path>)` and
     `cost: <n> streams of <fleet>`, with its
     `(<w> in the wave + <i> already running)` split whenever a Ledger row still holds
     streams. The source token is what tells you whose width you are quoting: the
     session's own config (`config`), the shipped default (`default`), the command line's
     `--slots` (`cli`), or a number the plan typed itself (`plan`, `plan+config`). They are
     the only proof the wave was `min(slots, ready tasks)` wide, because
     `limit_behavior = "queue"` makes an under-wide wave silent; a wave whose note cannot
     show them is under-wide until the figures prove the ready set or the fleet stream
     count bound it.
   - Sum the in-flight `1 + spawns` over every task and keep that total at or below the
     fleet's stream count (`fleet:` in the plan, holding the total the `# fleet-width:`
     line beside `[subagents]` gives, which `bazelisk run //scripts:subagent-check`
     re-derives) -- separate from `slots`, which caps one parent's own children.
   - A depth-2 grandchild opens its own session, so it escapes `slots` and still holds
     one of the fleet's streams.
2. Spawn the whole wave in one turn: several `spawn_subagent` calls in a single message,
   each with `background = true` and each naming `subagent_type` -- one of the seven
   definitions the tool takes, `architect`, `documenter`, `explorer`, `implementer`,
   `reviewer`, `security-auditor`, `tester` -- because that value is the key
   `[subagents.models]` matches on and a wave whose roles lived only in their prompts comes
   back as `general-purpose` children queued behind that key's own pin. One wave per
   turn, or the fleet idles while you type.
3. As each child lands, in that same turn: read its six report lines, run its `done`
   check yourself, write its Ledger row, promote any `found:` fact into the lane brief,
   and refill the slot it left from a fresh `plan_check.py --ready` run, never from the
   list you already hold -- the checker recomputes the ready set and the `cost: <n>
   streams of <fleet>` figure from the `## Ledger` states each time you ask, so only the
   re-run sees the tasks whose needs that landing just satisfied.
4. Do your own work (merge, hotspot edits, docs) only while every slot is full.
5. Between waves, run the affected test targets and keep the tree buildable; a wave that
   leaves the tree broken costs every later child its `done` check.
6. Re-run the check when the Ledger changes; states move, and a task unblocked is a task
   to dispatch.
7. The `review:` panel is the last wave: dispatch the three skeptics it names in one turn,
   once each producer has landed, each `spawn_subagent` again naming its own
   `subagent_type`, and each one re-runs every producer's own `done` command
   through its own mappers instead of trusting `results/T<nn>.md`, and re-runs itself what
   a mapper reports broken.

Keep a standing reserve for the wait: write independent read-only audit tasks into the
plan before wave 1 -- a census of the surfaces the change ships, a check that every figure
the plan or a report quotes still matches what the program prints, a re-measure of a
number some earlier task quoted without measuring -- and hand one to any seat that frees
while the next wave is still blocked on a `needs:` that has not landed. They are
`explorer` tasks that own no file, listed under `## Lanes` beside the `map` lane, so they
never enter the conflict gate and never race a live writer.

### A wave is not a phase

A wave is not a phase: it is what fits the slots and the fleet's stream count, so many
small waves beat two big ones. An idle fleet is the thing the checker refuses, not a
style choice -- producers that waited on nothing and stayed behind, or a wave that shipped
every producer while a task in it held more files than a micro task carries, are the split
left coarse, and the plan owes either a finer cut or the `narrow:` reason. A plan whose
whole producer count sits below the slots is the exception once it shipped every producer
it holds: nothing in it can fill the fleet, and the checker prints that width instead of
refusing it.

A child that fails twice with the same error is a layer problem, not a retry candidate:
take that slice yourself.

A child that reports `needs:` a file outside `owns` is a reslice, not a rule violation.

### When the plan outgrows a manual loop

When the plan outgrows a manual loop -- more than about 40 tasks -- the same file drives
the `workflow` tool with an `agent_budget`; the task blocks are the round list. That is
still parent-owned orchestration.

A depth-1 child may spawn `spawn_subagent` for read-only mappers only, and only when it
ships no file of its own -- and it names each mapper's `subagent_type` the same way the
parent names its own.

## Step 6 -- close it out

- Every `A<n>` acceptance line has a command that passed, run by you, not quoted from a
  child.
- The Ledger holds no `ready` or `running` row, and every `verified` row was checked by
  you.
- The `review:` panel ran as one wave, after every producer, and each skeptic in it re-ran
  each producer's own `done` command through its own mappers rather than trusting what
  `results/T<nn>.md` claimed.
- Anything the next session should know goes to the notes file
  (`~/.grok/notes/<host>/<owner>/<repo>/notes.md`, the `ez-learn` skill), not into the
  plan.
- Delete `.grok/plans/<slug>/results/` when the change is committed. The plan directory is
  git-ignored by the stack; commit a plan only when the operator asked for it in the
  review.
