---
name: "reflect-and-evolve"
description: "Thoroughly review past Grok Build sessions and implement well-planned improvements to AGENTS.md, skills, reusable scripts, tools, and configs. Use when the user asks to reflect, evolve, self-improve, or optimize the agent setup based on experience."
when-to-use: "Use when the user asks to reflect and evolve, to review past sessions and
  improve yourself, to evolve the agent / AGENTS.md / skills based on what we've learned, or to
  make the system better from previous work, and after a long or difficult session when the
  user wants the setup improved. For the repository itself - its code, project conventions,
  scripts, docs and configs - use /reflect-and-evolve-repo."
argument-hint: "[repo-path] [--since <days>] [--dry-run]"
compatibility: "Requires python3 for the session sweeper and read access to
  `~/.grok/sessions/` for the evidence; what it changes is gated by the repository's own gate,
  whose test and lint commands you discover at inventory time and paste into the plan."
metadata:
  author: "operator"
  short-description: "Review past sessions and land high-leverage improvements to the agent setup"
  type: "workflow"
  lifecycle: "active"
---

<!-- managed-by: evo-t1-coder-stack -->

# Reflect and Evolve - Continuous Self-Improvement of the Agent System

Review past sessions, identify systemic friction or failures, and make high-leverage changes
to the agent's instructions, skills, tools, and configuration. Be willing to make large,
well-justified changes rather than small tweaks.

Two files ride beside this body: the session sweeper and the evidence checklist. Their
canonical sources are `templates/common/reflect-and-evolve.session_signals.py` and
`templates/common/reflect-and-evolve.checklist.md`, and `coder_script.stack_skills` lays the
managed copy of each under `~/.coder/skills/reflect-and-evolve/` (the home the Coder Agents
chat reads) and copies the twin into `~/.agents/skills/reflect-and-evolve/` (the home the
Grok Build CLI reads) as `scripts/session_signals.py` and `references/checklist.md`. Use
whichever home holds them - `ls` both before you run the sweeper.

## When to Use

Trigger on requests such as:

- "reflect and evolve"
- "review past sessions and improve yourself"
- "evolve the agent / AGENTS.md / skills based on what we've learned"
- "make the system better from previous work"
- After a long or difficult session when the user wants the setup improved

## Core Workflow

Follow these steps in order. Be thorough. Prefer evidence from actual past work over speculation.

### 1. Gather Evidence

#### Collect the real signal first

Collect as much real signal as possible before proposing changes:

- Read the current `AGENTS.md` (project root and any nested or global versions).
- List existing skills (`ls .grok/skills/` or equivalent) and note their purposes from frontmatter.
- Review recent conversation transcripts, session logs, or memory if available. In this stack
  that is, in order:

  - the session sweeper
    (`python3 ~/.agents/skills/reflect-and-evolve/scripts/session_signals.py --limit 20`) to rank
    sessions by friction

    Read the one `note: fan-out:` line it prints beside the table. Its shape is `note: fan-out:
    <n> of <total> sessions called spawn_subagent; child sessions on lanes: <alias>=<count>[,
    ...][, +<k> more (<m> sessions)]; peak <p> of <slots> slots[; sweep widened with <w> worktree
    child session[s]]`. The mix names at most six lanes, busiest first, and the fold entry carries
    the session count the suppressed aliases hold - whether a hidden lane matters is a question
    only that count answers. `<total>` counts only the sessions the sweep could judge, so a
    directory it skipped or a session aged out of the window cannot hold the dispatch rate down.
    The widening tail prints only when the sweep folded in children the store filed under their
    worktrees, which is what tells a widened sweep apart from a store that always held that many.
    A tail printed only when every session the sweep judged is a recorded child reads its own
    remedy: `no spawner in this sweep - every session here is a recorded child, so
    name the dispatching store with --store`. A worktree-hosted parent files its children under the
    worktree's own store, so that zero is a sweep that never read the spawner, and it is
    not a run that fanned out to nobody. Name that store with `--store` and re-run before
    reporting the run unfanned.
    `peak <p>` is the widest fan-out this machine ever ran - the largest number of children live
    at one instant in any one session - and `<slots>` is this
    machine's `[subagents] max_concurrent`, so a peak below the slots is capacity the operator
    paid for and that run threw away. The line prints only when the store holds fan-out
    evidence at all, so no line means no run here ever dispatched. Quote the shape and never
    copy a digit out of it: a count you cannot re-print cannot decide a wave.

    The sweep folds children only from the store filed under the profile's own worktrees root, so
    a run whose fleet worked in git worktrees the isolation layer did not create - a hand-made
    `git worktree add` scratch, which is how a contributor flow works here - owes the sweep those
    stores. Pass each one with `--store <path>`, repeatable, taking a store directory path or its
    bare escaped name under `~/.grok/sessions/`; a value that names no store is refused with one
    `error:` line and a non-zero exit. A declared store that contributes sessions earns one
    further line, printed right after the fan-out note: `note: sweep declared <k> store[s] adding
    <s> session[s] - the peak above folds them`. Handing those worktrees over is what turns
    `peak <p> of <slots>` from a narrow reading into a measurement, and the ceiling it is read
    against is the `[subagents] max_concurrent` figure the command beside it prints: `bazelisk run
    //scripts:subagent-check`. A sweep that folded nothing and printed no widening tail is a
    reason to go look for the worktrees before concluding the run under-fanned: a peak you cannot
    explain is not a finding about the run, and no figure enters the report that a command does
    not print.
  - `~/.grok/memory/<slug>-<hash8>/sessions/*.md` for the session logs written
    by `/ez-learn`
  - `~/.grok/notes/<host>/<owner>/<repo>/notes.md` for stored notes

  Look for:

  - Repeated user corrections or "don't do that" patterns
  - Tasks that required many tool calls or back-and-forth
  - Tasks that ran far narrower than the session's own width allowed - two or three children out
    where the profile it ran under admitted many more. A heavy session gets read only as too many
    parent calls, and the under-fanned run is the other half of that reading
  - Places the agent went down the wrong path
  - Manual steps that were repeated across sessions
  - Missing knowledge that caused delays
