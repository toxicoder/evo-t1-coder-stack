# Reflect and Evolve - Working Checklist

Read this before proposing anything, and again when the evidence is ambiguous. Every item names the command or path that answers it; a check you did not run is not evidence.

## Evidence checklist

- Rulebook and every nested copy that scopes the files you may touch, not just the top file:
  `ls -l ~/.grok/AGENTS.md AGENTS.md .grok/rules/*.md docs/*.md`
- Skill roster, one purpose each, so a rule does not restate a body that already owns it:
  `grep -m1 -H '^description:' ~/.agents/skills/*/SKILL.md | cut -c1-160 | head -30`
- The ranked session table, the only sanctioned way into `~/.grok/sessions/`. The path below is a
  checkout path: `templates/common/` exists only inside a clone of this repository, so run it from
  a checkout, or from the managed home named below when you are in a workspace that holds none:

      python3 templates/common/reflect-and-evolve.session_signals.py \
        [--home DIR] [--repo PATH] [--limit N] [--since DAYS] [--json]

  Defaults: `--home` is `$GROK_HOME` else `~/.grok`, `--repo` the cwd, `--limit` 20, `--since` 90.
  Exit codes: 0 for a run that read the store or found none, 1 for a run that refused anything,
  2 for a usage error, and a refusal is one `error:` line, never a traceback. A missing or empty
  store is not a refusal: it prints `note: no sessions for <repo>`, closes with
  `summary: 0 ok, 0 warnings, 0 failed (of 0 session directories considered store-wide)`, and exits
  0 on purpose, because there was nothing there to read and nothing it declined. That parenthetical
  is unconditional, so no run ever prints the summary without it, and it carries the population the
  three figures are divided by; only an `error:` line moves the run to 1, so a run whose only oddity
  is a `warning:` (a session directory skipped for being a symlink) still closes 0.
  `--since` accepts 0 through 999999999 days; past that bound (`MAX_SINCE_DAYS`, the
  `datetime.timedelta` ceiling) it refuses with `error: --since must be 999999999 days or fewer`,
  and that maximum is legal and still sweeps.
  An explicitly empty `--home` or `--repo` is refused the same way (`error: --home needs a
  directory`, `error: --repo needs a path`) so a mistyped shell variable cannot fall back to
  `$GROK_HOME`/`~/.grok` or the cwd and sweep the wrong store; omit the flag for those defaults.
  A `--repo` value holding `%` is refused outright (`error: --repo needs a path, not a %-escaped
  store name`): the store key is that path with every slash spelled `%2F`, so a value already
  escaped selects a different repository's store and presents its friction as yours. The
  `note: reading store <path>` line is what lets you catch that, so find it before you believe
  a row. Pass the working-tree path; the `%2F` form belongs to
  `ls ~/.grok/sessions/`, never to `--repo`.
  And a non-regular file where a `signals.json` belongs (a FIFO, a device node) no longer blocks
  the run: it becomes one `error: <sid8> could not be read:` line, the neighbours still print, and
  the sweep exits 1, because a row it could not read is a failed run, not a clean one.
  That `note: reading store <path>` line goes out on every run and confirms the `--repo` you passed
  swept the repository you meant, but it leads nothing: the rows are written as they render and the
  prose waits for one flush, so where the prose starts is where the rows stop. Measured over the
  store this repository ships for it --
  `python3 templates/common/reflect-and-evolve.session_signals.py --home tests/bats/fixtures/reflect-and-evolve-skill --repo /r`
  -- a table run that keeps every row prints, line 1 `== session signals ==`, then
  lines 2-7 the six ranked rows, and line 8 `note: reading store ...`, line 9 the one `warning:`
  for the session whose `signals.json` does not parse, lines 10-12 the three fleet notes quoted
  below, and line 13 the `summary:` line. A `--since` that ages rows out adds one more note ahead
  of those three, and prints it only when the window really dropped something:
  `note: dropping N session directories outside the --since window of D days; raise --since for the
  rest`, because those directories stay in the closing line's denominator and sit in none of the
  three figures beside it. Without that note a store of nothing but aged-out sessions closes on
  `summary: 0 ok, 0 warnings, 0 failed (of 8 session directories considered store-wide)` and reads
  like an empty one. And from a seeded skill home the
  `warning: this run is a seeded copy at ...` line sits in front of that store note on both streams.
  That warning is about the copy answering, not about your store: it says the seed laid this file
  only when absent and it may sit behind the tracked source, and it leaves the run at 0.
  Before it closes, the run prints the two fleet lines in the order it prints them: the one the
  store cannot answer, then the one it can.
  `note: spawn calls: not measured; summary.json and signals.json record the tool set
  de-duplicated and hold no per-call record, so how many spawn_subagent calls a session made, how
  many named a type, and the count per type stay unknown; subagents on a row is a flag, not a
  width` is that first line, and it is the run refusing to invent a width: neither file it opens
  holds a per-call record, and a printed zero is how a store that was never asked gets read as a
  repository whose parents never fan out. The roll-up those same two files do answer rides next,
  off each child's own `summary.json`:
  `note: child types: N named a type, M named none (of K subagent sessions read); children in a
  worktree-keyed store (...%2Fsubagent-<uuid>) sit outside this sweep`. A child is a row whose own
  summary calls its `session_kind` a subagent; unnamed is an `agent_name` that is empty or the
  `general-purpose` (`UNNAMED_AGENT`) a spawn leaves behind when it names nothing, and K is every
  child the window kept, not the `--limit` slice the table printed. The tail rides only a
  per-repo sweep, which never opens a worktree-keyed child store, so the ratio is of the children
  this store holds and never of every child this repository spawned; a store with no child prints
  zeros rather than going silent.
  Every run closes with one `note: fan-out: N of M sessions read spawned a subagent; lanes: ...` line
  (at most 5 lanes named, the rest folded into `N more lanes folded`, the program printing the
  singular `N more lane folded` for exactly one) plus a per-row `"subagents"` flag in `--json` output.
  At zero that closing line keeps only its count clause, `note: fan-out: 0 of M sessions read spawned a
  subagent`, and prints no `lanes:` tail; the dispatch-width reading is a separate line, the
  `note: fan-out children:` note quoted under the change quality bar below.
  Divide inside that one line: N counts the sessions this run read that spawned a subagent, and M
  is the `--since` window this same line calls read, so take the share as N over the M printed
  there -- never over the rows the table kept, and never over the closing line's
  `(of N session directories considered store-wide)`, which counts every session directory the
  sweep considered, the aged-out ones and one skipped for being a symlink included. Three
  populations, each spelled its own way by the program; the N and M on one line belong together,
  so read a share off one line rather than across two.
  It counts the exact `spawn_subagent` verb, so the tools that merely name a subagent do not
  inflate it, and it is a flag: `toolsUsed` arrives de-duplicated, so the store says a session
  fanned out and never how wide its widest wave was. A wave's width is `ez-micro-plan`'s
  `--ready` line at dispatch time, which knows `slots` and `fleet`.
  Read that note before writing any friction row about the fleet, and read the
  `bazelisk run //scripts:subagent-check` verdict next to it: a swarm lane far below the pinned
  `agent` lane is a template variable to move, not a behaviour to lecture about.
  Outside a checkout, run the same program from its managed home,
  `~/.agents/skills/reflect-and-evolve/scripts/session_signals.py`, in both commands below.
  That home is a managed copy, laid absent-only by `coder_script "reflect_and_evolve_sweeper"`,
  rendered from `templates/common/reflect-sweeper-seed.sh.tftpl`, and never the thing you edit; the canonical source
  is the tracked file the command above runs, in this repository,
  `templates/common/reflect-and-evolve.session_signals.py`. One seeded before a field
  existed keeps the old behaviour: empty `model` and `toolset` on a store that used tools is
  staleness, the program says so (`note: no session recorded a lane or a tool set`), and the
  repair is `bazelisk run //scripts:refresh-configs -- --force --home "$HOME"`, never an edit to
  the copy. Drop `--home` while running inside a workspace and that command finds no `coder-*`
  container, closes with `note: no coder-* workspace container is running - nothing to reseed` and
  `summary: 0 ok, 0 warnings, 0 failed` at exit 0 - it reads as done and reseeds nothing. From a
  host shell `--force` alone is the working form.
