---
name: builder-verifier
description: "Split the hand that writes a change from the hand that checks it: one context
  builds, then a fresh read-only verifier in a clean context reads the result against the
  original request rather than against the builder's account of it, because a model is a poor
  judge of the output it just produced. Use when asked to build an important change, a
  feature, or a refactor, or to verify a diff independently of the writer. Run as
  /builder-verifier <request-or-diff>."
when-to-use: "Use for any change worth an independent check -- a feature, a refactor, a fix
  someone else has to read -- and always when the writer and the judge would be the same
  context. A tiny, low-stakes diff may skip the verifier and run the gate itself."
argument-hint: "<request-or-diff> [--verify-only] [--rounds <n>]"
compatibility: "Requires git and the repository's own gate. Uses Grok Build subagents
  (spawn_subagent) for the verifier; adds no dependency."
metadata:
  author: "operator"
  short-description: "One builder, one fresh read-only verifier, judged against the request"
---

<!-- managed-by: evo-t1-coder-stack -- stack-seeded. To take this copy over, edit it and
     delete the `managed-by: evo-t1-coder-stack` marker line: a marker-free file is
     user-owned. Deleting it is undone -- the workspace boot writes the file again whenever
     it is absent. To hide the slash command, set `disabled = ["builder-verifier"]`
     under `[skills]` in `~/.grok/config.toml`. -->

# Builder and verifier

## Why the builder does not verify its own work

The context that wrote the diff also holds the reason for every choice in it, and those reasons
read as evidence to the same model. Self-review confirms what is already believed; it does not
check. The fix is structural, not stylistic: give the check to a fresh context that never saw
the build, and give that context the original request rather than the builder's summary, because
the question is whether the change does what was asked -- not whether the code looks reasonable
on its own.

That separation is the whole skill; everything else here is bookkeeping around it.

## How to run the blocks

Run every block below with `run_terminal_command` (Grok Build CLI) or `execute` (Coder Agents
chat agent); a command written inline in this body runs nothing on its own.

## Two consumers, one file

The CLI reads `~/.agents/skills/<name>/SKILL.md`, and a copy under `<repo_root>/.grok/skills/`
is CLI-only because the Coder Agents chat agent reads only `~/.coder/skills/<name>/SKILL.md`.
Keep the pair; never ship one home alone.

## What you read, and which models

Read the request, the diff, and the repository: everything a verdict needs is in the checkout,
and a verification that searched the web for how this codebase behaves has not read the
codebase. A research lane is for a fact outside this repository.

Models are the local aliases only -- `agent`, `agent-low`, `agent-medium`, `agent-xhigh`,
`agent-swarm`, `agent-explore`, `agent-review` -- never a cloud id. The verifier rides the
mapping lane, `agent-explore`, because it edits nothing and only has to read; a builder wave
rides the fan-out lane. Budget 8 to 20 of your own calls plus the verifier.

## When one thread wins

Prefer this pattern over self-review for any non-trivial change. Below that, scale it down
instead of skipping the gate:

- a tiny, low-stakes diff: run the repository's own gate and one self-read of the diff, and say
  plainly that no independent context checked it
- a mechanical change with a mechanical check -- a rename, a format sweep, a lockfile bump --
  where the test is the verdict
- a single-file edit you can state in one sentence

Two guardrails the pattern is easy to break: give the verifier a working tree the builder is
still writing and it reads a half-finished diff and reports the builder's in-flight state as a
defect, so isolate the builder in a worktree whenever the two would touch the same paths; and
never let the verifier edit, because a verifier that fixes what it finds has stopped being a
check and become a second builder with no record of the first.

## Step 0 -- write the request down before anything builds (2 calls)

### The request is the spec, not the code

Copy the request into the words it arrived in -- the acceptance lines, the command that must
pass, the behaviour that must change -- before a single file is edited. That list is what the
verifier answers to; a check written after the fact drifts into whatever the diff happens to
show.

    git rev-parse --abbrev-ref HEAD
    git status --short

For an issue, read it before you build rather than after you have something to defend, and
quote its acceptance text back when you report done.

## Step 1 -- build the change (up to 10 calls)

Either build it yourself or coordinate the builders who do; the pattern does not care which,
as long as the build is finished before the verifier starts. Ship the unit with its own check
green, and keep the diff readable -- the verifier's report is only as good as the diff it can
see:

    <the repository's own fast test command>
    <the repository's own lint command>

Take those two from the repository under change -- its `AGENTS.md`, `README`, CI workflow,
Makefile, or build file -- not from the toolchain you happen to work in, and quote the summary
line you got. A summary reporting everything cached is a pass over unchanged inputs; use that
repository's own no-cache flag before you accept a green you did not earn.

## Step 2 -- dispatch one fresh verifier in a clean context (1 call)

### One child, read-only, told nothing about how it was built

Spawn a single child with `subagent_type: "explorer"` -- a value from the seven seeded
definitions, never a role left to the prompt text, because `[subagents.models]` matches on that
value alone and an unnamed spawn lands a `general-purpose` child on that key's own pin -- so it
rides `agent-explore`, the lane for pure mapping. It owns no file: the verifier is read-only by
construction.

Give it three things and nothing else: the diff or the changed paths, the Step 0 list in the
request's own words, and the prompt below. Do not add the builder's reasoning, and do not soften
the ask: the fresh context's value is that it has no investment in the answer.

    Check whether this diff does what the original request asked for. Be specific about
    mismatches, missing requirements, or edge cases. Do not edit files.

The report runs against the original request, not just against the code: a change that is
neatly written and does the wrong thing is a failure, and a builder's summary cannot tell the
verifier which one it is looking at.

### When a second verifier is worth its streams

One verifier is the shape of this pattern. Only send a second one when the first was answering
a question it could not settle -- a second, disjoint area of the diff, or a re-check after a
round of fixes -- and price the pair before you send it. The width is read, never remembered:
quote the number `bazelisk run //scripts:subagent-check` prints as `note: slot ceiling = <n>,
read off <key>`, and take the fleet's stream count from its `-> the width` verdict. A skill
that memorised a count is wrong the day the profile moves.

## Step 3 -- merge the findings, fix, and re-verify (2 to 5 calls)

Read the verifier's report as a list of claims about the diff, each with a path and a line, and
sort it into three piles:

- a real mismatch against the request: fix it, then re-run the gate
- a defect the builder did not see: fix it, and add the check that would have caught it
- a preference, a style note, or a wrong reading of the request: say so and leave it

A delegated result is a claim, not a fact: re-run the command the verifier says proves its
finding before you act on it, and when you cannot reproduce it, report that instead of
"fixing" a phantom.

If the fixes changed the shape of the change -- new paths, a new signature, behaviour the first
verifier never saw -- dispatch another fresh verifier rather than reusing the first one's
answer. A context that has now read the fixes is no longer clean, and a re-check by it is
self-review with extra steps.

## Step 4 -- hand it back, and do not merge your own work (1 call)

Report what the verifier found, what you changed because of it, and what you did not check.
Then hand the change to the flow that owns it:

- the mandatory independent panel -- requirements, proof, adversary, dispatched together -- is
  `/skeptical-review`, and a change more than one file wide or one a human merges ends there,
  with the verifier's report as its input rather than a replacement for it
- a fix spanning several files is `/ez-micro-plan` territory: one file per task, the verifier
  wave re-run against the merged tree

A verification that turned up real work across several files is the signal to stop verifying
and start planning.