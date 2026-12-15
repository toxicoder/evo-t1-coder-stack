---
name: council-of-models
description: "Put one ambiguous decision through a council: several subagents write complete,
  independent proposals with no cross-talk between them, fresh judges score and rank every
  proposal with the authoring model or agent hidden, and you merge the strongest elements into
  one concrete recommendation rather than an average. Use when asked to decide an open-ended
  design, architecture, or visual question that no automatic test can score. Run as
  /council-of-models <decision-brief> [--proposals <n>]."
when-to-use: "Use for high-ambiguity work that no test can settle -- architecture choices,
  visual design, or an open-ended decision -- where independent proposals and a hidden-identity
  panel beat a single answer; pair the merge with a final human or automated check when one
  exists."
argument-hint: "<decision-brief> [--proposals <n>] [--judges <n>]"
compatibility: "Requires the repository's own gate for any implementation the merge produces.
  Uses Grok Build subagents (spawn_subagent) for the proposal and judge waves; adds no
  dependency."
metadata:
  author: "operator"
  short-description: "Independent proposals, identity-hidden judging, strongest elements merged"
---

<!-- managed-by: evo-t1-coder-stack -- stack-seeded. To take this copy over, edit it and
     delete the `managed-by: evo-t1-coder-stack` marker line: a marker-free file is
     user-owned. Deleting it is undone -- the workspace boot writes the file again whenever
     it is absent. To hide the slash command, set `disabled = ["council-of-models"]`
     under `[skills]` in `~/.grok/config.toml`. -->

# Council of models

## What this phase is

A council, not a consensus: each proposal is written in isolation, each judge scores with the
author hidden, and the merge takes the strongest element of each rather than the average. The
value is the spread -- a single answer hides the alternatives you never saw, and a panel that
knows who wrote what is not a hidden-identity panel.

This is the parent's runbook -- the brief, the dispatch, the anonymising, and the merge stay
yours. A depth-1 child may spawn read-only mappers only, and only when it ships no file of its
own.

## How to run the blocks

Run every block below with `run_terminal_command` (Grok Build CLI) or `execute` (Coder Agents
chat agent); a command written inline in this body runs nothing on its own.

## Where this file lives

Two consumers, one file: the CLI reads `~/.agents/skills/<name>/SKILL.md`, and a copy under
`<repo_root>/.grok/skills/` is CLI-only because the Coder Agents chat agent reads only
`~/.coder/skills/<name>/SKILL.md`. Keep the pair; never ship one home alone.

## What you read, and which models

Read the decision brief and every constraint the question carries; a council decides among
proposals, and every proposal needs the same facts to be comparable. A research lane is for a
fact outside this repository.

Models are the local aliases only -- `agent`, `agent-low`, `agent-medium`, `agent-xhigh`,
`agent-swarm`, `agent-explore`, `agent-review` -- never a cloud id.

## Step 0 -- frame the decision and the rubric (2 calls)

### Pin the question and the criteria

Write the decision as one sentence every proposal must answer, and the criteria the judges will
score against -- the same list, in the same order, for every proposal. A council without a rubric
produces opinions; a council with one produces a ranking you can act on.

Note whether a final check exists -- a human reviewer, an automated gate -- because the merge
pairs with one when possible.

## Step 1 -- the proposal wave, no cross-talk (1 call per proposal, one turn)

### One complete proposal each

Dispatch several proposal subagents in one turn, each a `subagent_type: "explorer"` child with
the identical brief and none able to see another's output: the wave is parallel by construction,
so no proposal reads a sibling and the spread stays real. Fill the wave to the `slot ceiling = <n>` figure
`bazelisk run //scripts:subagent-check` prints, and spread it only as far as the fleet's own
stream total reaches -- that same check's `-> the width` verdict carries the figure, never a
number typed here. Name `subagent_type` on every spawn; the pin is matched on that value alone.

Each proposal is complete on its own -- a design, a layout, a decision -- with its reasoning
attached, because a judge scores the whole thing, not a fragment.

## Step 2 -- collect and anonymise (2 calls)

### Strip the identities

Gather every proposal and relabel them Proposal A, Proposal B, and so on. Delete anything that
names the model or agent that wrote it, and anything that could fingerprint it -- a signature
style, a header, a self-reference. The judges score the ideas, not the authors.

## Step 3 -- the judge wave, fresh and hidden (1 call per judge, one turn)

### Score and rank against the rubric

Dispatch fresh read-only judges in one turn, each a `subagent_type: "explorer"` child that
wrote no proposal, each handed the anonymised proposals and the rubric, and each owning no file. Require a structured score per
criterion plus a rationale for every score, and a ranking of the proposals. A judge that returns
a winner with no reasoning has not judged; send it back or discard it.

Keep the author hidden from the judges at every point: they see Proposal A, not the run that
produced it.

## Step 4 -- merge the strongest elements (2 to 3 calls)

### Synthesis, not averaging

Read the ranked proposals yourself and take the strongest element of each -- the best layout from
one, the best data model from another -- into one concrete recommendation. Averaging the proposals
produces a mediocre composite; the council's point is that the best parts live in different
proposals, and the merge is where they come together.

Record which element came from which proposal, so the merge is auditable and the losing
proposals' good parts are not silently dropped.

### Pair with a final check

When a final human or automated check exists, run the merged recommendation through it before you
treat it as decided. The council narrows the field; the check is what confirms it.

## Step 5 -- hand it back (1 call)

Return the merged recommendation to the owner of the decision. If the merge turned into
implementation across several files, that is `/ez-micro-plan` territory -- the work goes through
a plan and a fleet, and this council's output is that plan's input. For a specialist pass on the
merged result -- a security audit, a focused review -- run `/team-of-reviewers`, whose reviewers
own the specialised surface the council's general judges did not.

Say plainly which proposals were merged, which were dropped, and what the final check found.