- `/ez-learn` session logs, newest first, so a fact is not written twice (substitute `<slug>-<hash8>`, which `ls -d ~/.grok/memory/*/` prints):
  `ls -t ~/.grok/memory/<slug>-<hash8>/sessions/ | head -10`

### Notes, config, and the checks that already exist

- Notes file and code index for this clone, with `<host>/<owner>/<repo>` substituted by this clone's own:
  `tail -n 60 ~/.grok/notes/<host>/<owner>/<repo>/notes.md`, `head -n 10 ~/.grok/notes/<host>/<owner>/<repo>/code-index.md`
  No index until you build it: `python3 ~/.agents/skills/ez-code-index/scripts/code_index.py --repo .` writes both beside that notes file, and its header carries the `sha` to compare with `git rev-parse HEAD`.
- Agent config and the guards that wrap every tool call: `head -n 60 ~/.grok/config.toml`,
  `ls ~/.grok/hooks/bin/`, `head -n 40 ~/.grok/hooks/bin/deny-patterns.txt`
- Operator CLIs and the coverage they already carry, so a check is extended and not invented:
  `ls scripts/*.sh`, `bazelisk run //scripts:bazel-map -- scope --untracked`
- The last reflection's leftovers, and the scratch every later command here writes into, so create it once:
  `mkdir -p /tmp/reflect-and-evolve`, `ls /tmp/reflect-and-evolve/ 2>/dev/null` (silence after that mkdir means no leftovers; before it, silence also means the path is wrong),
  `git status --short`, `git for-each-ref --sort=-committerdate refs/heads | head -10`
