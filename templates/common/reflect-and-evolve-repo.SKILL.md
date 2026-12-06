---
name: "reflect-and-evolve-repo"
description: "Thoroughly review past sessions in the context of the current git repository, identify codebase issues, anti-patterns, and opportunities, then implement well-planned improvements to code, project conventions, scripts, docs, and configs. Use when the user asks to reflect on the project, evolve the codebase, improve best practices, or make the repo better based on experience."
when-to-use: "Use when the user asks to reflect and evolve the repo, codebase or project, to
  improve this project based on past sessions, to evolve the codebase and its best practices,
  or to review what has been done and make the repository better. For the agent setup itself,
  use /reflect-and-evolve."
argument-hint: "[repo-path] [--since <days>] [--dry-run]"
compatibility: "Works in any git repository. What it changes is gated by the repository's
  own gate: discover its test, lint and typecheck commands at inventory time, paste the ones
  you found, and run them."
metadata:
  author: "operator"
  short-description: "Review past sessions and land high-leverage improvements to the repository"
  type: "workflow"
  lifecycle: "active"
---

<!-- managed-by: evo-t1-coder-stack -->

# Reflect and Evolve (Repo) - Continuous Improvement of the Current Codebase

Review past work in this git repository, identify systemic issues, friction, and anti-patterns in
the codebase and the project practices around it, then make high-leverage, well-planned
improvements.

Focus on this specific project and its best practices rather than on general agent setup: this
skill changes the repository, `/reflect-and-evolve` changes the agent.

Two files ride beside this body: the session sweeper step 1 runs, shared with
`/reflect-and-evolve`, and this skill's own evidence checklist. Their canonical sources are
`templates/common/reflect-and-evolve.session_signals.py` and
`templates/common/reflect-and-evolve-repo.checklist.md`. `coder_script.stack_skills` lays the
managed copy of the checklist; `coder_script.reflect_and_evolve_sweeper`, whose body is
`templates/common/reflect-sweeper-seed.sh.tftpl`, lays the sweeper's. Each lands under
`~/.coder/skills/` (the home the Coder Agents chat reads) with its twin copied into
`~/.agents/skills/` (the home the Grok Build CLI reads). Use whichever home holds them - `ls`
both before you run the sweeper.

## When to Use

Trigger on requests such as:

- "reflect and evolve the repo / codebase / project"
- "improve this project based on past sessions"
- "evolve the codebase and best practices"
- "review what we've done and make the repo better"
- After difficult work in the repository when the user wants structural improvements

Not for the rulebook, the skills, the hooks, or the `~/.grok` config: that is `/reflect-and-evolve`.

## Core Workflow

Follow these steps in order. Ground every change in evidence from this repository and its past
sessions. Be willing to make large, well-justified changes (refactors, new conventions, structural
improvements) when the evidence supports them.

### 1. Gather Evidence from the Repo and Sessions

Collect real signal specific to this project:

- Run `git status` and `git log --oneline -20`, and read the recent commits for patterns: what gets
  touched together, what gets reverted, what lands as a fixup.
- Read the key project files: `README.md`, `AGENTS.md`, `CONTRIBUTING.md`, the architecture docs
  under `docs/`, the linter and formatter configs, and CI under `.github/workflows/`.
- List the major directories and name the structure, languages, and tooling: `git ls-files` the
  tree, then say which directory holds the source, which the tests, which the docs, which the
  build or deploy entry points, and which holds generated or read-only payload.
- Ask the repository's own structure map rather than grepping, when it has one - a build-graph
  query, a code index, a package manifest, or the CI job list. Name the tests that cover what
  changed, and say whether a new file is visible to any gate at all: a file no target, no
  manifest and no CI job claims is a gate hole before it is ever a code problem.
