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
`templates/common/reflect-and-evolve.checklist.md`; two bodies lay the managed copy of each:
`coder_script "reflect_and_evolve_sweeper"`, rendered from
`templates/common/reflect-sweeper-seed.sh.tftpl`, lays the sweeper, and `coder_script
"reflect_and_evolve"`, rendered from `templates/common/reflect-seed.sh.tftpl`, lays the
checklist. Each body writes its copy under
`~/.coder/skills/reflect-and-evolve/` (the home the Coder Agents chat reads) and copies the
twin into `~/.agents/skills/reflect-and-evolve/` (the home the Grok Build CLI reads) as
`scripts/session_signals.py` and `references/checklist.md`. Every one of those writes is
absent-only, so a boot never overwrites a copy you already edited; to pull a stale managed
copy forward, run `bazelisk run //scripts:refresh-configs -- --force --home "$HOME"`. Run
inside a workspace without `--home`, it finds no `coder-*` container, closes with `note: no
coder-* workspace container is running - nothing to reseed` and `summary: 0 ok, 0 warnings, 0
failed` at exit 0, and reseeds nothing; from a host shell it needs no `--home`. Use whichever
home holds them - `ls` both before you run the sweeper.

## When to Use

Trigger on requests such as:

- "reflect and evolve"
- "review past sessions and improve yourself"
- "evolve the agent / AGENTS.md / skills based on what we've learned"
- "make the system better from previous work"
- After a long or difficult session when the user wants the setup improved

## Core Workflow

Follow these steps in order. Be thorough. Prefer evidence from actual past work over speculation.