- The gate baseline, run now, so a later red is yours or is not: `bazelisk test //:test-fast`,
  `bazelisk test //:lint --test_tag_filters=manual`
- The same gate as the session under review actually ran it, whenever that session executed a script
  this repository also ships: a helper under `~/.agents/skills/` or `~/.grok/` is a boot-time
  materialization of a `templates/common/` seed, the tree is what this run reviews, and the two
  disagree routinely and silently. `wc -l <booted> <seed>`, or `cmp -s <booted> <seed>`, and name
  which copy the session invoked. A copy far from the tree prints no evidence about the tree: re-run
  that gate from the tree's own path and report which copy answered.

### Limits binding on every read

- Hard limits, binding on every read above: derive the `%2F`-escaped session directory with
  `ls ~/.grok/sessions/`, never by retyping it, and cap every read with `head -n`, `--limit`, or a
  `/tmp` scratch file. "Reads and seeds you may not touch" carries the deny list.

## Signal reading

Rank friction by what it says about the system, never by its size, and read the table in
the sweeper's own order:
`2*toolFailureCount + 2*errorCount + regenerationCount + compactionCount` descending,
then recency.

The top row is a candidate, not a verdict.

### Reading each signal

- A high `toolFailureCount` concentrated in one tool name is a guard, a hook, or a missing rule;
  a high one carried by one `model` lane is the transport, not the rulebook. Each `--json` row
  carries `toolset` (the sorted tool names that session used) and `model`, so attribute without
  opening a transcript. Dump the rows, then rank the tools by the failure rate of the sessions
  that used them (the store holds one per-session total, so each tool is charged its sessions'
  whole call count: a pointer at a tool, a guard or a lane, not a measurement of the tool):
  `python3 templates/common/reflect-and-evolve.session_signals.py --repo . --json --limit 30 >
  /tmp/reflect-and-evolve/signals.json` (the checkout path again -- outside a clone substitute the
  managed home named above) then
  `python3 -c 'import json,collections,sys;a=collections.defaultdict(lambda:[0,0]);[(a[t].__setitem__(0,a[t][0]+r["toolfail"]),a[t].__setitem__(1,a[t][1]+r["tools"])) for r in map(json.loads,open(sys.argv[1])) for t in r.get("toolset",[]) if r["tools"]>0];print(sorted(((t,round(100*f/max(c,1),1)) for t,(f,c) in a.items()),key=lambda x:(-x[1],x[0]))[:8])' /tmp/reflect-and-evolve/signals.json`.
  A row with no recorded calls is dropped: nothing bounds its rate, and an unbounded one sorts
  first. To rank the lanes instead, swap the inner loop `for t in r.get("toolset",[])` for
  `for t in [r.get("model") or "?"]`, which files a session with no recorded lane under `"?"`. A
  `use_tool`/`search_tool` set leading the table points at the MCP lane and its argument shape.