- Review past sessions, session artifacts, or memory for friction tied to this codebase: the sweeper
  `python3 templates/common/reflect-and-evolve.session_signals.py --limit 20` ranks the sessions, then
  `~/.grok/memory/<slug>-<hash8>/sessions/*.md` (the `/ez-learn` logs) and `~/.grok/notes/<host>/<owner>/<repo>/notes.md`. Look for:

  - Repeated bugs, friction, or user corrections related to this codebase
  - Places the agent struggled with project conventions
  - Tasks that required excessive manual steps or workarounds
  - Missing tests, docs, scripts, or automation
  - A run that went out narrow: two or three children where the profile it ran under admitted far
    more. A repo reflection meets this shape too, and it is the repo's own finding to land, not a
    detail of the agent setup alone
  - The two `note: fan-out` lines the sweeper prints beside its table, which measure that shape
    instead of recalling it. The dispatch-width one is `note: fan-out children:` and its shape is
    `note: fan-out children: <n> of <total> sessions called spawn_subagent; child sessions
    on lanes: <alias>=<count>[, ...][, +<k> more (<m> sessions)]; peak <p> of <slots> slots[;
    sweep widened with <w> worktree child session[s]]`. The mix names at most six lanes, busiest
    first, and the fold entry carries the session count the suppressed aliases hold - whether a
    hidden lane matters is a question only that count answers. `<total>` counts only the sessions
    the sweep could judge, so a directory it skipped or a session aged out of the window cannot
    hold the dispatch rate down. The widening tail prints only when the sweep folded in children
    the store filed under their worktrees, which is what tells a widened sweep apart from a store
    that always held that many. `peak <p>` is the widest fan-out this
    machine ever ran - the largest number of children live at one instant in any one session -
    and `<slots>` is the ceiling the sweeper resolves off the profile itself - the smaller of the
    `[subagents]` width keys it can read, or that program's own shipped default where the profile
    declares neither, which the same run discloses in a `note:` line of its own - so a peak below
    the slots is capacity the operator paid for and that run threw away. That note prints only
    when the store holds fan-out evidence at all, so a sweep that printed none is one of
    two runs: nothing here ever dispatched, or the store held nothing readable and the run closed
    on an `error:` line instead, which step 5 makes the report tell apart. The bare
    `note: fan-out:` line closes every run instead, a store that dispatched nothing included, and
    reads `note: fan-out: <n> of <m> sessions read spawned a subagent` with an optional
    `; lanes: <alias> x<count>[, ...]` tail naming at most five lanes plus an optional
    `; <k> more lanes folded` tail; at zero it keeps only its count clause and prints no `lanes:`
    tail. It states how much of the sweep fanned out and never how wide a wave ran, so every
    figure step 5 transcribes comes from the `note: fan-out children:` note alone. Quote the shape
    and never copy a digit out of it: a count you cannot re-print cannot decide a wave

    That fold reaches only the store filed under the profile's own worktrees root, so a run whose
    fleet worked in git worktrees the isolation layer did not create - a hand-made `git worktree
    add` scratch, which is how a contributor flow works in a repo like this one - owes the sweep
    those stores. Pass each one with `--store <path>`, repeatable, taking a store directory path
    or its bare escaped name under `~/.grok/sessions/`; a value that names no store is refused
    with one `error:` line and a non-zero exit. A declared store that contributes sessions earns
    one further line, printed right after the `note: fan-out children:` note: `note: sweep declared
    <k> store[s] adding <s> session[s] - the peak above folds them`. Handing those worktrees over
    is what turns `peak <p> of <slots>` from a narrow reading into a measurement, and the ceiling
    that peak is priced against is the `<slots>` figure that same note prints, cross-checked
    against the line
    `bazelisk run //scripts:subagent-check` prints as `note: slot ceiling = <n>, read off <key>` -
    never against that run's narrower per-box `PARALLEL` figure. A sweep that folded
    nothing and printed no widening tail is a reason to go look for the worktrees before
    concluding the run under-fanned: a peak you cannot explain is not a finding about the run, and
    no figure enters this repo's report that a command does not print.
  - Inconsistencies in style, architecture, or practice