- Three caps on that sweep:

  - never `cat` a `chat_history.jsonl`, `prompt_history.jsonl`, or `events.jsonl` into the
    transcript
  - never list, read, or cite `/var/lib/grok-session-archive`
  - never read `.env` or `.env.*`, and name the operator CLI that prints the value instead
    (`dev-stack -- status`, `bootstrap -- --check`, `update-configs`)

  Derive such paths with `find`/`ls`, and cap everything else with `head -n`, `--limit`, or a
  `/tmp` scratch file.
- Check configs (e.g. `.grok/`, tool configs, shell aliases, editor settings) for friction.
- Note any previous CHANGELOG entries or improvement notes.
- A gate the session under review ran, whenever it executed a script this repository also ships: a
  helper under `~/.agents/skills/` or `~/.grok/` is a boot-time materialization of a
  `templates/common/` seed, so the copy that ran and the tree disagree routinely and silently, and
  the tree is the thing under review. Before trusting what that copy printed, `wc -l <ran> <seed>`
  both sides, or `cmp -s <ran> <seed>` for the verdict alone, with `<ran>` the path the session
  invoked and `<seed>` its `templates/common/` twin, and name that path in the evidence. A copy far
  from the tree prints no evidence about the tree: re-run that gate from the tree's own path and
  report which copy answered.

#### When the history is thin

If session history is limited, state the limitation clearly and work from available artifacts
(current AGENTS.md, skills, recent files).

### 2. Analyze for High-Leverage Opportunities

Report the widths before you propose anything. For each session you ruled in, say how many
children went out per wave against the ceiling that session's own profile gave it - the
`max_concurrent` figure `bazelisk run //scripts:subagent-check` prints for this one. Where the
sweeper's rows carry no width, record the width as unmeasured and the finding as a follow-up: an
unmeasured width is not a pass, and a width nobody wrote down is a finding no later run can check.

Categorize findings:

| Category | Examples | Typical Fix |
|----------|----------|-------------|
| Instruction gaps | Agent repeatedly does X wrong | Update `AGENTS.md` with explicit rule + example |
| Missing capability | Same multi-step process reinvented | Create a skill or reusable script |
| Inefficient path | Too many tool calls for a common action | Add a script or skill that steers faster |
| Under-fanned run | Two or three children out where the profile admitted far more, and the run still reported success | Land one change under `templates/common/` that fixes the split -- a seed sentence, a skill step, or a checker rule -- and quote that path plus the gate label covering it |
| Config friction | Environment or tool setup causes errors | Update configs or add setup script |
| Skill quality | Existing skill is incomplete or under-triggers | Improve skill (description, steps, evals) |
| Architectural | Fundamental process is wrong | Larger redesign of AGENTS.md or skill graph |

Prioritize changes that:

- Will save time or prevent errors in future sessions
- Are supported by evidence (not just "would be nice")
- Have clear success criteria

Be willing to propose **big changes** when evidence supports them (rewriting sections of
AGENTS.md, restructuring skills, introducing a new tool layer).

### 3. Plan Changes

Before editing, write a short plan covering:

- What will change and why (cite evidence)
- Expected impact
- Risks or cascading effects
- How you will validate