- A repeated user correction outweighs any count, so count the repeats off the `title` each `--json` row carries:
  `grep -o '"title": "[^"]*"' /tmp/reflect-and-evolve/signals.json | sort | uniq -c | sort -rn | head -10`
- A high `errorCount` over a quiet tool log is the model layer or the lane, not the rulebook: check the pins in
  `~/.grok/config.toml` and the fleet queue before writing prose about it.
- A high `regenerationCount` with few tool calls means the answer missed the ask: the fix is a scope or definition rule in the body
  that owns that task, not a new global rule.
- A high `compactionCount`, or a `ctx%` at the top of the range the store really holds (take that range from the `ctx%` column the sweeper's own `--json` rows print, never from memory), is an output-budget failure: some page told a session to read without a cap. Put the cap on that page. The range to read against is the one the suite pins, not a count off a live store: `tests/bats/fixtures/reflect-and-evolve-skill/` is the store `tests/bats/reflect-and-evolve-skill.bats` sweeps, and its rows print `ctx%` from 0% to 72%, with `01a1aaaa` at 72% pinned cell-for-cell as the top of that column. Anything your own run prints over `~/.grok/sessions/` is a snapshot of a store that keeps growing between two runs, so quote it as a snapshot or leave the number out.

### Ruling a pattern in

- One session is an anecdote and three is a pattern: require three distinct `sid8` rows of the same shape before ruling a problem in,
  and list them in the report.
- Many tool calls on one question with zero failures is a mapping job that should have been a child; the rule to write names the
  delegation in the page that gave that order.

## Change quality bar

A proposal is made only when all five lines exist; a missing line is a follow-up, not a change.

- Evidence: one sentence, the `sid8` rows behind it, and the path of every file read to get it, written to
  `/tmp/reflect-and-evolve/findings.md` before any edit.
- Cost removed: the future session cost in the units the table reports (calls, turns, failures, compactions) plus the
  measured fan-out width, and what the next session stops doing. That width is admissible on the sweeper's own one-line
  reading, so name the line that prints it:
  `note: fan-out children: <n> of <total> sessions called spawn_subagent; child sessions on lanes: <alias>=<count>[, ...][,
  +<k> more (<m> sessions)]; peak <p> of <slots> slots[; sweep widened with <w> worktree child session[s]]`, where
  `peak <p>` is the widest fan-out this machine ever ran and `<slots>` is the
  `[subagents] max_concurrent` figure `bazelisk run //scripts:subagent-check` prints. Read it beside the fleet's stream
  count, the second bound the same CLI prints in its `-> the width` phase from the `# fleet-width:` line: a wave wider
  than that count pays streams the boxes refuse, so a recommendation about width names both figures or names neither.
  The mix names at most six lanes
  and the fold entry carries the session count the rest hold, so a reader can tell whether the lanes hidden from it
  matter; `<total>` counts only the sessions the sweep could judge, so a skipped directory or an aged-out session
  cannot understate the dispatch rate; and the widening tail marks a sweep that folded in the children the store filed
  under their worktrees, which is the only thing that separates it from a store that always held that many. A peak
  under the slots is idle
  capacity, so it enters the report on its own: that line measures the machine, not one session, so the three-row count
  under Ruling a pattern in does not gate it. Its remedy is one of two, and `/ez-micro-plan`'s checker decides which:
  cut the work finer until a wave fills every slot, or record the reason that checker asks for - a `narrow: <reason>` on
  the task or on the wave, or `narrow waves ok:` at plan level. Quote the shape and never a digit out of it: a count you
  cannot re-print cannot decide a wave.

  - That line folds children only from the store filed under the profile's own worktrees root, so a run whose fleet
    worked in git worktrees the isolation layer did not create owes the sweep those stores: `--store <path>`,
    repeatable, taking a store directory path or its bare escaped name under `~/.grok/sessions/`, a value that names no
    store refused with one `error:` line and a non-zero exit, and a declared store that contributes sessions earning one
    further line right after the `note: fan-out children:` note - `note: sweep declared <k> store[s] adding <s> session[s] - the peak
    above folds them`. Passing them is what turns `peak <p> of <slots>` from a narrow reading into a measurement, the
    ceiling it is read against being the `[subagents] max_concurrent` figure `bazelisk run //scripts:subagent-check`
    prints. A sweep that folded nothing and printed no widening tail is a reason to go look for the worktrees before
    concluding the run under-fanned: a peak you cannot explain is not a finding about the run, and no figure belongs in
    the report that a command does not print.
- One seam: the one file and section where the rule is read, proven the only home by `grep -rn '<the new phrase>' ~/.grok/AGENTS.md
  AGENTS.md .grok/rules/ skills/ templates/common/` (your phrase in place of the placeholder); where two pages must carry it, one is the source and the other points at it.
- A way to tell it fired: a Bats assertion, a gate command, or a greppable marker a later session leaves behind. Name it now:
  `bazelisk test "//tests:bats_<stem>_test"` (substitute the suite stem; the quotes keep the label one word), `bazelisk test //:test-fast`
  Name the target that reads the file you added: the `# @function` inventory gates, `bazelisk test //tests:shell_inventory` and
  `bazelisk test //tests:doc_coverage`, walk `scripts/**/*.sh` alone, so a `.py` payload under `templates/common/` is proven by its
  family's suite, not by them.
- The deletion that comes with it: the owner, the condition that makes the rule stale, and the command that finds it then. A rule
  with no exit is deleted by surprise.

### The cheapest carrier

- Take the cheapest carrier: a line in a page the agent already reads, then a helper in a script that exists, then a program under
  `skills/<name>/scripts/` (stdlib only). No new dependency, gate, or platform.
- Ship the `~/.agents/skills/<name>/SKILL.md` and `.grok/skills/<name>/SKILL.md` pair together, edit a stack-owned page under
  `templates/common/` and re-materialize it, and let docs and tests move with the behaviour.

### Prove the seeded bytes are the booted bytes

`A way to tell it fired` buys a green gate over the tracked seed, and a green gate over a seed says nothing about the bytes a
workspace boots. A `coder_script` body whose guard is absent-only -- `[ ! -f ]` with no marker probe -- lays its payload
exactly once, so a rule can land on `main`, pass `//:test-fast`, and never reach one running session. How many bodies sit
behind that guard is not a figure this page carries and not one any command prints: `tests/bats/seed-reseed.bats` refuses the
shape outright, so the count you are allowed to rely on is zero and the gate is what says so. No line count belongs here
either: run `wc -l templates/common/<seed> <booted>` over the pair the sub-claim
below names and quote both numbers off that command. The drift this step exists for was exactly such a pair -- a booted copy
sitting beside a seed of some other length, on a path the runbook then tells the reader to execute -- and only those two
counts print it. No change is live, and no report may call it live, on a gate pass alone. Answer every
sub-claim below off a command you ran, over at least the surfaces this change edited; a drift you cannot fix is reported as
drift, never rounded up to a pass.

- Name both copies before anything compares them: the tracked seed under `templates/common/`, and the path the boot writes it
  to -- `~/.grok/AGENTS.md` for the rulebook, `~/.coder/skills/<name>/SKILL.md` and its `~/.agents/skills/<name>/` twin for a
  body, `~/.coder/skills/<name>/references/checklist.md` for a reference page,
  `~/.coder/skills/<name>/scripts/<helper>` for a program. Reach the workspace this run can reach: this session's own home
  when the edit was made inside one, or a named container through `bazelisk run //scripts:refresh-configs -- --container <name>`
  on the stack host. No reachable workspace is itself a finding, and it is not a pass.
- Run the byte comparison rather than trusting the memory of an edit:
  `diff -u templates/common/<seed> ~/.coder/skills/<name>/references/checklist.md > /tmp/reflect-and-evolve/seed-drift.diff 2>&1`,
  with `cmp -s` as the yes-or-no form when only the verdict is wanted, and both copies counted -- `wc -l <seed> <booted>` --
  because the drift that reads fine is the short one, and a truncated paste keeps every heading a structure test looks for.
- Read the guard that owns the write, in the body that lays that copy down:
  `grep -nE '\[ ! -[fe] ' templates/common/<body>.sh.tftpl` beside the `cat >` line it protects. A stack marker on the booted
  copy (`grep -m1 managed-by: evo-t1-coder-stack <booted>`) means the boot owes it a rewrite, so re-materialize --
  `bazelisk run //scripts:update-configs -- workspace`, or the workspace restart -- and re-run the comparison after it,
  because the claim is the diff and not the restart. An `absent-only` guard means no boot takes the seed and no restart fixes
  it: leave the booted copy alone (hand-editing it is what Reads and seeds you may not touch forbids), and put the pair of
  paths, the line counts, and the guard's `path:line` into the report under Follow-ups deferred, named as drift, with the
  body that needs the fix.

## What not to do

- A rule that restates a rule: search with `grep -rin '<key phrase>' ~/.grok/AGENTS.md AGENTS.md .grok/rules/ skills/
  templates/common/` (your phrase in place of the placeholder) and tighten the line that already answers it.
- Prose where a script belongs, and a script where one line is enough: a step every run performs verbatim is a script, and a
  three-line fix does not earn two hundred lines of Python.
- Widening a gate instead of steering the agent: never relax a Bazel target, a lint filter, or a hook to make a run pass; put the
  rule where the agent reads it.

### Reads and seeds you may not touch

- Hand-editing a workspace copy of a seed: anything under `~/.grok/` carrying the `managed-by: evo-t1-coder-stack` marker is
  rewritten on the next boot. Edit the seed and re-materialize it.
- Reading `.env` or `.env.*`, or listing, reading, or citing `/var/lib/grok-session-archive`: the deny has no exception and the
  archive is never a source of session state. Name the CLI that prints a denied value instead
  (`bazelisk run //scripts:dev-stack -- status`), or read `.env.example` for the key's shape.
- Dumping session JSON into the transcript: no `cat` of `chat_history.jsonl`, `prompt_history.jsonl`, or `events.jsonl`; select with
  `--limit`, `head -n`, or a `/tmp` scratch file, and remove it when done.
- A reflection that changes five unrelated small things: one change per branch with its own proof; the other four findings are rows
  in the report.

## Run report

Step 5 of the body closes with this. Copy the skeleton, fill every cell, and quote command output rather than paraphrasing it.

    ## Reflection - <YYYY-MM-DD> <repo>
    Evidence reviewed: <sessions scanned, with the --limit and --since used; rulebook, roster, notes, config, hooks read>
    Problems found:
    | # | Signal | Sessions (sid8) | Count | Ruled in/out and why |
    Changes made:
    | Path | Change | Seam that reads it | Proof command | Result |
    Gates: <exact command> -> <summary line, quoted>
    Follow-ups deferred: <finding> -- <why it waits, and the count that promotes it>
    Not doing: <rejected change> -- <reason>

### Where the report goes

- Every Proof command row is a command you ran in this session, with its real output line; name what you did not check rather than
  leaving a confident blank.
- Append the report to `~/.grok/notes/<host>/<owner>/<repo>/notes.md` (substituted as above) so the next reflection meets it as the leftover inventory, then `find /tmp/reflect-and-evolve -type f -delete 2>/dev/null || true`.