- Check the existing `scripts/`, the `Makefile`, the Bazel targets, `.githooks/pre-commit`, and the
  CI workflow for gaps. Make is a shim here, so a Makefile-only fix says nothing new.
- Note the project-specific rules already documented, so the run evolves them instead of restating.

#### Guardrails on the session route

That route is not free: `~/.grok/sessions/<escaped-cwd>/*/` holds gigabytes and the sweeper above
is the only sanctioned way in, so cap the rest with `head -n`, and:

- never print `chat_history.jsonl`, `prompt_history.jsonl`, or `events.jsonl`
- never list `/var/lib/grok-session-archive`
- never read `.env` or `.env.*`

#### When the history is thin

If session history is limited, state the limitation and work primarily from the current codebase
state and recent git history.

### 2. Analyze for High-Leverage Project Improvements

#### The categories

Categorize the findings specific to this repo:

| Category | Examples | Typical Fix |
|----------|----------|-------------|
| Code quality / patterns | Repeated anti-patterns, inconsistent structure | Refactor, add a lint rule, document the convention |
| Missing automation | Manual steps repeated across sessions | Add a reusable CLI, script, or build target that replaces the step |
| Documentation gaps | Architecture or setup unclear | Update `README.md`, add an ADR under `docs/`, improve inline docs |
| Convention drift | Style or practice varies | Enforce via `lints/` config (shellcheck, shfmt, buildifier, ruff) plus `AGENTS.md` or `CONTRIBUTING.md` |
| Testing / reliability | Fragile areas or missing coverage | Add the repo's own test suite for the area or widen its coverage gate |
| Developer experience | Slow or error-prone local workflows | Improve the repo's scripts, its build targets, or its dev container |
| Architectural | Fundamental design issues surfaced by work | Larger refactor or restructuring (plan it carefully) |

#### Prioritizing the findings

Prioritize changes that:

- Will make future work in this repo faster, safer, or more consistent
- Are supported by evidence from the codebase or its sessions, not by "would be nice"
- Have clear success criteria, which here means a gate label that goes green
- Align with, or deliberately evolve, the direction the project already took

Be willing to propose **big changes** (significant refactors, new tooling layers, convention overhauls)
when the evidence supports them.

### 3. Plan Changes

Before editing, write a short plan covering:

- What will change and why, citing specific evidence from the repo or a session
- The expected impact on future development
- Risks, migration steps, or cascading effects - name the files that must move together (a
  template twin, a lockfile, a generated artifact, a schema) and say whether new payload is
  visible to the gate at all
- How you will validate: the repository's own test, lint, and typecheck commands from
  inventory time, plus the one scoped command that covers the file you touched

#### The branch and the flag

Cut the branch before the first edit: a short-lived branch off the tip of `main`, one logical change
per branch. `development`, `staging`, and `production` are environments, never branches.

Incomplete work lands on `main` behind a flag that defaults off, in the first shape that fits:

- an env var with a dotenv sample
- a compose `profiles:` entry
- a `config/flags.yaml` key
- a template parameter

#### How wide the run goes

Prefer a small number of high-impact changes over many minor ones in a single run.

That counts the changes you land, not the children you run. A small number of fat children is the
failure this stack measured - the fleet idles while one child grinds a whole directory, and the
parent's context fills with a transcript it never needed - so split the work as thin as the split
allows and keep the small number for the changes themselves.

If the scope is large, implement the highest-value subset and note the rest for a later reflection.

### 4. Implement in the Repository

Make the changes directly in the repo:

- **Code**: refactor, fix the pattern, improve the structure. Reuse the repository's own shared
  helper module rather than copying its helpers, and import the language or tool it already
  imports instead of embedding a second one in the caller.
- **Project conventions**: update or create `AGENTS.md`, `CONTRIBUTING.md`, the architecture docs
  under `docs/`, or a style guide, with precise, actionable rules and an example for each.
- **Scripts / automation**: add the reusable CLI or build target that replaces the manual step,
  and document it in `README.md` and the project's instructions file. Register the new file
  wherever this repository registers its sources - a build file, a filegroup, a package
  manifest, the CI job list - or the gate never sees it.