Prefer a small number of high-impact changes over many minor ones in a single run. If the
scope is large, implement the highest-value subset and note the rest for a future reflection.

### 4. Implement

#### Make the changes

Make the changes directly:

- **AGENTS.md**: Edit with precise, actionable rules. Prefer imperative language
  and concrete examples. Remove or update conflicting older rules.
- **Skills**: Create or update skills with proper frontmatter, workflow, and evals. Use
  `/ez-create-skill` to scaffold a new skill and `/ez-skillify` to mine the session that just
  worked; a skill earns an asserting test of the repository's own kind, following the pattern of
  the suites already in that repo's test directory.
- **Scripts / tools**: Add reusable scripts in an appropriate location (`scripts/`, skill
  `scripts/`, or project tools). Make them robust and document usage in AGENTS.md or the
  skill.
- **Configs**: Update relevant config files. Prefer changes that are committed and
  reproducible.
- Record significant changes in the commit message and the pull request body: this stack keeps no
  first-party `CHANGELOG.md`, so the commit and the pull request are the record. Add an entry only
  where the repository already keeps one. A fact worth keeping past the change goes to the notes file
  through `/ez-learn`.

#### Put the fleet on its lanes

A reflection run usually fans out, and a fan-out that ignores the lanes buys nothing. Execute
these in order.

1. Before wave 1, read the tables and the verdict:
   `grep -A14 '^\[subagents.models\]' ~/.grok/config.toml` for the live pins,
   `bazelisk run //scripts:subagent-check` for the verdict. Write the lane the verdict names
   into the plan's `## Dispatch` note beside the lane you think you are on -- the render
   places your children, a shipped default does not.
2. Route by `subagent_type` against the seven seeded role definitions, and name it on every
   dispatch, a headless one included.
3. Split until the first wave fills every slot: `bazelisk run //scripts:subagent-check` prints
   `slot ceiling = <n>`, the cap a spawn queues behind and the slots you must fill, and
   `plan_check.py --ready` caps its ready set at that same figure. Keep
   `grep -A4 '^\[subagents\]' ~/.grok/config.toml` for the raw keys alone, for when the profile
   itself is the suspect. Read the `cost: <n> streams of <fleet>` line that
   `plan_check.py --ready` prints on stderr before you dispatch. A half-empty first wave means
   the split is too coarse: split again -- and a wider wave 1 alone cannot satisfy the rule,
   because a slot a landing child frees is refilled from a fresh `plan_check.py --ready` run in
   that same turn, never from the set you read before wave 1.
4. Pay for the tree: sum `1 + spawns` over the in-flight tasks and keep that total at or under
   the `fleet:` figure that `plan_check.py --ready` prints beside its `cost:` line.
5. Buy `max_depth` from `bazelisk run //scripts:subagent-check`, which prints the figure and
   judges it, then use it: a reviewer that asks the parent for each read pays a round trip per
   read.
6. End with the three-angle panel -- requirements, proof, adversary -- dispatched together in
   one turn, each owning no file.
7. Wherever you state a lane or a width, name on that same line the command that derives the
   figure; never write a remembered count.

#### Verify each change

After each substantial change, briefly verify it (read the file back, run a script with
sample input, check frontmatter, etc.).

#### Seeds, not workspace copies

The agent rulebook and the skill suite are seeds in *this* repository -
`templates/common/GROK_BUILD_AGENTS.md`, `templates/common/*.SKILL.md`,
`templates/common/*.AGENT.md`, `templates/common/*.PERSONA.toml` - that the workspace boot
re-materialize into `~/.grok/`.

A reflection run edits the seed and re-materialize it; it never hand-edits the copy living in
a workspace. The same rule covers the repository's own operator CLIs and shared libraries.

Run the repository's own gate after the run: the test and lint commands you discovered at
inventory time, each quoted with the summary line it printed. In this stack that gate is
`bazelisk test //:test-fast` plus `bazelisk test //:lint --test_tag_filters=manual`; in any
other repository it is the pair its own build file, Makefile, or CI workflow declares. A
command you did not run is not a claim.

### 5. Validate and Summarize