Budget: a reflection run is a fan-out, not a solo sweep. The parent does no bulk read itself - every recursive grep, session-log sweep, bulk docs query, and transcript read is an explorer child's job, and the parent takes a digest back. The evidence-mapping wave goes out at the smaller of the slots figure `bazelisk run //scripts:subagent-check` prints and the number of disjoint questions, one child per question. Cap the whole run at three waves: evidence (step 1), analyze and plan (steps 2-3), implement and validate (steps 4-5). The review panel is the last wave; the summary is the parent's closing act, not a wave. A fourth wave is a sign the change was cut wrong, not a sign to keep going.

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

    Read the two `note: fan-out` lines it prints beside the table. The dispatch-width one is
    `note: fan-out children:` and its shape is `note: fan-out children:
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
    `peak <p>` is the widest fan-out this machine ever ran - the largest number of recorded
    child sessions live at one instant anywhere the sweep read, a store-wide fold rather than
    one session's wave, because the store keeps no parent link for a child beyond
    `session_kind` - and `<slots>` is this
    machine's `[subagents] max_concurrent`, so a peak below the slots is capacity the operator
    paid for and that run threw away. That note prints only when the store holds fan-out
    evidence at all, so no such note means no run here ever dispatched; the bare
    `note: fan-out:` line closes every run instead, and at zero it prints no `lanes:` tail.
    Quote the shape and never
    copy a digit out of it: a count you cannot re-print cannot decide a wave.

    The sweep folds children only from the store filed under the profile's own worktrees root, so
    a run whose fleet worked in git worktrees the isolation layer did not create - a hand-made
    `git worktree add` scratch, which is how a contributor flow works here - owes the sweep those
    stores. Pass each one with `--store <path>`, repeatable, taking a store directory path or its
    bare escaped name under `~/.grok/sessions/`; a value that names no store is refused with one
    `error:` line and a non-zero exit. A declared store that contributes sessions earns one
    further line, printed right after the `note: fan-out children:` note: `note: sweep declared <k> store[s] adding
    <s> session[s] - the peak above folds them`. Handing those worktrees over is what turns
    `peak <p> of <slots>` from a narrow reading into a measurement, and the ceiling it is read
    against is the `[subagents] max_concurrent` figure the command beside it prints: `bazelisk run
    //scripts:subagent-check`. A sweep that folded nothing and printed no widening tail is a
    reason to go look for the worktrees before concluding the run under-fanned: a peak you cannot
    explain is not a finding about the run, and no figure enters the report that a command does
    not print.

    Its contract, so the run's own output reads right:

    - exit 0 when it read the store or found none, exit 1 when it refused anything, exit 2 on a
      usage error, and each refusal is one `error:` line, never a traceback. Nothing the run
      reports as a `warning:` moves it off 0, so a run that skipped a symlinked session
      directory closes 0. A missing or empty store is not a refusal either: it prints
      `note: no sessions for <repo>`, closes with `summary: 0 ok, 0 warnings, 0 failed (of 0
      session directories considered store-wide)`, and exits 0 on purpose, because there was
      nothing there to read and nothing it declined. That parenthetical is unconditional - no
      run ever prints the summary without it
    - `--since` accepts 0 through 999999999 days; past that bound it refuses with
      `error: --since must be 999999999 days or fewer` (the `timedelta` ceiling), and the
      maximum itself is legal and sweeps the whole store
    - an explicitly empty `--home` or `--repo` is refused - `error: --home needs a directory`,
      `error: --repo needs a path` - rather than falling back to `$GROK_HOME`/`~/.grok` or the
      cwd and sweeping the wrong store; omit the flag to get those defaults
    - a `signals.json` that is not a regular file (a FIFO, a device node) costs one
      `error: <sid8> could not be read:` line, its neighbours still print, and the run closes
      with exit 1: a row it could not read is a failed run, not a clean one
    - a `signals.json` or `summary.json` that is a symlink costs that same one line naming it -
      `error: <sid8> could not be read: signals.json is a symlink` - and a session directory that
      is itself a symlink is skipped with one `warning: <sid8> is a symlink, skipped`; the store
      rides a per-owner volume mounted into every one of this owner's workspaces, so a planted
      link is refused rather than followed, and either line means the run declined somebody
      else's file, not that it lost one of yours
    - an oversized `signals.json` is refused by size before anything is read -
      `error: <sid8> could not be read: signals.json is N bytes, over the 33554432 byte read cap`
      (`MAX_SIGNAL_BYTES`, 32 MiB) - so a planted huge file costs the run one failure line and
      nothing else (that line is a refusal, so the run closes 1); treat it as a bad row and keep
      reading the table
    - three lines decline the whole store rather than one row, each with an empty table and exit
      1: `error: cannot read <store>: the store directory is a symlink`, `error: cannot read
      <store>: the store path component <x> is a symlink`, and `error: cannot read <store>:
      <OSError>` - a directory this run cannot list, `[Errno 13] Permission denied` being the
      usual answer. The path the line names is the thing to repair, and until you do every count
      on that output describes nothing: the sweep opened no directory at all
    - the two line floods fold: at most 20 per-session `warning:` and 20 per-session `error:`
      lines print (`MAX_PRINTED_LINES`), each kind then closes with one `note: N more warnings
      folded` or `note: N more errors folded`, and the closing summary still counts every folded
      line, so read the summary rather than the tail for the totals. Lines about the run rather
      than about a session directory sit outside that cap and are never folded, so a run can
      print 21 `warning:` lines and the fold tail with them
    - the one such line every seeded run prints is `warning: this run is a seeded copy at
      <path>: ... run the checkout's own copy instead -- python3
      templates/common/reflect-and-evolve.session_signals.py from an evo-t1-coder-stack
      checkout`, and it leads every prose line the run buffers. Both paths the
      References section below names, and the one the checklist hands you, are seeded skill
      homes, so that route prints it on every run and the checkout's own copy never prints it.
      It is a warning and not a refusal: the run closes 0 and its rows stand, but the copy
      answering may predate the rules this body documents. Run the checkout's copy, or reseed it
      with `bazelisk run //scripts:refresh-configs -- --force --home "$HOME"`
    - one `note: reading store <path>` line goes out on every run, on the table stream and on
      stderr under `--json`, so a `--repo` that resolved to a different repository's key is
      visible in the output rather than inferred from which friction looked odd. It leads
      nothing: the rows are written as they render and the prose waits for one flush, so a
      default-mode run prints the header, then its rows, then this note - line 5 of a three-row
      run, after `== session signals ==` and the three rows - and from a seeded copy the warning
      above sits in front of it on both streams
    - one `note: spawn calls:` line goes out on every run, ahead of the fan-out, and states as
      unmeasured the half these two files cannot answer (`SPAWN_CALLS_NOTE`):
      `note: spawn calls: not measured; summary.json and signals.json record the tool set
      de-duplicated and hold no per-call record, so how many spawn_subagent calls a session made,
      how many named a type, and the count per type stay unknown; subagents on a row is a flag,
      not a width`. Read it as the run refusing to invent a width: neither file it opens holds a
      per-call record, and a printed zero is how a store that was never asked gets read as a
      machine whose parents never fan out.
    - one `note: child types:` line goes out beside it, and rolls up the children this store
      holds -- the rows whose own `summary.json` calls their `session_kind` a subagent:
      `note: child types: N named a type, M named none (of K subagent sessions read); children in
      a worktree-keyed store (...%2Fsubagent-<uuid>) sit outside this sweep`. This is the fleet
      question those same two files do answer: a child's own summary names what it was spawned as,
      so the ratio needs no per-call record and no transcript. Both halves are counts and no type
      name reaches the line; unnamed is a child whose `agent_name` is empty or the
      `general-purpose` (`UNNAMED_AGENT`) the store writes when the spawn named nothing, and K is
      every child the window kept, not the `--limit` slice the table printed. The tail rides only a
      per-repo run, because a child the CLI keyed by its own worktree sits in a directory this
      sweep never opens -- so the ratio is of the children this store holds, never of every child
      this repository spawned, and a store holding no child prints zeros rather than going silent.
    - The lane mix and the share come from the two `note: fan-out` lines above - the
      `note: fan-out children:` line for the mix, the bare `note: fan-out:` line that closes the
      run for the share - and from nothing else. Both are
      counted from the exact `spawn_subagent` verb in each session's stored tool list --
      counted off the uncut names, so a namespaced tool past the printed row's cap is still
      a fan-out (the sibling tools whose names merely contain "subagent" do not count) --
      with at most six lanes named (`LANE_MAX`) and the rest folded into
      `+N more (M sessions)` -- the session count that fold carries is the only fact the
      sweep holds about the lanes it hides. Read it before you write a
      friction row about the fleet: it is the one number in this output that says whether
      parents used the fan-out at all and which lane they rode. Divide inside the bare
      `note: fan-out:` line, which prints `note: fan-out: N of M sessions read spawned a subagent`: N
      counts the sessions this run read that spawned a subagent, and M is the `--since` window
      this same line calls read. Take the share as N over that M -- never over the rows the table
      kept, and never over the closing line's `(of N session directories considered store-wide)`,
      which is the wider population: every session directory the sweep considered, the ones the
      window aged out and a directory it skipped for being a symlink included. Three populations,
      and the program spells each one differently so no reader divides by the wrong one; the
      `ok`, `warnings` and `failed` to the left of that parenthetical count the store alone, and
      a line about the run itself - the seeded-copy warning, a whole-store refusal - is tallied
      beside them as `; N lines about this run` (`; 1 line about this run` at one). The N and M
      on one line belong together: read a share off one line, not across two.
      `agent-swarm` sitting far below `agent` means the writers are queued behind one box's
      `PARALLEL`, which is a lane placement you fix with `--var grok_subagents_lane`, not a
      behaviour you fix with prose. A per-row flag also rides the JSON as `"subagents"`,
      and it is a flag: `signals.json` stores `toolsUsed` already de-duplicated, so it says
      that a session fanned out, never how wide its widest wave was. Read a wide-versus-
      narrow question off `ez-micro-plan`'s `--ready` line at dispatch time, which knows
      `slots` and `fleet`, not off this store.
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
  - Fleet capacity that went unbought: a `note: fan-out:` share low against the sessions
    that had multi-file work in them -- the share being N over the M that one line prints, not
    over the rows the table kept -- an opening wave that ran narrower than the session's
    slots, or writer children lost to a proxy stream error in numbers. Each of those is a
    lane-placement or plan-width finding with a mechanism behind it
    (`//scripts:subagent-check`, `/ez-micro-plan`'s `--ready` width rule), so it earns a
    change to a seed, not a note that the agent should have tried harder
    The share on that first clause is the bare `note: fan-out:` line's N over its M; the narrow
    wave is the `note: fan-out children:` line's `peak <p>` under its `<slots>`.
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
  skill, and name the target that actually asserts over the new file rather than the one that
  sounds closest. In this stack the two inventory gates (`shell_inventory` and `doc_coverage`,
  both declared in `tests/BUILD.bazel`) walk `scripts/**/*.sh` only, so a `# @function` block
  on a `.py` payload under `templates/common/` is checked by neither; what runs this body's own
  sweeper is `bazelisk test //tests:bats_<stem>_test` at `stem=reflect_and_evolve_skill`, which
  sweeps the fixture under `tests/bats/fixtures/reflect-and-evolve-skill/` and rides
  `//:test-fast`.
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
  - What the sweeper's `note: fan-out children:` line answered, which the problems table above has to
    carry: with fan-out evidence in the store, its `peak <p>` sitting below `<slots>`, and no
    `narrow:` reason for that wave in the plan, that is a finding, and it closes only with the
    `Under-fanned run` row and a landed change: one edit under `templates/common/` - a seed
    sentence, a skill step, or a checker rule that cuts the work finer until a wave fills every
    slot - quoted in this report by file path plus the gate label that covers it. A `narrow:`
    reason already recorded is the only finding that closes with nothing written; with no
    fan-out evidence in the store, the report says so on one line and goes no further
  - Fleet saturation, on its own line, quoted from the sweeper's `note: fan-out children:` line and from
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
    - When the sweep printed no `note: fan-out children:` line at all - a store that held no readable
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