- **Configs**: update the linters, formatters, hooks, and CI under `lints/`, `.githooks/`, and
  `.github/workflows/`, so the better practice is enforced rather than requested.
- **Tests and docs**: add or improve the tests and documentation that prevent recurrence; a new function
  needs the doc block the repository's own inventory and doc-coverage checks enforce, where it has
  them.
- Record significant changes in the commit message and the pull request body: this repository keeps
  no first-party `CHANGELOG.md`, so the commit and the pull request are the record. Add an entry only
  where the repository already keeps one. A fact worth keeping past the change goes to `/ez-learn` notes.

#### Verify each change

After each substantial change, verify it: run the tests, the lint, the typecheck, or the one scoped target.

Run the whole gate after the run: the repository's own test, lint, and format-check commands
from inventory time, each quoted with the output it produced, plus the config or payload
validator it offers when you touched a file one parses. In this stack that gate is
`bazelisk test //:test-fast` plus `bazelisk test //:lint --test_tag_filters=manual`; in any
other repository it is the pair its own build file, Makefile, or CI workflow declares. A cached
`N tests pass.` line is a pass over unchanged inputs, so take one uncached pass before the pull
request.

#### Where the run stops

A reflection that reaches for the agent's own files stops at the seed: a file under `~/.grok/`
carrying the `managed-by: evo-t1-coder-stack` marker is rewritten on the next boot, so edit the seed
under `templates/common/` and re-materialize it, never the copy that lives in a workspace.

### 5. Validate and Summarize

- Confirm the most important changes work and are non-breaking, with the command and its output.
- Provide a clear summary to the user:

  - What evidence from the repo and the sessions was reviewed
  - The key problems or opportunities identified
  - What the sweeper's `note: fan-out children:` line answered, which the problems table has to
    carry: with fan-out evidence in the store, its `peak <p>` sitting below `<slots>`, and no
    `narrow:` reason for that wave in the plan, that is a finding, and it closes only with a landed change,
    not a sentence: the run edits this repo's own guidance or gate once - a doc sentence, a skill
    step, or a lint or checker rule that cuts the work finer until a wave fills every slot, the
    count `bazelisk run //scripts:subagent-check` prints as `slot ceiling = <n>` and the cap
    `plan_check.py --ready` holds its ready set to. A wider wave 1 alone does not pay it: a slot a landing child frees
    is refilled from a fresh `plan_check.py --ready` run in that same turn. With no fan-out
    evidence in the store, the report says so on one line and goes no further
  - Fleet saturation, on its own line of that summary, quoted from the sweeper's
    `note: fan-out children:` line and from nothing else: `<n> of <total> sessions called
    spawn_subagent`, the lane mix as `<alias>=<count>` busiest first, and the widest instant as
    `peak <p> of <slots> slots`. Copy every figure exactly as that note prints it, tail included -
    the note is the measurement and the repo's own report transcribes it. The other fan-out note,
    the bare `note: fan-out:` line that closes every run, states only how much of the sweep fanned
    out and carries no mix and no peak, so it is no source for this line. A summary that leaves
    any of them out is an incomplete
    report, and so is one that reports a peak with no denominator beside it: a bare count of
    children cannot say how much of this machine's fan-out ceiling the run filled. Type no width,
    box count, or stream count in yourself - a figure no command printed is not a measurement, and the figure in the report keeps an under-fanned repo run an admissible finding in the problems table rather than a hunch. Three shapes the note itself settles:
    - A store holding more aliases than the note names collapses the mix into a tail reading
      `+N more (M sessions)`, and that collapsed tail is the mix. Transcribe it verbatim, and never
      name or invent an alias the note left out: the hidden session count is the only fact the
      sweep holds about those lanes, so an invented alias is a figure no command printed.
    - The peak is priced against the `<slots>` figure that same note prints, and nothing else - the
      sweeper resolves that ceiling off the profile itself, so any other figure prices a
      different machine. Attribute it by naming the sweeper's note
      as the source of `<slots>`, then cross-check it against
      `bazelisk run //scripts:subagent-check` and quote from that run the line carrying the
      ceiling, `note: slot ceiling = <n>, read off <key>`, naming the key that line reads off.
      Where that denominator came from the sweeper's own shipped default rather than the profile,
      copy beside it the fallback disclosure the sweeper prints itself, so a defaulted ceiling
      never reads as one this machine declared. Where the same run calls one box's `PARALLEL`
      figure the useful width for a session-pinned writer set, report it as a clause of its own
      attributed to the line that printed it, and keep it out of the peak's denominator:
      the narrower figure says what that one box could deliver, which is a different claim.
    - When the sweep printed no `note: fan-out children:` line at all - a store that held no
      readable session, or a `--store` the sweeper refused - mark saturation unmeasured on that
      same line, and quote verbatim whatever line stands in place of that note, the sweeper's own
      `error:` line or the `note:` line it printed instead, beside the closing `summary:` line the
      run ended on (the bare `note: fan-out:` line closes even such a run and carries none of these
      figures). Carry the unreadable store as a follow-up finding of the repo run rather than a
      clean sweep, and fill nothing in from memory, from another store, or from another command.
  - Which checker answered, whenever a wave width came from `plan_check.py`: quote that run's
    `note: checker <path> (<n> lines)` line. A copy under `~/.agents/skills/` enforces only the
    rules that existed at boot, so drive the tree's own --
    `python3 templates/common/ez-micro-plan.plan_check.py <plan> --ready` -- and quote that line.
    A report naming no checker certifies a gate it never ran.
  - The changes made, with file paths and a brief rationale for each
  - Why each change improves the project going forward
  - Any recommended follow-up or residual risk