- Confirm the most important changes are correct and non-breaking.
- Update any skill evals or triggers that are now outdated.
- Provide a clear summary to the user:
  - What evidence was reviewed
  - Key problems identified
  - What the sweeper's `note: fan-out:` line answered, which the problems table above has to
    carry: with fan-out evidence in the store, its `peak <p>` sitting below `<slots>`, and no
    `narrow:` reason for that wave in the plan, that is a finding, and it closes only with the
    `Under-fanned run` row and a landed change: one edit under `templates/common/` - a seed
    sentence, a skill step, or a checker rule that cuts the work finer until a wave fills every
    slot - quoted in this report by file path plus the gate label that covers it. A `narrow:`
    reason already recorded is the only finding that closes with nothing written; with no
    fan-out evidence in the store, the report says so on one line and goes no further
  - Fleet saturation, on its own line, quoted from the sweeper's `note: fan-out:` line and from
    nothing else: `<n> of <total> sessions called spawn_subagent`, the lane mix as
    `<alias>=<count>` busiest first, and the widest instant as `peak <p> of <slots> slots`. Copy
    every figure exactly as that note prints it, tail included - the note is the measurement, and
    the report transcribes it. A summary that leaves any of them out is an incomplete report, and
    so is one that reports a peak with no denominator beside it: a bare count of children cannot
    say how much of the fleet the run filled. Type no width, box count, or stream count in
    yourself - a figure no command printed is not a measurement, and the figure in the report keeps an under-fanned run an admissible finding rather than a hunch. Three
    cases the note itself settles:
    - A store holding more aliases than the note names collapses the tail into
      `+N more (M sessions)`, and that collapsed tail is the mix. Transcribe it verbatim, and
      never name or invent an alias the note left out: the hidden session count is the only fact
      the sweep holds about those lanes, so an invented alias is a figure no command printed.
    - The peak is priced against the `<slots>` figure that same note prints, and nothing else -
      the sweeper resolves that ceiling off the profile itself, so any other figure prices a
      different machine. Attribute it by naming the
      sweeper's note as the source of `<slots>`, then cross-check it against
      `bazelisk run //scripts:subagent-check` and quote from that run the line carrying the
      ceiling, `note: slot ceiling = <n>, read off <key>`, naming the key that line reads off.
      Where that denominator came from the sweeper's own shipped default rather than the profile,
      copy beside it the fallback disclosure the sweeper prints itself, so a defaulted ceiling
      never reads as one this machine declared.
      Where the same run calls one box's `PARALLEL` figure the useful width for a session-pinned
      writer set, report it as a clause of its own attributed to the line that printed it, and
      keep it out of the peak's denominator: the narrower figure says what one lane could
      deliver, which is a different claim.
    - When the sweep printed no `note: fan-out:` line at all - a store that held no readable
      session, or a `--store` the sweeper refused - mark saturation unmeasured on that same line,
      and quote verbatim whatever line stands in place of that note, the sweeper's own `error:`
      line or the `note:` line it printed instead, beside the closing `summary:` line the run
      ended on. Carry the unreadable store as a follow-up finding rather than a clean run, and
      fill nothing in from memory, from another store, or from another command.
  - Which checker answered, whenever a wave width came from `plan_check.py`: quote that run's
    `note: checker <path> (<n> lines)` line. A copy under `~/.agents/skills/` enforces only the
    rules that existed at boot, so drive the tree's own --
    `python3 templates/common/ez-micro-plan.plan_check.py <plan> --ready` -- and quote that line.
    A report naming no checker certifies a gate it never ran.
  - Changes made (with file paths)
  - Why each change should improve future sessions
  - Any recommended follow-up or residual risks

## Principles

- **Evidence over intuition**: Prefer patterns observed in actual sessions.
- **High leverage**: One good AGENTS.md rule or script is better than many small notes.
- **Bold but planned**: Large changes are encouraged when justified. Do not make them
  carelessly.
- **Steer faster**: The goal is not just correctness but reducing the number of steps and
  corrections needed next time.
- **Leave the system better**: Every run of this skill should result in a measurable
  improvement in future agent performance.

## Common Targets

- `AGENTS.md` - core agent instructions and rules
- `.grok/skills/*/SKILL.md` and supporting files
- Project `scripts/` or skill-bundled scripts
- Tool configuration and environment setup
- Memory or persistent context files when they cause repeated mistakes

## References

- `~/.agents/skills/reflect-and-evolve/references/checklist.md` - checklist and heuristics for evidence
  gathering, analysis, and change quality. Read when planning or when evidence is ambiguous. Its
  twin under `~/.coder/skills/reflect-and-evolve/references/checklist.md` is the copy the chat agent
  reads, and both are seeded from `templates/common/reflect-and-evolve.checklist.md`.
- `~/.agents/skills/reflect-and-evolve/scripts/session_signals.py` - the session sweeper step 1 runs,
  which ranks sessions by friction without reading a transcript. Its twin under
  `~/.coder/skills/reflect-and-evolve/scripts/session_signals.py` and this one are both seeded from
  `templates/common/reflect-and-evolve.session_signals.py`.
- For skill creation and improvement details, consult `/ez-create-skill` and `/ez-skillify`
  and their references (workflows, output patterns).

Start every reflection by reading the current state rather than assuming it.
