---
name: grok-build-delegation
description: "Delegate big multi-file work to the Grok Build CLI (`grok`, also on PATH as `agent`): run it headless as a tracked background process, then review its diff and run the project tests before reporting done."
---

<!-- managed-by: evo-t1-coder-stack -- stack-seeded. To take this copy over, edit it
     and delete this marker line: a marker-free file is user-owned, and the seeder
     leaves it alone unless you pass --force. Deleting the file is undone - the
     workspace boot writes it again whenever it is absent. -->

# Grok Build delegation

## Which instrument

Many independent slices belong in-session with `spawn_subagent` -- one writer per
file, each child naming a `subagent_type` so it lands on its pinned lane, the
split coming from `/ez-micro-plan`. This skill's headless process holds one
lane, so fill the session's free slots -- the ceiling `bazelisk run
//scripts:subagent-check` prints -- before reaching for a second process. A
depth-1 child may spawn `spawn_subagent` for read-only mappers only, and only
when it ships no file of its own -- that rule binds the in-session child, not
this skill's headless `grok -p` run, which is a separate CLI process rather
than a `spawn_subagent` child.

## Small ask -- delegate it unless the wave cannot hold

The default is delegation, and a small ask is no exception. A single-file tweak or a
one-line change is one child, and one child fits a slot, so it is no reason to keep the
work. Read the two figures `bazelisk run //scripts:subagent-check` prints -- the
`slot ceiling = <n>` line, the cap a spawn actually queues behind, and its `-> the width`
verdict for the fleet's own stream total -- and handle it yourself only when those two
figures cannot hold a wave for the ask, naming both in the reply and which one bound it.
When you do keep it, the tools your host names are `read_file` / `edit_files` / `execute`
for the Coder Agents chat agent and `read_file` / `search_replace` / `write` /
`run_terminal_command` for the Grok Build CLI.

## Big task -- delegate through your shell tool

Multi-file refactor, framework adoption, test suites, a new app: anything that
needs many tool calls against a real repository. Run the Grok Build CLI
headless instead of driving the edits yourself, via your shell tool
(`execute`, or `run_terminal_command` in the CLI):

    execute: grok -p "<the task brief, with its acceptance criteria>" --cwd <repo> --permission-mode acceptEdits --max-turns <budget>

Run no more `grok -p` processes at once than the session's free slots -- the figure
`bazelisk run //scripts:subagent-check` prints as `max_concurrent` -- and name the
`subagent_type` each child needs. Take the smaller of that seat ceiling and the fleet's
own stream total, the `-> the width` verdict that same check prints: each process here is a
whole CLI session opening its own model streams on the Spark boxes through LiteLLM, and a
stream past what those boxes answer is refused rather than queued.
That fill is standing, not a first-launch rule: when one process exits, run the
review pass rule 3 requires, then start the next queued task into the slot it left
in that same turn, so no slot sits idle while work is still queued.

Rules:

1. Write the brief first: goal, the repo path, and the acceptance criteria --
   the commands or behaviour that prove the task is done. Delegation without
   criteria has nothing to review the delegated diff against.
2. Start it as a TRACKED BACKGROUND PROCESS and poll its output (re-`execute`
   to re-check the tracked process/log, or reattach to its tmux session) --
   `execute` only waits a short window per tool call (about a minute), so a
   synchronous foreground `grok -p` would die mid-run on any big task.
3. When it exits, REVIEW before anything else: `git diff` in the repo (plus
   `git status` for new files), then RUN the project's own tests or build
   against the criteria you wrote.
4. Only then report done. If grok exited non-zero, hit the timeout, or the
   diff fails the criteria, fall back to doing the work yourself -- say so in
   the reply rather than reporting or relaunching unreviewed results.

## Environment facts

### Which grok binary a run uses

- The golden image bakes `grok` at `/usr/local/bin/grok`, with an `agent` symlink
  beside it.
- A workspace may shadow it: `~/.grok/bin/grok` (what `grok update`
  installs) sits earlier on PATH, so check `command -v grok` before assuming which
  binary a delegated run will use, and compare both `--version` outputs when they
  matter.

### The model transport

- LiteLLM is already exported into workspace shells: `LITELLM_BASE_URL` plus
  the key in `LITELLM_API_KEY`; the CLI's default model alias `agent` is the
  tool-call-capable one.
- Never print or embed `$LITELLM_API_KEY` in a command, file or reply -
  reference it by name only.