- Suggest committing the improvements if appropriate, on the branch this run cut.

## Principles

- **Repo-specific evidence**: prefer what this codebase and its sessions show over generic advice.
- **High leverage**: one strong convention, script, or structural fix beats many small notes.
- **Bold but planned**: large changes are encouraged when justified by evidence, not made carelessly.
- **Respect existing direction**: evolve the project's practices rather than imposing unrelated
  ones; align with the languages, tools, and goals already in use.
- **Leave the repo better**: every run should end with a measurably better codebase or developer
  experience for future work.

## Common Targets

- Source code structure and the patterns the repository already repeats
- `AGENTS.md`, `README.md`, `CONTRIBUTING.md`, and the architecture docs wherever they live
- The operator scripts, the build targets, and the commit or pre-push hooks
- The template or config twins that have to move together, and the shared seed tier
- The linter, formatter, and CI configuration
- The tests, the reliability harness, and the coverage gate
- The runtime config the deploy reads, and any generated payload fed from it
- Project-specific conventions that steer future changes faster

## References

- `templates/common/reflect-and-evolve-repo.checklist.md` - the tracked source this skill's
  evidence page ships from, and the one to edit: the stack seed lays its managed copy in both
  homes below, so a hand edit to a home is rewritten on the next boot.
- `~/.agents/skills/reflect-and-evolve-repo/references/checklist.md` - the same page as the Grok
  Build CLI reads it, with `~/.coder/skills/reflect-and-evolve-repo/references/checklist.md` the
  Coder Agents chat twin. Read either when planning or when the evidence is ambiguous.
- `templates/common/reflect-and-evolve.session_signals.py` - the tracked source of the session
  sweeper step 1 runs, shared with the agent-side skill and the one to run from a checkout.
- `~/.agents/skills/reflect-and-evolve/scripts/session_signals.py` - the same program in the CLI
  home, with `~/.coder/skills/reflect-and-evolve/scripts/session_signals.py` the chat twin, for a
  reflection that runs outside a checkout. Reference it, never copy or fork it.
- Consult language- or framework-specific skills or documentation when making technical changes.

Start every reflection by examining the current repository state rather than assuming it.
