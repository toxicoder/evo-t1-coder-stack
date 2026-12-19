---
name: team-of-reviewers
description: "Put a finished change through a panel of parallel read-only reviewers, each
  one narrow specialist with a single role and checklist -- UX, security, simplicity, edge
  cases, performance -- then fix what they find and re-review with fresh reviewers until
  every role approves or the remaining issues are explicitly accepted. Use when asked for a
  final polish pass on a completed change or a specialist review of a high-risk one. Run as
  /team-of-reviewers <diff-spec-or-pr> [--roles <role,list>]."
when-to-use: "Use for the final polish pass on a finished change, or a specialist review of
  a high-risk one, where narrow roles surface more issues than one general checklist; a
  lighter review is fine for a trivial diff."
argument-hint: "<diff-spec|pr-number> [--roles <role,list>]"
compatibility: "Requires git and the repository's own gate. Uses Grok Build subagents
  (spawn_subagent) for the read-only reviewer panel; adds no dependency."
metadata:
  author: "operator"
  short-description: "Parallel specialist reviewers, fix, re-review until approved"
---

<!-- managed-by: evo-t1-coder-stack -- stack-seeded. To take this copy over, edit it and
     delete the `managed-by: evo-t1-coder-stack` marker line: a marker-free file is
     user-owned. Deleting it is undone -- the workspace boot writes the file again whenever
     it is absent. To hide the slash command, set `disabled = ["team-of-reviewers"]`
     under `[skills]` in `~/.grok/config.toml`. -->

# Team of reviewers

## What this pattern is

A review panel built from specialists instead of generalists: each reviewer owns one narrow
role and one checklist, and the roles run in parallel as read-only children. A security
reviewer reading for injection flaws finds what a general reviewer skims past, and the same
holds for UX, simplicity, edge cases, and performance -- specialized roles surface more
issues than a single general checklist ever does.

The cycle is the whole pattern: dispatch the panel, collect the reports, fix what they found,
then re-review with fresh reviewers until every role approves or the remaining issues are
explicitly accepted. Approval is per-role, not a mood: a role either signs off on its own
checklist or it names what blocks it.

This is the final-polish pass on a completed change, and the deep pass on a high-risk one. A
trivial diff sits below this pattern's floor: a rename leaves the specialist roles no surface
worth their streams, so no panel is dispatched for it, and the change rides the owning flow's
own gate instead.

## How to run the blocks

Run every block below with `run_terminal_command` (Grok Build CLI) or `execute` (Coder
Agents chat agent); a command written inline in this body runs nothing on its own.

## Where this file lives

Two consumers, one file: the CLI reads `~/.agents/skills/<name>/SKILL.md`, and a copy under
`<repo_root>/.grok/skills/` is CLI-only because the Coder Agents chat agent reads only
`~/.coder/skills/<name>/SKILL.md`. Keep the pair; never ship one home alone.

## The roles

The default panel is five narrow roles. Drop the roles the change cannot touch, and add one
when the change lives somewhere the default does not cover:

- **UX** -- the user-facing path: wording, empty and error states, anything a person reads or
  clicks that the change moved.
- **security** -- injection, auth and permission paths, secrets in logs or commits, anything
  the diff exposes that it should not.
- **simplicity** -- the smallest change that does the job: dead code, a second abstraction
  where one would do, a flag that defaults off but was never wired.
- **edge cases** -- empty inputs, failure paths, repeated and concurrent calls, the state the
  happy path skips.
- **performance** -- the hot paths the change touches: query counts, allocation in loops,
  anything that scales with input size rather than with the change.

Every reviewer is read-only: a reviewer that edits the diff cannot judge it. Dispatch each
with `subagent_type: "explorer"` -- a value from the seven seeded definitions, never a role
left to the prompt text, because `[subagents.models]` matches on that value and an unnamed
spawn lands a `general-purpose` child on that key's own pin -- so each rides the mapper lane
`agent-explore`, the cheap lane for pure reading, spread across the fleet. Models are the
local aliases only -- `agent`, `agent-low`, `agent-medium`, `agent-xhigh`, `agent-swarm`,
`agent-explore`, `agent-review` -- never a cloud id.

## Step 0 -- read the diff and pick the roles (2 calls)

Read the whole diff, the request that drove it, and the tests that cover it, then choose the
panel: the default roles minus the ones the change cannot touch, plus any role the change
lives in that the default misses. Record the acceptance list the fixes have to satisfy --
the same list every later cycle re-checks.

## Step 1 -- dispatch the panel in one turn (1 call per reviewer)

Send every reviewer out together in one turn, parallel by construction, so the phase costs
the slowest reviewer rather than the sum of them. Each reviewer gets:

- the diff, or the command that prints it
- its one role and that role's checklist
- the acceptance list
- one instruction: read-only, every finding carries `path:line`, and every finding is ranked
  blocking or non-blocking

Do not give a reviewer the author's summary of the change: it reads the diff and answers to
the checklist, and a summary reads its conclusions into the evidence.

Fill the wave to the width the session holds, read rather than remembered: the `slot ceiling
= <n>` line `bazelisk run //scripts:subagent-check` prints for how many children run at one
instant, and that same check's `-> the width` verdict for the fleet's stream total.
No figure is typed here, because both move with the configuration.

## Step 2 -- collect the reports (1 to 3 calls)

Collect every report before fixing anything: a fix applied to the first report lands while
the rest are still reading the old state. A delegated result is still a claim -- re-run in
your own shell anything a reviewer reports broken before it becomes a fix -- and record each
role's verdict: approved, or its blocking findings with their `path:line`.

## Step 3 -- fix what the panel found (3 to 8 calls)

Apply the fixes in the main session, or through a builder child when a fix spans several
files. Each fix answers one named finding: a fix that also refactors is a second change
wearing the first one's clothes. Re-run the repository's own gate after the fixes and quote
its summary line.

## Step 4 -- re-review with fresh reviewers until approved (2 to 6 calls per cycle)

Dispatch the next cycle with fresh reviewers -- new children, not the ones that reported the
old state: a reviewer that watched the fix grade it kindly, and the point of the cycle is a
read of the new state with no stake in the old one. Same roles, same checklists, same width
rule.

The cycle ends when every role approves, or when the remaining issues are explicitly
accepted: each one named, with its reason, so acceptance is a recorded decision and not a
finding swept under. If the same issue returns after two cycles, stop the loop and say so --
a finding that survives two fixes is a design problem, and the design conversation is not
this pattern's.

## Step 5 -- hand it back to the owning flow (1 call)

The approved state goes back to the flow that owns the change. A diff that merges carries the
mandatory independent panel too -- that is `/skeptical-review`, the three-angle form
(requirements, proof, adversary), which re-runs the producer's own proof rather than believing
it; this pattern's specialist pass and that panel answer different questions, and a high-risk
change clears both. Fix work spanning several files is `/ez-micro-plan` territory: the fix
goes through a plan and a fleet, with this panel as its review wave.

Report what you did: per-role verdicts, findings fixed, issues accepted with their reasons,
and the cycles it took.